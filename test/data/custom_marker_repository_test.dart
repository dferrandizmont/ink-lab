import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/data/data.dart';

import '../support/custom_markers.dart';

/// A storage whose reads or writes can be made to fail.
final class _FlakyStorage implements CustomCatalogStorage {
  _FlakyStorage([this.document]);

  String? document;
  bool failReads = false;
  bool failWrites = false;
  int writes = 0;

  @override
  Future<String?> read() async {
    if (failReads) throw const FileSystemException('read failed');
    return document;
  }

  @override
  Future<void> write(String value) async {
    if (failWrites) throw const FileSystemException('write failed');
    writes++;
    document = value;
  }

  @override
  Future<Uint8List?> readBytes() async {
    final String? text = await read();
    return text == null ? null : utf8.encode(text);
  }

  @override
  Future<void> writeBytes(Uint8List bytes) => write(utf8.decode(bytes));
}

void main() {
  late InMemoryKeyValueStore store;

  setUp(() => store = InMemoryKeyValueStore());

  test('a fresh install starts with an empty catalogue', () async {
    final repo = StoredCustomMarkerRepository(store);
    await repo.load();
    expect(repo.snapshot.sets, isEmpty);
    expect(repo.snapshot.markers, isEmpty);
    expect(repo.damagedNotice, isFalse);
    expect(await store.containsKey(StoredCustomMarkerRepository.key), isFalse);
  });

  test('a saved catalogue reads back the same, byte for byte, with a new '
      'revision every time', () async {
    final repo = StoredCustomMarkerRepository(store);
    await repo.load();
    final int start = repo.revision;
    final CustomCatalog saved = await repo.save(
      customCatalogOf(0, <String, String?>{'3572': 'e8a0a8', '193': null}),
    );
    expect(saved.revision, start + 1);
    expect(repo.snapshot, same(saved));
    final String? raw = await store.getString(StoredCustomMarkerRepository.key);

    final reloaded = StoredCustomMarkerRepository(store);
    await reloaded.load();
    expect(jsonEncode(reloaded.snapshot.toJson()), raw);
    await reloaded.save(reloaded.snapshot);
    expect(await store.getString(StoredCustomMarkerRepository.key), raw);
    expect(reloaded.revision, greaterThan(1));
  });

  test('changes replays once, then fires after every change', () async {
    final repo = StoredCustomMarkerRepository(store);
    await repo.load();
    final List<int> seen = <int>[];
    final sub = repo.changes.listen((_) => seen.add(repo.revision));
    await pumpEventQueue();
    expect(seen, <int>[repo.revision]);
    await repo.save(customCatalogOf(0, <String, String?>{'A1': 'ffffff'}));
    await pumpEventQueue();
    expect(seen.length, 2);
    expect(seen.last, repo.revision);
    await sub.cancel();
  });

  test('a failing write changes nothing and throws', () async {
    final storage = _FlakyStorage();
    final repo = StoredCustomMarkerRepository(store, storage: storage);
    await repo.load();
    final CustomCatalog before = repo.snapshot;
    storage.failWrites = true;
    await expectLater(
      repo.save(customCatalogOf(0, <String, String?>{'A1': null})),
      throwsA(isA<FileSystemException>()),
    );
    expect(repo.snapshot, same(before));
    expect(storage.document, isNull);
  });

  group('damaged storage', () {
    test('a second damaged document keeps the earlier recovery copy', () async {
      await store.setString(StoredCustomMarkerRepository.key, '{first');
      await StoredCustomMarkerRepository(store).load();
      await store.setString(StoredCustomMarkerRepository.key, '{second');
      await StoredCustomMarkerRepository(store).load();
      expect(
        await store.getString(StoredCustomMarkerRepository.damagedKey),
        '{first',
      );
      final keys = await store.keys();
      final copies = await Future.wait(
        keys
            .where(
              (key) =>
                  key.startsWith(StoredCustomMarkerRepository.damagedKey) &&
                  key != StoredCustomMarkerRepository.damagedNoticeKey,
            )
            .map(store.getString),
      );
      expect(copies, contains('{second'));
    });
    test('a document that breaks a rule is set aside, the catalogue starts '
        'empty and load never throws', () async {
      const String broken = '{"version":1,"sets":[],"markers":[{"uid":"x"}]}';
      await store.setString(StoredCustomMarkerRepository.key, broken);
      final repo = StoredCustomMarkerRepository(store);
      await repo.load();
      expect(repo.snapshot.markers, isEmpty);
      expect(repo.damagedNotice, isTrue);
      expect(
        await store.getString(StoredCustomMarkerRepository.damagedKey),
        broken,
      );
      // The damaged document stays where it was until the next change.
      expect(await store.getString(StoredCustomMarkerRepository.key), broken);

      // The notice shows once.
      await repo.dismissDamagedNotice();
      final again = StoredCustomMarkerRepository(store);
      await again.load();
      expect(again.damagedNotice, isFalse);

      // A new change writes over the live slot, never the copy set aside.
      await again.save(customCatalogOf(0, <String, String?>{'A1': null}));
      expect(
        await store.getString(StoredCustomMarkerRepository.damagedKey),
        broken,
      );
    });

    test('JSON that is not an object is set aside too', () async {
      await store.setString(StoredCustomMarkerRepository.key, '[1, 2');
      final repo = StoredCustomMarkerRepository(store);
      await repo.load();
      expect(repo.snapshot.markers, isEmpty);
      expect(repo.damagedNotice, isTrue);
    });

    test('a storage that cannot be read leaves the catalogue empty and refuses '
        'to write over it', () async {
      final storage = _FlakyStorage('{"kept": true}')..failReads = true;
      final repo = StoredCustomMarkerRepository(store, storage: storage);
      await repo.load();
      expect(repo.snapshot.markers, isEmpty);
      await expectLater(
        repo.save(customCatalogOf(0, <String, String?>{'A1': null})),
        throwsA(isA<DataStoreException>()),
      );
      expect(storage.document, '{"kept": true}');
      expect(storage.writes, 0);
    });

    test('a damaged document that cannot be set aside is never written '
        'over', () async {
      final storage = _FlakyStorage('not json');
      final damaged = _FlakyStorage()..failWrites = true;
      final repo = StoredCustomMarkerRepository(
        store,
        storage: storage,
        damagedStorage: damaged,
      );
      await repo.load();
      await expectLater(
        repo.save(customCatalogOf(0, <String, String?>{'A1': null})),
        throwsA(isA<DataStoreException>()),
      );
      expect(storage.document, 'not json');
    });

    test('markers found in no set go into a set "Recovered"', () async {
      final CustomCatalog valid = customCatalogOf(0, <String, String?>{
        'A1': '112233',
        'B2': null,
      });
      final Map<String, dynamic> document = valid.toJson();
      (document['sets'] as List<dynamic>)[0] = CustomMarkerSet(
        id: 'sabcdefgh',
        name: 'Box',
        codes: const <String>['A1'],
        createdAtEpochMs: 1,
      ).toJson();
      await store.setString(
        StoredCustomMarkerRepository.key,
        jsonEncode(document),
      );
      final repo = StoredCustomMarkerRepository(store);
      await repo.load();
      expect(repo.damagedNotice, isFalse);
      expect(repo.snapshot.sets.map((s) => s.name), <String>[
        'Box',
        StoredCustomMarkerRepository.recoveredSetName,
      ]);
      expect(repo.snapshot.sets.last.codes, <String>['B2']);
      // The repair is written back.
      final reloaded = StoredCustomMarkerRepository(store);
      await reloaded.load();
      expect(reloaded.snapshot.sets.length, 2);
    });
  });

  group('damaged storage, review round 1', () {
    late Directory temp;
    setUp(() async => temp = await Directory.systemTemp.createTemp('custom'));
    tearDown(() => temp.delete(recursive: true));

    File live() => File('${temp.path}/${FileCustomCatalogStorage.fileName}');
    File aside() =>
        File('${temp.path}/${FileCustomCatalogStorage.damagedFileName}');

    test('an empty or blank file is damaged, not missing', () async {
      live().writeAsStringSync('  \n');
      final repo = StoredCustomMarkerRepository.files(
        store,
        directory: () => temp,
      );
      await repo.load();
      expect(repo.damagedNotice, isTrue);
      expect(aside().readAsStringSync(), '  \n');
    });

    test('bytes that are not UTF-8 are set aside exactly', () async {
      final List<int> bytes = <int>[0x7B, 0xFF, 0xFE, 0x7D];
      live().writeAsBytesSync(bytes);
      final repo = StoredCustomMarkerRepository.files(
        store,
        directory: () => temp,
      );
      await repo.load();
      expect(repo.snapshot.markers, isEmpty);
      expect(repo.damagedNotice, isTrue);
      expect(aside().readAsBytesSync(), bytes);
      // It is damaged, not unreadable: the next change writes over it.
      await repo.save(customCatalogOf(0, <String, String?>{'A1': null}));
      expect(aside().readAsBytesSync(), bytes);
    });

    test('a kill between the notice and the copy still shows the notice at '
        'the next start', () async {
      live().writeAsStringSync('{broken');
      final _FailingBools failing = _FailingBools(store);
      final first = StoredCustomMarkerRepository.files(
        failing,
        directory: () => temp,
      );
      await first.load();
      final again = StoredCustomMarkerRepository.files(
        store,
        directory: () => temp,
      );
      await again.load();
      expect(again.damagedNotice, isTrue);
      expect(aside().readAsStringSync(), '{broken');
    });
  });

  test(
    'more orphans than one set holds go into several recovered sets',
    () async {
      final Map<String, dynamic> document = <String, dynamic>{
        'version': 1,
        'sets': <Object?>[
          CustomMarkerSet(
            id: 'sabcdefgh',
            name: 'Box',
            codes: const <String>['M0000'],
            createdAtEpochMs: 1,
          ).toJson(),
        ],
        'markers': <Object?>[
          for (int i = 0; i < 600; i++)
            CustomMarker(
              uid: 'u${i.toString().padLeft(12, '0')}',
              code: 'M${i.toString().padLeft(4, '0')}',
              updatedAtEpochMs: 1,
            ).toJson(),
        ],
      };
      await store.setString(
        StoredCustomMarkerRepository.key,
        jsonEncode(document),
      );
      final repo = StoredCustomMarkerRepository(store);
      await repo.load();
      expect(repo.damagedNotice, isFalse);
      expect(repo.snapshot.sets.map((s) => s.name), <String>[
        'Box',
        'Recovered',
        'Recovered 2',
      ]);
      expect(repo.snapshot.sets[1].codes.length, customMaxMarkersPerSet);
      expect(repo.snapshot.sets[2].codes.length, 99);
    },
  );

  test('restore checks the document before writing anything', () async {
    final repo = StoredCustomMarkerRepository(store);
    await repo.load();
    await repo.save(customCatalogOf(0, <String, String?>{'A1': null}));
    final String? before = await store.getString(
      StoredCustomMarkerRepository.key,
    );
    final Map<String, dynamic> bad = customCatalogOf(0, <String, String?>{
      'A1': '112233',
    }).toJson();
    // Built through the model, so break it by hand.
    ((bad['markers'] as List<dynamic>)[0] as Map<String, dynamic>)['hex'] =
        'zzzzzz';
    expect(() => repo.restore(bad), throwsA(isA<CustomCatalogException>()));
    expect(await store.getString(StoredCustomMarkerRepository.key), before);

    final CustomCatalog restored = await repo.restore(
      customCatalogOf(0, <String, String?>{'Z9': '0a1b2c'}).toJson(),
    );
    expect(restored.markers.keys, <String>['Z9']);
  });

  test('the app keeps the catalogue in a private file', () async {
    final Directory temp = await Directory.systemTemp.createTemp('custom');
    addTearDown(() => temp.delete(recursive: true));
    final repo = StoredCustomMarkerRepository.files(
      store,
      directory: () => temp,
    );
    await repo.load();
    await repo.save(customCatalogOf(0, <String, String?>{'A1': 'abcdef'}));
    final File file = File('${temp.path}/${FileCustomCatalogStorage.fileName}');
    expect(file.existsSync(), isTrue);
    expect(await store.containsKey(StoredCustomMarkerRepository.key), isFalse);

    await file.writeAsString('{broken');
    final reloaded = StoredCustomMarkerRepository.files(
      store,
      directory: () => temp,
    );
    await reloaded.load();
    expect(reloaded.snapshot.markers, isEmpty);
    expect(
      File('${temp.path}/${FileCustomCatalogStorage.damagedFileName}')
          .readAsStringSync(),
      '{broken',
    );
  });

  test('the largest valid catalogue: size and time to save and load', () async {
    final CustomCatalog largest = largestCustomCatalog();
    expect(largest.markers.length, customMaxMarkers);
    expect(largest.membershipCount, customMaxMemberships);
    final Directory temp = await Directory.systemTemp.createTemp('custom');
    addTearDown(() => temp.delete(recursive: true));

    final repo = StoredCustomMarkerRepository.files(
      store,
      directory: () => temp,
    );
    await repo.load();
    // The first save pays for compiling the code paths; the second is timed.
    await repo.save(largest);
    final Stopwatch save = Stopwatch()..start();
    await repo.save(largest);
    save.stop();
    final int bytes = File('${temp.path}/${FileCustomCatalogStorage.fileName}')
        .lengthSync();

    final reloaded = StoredCustomMarkerRepository.files(
      store,
      directory: () => temp,
    );
    final Stopwatch load = Stopwatch()..start();
    await reloaded.load();
    load.stop();
    expect(reloaded.snapshot.markers.length, customMaxMarkers);

    final Stopwatch encode = Stopwatch()..start();
    jsonEncode(largest.toJson());
    encode.stop();
    // Recorded for spec §5.3 (desktop numbers; a phone is slower).
    // ignore: avoid_print
    print(
      'largest custom catalogue: $bytes bytes, encode '
      '${encode.elapsedMilliseconds} ms, save ${save.elapsedMilliseconds} ms, '
      'load ${load.elapsedMilliseconds} ms',
    );
    expect(bytes, lessThan(1024 * 1024));
  });
}

/// A store whose `setBool` fails: the app killed right after the damaged
/// notice would be written.
final class _FailingBools implements KeyValueStore {
  _FailingBools(this._inner);
  final KeyValueStore _inner;

  @override
  Future<void> setBool(String key, bool value) async =>
      throw const FileSystemException('killed');

  @override
  Future<String?> getString(String key) => _inner.getString(key);
  @override
  Future<void> setString(String key, String value) =>
      _inner.setString(key, value);
  @override
  Future<bool?> getBool(String key) => _inner.getBool(key);
  @override
  Future<int?> getInt(String key) => _inner.getInt(key);
  @override
  Future<void> setInt(String key, int value) => _inner.setInt(key, value);
  @override
  Future<double?> getDouble(String key) => _inner.getDouble(key);
  @override
  Future<void> setDouble(String key, double value) =>
      _inner.setDouble(key, value);
  @override
  Future<List<String>?> getStringList(String key) => _inner.getStringList(key);
  @override
  Future<void> setStringList(String key, List<String> value) =>
      _inner.setStringList(key, value);
  @override
  Future<bool> containsKey(String key) => _inner.containsKey(key);
  @override
  Future<void> remove(String key) => _inner.remove(key);
  @override
  Future<Set<String>> keys() => _inner.keys();
}
