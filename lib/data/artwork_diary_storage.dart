import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Shared location for the diary document and its private photo folder.
Future<Directory> artworkDocumentsDirectory() =>
    getApplicationDocumentsDirectory();

/// Raw diary documents. Validation and recovery belong to the repository.
abstract interface class ArtworkDiaryStorage {
  Future<String?> read({bool backup = false});

  /// Publishes a verified document atomically. A failure leaves the previous
  /// document in place.
  Future<void> write(String json, {bool backup = false});
}

typedef RecoveryAttachmentNames = ({Set<String> photos, Set<String> pages});

/// Reads attachment fields from every raw recovery record, including rows
/// that the repository cannot display. Null means the references are unknown.
Future<RecoveryAttachmentNames?> readRecoveryAttachmentNames(
  ArtworkDiaryStorage storage, {
  String? photoField,
  String? photosField,
  String? paintedPhotoField,
}) async {
  try {
    final photos = <String>{};
    final pages = <String>{};
    final String? raw = await storage.read(backup: true);
    if (raw == null) return (photos: photos, pages: pages);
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
final class FileArtworkDiaryStorage implements ArtworkDiaryStorage {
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
    final file = await _file(backup);
    try {
      return await file.readAsString();
    } on PathNotFoundException {
      return null;
    }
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
final class InMemoryArtworkDiaryStorage implements ArtworkDiaryStorage {
  String? _document;
  String? _backup;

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
