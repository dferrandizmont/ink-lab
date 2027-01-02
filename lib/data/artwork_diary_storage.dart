import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'data_exceptions.dart';
import 'user_data_recovery.dart';

/// Shared location for the diary document and its private photo folder.
Future<Directory> artworkDocumentsDirectory() =>
    getApplicationDocumentsDirectory();

/// The folder of the photos and the editable pages, inside
/// [artworkDocumentsDirectory].
const String artworkPhotosFolder = 'artworks';

/// Raw diary documents. Validation and recovery belong to the repository.
abstract interface class ArtworkDiaryStorage {
  Future<String?> read({bool backup = false});

  /// Publishes a verified document atomically. A failure leaves the previous
  /// document in place.
  Future<void> write(String json, {bool backup = false});
}

abstract interface class ArtworkRecoveryCopies {
  Future<void> preserveDocument(List<int> bytes, {bool backup = false});
  Future<List<String>> readPartialCopies();
}

typedef ArtworkDocument<T> = ({List<T> records, int rejected});

/// Keeps a document that could be read but not fully decoded. A failed
/// preservation blocks replacement of the original for this session.
final class ArtworkDocumentRecovery {
  ArtworkDocumentRecovery(this.storage, this.data, this.session);

  final ArtworkDiaryStorage storage;
  final UserData data;
  final UserDataRecovery? session;
  bool damaged = false;
  bool _readOnly = false;
  final List<String> _partial = [];

  Future<({String raw, ArtworkDocument<T> document})?> read<T>(
    ArtworkDocument<T> Function(String) decode, {
    bool backup = false,
  }) async {
    final source = storage;
    final bytes = source is FileArtworkDiaryStorage
        ? await source._readBytes(backup)
        : null;
    final String? raw;
    try {
      raw = source is FileArtworkDiaryStorage
          ? (bytes == null ? null : utf8.decode(bytes))
          : await source.read(backup: backup);
    } on FormatException {
      if (bytes == null) rethrow;
      await _preserve(bytes, backup: backup);
      return null;
    }
    if (raw == null) return null;
    try {
      final document = decode(raw);
      if (document.rejected != 0) {
        _partial.add(raw);
        await _preserve(bytes ?? utf8.encode(raw), backup: backup);
      }
      return (raw: raw, document: document);
    } on DataStoreException {
      await _preserve(bytes ?? utf8.encode(raw), backup: backup);
      return null;
    }
  }

  /// The document in use is whole, whatever was damaged: nothing is missing.
  void markRecovered() => session?.markRecovered(data);

  /// Only the recovery copy was damaged, and it has been written again from
  /// the whole live document. What the damaged one named stays protected by
  /// its own copy.
  void markBackupRepaired() {
    if (_readOnly) return;
    damaged = false;
    session?.markRepaired(data);
  }

  void keepPartial(String raw) {
    damaged = true;
    protectPartialReferences(raw);
  }

  void protectPartialReferences(String raw) => _partial.add(raw);

  Future<void> _preserve(List<int> bytes, {required bool backup}) async {
    damaged = true;
    Future<void> copy() async {
      final copies = storage;
      if (copies is! ArtworkRecoveryCopies) {
        throw StateError('Storage cannot set aside a damaged document');
      }
      await (copies as ArtworkRecoveryCopies).preserveDocument(
        bytes,
        backup: backup,
      );
    }

    final current = session;
    if (current != null) {
      await current.preserve(data, copy, onFailure: () => _readOnly = true);
    } else {
      try {
        await copy();
      } catch (_) {
        _readOnly = true;
      }
    }
  }

  void checkWritable() {
    if (_readOnly) {
      throw const DataStoreException('the original could not be copied');
    }
  }

  bool get writable => !_readOnly;

  Future<RecoveryAttachmentNames?> attachmentNames({
    String? photoField,
    String? photosField,
    String? paintedPhotoField,
  }) async {
    final copies = storage;
    try {
      final backup = await storage.read(backup: true);
      final raw = [
        ?backup,
        ..._partial,
        if (copies is ArtworkRecoveryCopies)
          ...await (copies as ArtworkRecoveryCopies).readPartialCopies(),
      ];
      final photos = <String>{};
      final pages = <String>{};
      for (final document in raw) {
        final references = _attachmentNames(
          document,
          photoField: photoField,
          photosField: photosField,
          paintedPhotoField: paintedPhotoField,
        );
        if (references == null) return null;
        photos.addAll(references.photos);
        pages.addAll(references.pages);
      }
      return (photos: photos, pages: pages);
    } on Exception {
      return null;
    }
  }
}

typedef RecoveryAttachmentNames = ({Set<String> photos, Set<String> pages});

/// Reads attachment fields from every raw recovery record, including rows
/// that the repository cannot display. Null means the references are unknown.
RecoveryAttachmentNames? _attachmentNames(
  String raw, {
  String? photoField,
  String? photosField,
  String? paintedPhotoField,
}) {
  try {
    final photos = <String>{};
    final pages = <String>{};
    final Object? records = jsonDecode(raw);
    if (records is! List<Object?>) return null;
    for (final record in records.whereType<Map<String, Object?>>()) {
      final Object? photo = record[photoField];
      final Object? paintedPhoto = record[paintedPhotoField];
      if (photo != null && photo is! String ||
          paintedPhoto != null && paintedPhoto is! String) {
        return null;
      }
      if (photo is String) photos.add(photo);
      if (paintedPhoto is String) {
        photos.add(paintedPhoto);
        pages.add(paintedPhoto);
      }
      final Object? list = record[photosField];
      if (list != null) {
        if (list is! List<Object?> || list.any((item) => item is! String)) {
          return null;
        }
        photos.addAll(list.cast<String>());
      }
    }
    return (photos: photos, pages: pages);
  } on Exception {
    return null;
  }
}

/// Replaces documents atomically, without ever truncating the live file.
///
/// The blending recipes keep their own document in the same folder with the
/// same guarantees, so [name] can name another file (the diary's by default).
final class FileArtworkDiaryStorage
    implements ArtworkDiaryStorage, ArtworkRecoveryCopies {
  FileArtworkDiaryStorage({
    FutureOr<Directory> Function()? directory,
    Future<String> Function(File)? readStaged,
    this.name = fileName,
  }) : _directory = directory ?? artworkDocumentsDirectory,
       _readStaged = readStaged ?? _readFile;

  static const String fileName = 'artwork_diary.json';

  /// The file name of the document inside the folder.
  final String name;
  final FutureOr<Directory> Function() _directory;
  final Future<String> Function(File) _readStaged;
  static int _nextTemporary = 0;

  static Future<String> _readFile(File file) => file.readAsString();

  Future<File> _file(bool backup) async =>
      File('${(await _directory()).path}/$name${backup ? '.bak' : ''}');

  @override
  Future<String?> read({bool backup = false}) async {
    final bytes = await _readBytes(backup);
    return bytes == null ? null : utf8.decode(bytes);
  }

  Future<List<int>?> _readBytes(bool backup) async {
    final file = await _file(backup);
    try {
      return await file.readAsBytes();
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<void> preserveDocument(List<int> bytes, {bool backup = false}) async {
    final file = await _file(backup);
    await keepRecoveryFile(File('${file.path}.damaged'), bytes);
  }

  @override
  Future<List<String>> readPartialCopies() async {
    final documents = <String>[];
    for (final backup in [false, true]) {
      final file = await _file(backup);
      for (var index = 0; ; index++) {
        final copy = recoveryFile(File('${file.path}.damaged'), index);
        try {
          final raw = utf8.decode(await copy.readAsBytes());
          if (_isArray(raw)) documents.add(raw);
        } on PathNotFoundException {
          break;
        } on FormatException {
          // A whole document that cannot be parsed has no extractable names.
        }
      }
    }
    return documents;
  }

  @override
  Future<void> write(String json, {bool backup = false}) async {
    final file = await _file(backup);
    await file.parent.create(recursive: true);
    final temporary = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.'
      '${_nextTemporary++}.tmp',
    );
    try {
      await temporary.writeAsString(json, flush: true);
      if (await _readStaged(temporary) != json) {
        throw FileSystemException('Diary write verification failed', file.path);
      }
      await temporary.rename(file.path);
    } catch (_) {
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  }
}

/// Isolated storage for previews and repository tests, without platform I/O.
final class InMemoryArtworkDiaryStorage
    implements ArtworkDiaryStorage, ArtworkRecoveryCopies {
  String? _document;
  String? _backup;
  final _copies = <String>{};

  @override
  Future<void> preserveDocument(List<int> bytes, {bool backup = false}) async {
    _copies.add(utf8.decode(bytes));
  }

  @override
  Future<List<String>> readPartialCopies() async => [
    for (final raw in _copies)
      if (_isArray(raw)) raw,
  ];

  @override
  Future<String?> read({bool backup = false}) async =>
      backup ? _backup : _document;

  @override
  Future<void> write(String json, {bool backup = false}) async {
    if (backup) {
      _backup = json;
    } else {
      _document = json;
    }
  }
}

bool _isArray(String raw) {
  try {
    return jsonDecode(raw) is List;
  } on FormatException {
    return false;
  }
}

File recoveryFile(File first, int index) =>
    index == 0 ? first : File('${first.path}.$index');

/// Writes to the first free slot and reuses an existing byte-identical copy.
Future<bool> keepRecoveryFile(File first, List<int> bytes) async {
  await first.parent.create(recursive: true);
  for (var index = 0; ; index++) {
    final file = recoveryFile(first, index);
    try {
      final existing = await file.readAsBytes();
      if (base64Encode(existing) == base64Encode(bytes)) return false;
      continue;
    } on PathNotFoundException {
      // This slot is free.
    }
    try {
      await file.create(exclusive: true);
    } on PathExistsException {
      continue;
    }
    try {
      await file.writeAsBytes(bytes, flush: true);
    } catch (_) {
      await file.delete();
      rethrow;
    }
    return true;
  }
}
