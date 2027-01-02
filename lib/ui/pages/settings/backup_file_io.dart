import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../data/backup_archive.dart';
import '../../share/share_sink.dart';

/// A backup file the user picked, not read yet.
final class BackupFilePick {
  const BackupFilePick({
    required this.name,
    required this.length,
    required this.read,
    this.discard = _keep,
  });

  /// The file name the picker reported.
  final String name;

  /// The size of the file in bytes, known before it is read so a file that is
  /// far too big is refused without reading it.
  final int length;

  /// Reads the whole file.
  final Future<Uint8List> Function() read;

  /// Deletes any copy the picker made for the app; called once the restore
  /// is over, whatever its outcome.
  final Future<void> Function() discard;

  static Future<void> _keep() async {}
}

/// What the backup file needs from the system: the share sheet that hands the
/// ZIP to Files, Drive and the like, and the file picker that finds it again.
/// The app uses [SystemBackupFileIo]; tests give it a fake.
abstract interface class BackupFileIo {
  /// Writes [bytes] to a temporary file named [fileName] and opens the share
  /// sheet with it; completes when the sheet closes. `false` when the user
  /// closed the sheet without picking anything (so nothing was saved).
  /// [origin] is the rect of the pressed button, see [systemShareOrigin].
  Future<bool> shareBackup(Uint8List bytes, String fileName, {Rect? origin});

  /// Opens the system file picker for a ZIP; `null` when the user cancels.
  Future<BackupFilePick?> pickBackup();
}

/// The name of the backup file written on [date]: `ink-lab-backup-2026-11-01.zip`.
String backupFileName(DateTime date) {
  String two(int value) => value.toString().padLeft(2, '0');
  return 'ink-lab-backup-${date.year.toString().padLeft(4, '0')}-'
      '${two(date.month)}-${two(date.day)}.zip';
}

/// [BackupFileIo] on `share_plus` and, except on Android, `file_selector`.
///
/// The ZIP is written to the temporary folder of the app, which is cache the
/// system may clear at any time. The older backup files left there are
/// deleted before a new one is written. The file is not deleted when the
/// share sheet closes: the app the user picked may still be reading it.
final class SystemBackupFileIo implements BackupFileIo {
  const SystemBackupFileIo({this._android});

  final bool? _android;

  /// The Android picker of the app (`BackupPickerChannel.kt`).
  static const MethodChannel picker = MethodChannel('ink_lab/backup_picker');

  static const String _prefix = 'ink-lab-backup-';

  /// The file types the picker offers: ZIP, by extension, MIME type and
  /// (iOS) uniform type identifier.
  static const XTypeGroup _zip = XTypeGroup(
    label: 'ZIP',
    extensions: <String>['zip'],
    mimeTypes: <String>['application/zip', 'application/x-zip-compressed'],
    uniformTypeIdentifiers: <String>[
      'public.zip-archive',
      'com.pkware.zip-archive',
    ],
  );

  @override
  Future<bool> shareBackup(
    Uint8List bytes,
    String fileName, {
    Rect? origin,
  }) async {
    final Directory folder = await getTemporaryDirectory();
    await _deleteOldBackups(folder);
    final File file = File('${folder.path}${Platform.pathSeparator}$fileName');
    await file.writeAsBytes(bytes, flush: true);
    final ShareResult result = await SharePlus.instance.share(
      ShareParams(
        files: <XFile>[
          XFile(file.path, mimeType: 'application/zip', name: fileName),
        ],
        fileNameOverrides: <String>[fileName],
        sharePositionOrigin: systemShareOrigin(origin),
      ),
    );
    // "Unavailable" (the system does not say) counts as done.
    return result.status != ShareResultStatus.dismissed;
  }

  @override
  Future<BackupFilePick?> pickBackup() =>
      (_android ?? Platform.isAndroid) ? _pickOnAndroid() : _pickElsewhere();

  /// `file_selector` takes the whole file through the Java heap, where a big
  /// backup does not fit: here it is copied to the cache in pieces and read
  /// from there. Without a path the file is over the limit and was not copied.
  static Future<BackupFilePick?> _pickOnAndroid() async {
    final Map<String, Object?>? picked = await picker
        .invokeMapMethod<String, Object?>('pick', <String, Object?>{
          'maxBytes': BackupArchiveService.defaultMaxArchiveBytes,
        });
    if (picked == null) return null;
    final String? path = picked['path'] as String?;
    return BackupFilePick(
      name: picked['name'] as String? ?? '',
      length: picked['length']! as int,
      read: () => path == null
          ? throw const FileSystemException('The backup was not copied')
          : File(path).readAsBytes(),
      discard: () => deletePickedCopy(path ?? ''),
    );
  }

  static Future<BackupFilePick?> _pickElsewhere() async {
    final XFile? file = await openFile(
      acceptedTypeGroups: const <XTypeGroup>[_zip],
    );
    if (file == null) return null;
    return BackupFilePick(
      name: file.name,
      length: await file.length(),
      read: file.readAsBytes,
      discard: () => deletePickedCopy(file.path),
    );
  }

  /// The Android picker copies the chosen file into the app's cache, in a
  /// folder of its own, and never deletes it. Only a copy inside the
  /// temporary folder is removed, never the user's original.
  static Future<void> deletePickedCopy(String path) async {
    if (path.isEmpty) return;
    try {
      final Directory temp = await getTemporaryDirectory();
      final File copy = File(path);
      if (!copy.absolute.path.startsWith(temp.absolute.path)) return;
      final Directory parent = copy.parent;
      if (await copy.exists()) await copy.delete();
      if (parent.absolute.path != temp.absolute.path &&
          await parent.exists() &&
          await parent.list().isEmpty) {
        await parent.delete();
      }
    } on FileSystemException {
      // A copy that cannot be deleted stays in the cache the system clears.
    }
  }

  static Future<void> _deleteOldBackups(Directory folder) async {
    try {
      await for (final FileSystemEntity entity in folder.list()) {
        final String name = entity.uri.pathSegments.isEmpty
            ? ''
            : entity.uri.pathSegments.last;
        if (entity is File &&
            name.startsWith(_prefix) &&
            name.endsWith('.zip')) {
          await entity.delete();
        }
      }
    } on FileSystemException {
      // An old file that cannot be deleted is overwritten or left behind.
    }
  }
}
