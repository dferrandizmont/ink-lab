import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/data/preferences_file_recovery.dart';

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

  group('a file without bytes', () {
    late Directory documents;
    setUp(() {
      file.writeAsBytesSync(const <int>[]);
      documents = Directory('${support.path}/documents')..createSync();
    });

    Future<bool> check({
      Set<String> keys = const <String>{},
      bool android = true,
    }) => preferencesEmptiedAfterUse(
      keys,
      directory: () async => support,
      documents: () async => documents,
      android: android,
    );

    /// The repositories of the app over [documents], loaded as a start does.
    Future<(ArtworkDiaryRepository, BlendRecipeRepository)> load() async {
      final InMemoryKeyValueStore store = InMemoryKeyValueStore();
      final DirectoryArtworkPhotoStore photos = DirectoryArtworkPhotoStore(
        () => Directory('${documents.path}/artworks'),
      );
      final StoredArtworkDiaryRepository diary = StoredArtworkDiaryRepository(
        store,
        photos: photos,
        storage: FileArtworkDiaryStorage(directory: () => documents),
      );
      final StoredBlendRecipeRepository recipes = StoredBlendRecipeRepository(
        storage: FileArtworkDiaryStorage(
          directory: () => documents,
          name: StoredBlendRecipeRepository.fileName,
        ),
        photos: photos,
      );
      await diary.load();
      await recipes.load();
      await StoredCustomMarkerRepository.files(
        store,
        directory: () => documents,
      ).load();
      return (diary, recipes);
    }

    test('is a clean install while the app was never used', () async {
      expect(await check(), isFalse);
      // A first start writes none of the files the check looks at.
      await load();
      expect(documents.listSync(), isEmpty);
      expect(await check(), isFalse);
      // An empty photo folder proves nothing either.
      Directory('${documents.path}/artworks/.pages')
          .createSync(recursive: true);
      expect(await check(), isFalse);
    });

    test('is a loss once there is a diary, recipes or photos', () async {
      final (diary, recipes) = await load();
      await diary.save(
        ArtworkEntry(
          id: 'a',
          title: 'A',
          date: DateTime(2026),
          createdAtEpochMs: 1,
        ),
      );
      expect(await check(), isTrue);
      expect(await check(android: false), isFalse);
      expect(await check(keys: <String>{'brand'}), isFalse);
      // There is nothing to keep: the file stays as it is.
      expect(file.lengthSync(), 0);
      expect(file.parent.listSync(), hasLength(1));
      // With bytes it is another case, and with no file there is no loss.
      file.writeAsBytesSync(<int>[1]);
      expect(await check(), isFalse);
      file.deleteSync();
      expect(await check(), isFalse);
      file.createSync();

      for (final FileSystemEntity entity in documents.listSync()) {
        entity.deleteSync(recursive: true);
      }
      expect(await check(), isFalse);
      await recipes.restore(const <BlendRecipe>[]);
      expect(await check(), isTrue);
      for (final FileSystemEntity entity in documents.listSync()) {
        entity.deleteSync(recursive: true);
      }
      File('${documents.path}/artworks/a.jpg').createSync(recursive: true);
      expect(await check(), isTrue);
    });

    test('is announced until it is read, and never again', () async {
      File('${documents.path}/${FileArtworkDiaryStorage.fileName}')
          .writeAsStringSync('[]');
      final InMemoryKeyValueStore store = InMemoryKeyValueStore();

      /// A start as in main.dart; the file has bytes while it has values.
      Future<UserDataRecovery> start() async {
        final Set<String> keys = await store.keys();
        file.writeAsBytesSync(keys.isEmpty ? const <int>[] : <int>[1]);
        final UserDataRecovery recovery = UserDataRecovery();
        if (await check(keys: keys)) {
          await recovery.rememberSetAside(
            store,
            preferencesFileSections,
            copied: false,
          );
        } else {
          await recovery.loadSetAside(store);
        }
        await recovery.loadNotice(store);
        return recovery;
      }

      final UserDataRecovery first = await start();
      expect(first.unrecovered, preferencesFileSections);
      // There was nothing to keep, and the notice says so on every start.
      expect(first.allCopiesKept, isFalse);
      // Closed by force without reading it.
      final UserDataRecovery second = await start();
      expect(second.unrecovered, preferencesFileSections);
      expect(second.noticeSeen, isFalse);
      expect(second.allCopiesKept, isFalse);
      await second.markNoticeSeen();

      // Read: no start tells it again, even if nothing else was saved.
      for (int i = 0; i < 4; i++) {
        expect((await start()).unrecovered, isEmpty, reason: 'start $i');
      }
      // Other values make the last trace go.
      await store.setString('brand', 'copic');
      await start();
      expect(await store.keys(), <String>{'brand'});
    });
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
