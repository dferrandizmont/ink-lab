import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/data/preferences_file_recovery.dart';
import 'package:ink_lab/data/user_data_recovery.dart';

void main() {
  late Directory support;
  late File file;

  setUp(() {
    support = Directory.systemTemp.createTempSync('ink_lab_prefs');
    file = File(
      '${support.path}/datastore/FlutterSharedPreferences.preferences_pb',
    )..createSync(recursive: true);
    file.writeAsBytesSync(<int>[1, 2, 3]);
  });
  tearDown(() => support.deleteSync(recursive: true));

  Future<bool> run(Object error, {bool android = true}) =>
      setAsideDamagedPreferences(
        error,
        directory: () async => support,
        android: android,
      );

  final Exception corrupt = PlatformException(
    code: 'a',
    message: 'b.c: Unable to parse preferences proto.',
  );

  test('a file that cannot be parsed is kept under another name', () async {
    expect(await run(corrupt), isTrue);
    expect(file.existsSync(), isFalse);
    final File kept = file.parent.listSync().single as File;
    expect(kept.path, contains('.damaged-'));
    expect(kept.readAsBytesSync(), <int>[1, 2, 3]);
    // Nothing left to set aside: the caller must not loop.
    expect(await run(corrupt), isFalse);
  });

  test('other failures and other platforms touch nothing', () async {
    expect(
      await run(PlatformException(code: 'IOException', message: 'busy')),
      isFalse,
    );
    expect(await run(StateError('x')), isFalse);
    expect(await run(corrupt, android: false), isFalse);
    expect(file.readAsBytesSync(), <int>[1, 2, 3]);
  });

  test('a file with bytes and no values is damaged too', () async {
    Future<bool> check(Set<String> keys, {bool android = true}) =>
        setAsideUnreadPreferences(
          keys,
          directory: () async => support,
          android: android,
        );
    expect(await check(<String>{'brand'}), isFalse);
    expect(await check(<String>{}, android: false), isFalse);
    expect(file.existsSync(), isTrue);
    expect(await check(<String>{}), isTrue);
    expect(file.existsSync(), isFalse);
    // A new installation: no file, or one without bytes.
    expect(await check(<String>{}), isFalse);
    file.createSync();
    expect(await check(<String>{}), isFalse);
    expect(file.existsSync(), isTrue);
  });

  test('its sections are announced as damaged, with their copy kept', () {
    final UserDataRecovery recovery = UserDataRecovery()
      ..markSetAside(preferencesFileSections);
    expect(recovery.damaged, preferencesFileSections);
    expect(recovery.allCopiesKept, isTrue);
  });

  test('iOS: a copy set aside by the native side is found', () async {
    Future<bool> check({bool ios = true}) =>
        iosPreferencesSetAside(library: () async => support, ios: ios);
    expect(await check(), isFalse);
    final Directory folder = Directory('${support.path}/Preferences')
      ..createSync();
    File('${folder.path}/es.inklab.app.plist').createSync();
    File('${folder.path}/es.inklab.app.plist.abc').createSync();
    expect(await check(), isFalse);
    File('${folder.path}/es.inklab.app.plist.damaged-1766860000000')
        .createSync();
    expect(await check(), isTrue);
    expect(await check(ios: false), isFalse);
    expect(folder.listSync(), hasLength(3));
  });
}
