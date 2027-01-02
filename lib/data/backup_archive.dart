import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals;

import '../core/app_version.dart';
import '../core/models.dart';
import 'artwork_photo_store.dart';
import 'backup_service.dart';
import 'data_exceptions.dart';
import 'page_try_draft.dart';
import 'photo_metadata.dart';

/// Export and import of the user data as a ZIP file that carries the artwork
/// diary photos and editable pages with it.
///
/// The archive holds these kinds of entry:
///
/// - `manifest.json`: the format id, the format version, the app version and
///   the number of photos;
/// - `backup.json`: exactly the document [BackupService.exportJson] writes,
///   the same one the clipboard backup carries;
/// - `photos/<name>`: the photos the diary entries refer to, under the names
///   they have on the device.
/// - `pages/<name>`: editable pages keyed by their painted photo name.
///
/// The ZIP bytes are packed and unpacked in another isolate. What stays here
/// needs the repositories or the platform codecs: reading the files, sanitizing
/// the photos and reading the document.
///
/// An archive that comes from outside is hostile until it is checked: every
/// entry name, every size and every byte is checked before anything is
/// written, so an archive that is refused leaves the data the user has
/// exactly as it was, photos included. The photos are written before the
/// document, and undone if staging fails. If a document section fails after
/// others were published, every section is put back and the photos with it.
final class BackupArchiveService {
  BackupArchiveService({
    required this.backup,
    required this.photos,
    this.maxArchiveBytes = defaultMaxArchiveBytes,
    this.maxEntryBytes = defaultMaxEntryBytes,
    this.maxTotalBytes = defaultMaxTotalBytes,
    this.maxEntries = defaultMaxEntries,
    this.run = Isolate.run,
  });

  /// Runs the work on the ZIP bytes away from the UI isolate.
  final IsolateRunner run;

  /// The backup document the archive carries.
  final BackupService backup;

  /// Where the diary photos live.
  final ArtworkPhotoStore photos;

  /// The biggest archive the app reads, in bytes.
  ///
  /// The archive holds the backup document and the photos of the diary, and
  /// photos do not compress; a bigger file than this is refused instead of
  /// read, so a hostile file cannot make the app walk an unbounded amount of
  /// data.
  final int maxArchiveBytes;

  /// The biggest single entry the app reads, uncompressed, in bytes.
  ///
  /// A photo taken with a phone camera is a few megabytes; this leaves room
  /// for a very big one and refuses the rest.
  final int maxEntryBytes;

  /// The biggest total of uncompressed entries the app reads, in bytes.
  ///
  /// This is what a ZIP bomb runs into: the file is small, but what it holds
  /// is not.
  final int maxTotalBytes;

  /// The most entries the app reads.
  ///
  /// A diary holds a handful of photos; the limit is far above what the app
  /// writes and bounds what a hostile file can make it walk.
  final int maxEntries;

  /// The default of [maxArchiveBytes]: 100 MB.
  ///
  /// The archive and what is unpacked from it are in memory together, so the
  /// limit is kept low enough for a phone that is short of it.
  static const int defaultMaxArchiveBytes = 100 * 1024 * 1024;

  /// The default of [maxEntryBytes]: 32 MB.
  static const int defaultMaxEntryBytes = 32 * 1024 * 1024;

  /// The default of [maxTotalBytes]: 100 MB.
  static const int defaultMaxTotalBytes = 100 * 1024 * 1024;

  /// The default of [maxEntries]: 2000.
  static const int defaultMaxEntries = 2000;

  /// The id the manifest carries: this is an Ink Lab backup archive.
  static const String formatId = 'ink-lab-backup';

  /// The version of the archive format this build reads and writes.
  static const int formatVersion = 2;

  /// The name of the manifest entry.
  static const String manifestEntryName = 'manifest.json';

  /// The name of the backup document entry.
  static const String backupEntryName = 'backup.json';

  /// The folder the photo entries live in.
  static const String photosFolder = 'photos';
  static const String pagesFolder = 'pages';

  /// The ZIP bytes for callers that do not need the omission count.
  Future<Uint8List> exportArchive() async =>
      (await exportArchiveWithReport()).bytes;

  /// The archive with the backup document, the photos, the editable pages and
  /// a manifest, and what had to be left out of it.
  ///
  /// The document refers to what is left out all the same: a photo whose file
  /// is gone or cannot be sanitized, an editable page that is gone, cannot be
  /// read or belongs to one of those photos. The caller says so before the
  /// file is handed out. A file that is there but cannot be read now throws.
  ///
  /// The document and the attachments describe the same state: when what they
  /// belong to changes while the files are read, everything is read again.
  /// Nothing is locked meanwhile, so the app stays usable.
  ///
  /// Throws a [BackupArchiveException] when the diary holds more photos than
  /// an archive may carry: an archive this build cannot read back is not
  /// worth writing. For the same reason a [BackupExportException] when the
  /// document and its pages would not pass this build's own checks, or when
  /// the data never stays still.
  Future<BackupExport> exportArchiveWithReport() async {
    for (int attempt = 0; attempt < _maxSnapshotAttempts; attempt++) {
      final _AttachmentOwners owners = _owners();
      final _Attachments attachments = await _readAttachments(owners);
      // The document is written in the same turn as this check: nothing can
      // change between them.
      if (_owners().sameAs(owners) && !_references.importInProgress) {
        return _encodeExport(attachments);
      }
    }
    throw const BackupExportException(
      'the data kept changing while it was read',
    );
  }

  /// How many times an export starts again because the data changed.
  static const int _maxSnapshotAttempts = 4;

  _ArchiveLimits get _limits => (
    entryBytes: maxEntryBytes,
    totalBytes: maxTotalBytes,
    entries: maxEntries,
  );

  ArtworkPhotoReferences get _references =>
      ArtworkPhotoReferences.of(backup.artworkDiary.photoStore);

  _AttachmentOwners _owners() => _AttachmentOwners(
    entries: backup.artworkDiary.entries,
    recipes: backup.recipes?.recipes ?? const <BlendRecipe>[],
    swatchPhotos: backup.markerExtras?.photoNames ?? const <String, String>{},
    customRevision: backup.customMarkers?.revision ?? 0,
    imports: _references.imports,
  );

  /// The files [owners] refer to, and what could not be read of them.
  ///
  /// The sizes are counted as the files are read: a backup that will not fit
  /// stops at the file that does not.
  Future<_Attachments> _readAttachments(_AttachmentOwners owners) async {
    final _ArchiveBudget budget = _ArchiveBudget(_limits, reserved: 2);
    final Map<String, Uint8List> photoBytes = <String, Uint8List>{};
    int missingPhotos = 0;
    int unreadablePhotos = 0;
    for (final String name in owners.photoNames) {
      // No file can have an unsafe name.
      final Uint8List? bytes = isSafePhotoName(name)
          ? await readAttachmentOrThrow(photos, name)
          : null;
      if (bytes == null) {
        missingPhotos++;
        continue;
      }
      final Uint8List? clean = await _cleanPhoto(bytes);
      if (clean == null) {
        unreadablePhotos++;
        continue;
      }
      budget.add('$photosFolder/$name', clean.length);
      photoBytes[name] = clean;
    }
    final Map<String, Uint8List> pageBytes = <String, Uint8List>{};
    int lostPages = 0;
    for (final String name in owners.pageNames) {
      final Uint8List? bytes = photoBytes.containsKey(name)
          ? await readAttachmentOrThrow(
              backup.artworkDiary.editablePageStore,
              name,
            )
          : null;
      if (bytes == null ||
          (bytes.length <= maxEntryBytes && !await _isEditablePage(bytes))) {
        lostPages++;
        continue;
      }
      budget.add('$pagesFolder/$name', bytes.length);
      pageBytes[name] = bytes;
    }
    return _Attachments(
      photos: photoBytes,
      pages: pageBytes,
      missingPhotos: missingPhotos,
      unreadablePhotos: unreadablePhotos,
      lostPages: lostPages,
    );
  }

  Future<BackupExport> _encodeExport(_Attachments attachments) async {
    final bool custom = MarkerBrand.offersCustom;
    // An editable page that refers to a custom marker makes the document
    // version 2 (spec §5.7.2).
    final bool pagesHoldCustom =
        custom &&
        attachments.pages.values.any(
          (Uint8List page) => _markerIdsIn(page).any(_isCustomMarkerId),
        );
    final String document = backup.exportJson(pagesHoldCustom: pagesHoldCustom);
    final bool strict =
        custom &&
        RegExp(
          '^\\{"${BackupService.versionField}":${BackupService.currentVersion}[,}]',
        ).hasMatch(document);
    if (document.length > BackupService.maxDocumentLength) {
      throw BackupArchiveException(
        'the data makes a document of ${document.length} characters, more '
        'than the ${BackupService.maxDocumentLength} a backup carries',
        reason: BackupArchiveReason.tooLarge,
      );
    }
    final _ArchiveBudget budget = _ArchiveBudget(_limits);
    final int photoCount = attachments.photos.length;
    final int pageCount = attachments.pages.length;
    // Each file is handed over and let go here, so there is never a second
    // copy of them all.
    final Map<String, TransferableTypedData> files =
        <String, TransferableTypedData>{};
    void add(String path, Uint8List bytes) {
      budget.add(path, bytes.length);
      files[path] = TransferableTypedData.fromList(<Uint8List>[bytes]);
    }

    add(backupEntryName, utf8.encode(document));
    for (final String name in attachments.photos.keys.toList()) {
      add('$photosFolder/$name', attachments.photos.remove(name)!);
    }
    final Set<String> pageIds = <String>{};
    for (final String name in attachments.pages.keys.toList()) {
      final Uint8List page = attachments.pages.remove(name)!;
      // A version 2 reader is strict: a page holding an id it refuses is
      // written the way the stores read ids.
      final Uint8List bytes = strict ? await _writablePage(page) : page;
      add('$pagesFolder/$name', bytes);
      if (custom) pageIds.addAll(_markerIdsIn(bytes));
    }
    // The writer never hands out a backup its own reader refuses.
    if (custom) backup.checkWritten(document, pageMarkerIds: pageIds);
    add(manifestEntryName, utf8.encode(_manifestJson(photoCount, pageCount)));
    final Uint8List encoded = await run(_packing(files));
    if (encoded.length > maxArchiveBytes) {
      throw BackupArchiveException(
        'the archive is ${encoded.length} bytes, more than the '
        '$maxArchiveBytes this build reads',
        reason: BackupArchiveReason.tooLarge,
      );
    }
    return BackupExport(
      bytes: encoded,
      missingPhotos: attachments.missingPhotos,
      unreadablePhotos: attachments.unreadablePhotos,
      lostPages: attachments.lostPages,
    );
  }

  /// Restores the data of [bytes], the diary photos included.
  ///
  /// The whole archive is read and checked before anything is written: an
  /// archive that is refused leaves the data the user has exactly as it was.
  /// The photos are written first and undone when one of them fails, so the
  /// document is only imported once every photo is in place.
  ///
  /// The photos of the entries that the import replaces are deleted, the same
  /// way the clipboard import deletes them. When the document cannot be
  /// imported after the photos were written, previous files are restored and
  /// newly staged files are kept only if a published section needs them.
  ///
  /// Throws a [BackupArchiveException] for anything that is not a readable
  /// archive of this format.
  /// Returns the number of referenced photos that could not be sanitized.
  Future<int> importArchive(Uint8List bytes) async =>
      (await importArchiveWithReport(bytes)).omittedPhotos;

  /// Reads and checks the whole archive, the document and its editable pages
  /// included, without writing anything: what a restore does, for the
  /// confirmation (spec §5.7.5).
  ///
  /// The answer keeps what was unpacked, so [importInspected] does not read or
  /// check the file again: [BackupInspection.release] it when it is not
  /// restored.
  ///
  /// Throws a [BackupArchiveException] for an archive that cannot be restored.
  Future<BackupInspection> inspectArchive(Uint8List bytes) async {
    final Future<_CheckedArchive> opening = _open(bytes);
    // Only the unpacked files are needed from here on.
    bytes = Uint8List(0);
    final _CheckedArchive archive = await opening;
    final _DocumentFiles wanted = archive.wanted;
    return BackupInspection._(
      archive,
      summary: backup.summaryOf(wanted.document),
      missingPhotos: (wanted.photos ?? const <String>{})
          .where((String name) => !archive.contents.photos.containsKey(name))
          .length,
      missingPages: wanted.pages.length - archive.pages.length,
      lostLocalPages: await _lostLocalPages(archive),
    );
  }

  /// Unpacks [bytes] and checks everything a restore needs.
  Future<_CheckedArchive> _open(Uint8List bytes) async {
    if (bytes.length > maxArchiveBytes) {
      throw BackupArchiveException(
        'the archive is ${bytes.length} bytes, more than the $maxArchiveBytes '
        'this build reads',
        reason: BackupArchiveReason.tooLarge,
      );
    }
    if (!_looksLikeZip(bytes)) {
      throw const BackupArchiveException(
        'the file is not a ZIP archive',
        reason: BackupArchiveReason.notAnArchive,
      );
    }
    final TransferableTypedData zip = TransferableTypedData.fromList(
      <Uint8List>[bytes],
    );
    bytes = Uint8List(0);
    final _ArchiveContents contents = await run(_unpacking(zip, _limits));
    await _checkPages(contents.pages);
    final _DocumentFiles wanted = _readDocument(
      contents.backupJson,
      _pageMarkerIds(contents.pages),
    );
    return _CheckedArchive(
      contents: contents,
      wanted: wanted,
      pages: <String>{
        for (final String name in wanted.pages)
          if (contents.photos.containsKey(name) &&
              contents.pages.containsKey(name) &&
              !await PageTryDraft.isLegacyIpd2Page(contents.pages[name]!))
            name,
      },
    );
  }

  /// How many diary entries of the device the archive replaces with one that
  /// has no editable page, when the page they have can still be opened.
  Future<int> _lostLocalPages(_CheckedArchive archive) async {
    final Map<String, String?>? incoming = archive.wanted.paintedPhotos;
    if (incoming == null) return 0;
    int lost = 0;
    for (final ArtworkEntry entry in backup.artworkDiary.entries) {
      final String? local = entry.paintedPhoto;
      if (local == null || !incoming.containsKey(entry.id)) continue;
      final String? next = incoming[entry.id];
      // The restore leaves out the page of a photo it cannot sanitize.
      if (next != null &&
          archive.pages.contains(next) &&
          await _sanitized(archive, next) != null) {
        continue;
      }
      if (await _canStillOpen(local)) lost++;
    }
    return lost;
  }

  /// Whether the device has a readable editable page [name]. One that cannot
  /// be read now counts: it may still be fine.
  Future<bool> _canStillOpen(String name) async {
    final Uint8List? bytes;
    try {
      bytes = await readAttachmentOrThrow(
        backup.artworkDiary.editablePageStore,
        name,
      );
    } catch (_) {
      return true;
    }
    return bytes != null && await _isEditablePage(bytes);
  }

  /// [importArchive], with what the document held and the references to
  /// deleted custom markers it left out.
  ///
  /// The restore runs alone in the queue of custom marker operations, with
  /// the wishlist sync paused ([BackupService.runRestore]).
  Future<({int omittedPhotos, BackupSummary summary})> importArchiveWithReport(
    Uint8List bytes,
  ) {
    final Future<_CheckedArchive> opening = _open(bytes);
    bytes = Uint8List(0);
    return opening.then(_import);
  }

  /// [importArchiveWithReport] for an archive [inspectArchive] already read and
  /// checked. It can be restored once: what it held is let go at the end,
  /// whether the restore worked or not.
  Future<({int omittedPhotos, BackupSummary summary})> importInspected(
    BackupInspection inspection,
  ) async {
    final _CheckedArchive? archive = inspection._archive;
    if (archive == null) throw StateError('The archive was released');
    try {
      return await _import(archive);
    } finally {
      inspection.release();
    }
  }

  Future<({int omittedPhotos, BackupSummary summary})> _import(
    _CheckedArchive archive,
  ) {
    final _ArchiveContents contents = archive.contents;
    final _DocumentFiles wanted = archive.wanted;
    final references = _references;
    return backup.runRestore(
      () => references.runImport(() async {
        // A backup made before custom markers keeps the swatch photos of
        // the device's custom markers: an incoming photo with one of their
        // names is staged under a new one.
        final Map<String, String> renames = await _renamesFor(
          wanted.photos ?? const <String>{},
          contents,
          legacy: wanted.summary.legacy,
          preserveExisting: references.cleanupSuspended,
        );
        String staged(String name) => renames[name] ?? name;
        final files = <_BackupFile>[];
        final foundPhotos = <String>{};
        int omittedPhotos = 0;
        for (final String name in contents.photos.keys.toList()) {
          if (!(wanted.photos?.contains(name) ?? false)) continue;
          final Uint8List? clean = await _sanitized(archive, name);
          if (clean == null) {
            omittedPhotos++;
            continue;
          }
          foundPhotos.add(name);
          files.add((store: photos, name: staged(name), bytes: clean));
        }
        final acceptedPages = <String>{};
        for (final String name in archive.pages.intersection(foundPhotos)) {
          acceptedPages.add(staged(name));
          files.add((
            store: backup.artworkDiary.editablePageStore,
            name: staged(name),
            bytes: contents.pages[name]!,
          ));
        }
        await backup.beginRestoreWrites();
        final written = await _writeFiles(files);
        final BackupSummary summary;
        try {
          summary = await backup.importChecked(
            wanted.document,
            acceptedPages: acceptedPages,
            photoRenames: renames,
          );
        } catch (_) {
          await _undoFiles(written);
          rethrow;
        }
        return (omittedPhotos: omittedPhotos, summary: summary);
      }),
    );
  }

  /// The photo [name] of [archive] without its metadata, or `null` when it
  /// cannot be sanitized. The result takes the place of the original, so a
  /// photo is only sanitized once.
  Future<Uint8List?> _sanitized(_CheckedArchive archive, String name) async {
    final Map<String, Uint8List> photos = archive.contents.photos;
    if (archive.sanitized.contains(name)) return photos[name];
    final Uint8List? clean = await _cleanPhoto(photos[name]!);
    if (clean == null) return null;
    archive.sanitized.add(name);
    return photos[name] = clean;
  }

  /// Every editable page of the archive is a page this build reads, whole
  /// (or a recognised IPD2 page, which the import skips), so a confirmed
  /// restore never stops at a page.
  Future<void> _checkPages(Map<String, Uint8List> pages) async {
    for (final MapEntry<String, Uint8List> page in pages.entries) {
      if (await PageTryDraft.isLegacyIpd2Page(page.value)) continue;
      if (!await _isEditablePage(page.value)) {
        throw BackupArchiveException(
          'the editable page "${page.key}" is unreadable',
          reason: BackupArchiveReason.unsupportedFormat,
          field: '$pagesFolder/${page.key}',
        );
      }
    }
  }

  /// The marker ids every editable page of the archive holds, checked by
  /// [_checkPages] first.
  Set<String> _pageMarkerIds(Map<String, Uint8List> pages) {
    if (!MarkerBrand.offersCustom) return const <String>{};
    final Set<String> ids = <String>{};
    for (final MapEntry<String, Uint8List> page in pages.entries) {
      try {
        ids.addAll(PageTryDraft.markerIdsIn(page.value));
      } catch (_) {
        throw BackupArchiveException(
          'the editable page "${page.key}" is unreadable',
          reason: BackupArchiveReason.unsupportedFormat,
          field: '$pagesFolder/${page.key}',
        );
      }
    }
    return ids;
  }

  /// New names for the incoming photos of [wanted] that would overwrite a
  /// photo the restore keeps ([BackupService.keptPhotoNames]).
  Future<Map<String, String>> _renamesFor(
    Set<String> wanted,
    _ArchiveContents contents, {
    required bool legacy,
    required bool preserveExisting,
  }) async {
    if (!legacy && !preserveExisting) return const {};
    final Set<String> kept = legacy ? backup.keptPhotoNames : const {};
    final pages = backup.artworkDiary.editablePageStore;
    final Map<String, String> renames = <String, String>{};
    for (final String name in contents.photos.keys) {
      if (!wanted.contains(name)) continue;
      final hasPage = contents.pages.containsKey(name);
      final exists =
          preserveExisting &&
          (await readAttachmentOrThrow(photos, name) != null ||
              (hasPage && await readAttachmentOrThrow(pages, name) != null));
      if (!kept.contains(name) && !exists) continue;
      // What follows a dot is only an extension when it is short: the new
      // name has to fit ([isSafePhotoName]).
      final int dot = name.lastIndexOf('.');
      final int end = dot > 0 && name.length - dot <= 12 ? dot : name.length;
      final String extension = name.substring(end);
      final String stem = name.substring(0, min(end, 100));
      for (int attempt = 0; ; attempt++) {
        if (attempt == 100) {
          throw BackupArchiveException(
            'no free name was found for "$name"',
            reason: BackupArchiveReason.writeFailed,
            field: '$photosFolder/$name',
          );
        }
        final String candidate =
            '$stem-r${_random.nextInt(1 << 30).toRadixString(36)}$extension';
        if (isSafePhotoName(candidate) &&
            !contents.photos.containsKey(candidate) &&
            !kept.contains(candidate) &&
            !renames.containsValue(candidate) &&
            await readAttachmentOrThrow(photos, candidate) == null &&
            (!hasPage ||
                await readAttachmentOrThrow(pages, candidate) == null)) {
          renames[name] = candidate;
          break;
        }
      }
    }
    return renames;
  }

  static final Random _random = Random.secure();

  /// [bytes], an editable page, with every marker id a version 2 reader
  /// refuses written the way the stores read ids
  /// ([BackupService.writableMarkerId]); the same bytes when there is none.
  static Future<Uint8List> _writablePage(Uint8List bytes) async {
    if (_markerIdsIn(bytes)
        .every((String id) => BackupService.writableMarkerId(id) == id)) {
      return bytes;
    }
    final PageTryDraft page = await PageTryDraft.decode(bytes);
    String fix(String assignment) => assignment.isEmpty
        ? assignment
        : BackupService.writableMarkerId(assignment);
    Object? step(Object? marker) => switch (marker) {
      final String id => fix(id),
      final Map<int, String?> group => <int, String?>{
        for (final MapEntry<int, String?> e in group.entries)
          e.key: e.value == null ? null : fix(e.value!),
      },
      _ => marker,
    };
    List<PageTryMarkerStep> history(
      List<PageTryMarkerStep> steps,
    ) => <PageTryMarkerStep>[
      for (final (:zone, :marker) in steps) (zone: zone, marker: step(marker)),
    ];
    return PageTryDraft(
      page.snapshot,
      markers: <int, String>{
        for (final MapEntry<int, String> e in page.markerAssignments.entries)
          e.key: fix(e.value),
      },
      undoMarkers: history(page.undoMarkers),
      redoMarkers: history(page.redoMarkers),
      hiddenRedo: page.hiddenRedo,
      prefillDecision: page.prefillDecision,
      prefilledZones: page.prefilledZones,
    ).encode(forDiary: true);
  }

  static Set<String> _markerIdsIn(Uint8List page) {
    try {
      return PageTryDraft.markerIdsIn(page);
    } catch (_) {
      return const <String>{};
    }
  }

  static bool _isCustomMarkerId(String id) {
    final int separator = id.indexOf(':');
    return separator > 0 &&
        id.substring(0, separator).trim() == MarkerBrand.custom.id;
  }

  Future<Uint8List?> _cleanPhoto(Uint8List bytes) async {
    try {
      return await stripPhotoMetadata(bytes);
    } on FormatException {
      return null;
    }
  }

  Future<bool> _isEditablePage(Uint8List bytes) async {
    try {
      return (await PageTryDraft.decode(bytes)).entryId == null;
    } catch (_) {
      return false;
    }
  }

  /// The manifest of the archive: a small JSON object with the format id, the
  /// format version, the app version and the number of photos.
  String _manifestJson(int photoCount, int pageCount) =>
      jsonEncode(<String, Object>{
        'format': formatId,
        'version': pageCount == 0 ? 1 : formatVersion,
        'appVersion': appVersion,
        'photos': photoCount,
        if (pageCount != 0) 'pages': pageCount,
      });

  /// The photo names the document's diary entries and swatch photos refer
  /// to.
  ///
  /// The whole document is read and checked, exactly as the clipboard import
  /// checks it, so a document that is refused is refused here too.
  _DocumentFiles _readDocument(String json, Set<String> pageMarkerIds) {
    try {
      return backup.readArchiveFileNames(json, pageMarkerIds: pageMarkerIds);
    } on BackupFormatException catch (error) {
      throw _documentRefused(error);
    }
  }

  /// The archive refusal for a document the backup refused.
  static BackupArchiveException _documentRefused(BackupFormatException error) =>
      BackupArchiveException(
        'the backup document is not one this build reads: ${error.message}',
        reason: error is BackupInconsistentException
            ? BackupArchiveReason.inconsistent
            : BackupArchiveReason.unsupportedFormat,
        field: backupEntryName,
      );

  /// Stages the files, keeping enough information to undo them on failure.
  Future<List<_PreviousFile>> _writeFiles(List<_BackupFile> files) async {
    final written = <_PreviousFile>[];
    try {
      for (final (:store, :name, :bytes) in files) {
        final undo = await captureAttachmentRollback(store, name);
        written.add((store: store, name: name, undo: undo));
        await store.restore(name, bytes);
      }
    } catch (error) {
      await _undoFiles(written);
      throw BackupArchiveException(
        'the backup files could not be written: $error',
        reason: BackupArchiveReason.writeFailed,
      );
    }
    return written;
  }

  Future<void> _undoFiles(List<_PreviousFile> written) async {
    final keepNewFiles = backup.restoreRollbackIncomplete;
    for (final (:store, :name, :undo) in written.reversed) {
      try {
        if (undo == null) {
          if (!keepNewFiles) await store.delete(name);
        } else {
          await undo();
        }
      } catch (_) {
        backup.restoreRollbackFailed();
      }
    }
  }
}

/// A backup file, and what it lacks.
final class BackupExport {
  const BackupExport({
    required this.bytes,
    this.missingPhotos = 0,
    this.unreadablePhotos = 0,
    this.lostPages = 0,
  });

  final Uint8List bytes;

  /// The photos the data refers to whose file is gone.
  final int missingPhotos;

  /// The photos that are there but could not be sanitized.
  final int unreadablePhotos;

  /// The painted photos that lose their editable page: it is gone, cannot be
  /// read, or belongs to a photo that is not in the file.
  final int lostPages;

  /// Whether restoring the file would not give everything back.
  bool get partial => missingPhotos + unreadablePhotos + lostPages > 0;
}

/// What restoring an archive does, for the confirmation, with the archive
/// unpacked and checked until it is restored or released.
final class BackupInspection {
  BackupInspection._(
    this._archive, {
    required this.summary,
    required this.missingPhotos,
    required this.missingPages,
    required this.lostLocalPages,
  });

  _CheckedArchive? _archive;

  /// Lets go of the unpacked files: they are as big as the backup.
  void release() => _archive = null;

  bool get released => _archive == null;

  final BackupSummary summary;

  /// The photos the document refers to that the archive does not hold.
  final int missingPhotos;

  /// The editable pages the document refers to that a restore does not bring
  /// in.
  final int missingPages;

  /// The diary entries that are both on the device and in the archive and
  /// would lose an editable page the device can still open.
  final int lostLocalPages;
}

/// What the attachments of an export belong to, as it was at one moment.
final class _AttachmentOwners {
  const _AttachmentOwners({
    required this.entries,
    required this.recipes,
    required this.swatchPhotos,
    required this.customRevision,
    required this.imports,
  });

  final List<ArtworkEntry> entries;
  final List<BlendRecipe> recipes;
  final Map<String, String> swatchPhotos;

  /// The pages name custom markers.
  final int customRevision;

  /// An import replaces files before it publishes what refers to them.
  final int imports;

  /// The photos of the diary entries, of the blending recipes and of the
  /// markers: they all live in the same folder.
  Set<String> get photoNames => <String>{
    for (final ArtworkEntry entry in entries) ...entry.photos,
    for (final BlendRecipe recipe in recipes) ?recipe.photo,
    ...swatchPhotos.values,
  };

  Set<String> get pageNames => <String>{
    for (final ArtworkEntry entry in entries) ?entry.paintedPhoto,
  };

  bool sameAs(_AttachmentOwners other) =>
      imports == other.imports &&
      customRevision == other.customRevision &&
      listEquals(entries, other.entries) &&
      listEquals(recipes, other.recipes) &&
      mapEquals(swatchPhotos, other.swatchPhotos);
}

/// The files of an export, by name, and how many could not be read.
final class _Attachments {
  const _Attachments({
    required this.photos,
    required this.pages,
    required this.missingPhotos,
    required this.unreadablePhotos,
    required this.lostPages,
  });

  final Map<String, Uint8List> photos;
  final Map<String, Uint8List> pages;
  final int missingPhotos;
  final int unreadablePhotos;
  final int lostPages;
}

/// What a backup document says about its files
/// ([BackupService.readArchiveFileNames]).
typedef _DocumentFiles = ({
  Set<String>? photos,
  Set<String> pages,
  Map<String, String?>? paintedPhotos,
  BackupSummary summary,
  CheckedBackup document,
});

/// Runs a computation in another isolate, as [Isolate.run] does.
typedef IsolateRunner = Future<R> Function<R>(
  FutureOr<R> Function() computation,
);

/// The limits of an archive ([BackupArchiveService.maxEntryBytes] and the
/// others), to take to another isolate.
typedef _ArchiveLimits = ({int entryBytes, int totalBytes, int entries});

/// Counts what goes into an archive and refuses what does not fit.
final class _ArchiveBudget {
  _ArchiveBudget(this._limits, {int reserved = 0}) : _entries = reserved;

  final _ArchiveLimits _limits;

  /// The entries so far, and the ones that will surely come.
  int _entries;
  int _total = 0;

  void add(String path, int bytes) {
    if (bytes > _limits.entryBytes) {
      throw BackupArchiveException(
        '"$path" exceeds the ${_limits.entryBytes} bytes an archive entry '
        'carries',
        reason: BackupArchiveReason.entryTooLarge,
        field: path,
      );
    }
    _total += bytes;
    if (_total > _limits.totalBytes) {
      throw BackupArchiveException(
        'the backup data exceeds the ${_limits.totalBytes} bytes an archive '
        'carries',
        reason: BackupArchiveReason.tooLarge,
      );
    }
    if (_entries >= _limits.entries) {
      throw BackupArchiveException(
        'the backup exceeds the ${_limits.entries} entries an archive carries',
        reason: BackupArchiveReason.tooManyEntries,
      );
    }
    _entries++;
  }
}

// The closures sent to another isolate are made here, where they can only
// capture what they need: one made in the service would take the repositories.

Uint8List Function() _packing(Map<String, TransferableTypedData> files) => () {
  final Archive archive = Archive();
  for (final MapEntry<String, TransferableTypedData> file in files.entries) {
    archive.addFile(
      ArchiveFile.bytes(file.key, file.value.materialize().asUint8List()),
    );
  }
  return ZipEncoder().encodeBytes(archive);
};

_ArchiveContents Function() _unpacking(
  TransferableTypedData zip,
  _ArchiveLimits limits,
) =>
    () => _ArchiveReader(limits).read(zip.materialize().asUint8List());

/// Unpacks an archive and checks everything that only needs its bytes.
final class _ArchiveReader {
  const _ArchiveReader(this.limits);

  final _ArchiveLimits limits;

  /// Reads the archive and checks it whole.
  ///
  /// Nothing is written here: an archive that does not pass leaves the data
  /// the user has alone.
  _ArchiveContents read(Uint8List bytes) {
    // The central directory is read first, and every header is checked before
    // a single byte of an entry is unpacked: the package would unpack a
    // symbolic link as soon as the archive is decoded, and what it declares
    // is not to be trusted.
    final ZipDirectory directory = ZipDirectory();
    try {
      directory.read(InputMemoryStream(bytes));
    } on ArchiveException catch (error) {
      throw BackupArchiveException(
        'the file is not a readable ZIP archive: ${error.message}',
        reason: BackupArchiveReason.notAnArchive,
      );
    } on FormatException {
      throw const BackupArchiveException(
        'the file is not a readable ZIP archive',
        reason: BackupArchiveReason.notAnArchive,
      );
    } on RangeError {
      throw const BackupArchiveException(
        'the file is not a readable ZIP archive',
        reason: BackupArchiveReason.notAnArchive,
      );
    }

    final List<ZipFileHeader> headers = directory.fileHeaders;
    if (headers.length > limits.entries) {
      throw BackupArchiveException(
        'the archive holds ${headers.length} entries, more than the '
        '${limits.entries} this build reads',
        reason: BackupArchiveReason.tooManyEntries,
      );
    }

    final Set<String> seen = <String>{};
    int declared = 0;
    for (final ZipFileHeader header in headers) {
      final String name = header.filename;
      if (!seen.add(name)) {
        throw BackupArchiveException(
          'the archive holds "$name" twice',
          reason: BackupArchiveReason.duplicateEntry,
          field: name,
        );
      }
      if (!_isAllowedName(name)) {
        throw BackupArchiveException(
          'the archive holds an entry this build does not accept: "$name"',
          reason: BackupArchiveReason.badEntryName,
          field: name,
        );
      }
      if (!_isRegularFile(header)) {
        throw BackupArchiveException(
          'the entry "$name" is a link or another kind of file this build '
          'does not accept',
          reason: BackupArchiveReason.badEntryName,
          field: name,
        );
      }
      // The size the archive declares is checked before anything is read, so
      // a file that holds far more than it says is never unpacked.
      if (header.uncompressedSize > limits.entryBytes) {
        throw BackupArchiveException(
          '"$name" holds ${header.uncompressedSize} bytes uncompressed, more '
          'than the ${limits.entryBytes} this build reads',
          reason: BackupArchiveReason.entryTooLarge,
          field: name,
        );
      }
      declared += header.uncompressedSize;
      if (declared > limits.totalBytes) {
        throw BackupArchiveException(
          'the archive holds more than the ${limits.totalBytes} this build reads',
          reason: BackupArchiveReason.tooLarge,
        );
      }
    }

    final Map<String, Uint8List> contents = _readContents(headers);
    final Uint8List? manifestBytes =
        contents[BackupArchiveService.manifestEntryName];
    if (manifestBytes == null) {
      throw const BackupArchiveException(
        'the archive does not carry a manifest',
        reason: BackupArchiveReason.unsupportedFormat,
        field: BackupArchiveService.manifestEntryName,
      );
    }
    final (:int version, photos: int? photoCount, pages: int? pageCount) =
        _readManifest(manifestBytes);
    final photos = _filesIn(contents, BackupArchiveService.photosFolder);
    final pages = _filesIn(contents, BackupArchiveService.pagesFolder);
    if (version == 1 &&
        headers.any(
          (header) => header.filename.startsWith(
            '${BackupArchiveService.pagesFolder}/',
          ),
        )) {
      throw const BackupArchiveException(
        'version 1 does not carry editable pages',
        reason: BackupArchiveReason.unsupportedFormat,
        field: BackupArchiveService.manifestEntryName,
      );
    }
    // Every version of the app wrote the counts of what the file holds.
    if ((photoCount ?? photos.length) != photos.length ||
        (pageCount ?? pages.length) != pages.length) {
      throw const BackupArchiveException(
        'the manifest does not match the files of the archive',
        reason: BackupArchiveReason.inconsistent,
        field: BackupArchiveService.manifestEntryName,
      );
    }
    _checkPhotos(contents);
    return _ArchiveContents(
      backupJson: _readBackupDocument(contents),
      photos: photos,
      pages: pages,
    );
  }

  /// The bytes of every entry of the archive, checked as they are read.
  ///
  /// The size of what comes out is checked against the limits too, and not
  /// only the size the archive declares: what is really there is what counts.
  ///
  /// The name in the local header of an entry has to be the one the central
  /// directory gave it, the one that was checked: otherwise an entry could
  /// pass the checks as one file and be read as another. The entries are read
  /// straight from their headers, so the package keeps no second copy of what
  /// it unpacks.
  Map<String, Uint8List> _readContents(List<ZipFileHeader> headers) {
    final Map<String, Uint8List> contents = <String, Uint8List>{};
    int total = 0;
    for (final ZipFileHeader header in headers) {
      final String name = header.filename;
      final ZipFile? file = header.file;
      if (file == null || file.filename != name) {
        throw BackupArchiveException(
          'the entry "$name" is not the one its header names',
          reason: BackupArchiveReason.badEntryName,
          field: name,
        );
      }
      final Uint8List data;
      try {
        data = file.getStream().toUint8List();
      } on ArchiveException catch (error) {
        throw BackupArchiveException(
          'the entry "$name" could not be read: ${error.message}',
          reason: BackupArchiveReason.notAnArchive,
          field: name,
        );
      } on FormatException {
        throw BackupArchiveException(
          'the entry "$name" could not be read',
          reason: BackupArchiveReason.notAnArchive,
          field: name,
        );
      } on RangeError {
        throw BackupArchiveException(
          'the entry "$name" could not be read',
          reason: BackupArchiveReason.notAnArchive,
          field: name,
        );
      }
      if (data.length > limits.entryBytes) {
        throw BackupArchiveException(
          '"$name" holds ${data.length} bytes, more than the '
          '${limits.entryBytes} this build reads',
          reason: BackupArchiveReason.entryTooLarge,
          field: name,
        );
      }
      total += data.length;
      if (total > limits.totalBytes) {
        throw BackupArchiveException(
          'the archive holds more than the ${limits.totalBytes} this build reads',
          reason: BackupArchiveReason.tooLarge,
        );
      }
      if (getCrc32(data) != header.crc32) {
        throw BackupArchiveException(
          'the entry "$name" failed its ZIP checksum',
          reason: BackupArchiveReason.notAnArchive,
          field: name,
        );
      }
      contents[name] = data;
    }
    return contents;
  }

  /// Whether the entry of [header] is a plain file.
  ///
  /// A ZIP file made on a Unix system carries the file type in the upper half
  /// of the external attributes: a symbolic link, a pipe or a device is not
  /// something this build restores. A link is refused whatever system the
  /// archive says it was made on.
  bool _isRegularFile(ZipFileHeader header) {
    final int type = (header.externalFileAttributes >> 16) & 0xF000;
    if (type == _unixSymbolicLink) return false;
    final bool madeOnUnix = (header.versionMadeBy >> 8) == _unixCreator;
    if (!madeOnUnix) return true;
    return type == 0 || type == _unixRegularFile;
  }

  /// Whether [name] is one of the entries this build reads.
  bool _isAllowedName(String name) {
    if (name == BackupArchiveService.manifestEntryName ||
        name == BackupArchiveService.backupEntryName) {
      return true;
    }
    return <String>[
      BackupArchiveService.photosFolder,
      BackupArchiveService.pagesFolder,
    ].any(
      (folder) =>
          name.startsWith('$folder/') &&
          isSafePhotoName(name.substring(folder.length + 1)),
    );
  }

  /// The manifest of the archive, checked: its version and how many photos
  /// and editable pages it says the archive holds, when it says so.
  ({int version, int? photos, int? pages}) _readManifest(Uint8List bytes) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const BackupArchiveException(
        'the manifest is not readable',
        reason: BackupArchiveReason.unsupportedFormat,
        field: BackupArchiveService.manifestEntryName,
      );
    }
    if (decoded is! Map) {
      throw const BackupArchiveException(
        'the manifest is not an object',
        reason: BackupArchiveReason.unsupportedFormat,
        field: BackupArchiveService.manifestEntryName,
      );
    }
    final Map<String, dynamic> manifest = decoded.cast<String, dynamic>();
    if (manifest['format'] != BackupArchiveService.formatId) {
      throw BackupArchiveException(
        'the archive is not an Ink Lab backup (its format is '
        '"${manifest['format']}")',
        reason: BackupArchiveReason.unsupportedFormat,
        field: BackupArchiveService.manifestEntryName,
      );
    }
    final Object? version = manifest['version'];
    if (version is! int ||
        (version != 1 && version != BackupArchiveService.formatVersion)) {
      throw BackupArchiveException(
        'the archive format version $version is not one this build reads '
        '(it reads versions 1 to ${BackupArchiveService.formatVersion})',
        reason: BackupArchiveReason.unsupportedFormat,
        field: BackupArchiveService.manifestEntryName,
      );
    }
    int? count(String field) => switch (manifest[field]) {
      final int count => count,
      _ when !manifest.containsKey(field) => null,
      final Object? other => throw BackupArchiveException(
        'the manifest counts "$other" $field',
        reason: BackupArchiveReason.inconsistent,
        field: BackupArchiveService.manifestEntryName,
      ),
    };
    return (version: version, photos: count('photos'), pages: count('pages'));
  }

  /// The backup document of the archive, as text.
  String _readBackupDocument(Map<String, Uint8List> contents) {
    final Uint8List? bytes = contents[BackupArchiveService.backupEntryName];
    if (bytes == null) {
      throw const BackupArchiveException(
        'the archive does not carry a backup document',
        reason: BackupArchiveReason.unsupportedFormat,
        field: BackupArchiveService.backupEntryName,
      );
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw const BackupArchiveException(
        'the backup document is not readable text',
        reason: BackupArchiveReason.unsupportedFormat,
        field: BackupArchiveService.backupEntryName,
      );
    }
  }

  /// The photos of the archive, by name.
  Map<String, Uint8List> _filesIn(
    Map<String, Uint8List> contents,
    String folder,
  ) => <String, Uint8List>{
    for (final entry in contents.entries)
      if (entry.key.startsWith('$folder/'))
        entry.key.substring(folder.length + 1): entry.value,
  };

  /// Every photo of the archive has to look like an image.
  void _checkPhotos(Map<String, Uint8List> contents) {
    for (final MapEntry<String, Uint8List> entry in contents.entries) {
      if (!entry.key.startsWith('${BackupArchiveService.photosFolder}/')) {
        continue;
      }
      if (looksLikePhotoBytes(entry.value) || looksLikeHeif(entry.value)) {
        continue;
      }
      final String name = entry.key.substring(
        BackupArchiveService.photosFolder.length + 1,
      );
      throw BackupArchiveException(
        'the photo "$name" is not a JPEG, a PNG, a WebP or a HEIF',
        reason: BackupArchiveReason.notAPhoto,
        field: name,
      );
    }
  }
}

typedef _BackupFile = ({ArtworkPhotoStore store, String name, Uint8List bytes});
typedef _PreviousFile = ({
  ArtworkPhotoStore store,
  String name,
  Future<void> Function()? undo,
});

/// What an archive holds, once it has been read and checked.
final class _ArchiveContents {
  const _ArchiveContents({
    required this.backupJson,
    required this.photos,
    required this.pages,
  });

  final String backupJson;
  final Map<String, Uint8List> photos;
  final Map<String, Uint8List> pages;
}

/// An archive that passed every check.
final class _CheckedArchive {
  _CheckedArchive({
    required this.contents,
    required this.wanted,
    required this.pages,
  });

  final _ArchiveContents contents;
  final _DocumentFiles wanted;

  /// The editable pages a restore brings in, if their photo can be sanitized.
  final Set<String> pages;

  /// The photos of [contents] that are already sanitized.
  final Set<String> sanitized = <String>{};
}

/// The creator system a Unix ZIP writer puts in the upper byte of the
/// "version made by" field.
const int _unixCreator = 3;

/// The file type bits, in the Unix mode, of a symbolic link.
const int _unixSymbolicLink = 0xA000;

/// The file type bits, in the Unix mode, of a regular file.
const int _unixRegularFile = 0x8000;

/// Whether [bytes] start like a ZIP file: the signature of a local file
/// header, which every archive with entries begins with.
bool _looksLikeZip(Uint8List bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4B &&
    bytes[2] == 0x03 &&
    bytes[3] == 0x04;
