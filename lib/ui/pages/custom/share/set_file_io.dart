import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

import '../../settings/backup_file_io.dart';

/// A set file the user picked, not read yet (spec §8.3).
final class SetFilePick {
  const SetFilePick({
    required this.name,
    required this.length,
    required this.read,
    this.discard = _keep,
  });

  /// The file name the picker reported. Never trusted: the content decides.
  final String name;

  /// The size in bytes, known before reading so a file that is far too big is
  /// refused without being read.
  final int length;

  /// Reads the whole file.
  final Future<Uint8List> Function() read;

  /// Deletes any copy the picker made for the app; called once the file has
  /// been read (or refused), whatever the outcome.
  final Future<void> Function() discard;

  static Future<void> _keep() async {}
}

/// What importing a set from a file needs from the system: the picker. The app
/// uses [SystemSetFileIo]; tests give it a fake. (Sharing the file goes
/// through `ShareSink.shareTextFile`.)
abstract interface class SetFileIo {
  /// Opens the system file picker; `null` when the user cancels.
  Future<SetFilePick?> pick();
}

/// [SetFileIo] on `file_selector`.
final class SystemSetFileIo implements SetFileIo {
  const SystemSetFileIo();

  /// The file types the picker offers: JSON by extension, plus the plain
  /// types some providers report for a `.json` file, as the backup picker
  /// does for ZIP files.
  static const XTypeGroup _json = XTypeGroup(
    label: 'Ink Lab set',
    extensions: <String>['json'],
    mimeTypes: <String>[
      'application/json',
      'text/plain',
      'application/octet-stream',
    ],
    uniformTypeIdentifiers: <String>['public.json', 'public.plain-text'],
  );

  @override
  Future<SetFilePick?> pick() async {
    final XFile? file = await openFile(
      acceptedTypeGroups: const <XTypeGroup>[_json],
    );
    if (file == null) return null;
    return SetFilePick(
      name: file.name,
      length: await file.length(),
      read: file.readAsBytes,
      discard: () => SystemBackupFileIo.deletePickedCopy(file.path),
    );
  }
}
