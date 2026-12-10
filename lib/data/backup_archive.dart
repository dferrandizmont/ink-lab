import 'dart:convert';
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
/// others were published, their newly referenced photos are kept.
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
  /// worth writing.
  Future<({Uint8List bytes, int omittedPhotos})>
  exportArchiveWithReport() async {
    final List<ArtworkEntry> entries = backup.artworkDiary.entries;
    final Set<String> photoNames = _photoNames(entries);
    final String document = backup.exportJson();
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
      final Uint8List? bytes = await photos.read(name);
      if (bytes == null) continue;
      final Uint8List? clean = await _cleanPhoto(bytes);
      if (clean == null) {
        omittedPhotos++;
        continue;
      }
      add('$photosFolder/$name', clean);
      foundPhotos.add(name);
    }
    final pageNames = <String>{
      for (final entry in entries) ?entry.paintedPhoto,
    };
    int pageCount = 0;
    for (final String name in pageNames.intersection(foundPhotos)) {
      final Uint8List? bytes = await backup.artworkDiary.editablePageStore.read(
        name,
      );
      if (bytes == null) continue;
      if (bytes.length <= maxEntryBytes && !await _isEditablePage(bytes)) {
        continue;
      }
      add('$pagesFolder/$name', bytes);
      pageCount++;
    }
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
  Future<int> importArchive(Uint8List bytes) async {
    final _ArchiveContents contents = _readArchive(bytes);
    final wanted = _readDocument(contents.backupJson);
    final references = ArtworkPhotoReferences.of(
      backup.artworkDiary.photoStore,
    );
    return references.runImport(() async {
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
        files.add((store: photos, name: photo.key, bytes: clean));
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
        if (wanted.pages.contains(page.key) && foundPhotos.contains(page.key)) {
          acceptedPages.add(page.key);
          files.add((
            store: backup.artworkDiary.editablePageStore,
            name: page.key,
            bytes: page.value,
          ));
        }
      }
      final written = await _writeFiles(files);
      try {
        await backup.importJson(
          contents.backupJson,
          acceptedPages: acceptedPages,
        );
      } catch (_) {
        await _undoFiles(written);
        rethrow;
      }
      return omittedPhotos.length;
    });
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
  ({Set<String>? photos, Set<String> pages}) _readDocument(String json) {
    try {
      return backup.readArchiveFileNames(json);
    } on BackupFormatException catch (error) {
      throw BackupArchiveException(
        'the backup document is not one this build reads: ${error.message}',
        reason: BackupArchiveReason.unsupportedFormat,
        field: backupEntryName,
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
    final references = ArtworkPhotoReferences.of(
      backup.artworkDiary.photoStore,
    );
    for (final (:store, :name, :undo) in written.reversed) {
      try {
        if (undo == null) {
          if (identical(store, photos)) {
            await references.deleteUnused([name], from: store);
          } else {
            await references.deleteUnusedPages([name], store);
          }
        } else {
          await undo();
        }
      } catch (_) {
        // Nothing more can be done for this one; the others still can.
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
