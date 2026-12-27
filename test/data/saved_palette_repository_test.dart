import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';

import 'fixtures.dart';

void main() {
  test('all brand reads overlap and results keep enum order', () async {
    final store = _GatedStore();
    const brands = MarkerBrand.values;
    final keys = brands.map(StoredSavedPaletteRepository.keyFor).toList();
    for (final brand in brands) {
      await store.setString(
        StoredSavedPaletteRepository.keyFor(brand),
        jsonEncode([
          {...palette(id: brand.id).toJson(), 'brandId': brand.id},
        ]),
      );
    }
    for (final key in keys) {
      store.readGates[key] = Completer<void>();
    }
    final repository = StoredSavedPaletteRepository(store);
    final loading = repository.load();
    await Future<void>.delayed(Duration.zero);
    final pending = store.reads.toList();
    for (final key in keys.reversed) {
      store.readGates[key]!.complete();
    }
    await loading;

    expect(pending, keys);
    expect(
      repository.all.map((palette) => palette.id),
      brands.map((b) => b.id),
    );
  });

  test(
    'legacy palette JSON loads unchanged and mixed IDs survive storage',
    () async {
      final legacy = palette(id: 'old', name: 'Old');
      final old = SavedPalette.fromJson(legacy.toJson()..remove('brandId'));
      expect(old.brandId, 'ohuhu_oahu');
      expect(old.colorCodes, legacy.colorCodes);
      expect(old.colorIds, [
        for (final c in legacy.colorCodes) 'ohuhu_oahu:$c',
      ]);
      final mixed = SavedPalette.fromJson({
        ...legacy.toJson(),
        'id': 'mixed',
        'baseCode': 'ohuhu_oahu:91',
        'colorCodes': ['ohuhu_oahu:91', 'decotime:91'],
      });
      final h = await harness();
      await h.savedPalettes.save(mixed);
      final reopened = StoredSavedPaletteRepository(h.store);
      await reopened.load();
      final saved = reopened.palettesOf(MarkerBrand.ohuhuOahu).single;
      expect(saved.colorIds, ['ohuhu_oahu:91', 'decotime:91']);
      expect(saved.brandOf('decotime:91'), MarkerBrand.decoTime);
      expect(saved.bareCode('decotime:91'), '91');
      expect(saved.showsBrandsUnder(saved.brandId), isTrue);
      expect(saved.mixed, isTrue);
    },
  );
  test(
    'a palette that mixes brands is listed under each of them, once',
    () async {
      final h = await harness();
      SavedPalette mixed(String id, int at, {String brandId = 'ohuhu_oahu'}) =>
          SavedPalette.fromJson({
            ...palette(id: id, name: id, brandId: brandId).toJson(),
            'baseCode': 'ohuhu_oahu:91',
            'colorCodes': ['ohuhu_oahu:91', 'decotime:91'],
            'createdAtEpochMs': at,
          });
      SavedPalette plain(String id, int at, {String brandId = 'ohuhu_oahu'}) =>
          SavedPalette.fromJson({
            ...palette(id: id, name: id, brandId: brandId).toJson(),
            'createdAtEpochMs': at,
          });
      await h.savedPalettes.save(plain('ohuhu', 1));
      await h.savedPalettes.save(plain('deco', 2, brandId: 'decotime'));
      await h.savedPalettes.save(mixed('mix', 3));
      List<String> listed(MarkerBrand brand) =>
          h.savedPalettes.listedFor(brand).map((p) => p.id).toList();

      // Stored once, under the brand in use when it was saved...
      expect(
        h.savedPalettes.palettesOf(MarkerBrand.decoTime).map((p) => p.id),
        ['deco'],
      );
      // ...and listed under both, newest first, with each brand's own.
      expect(listed(MarkerBrand.ohuhuOahu), ['mix', 'ohuhu']);
      expect(listed(MarkerBrand.decoTime), ['mix', 'deco']);
      expect(listed(MarkerBrand.copic), isEmpty);
      expect(h.savedPalettes.all.map((p) => p.id).toSet(), {
        'ohuhu',
        'deco',
        'mix',
      });
      final shown = h.savedPalettes.listedFor(MarkerBrand.decoTime).first;
      expect(shown.showsBrandsUnder('decotime'), isTrue);
      expect(shown.brandOf('decotime:91'), MarkerBrand.decoTime);
      expect(shown.bareCode('decotime:91'), '91');
      // A palette of one brand never shows up under another.
      expect(
        h.savedPalettes
            .listedFor(MarkerBrand.ohuhuOahu)
            .last
            .showsBrandsUnder('ohuhu_oahu'),
        isFalse,
      );

      // The list of a brand follows a save under another brand.
      final seen = <List<String>>[];
      final subscription = h.savedPalettes
          .watchListed(MarkerBrand.decoTime)
          .listen((list) => seen.add([for (final p in list) p.id]));
      var changes = 0;
      final all = h.savedPalettes.changes.listen((_) => changes++);
      await pumpEventQueue();
      expect(seen.single, ['mix', 'deco']);
      await h.savedPalettes.save(mixed('mix2', 4));
      await pumpEventQueue();
      expect(seen.last, ['mix2', 'mix', 'deco']);
      expect(changes, 1);
      // It is deleted under the brand it is stored with, and leaves both lists.
      await h.savedPalettes.delete(MarkerBrand.ohuhuOahu, 'mix');
      await pumpEventQueue();
      expect(seen.last, ['mix2', 'deco']);
      expect(listed(MarkerBrand.ohuhuOahu), ['mix2', 'ohuhu']);
      await subscription.cancel();
      await all.cancel();
    },
  );

  test('saves newest first and survives a reopen', () async {
    final h = await harness();
    await h.savedPalettes.save(palette(id: 'a', name: 'A'));
    await h.savedPalettes.save(palette(id: 'b', name: 'B'));
    expect(h.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu).map((p) => p.id), [
      'b',
      'a',
    ]);

    final reopened = StoredSavedPaletteRepository(h.store);
    await reopened.load();
    expect(reopened.palettesOf(MarkerBrand.ohuhuOahu).map((p) => p.id), [
      'b',
      'a',
    ]);
  });

  test('de-duplicates by id and by content signature', () async {
    final h = await harness();
    await h.savedPalettes.save(palette(id: 'a', name: 'Same'));
    await h.savedPalettes.save(palette(id: 'a', name: 'Same')); // same id
    expect(h.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu), hasLength(1));

    // Different id, identical content: still one entry.
    await h.savedPalettes.save(palette(id: 'b', name: 'Same'));
    expect(h.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu), hasLength(1));
    expect(h.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu).single.id, 'b');

    // Same id but changed content replaces in place.
    await h.savedPalettes.save(palette(id: 'b', name: 'Renamed'));
    final palettes = h.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu);
    expect(palettes, hasLength(1));
    expect(palettes.single.name, 'Renamed');
  });

  test('refuses a 501st palette and keeps the oldest diary link', () async {
    final h = await harness();
    final originals = [
      for (var i = 499; i >= 0; i--)
        palette(id: 'p$i', name: 'P$i', createdAtEpochMs: i),
    ];
    await h.savedPalettes.restore({'ohuhu_oahu': originals});
    await h.artworkDiary.save(
      ArtworkEntry(
        id: 'art',
        title: 'Linked art',
        date: DateTime(2026),
        createdAtEpochMs: 1,
        paletteId: 'p0',
      ),
    );
    await expectLater(
      h.savedPalettes.save(palette(id: 'extra', name: 'Extra')),
      throwsA(isA<SavedPaletteLimitException>()),
    );
    final reopened = StoredSavedPaletteRepository(h.store);
    await reopened.load();
    expect(reopened.palettesOf(MarkerBrand.ohuhuOahu), originals);
    expect(
      reopened.all.any((p) => p.id == h.artworkDiary.entries.single.paletteId),
      isTrue,
    );
    await reopened.save(palette(id: 'deco', brandId: 'decotime'));
    await reopened.delete(MarkerBrand.ohuhuOahu, 'p499');
    await reopened.save(palette(id: 'extra', name: 'Extra'));
    expect(reopened.palettesOf(MarkerBrand.ohuhuOahu).first.id, 'extra');
  });

  test('restores oversized backups with the 500 newest palettes', () async {
    final h = await harness();
    final originals = [
      for (var i = 504; i >= 0; i--)
        palette(id: 'p$i', name: 'P$i', createdAtEpochMs: i),
    ];
    await h.backup().importJson(
      jsonEncode({
        'version': 1,
        'savedPalettes': {
          'ohuhu_oahu': originals.map((p) => p.toJson()).toList(),
        },
      }),
    );
    expect(
      h.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu),
      originals.take(500).toList(),
    );
  });

  test('publishes a save only after a successful write', () async {
    final store = _GatedStore();
    final repository = StoredSavedPaletteRepository(store);
    final seen = <List<SavedPalette>>[];
    final subscription = repository
        .watch(MarkerBrand.ohuhuOahu)
        .listen(seen.add);
    addTearDown(subscription.cancel);
    final item = palette();
    final gate = store.nextWrite = Completer<void>();
    final failed = expectLater(repository.save(item), throwsStateError);
    await pumpEventQueue();
    expect(store.started, 1);
    expect(repository.all, isEmpty);
    expect(seen, [isEmpty]);
    gate.completeError(StateError('disk full'));
    await failed;
    await pumpEventQueue();
    expect(repository.all, isEmpty);
    expect(seen, [isEmpty]);
    await repository.save(item);
    await pumpEventQueue();
    expect(seen, [
      isEmpty,
      [item],
    ]);
  });

  test('queues overlapping palette writes', () async {
    final store = _GatedStore();
    final repository = StoredSavedPaletteRepository(store);
    final first = palette(id: 'first', name: 'First');
    final second = palette(id: 'second', name: 'Second');
    final gate = store.nextWrite = Completer<void>();
    final firstSave = repository.save(first);
    final secondSave = repository.save(second);
    await pumpEventQueue();
    expect(store.started, 1);
    gate.complete();
    await Future.wait([firstSave, secondSave]);
    final reopened = StoredSavedPaletteRepository(store);
    await reopened.load();
    expect(reopened.palettesOf(MarkerBrand.ohuhuOahu), [second, first]);
  });

  test('scopes palettes per brand and keeps them independent', () async {
    final h = await harness();
    await h.savedPalettes.save(palette(id: 'o', brandId: 'ohuhu_oahu'));
    await h.savedPalettes.save(
      palette(id: 'd', brandId: 'decotime', name: 'Deco'),
    );
    expect(h.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu).single.id, 'o');
    expect(h.savedPalettes.palettesOf(MarkerBrand.decoTime).single.id, 'd');
    expect(h.savedPalettes.exportByBrand().keys, ['ohuhu_oahu', 'decotime']);

    await h.savedPalettes.delete(MarkerBrand.ohuhuOahu, 'o');
    expect(h.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu), isEmpty);
    expect(h.savedPalettes.palettesOf(MarkerBrand.decoTime), hasLength(1));

    await h.savedPalettes.clearBrand(MarkerBrand.decoTime);
    expect(h.savedPalettes.palettesOf(MarkerBrand.decoTime), isEmpty);
  });

  test('watch emits the current list and then changes', () async {
    final h = await harness();
    await h.savedPalettes.save(palette(id: 'a'));
    final seen = <List<SavedPalette>>[];
    final subscription = h.savedPalettes
        .watch(MarkerBrand.ohuhuOahu)
        .listen(seen.add);
    await pumpEventQueue();
    expect(seen.single.map((p) => p.id), ['a']);

    await h.savedPalettes.save(palette(id: 'b', name: 'B'));
    await pumpEventQueue();
    expect(seen, hasLength(2));
    expect(seen.last.map((p) => p.id), ['b', 'a']);

    // A change to another brand is not emitted on this brand's stream.
    await h.savedPalettes.save(palette(id: 'd', brandId: 'decotime'));
    await pumpEventQueue();
    expect(seen, hasLength(2));
    await subscription.cancel();
  });

  test(
    'restore replaces every brand, including clearing absent ones',
    () async {
      final h = await harness();
      await h.savedPalettes.save(palette(id: 'old', brandId: 'decotime'));
      await h.savedPalettes.restore({
        'ohuhu_oahu': [palette(id: 'new')],
      });
      expect(
        h.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu).single.id,
        'new',
      );
      expect(h.savedPalettes.palettesOf(MarkerBrand.decoTime), isEmpty);
    },
  );

  test('corrupt stored data raises a typed error', () async {
    final store = InMemoryKeyValueStore({
      StoredSavedPaletteRepository.keyFor(MarkerBrand.ohuhuOahu): 'not json',
    });
    final repository = StoredSavedPaletteRepository(store);
    await expectLater(repository.load(), throwsA(isA<DataStoreException>()));
  });

  test('a corrupt brand is set aside while the other palettes load', () async {
    final badKey = StoredSavedPaletteRepository.keyFor(MarkerBrand.ohuhuOahu);
    final goodKey = StoredSavedPaletteRepository.keyFor(MarkerBrand.copic);
    final store = InMemoryKeyValueStore({
      badKey: 'not json',
      goodKey: jsonEncode([
        {...palette(id: 'good').toJson(), 'brandId': MarkerBrand.copic.id},
      ]),
    });
    final recovery = UserDataRecovery(deferStartupWrites: true);
    final repository = StoredSavedPaletteRepository(
      RecoveringKeyValueStore(store, recovery, {
        badKey: UserData.palettes,
        goodKey: UserData.palettes,
      }),
    );

    await repository.load();
    expect(repository.palettesOf(MarkerBrand.ohuhuOahu), isEmpty);
    expect(repository.palettesOf(MarkerBrand.copic).single.id, 'good');
    expect(await store.getString('$badKey.damaged'), isNull);
    await recovery.finishStartup();
    expect(await store.getString('$badKey.damaged'), 'not json');
    expect(await store.getString(badKey), 'not json');
  });
}

class _GatedStore implements KeyValueStore {
  final _memory = InMemoryKeyValueStore();
  final reads = <String>[];
  final readGates = <String, Completer<void>>{};
  Completer<void>? nextWrite;
  int started = 0;

  @override
  Future<String?> getString(String key) async {
    reads.add(key);
    await readGates[key]?.future;
    return _memory.getString(key);
  }

  @override
  Future<void> setString(String key, String value) async {
    started++;
    final gate = nextWrite;
    nextWrite = null;
    await gate?.future;
    await _memory.setString(key, value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
