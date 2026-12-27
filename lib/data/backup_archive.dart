import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';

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
  });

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

  /// The archive with the backup document, the diary photos and a manifest,
  /// with the count of photos that could not be sanitized.
  ///
  /// The photos are the ones the diary entries refer to and that are still on
  /// the device: a photo whose file is missing is left out, so the archive is
  /// the diary as it really is.
  ///
  /// Throws a [BackupArchiveException] when the diary holds more photos than
  /// an archive may carry: an archive this build cannot read back is not
  /// worth writing. For the same reason a [BackupExportException] when the
  /// document and its pages would not pass this build's own checks.
  Future<({Uint8List bytes, int omittedPhotos})>
  exportArchiveWithReport() async {
    final List<ArtworkEntry> entries = backup.artworkDiary.entries;
    final Set<String> photoNames = _photoNames(entries);
    final bool custom = MarkerBrand.offersCustom;
    // The editable pages are read first: one that refers to a custom marker
    // makes the document version 2 (spec §5.7.2).
    final Map<String, Uint8List> pageBytes = <String, Uint8List>{};
    for (final String name in <String>{
      for (final entry in entries) ?entry.paintedPhoto,
    }) {
      if (!isSafePhotoName(name)) continue;
      final Uint8List? bytes = await readAttachmentOrThrow(
        backup.artworkDiary.editablePageStore,
        name,
      );
      if (bytes == null) continue;
      if (bytes.length <= maxEntryBytes && !await _isEditablePage(bytes)) {
        continue;
      }
      pageBytes[name] = bytes;
    }
    final bool pagesHoldCustom =
        custom &&
        pageBytes.values.any(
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
    final archive = Archive();
    int total = 0;
    void add(String path, Uint8List bytes) {
      if (bytes.length > maxEntryBytes) {
        throw BackupArchiveException(
          '"$path" exceeds the $maxEntryBytes bytes an archive entry carries',
          reason: BackupArchiveReason.entryTooLarge,
          field: path,
        );
      }
      total += bytes.length;
      if (total > maxTotalBytes) {
        throw BackupArchiveException(
          'the backup data exceeds the $maxTotalBytes bytes an archive carries',
          reason: BackupArchiveReason.tooLarge,
        );
      }
      if (archive.length >= maxEntries) {
        throw BackupArchiveException(
          'the backup exceeds the $maxEntries entries an archive carries',
          reason: BackupArchiveReason.tooManyEntries,
        );
      }
      archive.addFile(ArchiveFile.bytes(path, bytes));
    }

    add(backupEntryName, utf8.encode(document));
    final foundPhotos = <String>{};
    int omittedPhotos = 0;
    for (final String name in photoNames.where(isSafePhotoName)) {
      final Uint8List? bytes = await readAttachmentOrThrow(photos, name);
      if (bytes == null) continue;
      final Uint8List? clean = await _cleanPhoto(bytes);
      if (clean == null) {
        omittedPhotos++;
        continue;
      }
      add('$photosFolder/$name', clean);
      foundPhotos.add(name);
    }
    int pageCount = 0;
    final Set<String> pageIds = <String>{};
    for (final MapEntry<String, Uint8List> page in pageBytes.entries) {
      if (!foundPhotos.contains(page.key)) continue;
      // A version 2 reader is strict: a page holding an id it refuses is
      // written the way the stores read ids.
      final Uint8List bytes = strict
          ? await _writablePage(page.value)
          : page.value;
      add('$pagesFolder/${page.key}', bytes);
      pageCount++;
      if (custom) pageIds.addAll(_markerIdsIn(bytes));
    }
    // The writer never hands out a backup its own reader refuses.
    if (custom) backup.checkWritten(document, pageMarkerIds: pageIds);
    add(
      manifestEntryName,
      utf8.encode(_manifestJson(foundPhotos.length, pageCount)),
    );
    final Uint8List encoded = ZipEncoder().encodeBytes(archive);
    if (encoded.length > maxArchiveBytes) {
      throw BackupArchiveException(
        'the archive is ${encoded.length} bytes, more than the '
        '$maxArchiveBytes this build reads',
        reason: BackupArchiveReason.tooLarge,
      );
    }
    return (bytes: encoded, omittedPhotos: omittedPhotos);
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
  /// included, without writing anything: what [importArchive] would restore
  /// (spec §5.7.5), for the confirmation.
  ///
  /// Throws a [BackupArchiveException] for an archive [importArchive] would
  /// refuse.
  Future<BackupSummary> inspectArchive(Uint8List bytes) async {
    final _ArchiveContents contents = _readArchive(bytes);
    await _checkPages(contents.pages);
    try {
      return backup.validateJson(
        contents.backupJson,
        pageMarkerIds: _pageMarkerIds(contents.pages),
      );
    } on BackupFormatException catch (error) {
      throw _documentRefused(error);
    }
  }

  /// [importArchive], with what the document held and the references to
  /// deleted custom markers it left out.
  ///
  /// The restore runs alone in the queue of custom marker operations, with
  /// the wishlist sync paused ([BackupService.runRestore]).
  Future<({int omittedPhotos, BackupSummary summary})> importArchiveWithReport(
    Uint8List bytes,
  ) async {
    final _ArchiveContents contents = _readArchive(bytes);
    final Set<String> pageIds = _pageMarkerIds(contents.pages);
    final wanted = _readDocument(contents.backupJson, pageIds);
    final references = ArtworkPhotoReferences.of(
      backup.artworkDiary.photoStore,
    );
    return backup.runRestore(
      () => references.runImport(() async {
        // The same page check as [inspectArchive], before anything is
        // written.
        await _checkPages(contents.pages);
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
        final omittedPhotos = <String>{};
        for (final photo in contents.photos.entries) {
          if (!(wanted.photos?.contains(photo.key) ?? false)) continue;
          final Uint8List? clean = await _cleanPhoto(photo.value);
          if (clean == null) {
            omittedPhotos.add(photo.key);
            continue;
          }
          foundPhotos.add(photo.key);
          files.add((store: photos, name: staged(photo.key), bytes: clean));
        }
        final acceptedPages = <String>{};
        for (final page in contents.pages.entries) {
          if (omittedPhotos.contains(page.key) ||
              await PageTryDraft.isLegacyIpd2Page(page.value)) {
            continue;
          }
          if (!await _isEditablePage(page.value)) {
            throw BackupArchiveException(
              'the editable page "${page.key}" is unreadable',
              reason: BackupArchiveReason.unsupportedFormat,
              field: '$pagesFolder/${page.key}',
            );
          }
          if (wanted.pages.contains(page.key) &&
              foundPhotos.contains(page.key)) {
            acceptedPages.add(staged(page.key));
            files.add((
              store: backup.artworkDiary.editablePageStore,
              name: staged(page.key),
              bytes: page.value,
            ));
          }
        }
        await backup.beginRestoreWrites();
        final written = await _writeFiles(files);
        final BackupSummary summary;
        try {
          summary = await backup.importJson(
            contents.backupJson,
            acceptedPages: acceptedPages,
            pageMarkerIds: pageIds,
            photoRenames: renames,
          );
        } catch (_) {
          await _undoFiles(written);
          rethrow;
        }
        return (omittedPhotos: omittedPhotos.length, summary: summary);
      }),
    );
  }

  /// Every editable page of the archive is a page this build reads, whole
  /// (or a recognised IPD2 page, which the import skips). The inspection and
  /// the import check the same way, so a confirmed restore never stops at a
  /// page.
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
      final int dot = name.lastIndexOf('.');
      final String extension = dot > 0 ? name.substring(dot) : '';
      String stem = dot > 0 ? name.substring(0, dot) : name;
      if (stem.length > 100) stem = stem.substring(0, 100);
      while (true) {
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

  /// The photos of the diary entries, of the blending recipes and of the
  /// markers that are still on the device, by name.
  ///
  /// A photo that is missing, or whose name is not safe, is left out.
  Set<String> _photoNames(List<ArtworkEntry> entries) => <String>{
    for (final ArtworkEntry entry in entries) ...entry.photos,
    // The blending recipes keep their photo in the same folder.
    for (final BlendRecipe recipe
        in backup.recipes?.recipes ?? const <BlendRecipe>[])
      ?recipe.photo,
    // The swatch photos of the markers travel in the same folder.
    ...?backup.markerExtras?.photoNames.values,
  };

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

  /// Reads the archive and checks it whole.
  ///
  /// Nothing is written here: an archive that does not pass leaves the data
  /// the user has alone.
  _ArchiveContents _readArchive(Uint8List bytes) {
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
    if (headers.length > maxEntries) {
      throw BackupArchiveException(
        'the archive holds ${headers.length} entries, more than the '
        '$maxEntries this build reads',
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
      if (header.uncompressedSize > maxEntryBytes) {
        throw BackupArchiveException(
          '"$name" holds ${header.uncompressedSize} bytes uncompressed, more '
          'than the $maxEntryBytes this build reads',
          reason: BackupArchiveReason.entryTooLarge,
          field: name,
        );
      }
      declared += header.uncompressedSize;
      if (declared > maxTotalBytes) {
        throw BackupArchiveException(
          'the archive holds more than the $maxTotalBytes this build reads',
          reason: BackupArchiveReason.tooLarge,
        );
      }
    }

    final Map<String, Uint8List> contents = _readContents(headers);
    final Uint8List? manifestBytes = contents[manifestEntryName];
    if (manifestBytes == null) {
      throw const BackupArchiveException(
        'the archive does not carry a manifest',
        reason: BackupArchiveReason.unsupportedFormat,
        field: manifestEntryName,
      );
    }
    final int version = _readManifest(manifestBytes);
    final pages = _filesIn(contents, pagesFolder);
    if (version == 1 &&
        headers.any((header) => header.filename.startsWith('$pagesFolder/'))) {
      throw const BackupArchiveException(
        'version 1 does not carry editable pages',
        reason: BackupArchiveReason.unsupportedFormat,
        field: manifestEntryName,
      );
    }
    _checkPhotos(contents);
    return _ArchiveContents(
      backupJson: _readBackupDocument(contents),
      photos: _filesIn(contents, photosFolder),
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
      if (data.length > maxEntryBytes) {
        throw BackupArchiveException(
          '"$name" holds ${data.length} bytes, more than the '
          '$maxEntryBytes this build reads',
          reason: BackupArchiveReason.entryTooLarge,
          field: name,
        );
      }
      total += data.length;
      if (total > maxTotalBytes) {
        throw BackupArchiveException(
          'the archive holds more than the $maxTotalBytes this build reads',
          reason: BackupArchiveReason.tooLarge,
        );
      }
      if (name.startsWith('$pagesFolder/') && getCrc32(data) != header.crc32) {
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
    if (name == manifestEntryName || name == backupEntryName) return true;
    return <String>[photosFolder, pagesFolder].any(
      (folder) =>
          name.startsWith('$folder/') &&
          isSafePhotoName(name.substring(folder.length + 1)),
    );
  }

  /// The manifest of the archive, checked.
  int _readManifest(Uint8List bytes) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const BackupArchiveException(
        'the manifest is not readable',
        reason: BackupArchiveReason.unsupportedFormat,
        field: manifestEntryName,
      );
    }
    if (decoded is! Map) {
      throw const BackupArchiveException(
        'the manifest is not an object',
        reason: BackupArchiveReason.unsupportedFormat,
        field: manifestEntryName,
      );
    }
    final Map<String, dynamic> manifest = decoded.cast<String, dynamic>();
    if (manifest['format'] != formatId) {
      throw BackupArchiveException(
        'the archive is not an Ink Lab backup (its format is '
        '"${manifest['format']}")',
        reason: BackupArchiveReason.unsupportedFormat,
        field: manifestEntryName,
      );
    }
    final Object? version = manifest['version'];
    if (version is! int || (version != 1 && version != formatVersion)) {
      throw BackupArchiveException(
        'the archive format version $version is not one this build reads '
        '(it reads versions 1 to $formatVersion)',
        reason: BackupArchiveReason.unsupportedFormat,
        field: manifestEntryName,
      );
    }
    return version;
  }

  /// The backup document of the archive, as text.
  String _readBackupDocument(Map<String, Uint8List> contents) {
    final Uint8List? bytes = contents[backupEntryName];
    if (bytes == null) {
      throw const BackupArchiveException(
        'the archive does not carry a backup document',
        reason: BackupArchiveReason.unsupportedFormat,
        field: backupEntryName,
      );
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw const BackupArchiveException(
        'the backup document is not readable text',
        reason: BackupArchiveReason.unsupportedFormat,
        field: backupEntryName,
      );
    }
  }

  /// The photo names the document's diary entries and swatch photos refer
  /// to.
  ///
  /// The whole document is read and checked, exactly as the clipboard import
  /// checks it, so a document that is refused is refused here too.
  ({Set<String>? photos, Set<String> pages, BackupSummary summary})
  _readDocument(String json, Set<String> pageMarkerIds) {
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
      if (!entry.key.startsWith('$photosFolder/')) continue;
      if (looksLikePhotoBytes(entry.value) || looksLikeHeif(entry.value)) {
        continue;
      }
      final String name = entry.key.substring(photosFolder.length + 1);
      throw BackupArchiveException(
        'the photo "$name" is not a JPEG, a PNG, a WebP or a HEIF',
        reason: BackupArchiveReason.notAPhoto,
        field: name,
      );
    }
  }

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
