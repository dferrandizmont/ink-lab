import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/data/backup_archive.dart';
import 'package:ink_lab/ui/pages/settings/backup_file_io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const SystemBackupFileIo io = SystemBackupFileIo(android: true);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  late Directory temp;

  void answer(Future<Object?> Function(MethodCall call) handler) =>
      messenger.setMockMethodCallHandler(SystemBackupFileIo.picker, handler);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('inklab_pick');
    messenger.setMockMethodCallHandler(
      pathProvider,
      (MethodCall call) async => temp.path,
    );
  });
  tearDown(() async {
    messenger
      ..setMockMethodCallHandler(SystemBackupFileIo.picker, null)
      ..setMockMethodCallHandler(pathProvider, null);
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('on Android the copy is read from the cache and then deleted', () async {
    final Directory folder = Directory('${temp.path}/picked_backup/a');
    await folder.create(recursive: true);
    final File copy = File('${folder.path}/backup.zip');
    await copy.writeAsBytes(<int>[1, 2, 3]);
    Object? arguments;
    answer((MethodCall call) async {
      arguments = call.arguments;
      return <String, Object?>{
        'name': 'mine.zip',
        'length': 3,
        'path': copy.path,
      };
    });

    final BackupFilePick pick = (await io.pickBackup())!;
    expect(arguments, <String, Object?>{
      'maxBytes': BackupArchiveService.defaultMaxArchiveBytes,
    });
    expect(pick.name, 'mine.zip');
    expect(pick.length, 3);
    expect(await pick.read(), <int>[1, 2, 3]);
    await pick.discard();
    expect(await copy.exists(), isFalse);
  });

  test('a file over the limit has a size but is never read', () async {
    answer(
      (_) async => <String, Object?>{'name': 'big.zip', 'length': 1 << 32},
    );
    final BackupFilePick pick = (await io.pickBackup())!;
    expect(
      pick.length,
      greaterThan(BackupArchiveService.defaultMaxArchiveBytes),
    );
    await expectLater(
      () async => pick.read(),
      throwsA(isA<FileSystemException>()),
    );
    await pick.discard();
  });

  test('closing the picker gives nothing and a failure is reported', () async {
    answer((_) async => null);
    expect(await io.pickBackup(), isNull);
    answer((_) async => throw PlatformException(code: 'read_failed'));
    await expectLater(io.pickBackup(), throwsA(isA<PlatformException>()));
  });
}
