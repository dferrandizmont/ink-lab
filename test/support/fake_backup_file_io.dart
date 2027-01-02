import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/settings/backup_file_io.dart';

/// A [BackupFileIo] that records what is shared and hands out a prepared
/// pick, so no test opens a share sheet or a file picker.
class FakeBackupFileIo implements BackupFileIo {
  Uint8List? sharedBytes;
  String? sharedName;

  /// The button rect of each [shareBackup] call.
  final List<Rect?> origins = <Rect?>[];

  /// Holds the share sheet open until it completes.
  Completer<void>? shareGate;
  Object? shareError;

  /// What the share sheet reports: `false` is a sheet closed without a target.
  bool shareCompleted = true;

  /// What the picker returns; `null` is a cancelled picker.
  BackupFilePick? pick;
  int picks = 0;

  @override
  Future<bool> shareBackup(
    Uint8List bytes,
    String fileName, {
    Rect? origin,
  }) async {
    origins.add(origin);
    sharedBytes = bytes;
    sharedName = fileName;
    if (shareError != null) throw shareError!;
    await shareGate?.future;
    return shareCompleted;
  }

  @override
  Future<BackupFilePick?> pickBackup() async {
    picks++;
    return pick;
  }
}

/// A pick of [bytes], as the picker would report it.
BackupFilePick pickOf(Uint8List bytes, {int? length}) => BackupFilePick(
  name: 'backup.zip',
  length: length ?? bytes.length,
  read: () async => bytes,
);

/// Runs [action] in the zone of the test, where the repositories live, giving
/// real time to the isolates it waits for. (Inside `runAsync` a repository
/// queue born in the test zone would never move.)
Future<T> driveAsync<T>(
  WidgetTester tester,
  Future<T> Function() action,
) async {
  T? value;
  Object? error;
  bool done = false;
  unawaited(
    action().then<void>(
      (T result) {
        value = result;
        done = true;
      },
      onError: (Object failure) {
        error = failure;
        done = true;
      },
    ),
  );
  for (int i = 0; i < 1000 && !done; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 1));
  }
  if (!done) throw StateError('the work never finished');
  if (error != null) throw error!;
  return value as T;
}

/// Pumps until the backup file work is over or asks something. Part of it
/// runs in other isolates, which need real time.
Future<void> settleBackupWork(WidgetTester tester) async {
  final Finder progress = find.byKey(
    const ValueKey<String>('settings-backup-file-progress'),
  );
  for (int i = 0; i < 500; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (i > 3 && progress.evaluate().isEmpty) break;
  }
  await tester.pumpAndSettle();
}
