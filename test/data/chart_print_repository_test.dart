import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/chart_manifest.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/data/chart_print_repository.dart';
import 'package:ink_lab/data/key_value_store.dart';

import '../core/chart_reading/chart_fixtures.dart';

ChartManifest _print(String id, String setId, int at, {int markers = 3}) =>
    ChartManifest.print(
      id: id,
      setId: setId,
      createdAtEpochMs: at,
      mode: ChartPrintMode.all,
      entries: <ReadableChartEntry>[
        for (int i = 0; i < markers; i++)
          ReadableChartEntry(code: 'P$i', name: '', uid: fixtureUid(i)),
      ],
    );

void main() {
  test('what is added is there after a restart, newest first', () async {
    final InMemoryKeyValueStore store = InMemoryKeyValueStore();
    final StoredChartPrintRepository a = StoredChartPrintRepository(store);
    await a.load();
    await a.add(_print('aaaaaaaaaaaa', fixtureSetId, 1));
    await a.add(_print('bbbbbbbbbbbb', fixtureSetId, 2));
    expect(a.manifests.map((ChartManifest m) => m.id), <String>[
      'bbbbbbbbbbbb',
      'aaaaaaaaaaaa',
    ]);
    final StoredChartPrintRepository b = StoredChartPrintRepository(store);
    await b.load();
    expect(b.manifests.map((ChartManifest m) => m.id), <String>[
      'bbbbbbbbbbbb',
      'aaaaaaaaaaaa',
    ]);
    expect(b.manifests.first.pages.single.first.uid, fixtureUid(0));
  });

  test('three per set and ten in all: the oldest go', () async {
    final StoredChartPrintRepository r = StoredChartPrintRepository(
      InMemoryKeyValueStore(),
    );
    await r.load();
    for (int i = 0; i < 5; i++) {
      await r.add(_print('${i}00000000000', fixtureSetId, i));
    }
    expect(r.manifests.map((ChartManifest m) => m.id), <String>[
      '400000000000',
      '300000000000',
      '200000000000',
    ]);
    for (int i = 0; i < 12; i++) {
      await r.add(
        _print(
          '${i.toRadixString(16)}10000000000'.substring(0, 12),
          's0000000${i % 9 + 1}',
          100 + i,
        ),
      );
    }
    expect(r.manifests.length, lessThanOrEqualTo(10));
  });

  test('prints of sets that are gone are dropped', () async {
    final StoredChartPrintRepository r = StoredChartPrintRepository(
      InMemoryKeyValueStore(),
    );
    await r.load();
    await r.add(_print('aaaaaaaaaaaa', fixtureSetId, 1));
    await r.add(_print('bbbbbbbbbbbb', otherSetId, 2));
    await r.prune(<String>{otherSetId});
    expect(r.manifests.single.id, 'bbbbbbbbbbbb');
    await r.add(
      _print('cccccccccccc', fixtureSetId, 3),
      liveSetIds: <String>{fixtureSetId},
    );
    expect(r.manifests.single.id, 'cccccccccccc');
  });

  test('a stored value that cannot be read is ignored, one bad print does '
      'not take the others', () async {
    final InMemoryKeyValueStore store = InMemoryKeyValueStore();
    await store.setString(StoredChartPrintRepository.key, '{not json');
    final StoredChartPrintRepository damaged = StoredChartPrintRepository(
      store,
    );
    await damaged.load();
    expect(damaged.manifests, isEmpty);

    final ChartManifest good = _print('aaaaaaaaaaaa', fixtureSetId, 1);
    await store.setString(
      StoredChartPrintRepository.key,
      '{"version":1,"prints":[{"id":"x"},${_json(good)}]}',
    );
    final StoredChartPrintRepository partly = StoredChartPrintRepository(store);
    await partly.load();
    expect(partly.manifests.single.id, 'aaaaaaaaaaaa');
    await store.setString(
      StoredChartPrintRepository.key,
      '{"version":9,"prints":[${_json(good)}]}',
    );
    final StoredChartPrintRepository newer = StoredChartPrintRepository(store);
    await newer.load();
    expect(newer.manifests, isEmpty);
  });

  test('new ids are 48 bits and never one that is stored', () async {
    final StoredChartPrintRepository r = StoredChartPrintRepository(
      InMemoryKeyValueStore(),
      random: math.Random(3),
    );
    await r.load();
    final Set<String> seen = <String>{};
    for (int i = 0; i < 30; i++) {
      final String id = r.newId();
      expect(isChartManifestId(id), isTrue);
      expect(seen.add(id), isTrue);
    }
  });
}

String _json(ChartManifest m) {
  final Map<String, dynamic> j = m.toJson();
  return '{"id":"${j['id']}","setId":"${j['setId']}","createdAt":${j['createdAt']},'
      '"layoutVersion":${j['layoutVersion']},"mode":"${j['mode']}",'
      '"pages":${_pages(m)}}';
}

String _pages(ChartManifest m) =>
    '[${m.pages.map((List<ChartBoxRef> p) => '[${p.map((ChartBoxRef b) => '["${b.code}","${b.uid}"]').join(',')}]').join(',')}]';
