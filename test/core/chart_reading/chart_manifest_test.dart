import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/chart_manifest.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';

import 'chart_fixtures.dart';

/// Replays [values] for `nextInt`, then falls back to a seeded source.
final class _ScriptedRandom implements math.Random {
  _ScriptedRandom(this.values);

  final List<int> values;
  int _next = 0;
  final math.Random _rest = math.Random(1);

  @override
  int nextInt(int max) =>
      _next < values.length ? values[_next++] % max : _rest.nextInt(max);

  @override
  bool nextBool() => _rest.nextBool();

  @override
  double nextDouble() => _rest.nextDouble();
}

ChartManifest _manifest(String id, String setId, int createdAt) =>
    ChartManifest.print(
      id: id,
      setId: setId,
      createdAtEpochMs: createdAt,
      mode: ChartPrintMode.withoutColour,
      entries: fixtureEntries().take(3).toList(),
    );

void main() {
  test('print paginates the entries, 36 per page, bound to uids', () {
    expect(fixtureManifest.pageCount, 2);
    expect(fixtureManifest.pages[0], hasLength(36));
    expect(fixtureManifest.pages[1], hasLength(4));
    expect(
      fixtureManifest.pages[1].first,
      ChartBoxRef(code: 'C37', uid: fixtureUid(36)),
    );
    expect(fixtureManifest.layoutVersion, readableChartLayoutVersion);
  });

  test('JSON round trip keeps every field', () {
    final String text = jsonEncode(fixtureManifest.toJson());
    final ChartManifest back = ChartManifest.fromJson(
      jsonDecode(text) as Map<String, dynamic>,
    );
    expect(back, fixtureManifest);
    expect(back.pages[0][5], fixtureManifest.pages[0][5]);
    expect(back.mode, ChartPrintMode.all);
    expect(back.toJson()['pages'], isA<List<dynamic>>());
    final List<dynamic> pages = back.toJson()['pages'] as List<dynamic>;
    expect((pages.first as List<dynamic>).first, <String>['C1', fixtureUid(0)]);
  });

  test('pages are immutable', () {
    expect(
      () => fixtureManifest.pages[0].add(
        const ChartBoxRef(code: 'X', uid: 'xxxxxxxxxxxxx'),
      ),
      throwsUnsupportedError,
    );
  });

  test('invalid manifests are refused', () {
    Map<String, dynamic> json() =>
        jsonDecode(jsonEncode(fixtureManifest.toJson()))
            as Map<String, dynamic>;
    void refuse(void Function(Map<String, dynamic>) change) {
      final Map<String, dynamic> broken = json();
      change(broken);
      expect(
        () => ChartManifest.fromJson(broken),
        throwsA(isA<ChartManifestException>()),
      );
    }

    refuse((j) => j['id'] = 'A1B2C3D4E5F6');
    refuse((j) => j['id'] = 'a1b2c3d4e5');
    refuse((j) => j['setId'] = 'nope');
    refuse((j) => j['layoutVersion'] = 2);
    refuse((j) => j['mode'] = 'some');
    refuse((j) => j['pages'] = <dynamic>[]);
    refuse((j) => j.remove('createdAt'));
    refuse((j) => (j['pages'] as List<dynamic>)[0] = <dynamic>[]);
    refuse(
      (j) => ((j['pages'] as List<dynamic>)[0] as List<dynamic>).removeLast(),
    );
    refuse(
      (j) => ((j['pages'] as List<dynamic>)[1] as List<dynamic>)[0] = <dynamic>[
        'C37',
      ],
    );
    refuse(
      (j) => ((j['pages'] as List<dynamic>)[1] as List<dynamic>)[0] = <dynamic>[
        'C37',
        'BAD',
      ],
    );
    refuse(
      (j) => ((j['pages'] as List<dynamic>)[1] as List<dynamic>)[1] = <dynamic>[
        'C38',
        fixtureUid(0),
      ],
    );
    refuse(
      (j) => ((j['pages'] as List<dynamic>)[1] as List<dynamic>)[0] = <dynamic>[
        '',
        fixtureUid(36),
      ],
    );
  });

  test('at most 32 pages, at least one box', () {
    final List<ReadableChartEntry> many = <ReadableChartEntry>[
      for (int i = 0; i < 32 * 36 + 1; i++)
        ReadableChartEntry(code: 'C$i', name: '', uid: fixtureUid(i)),
    ];
    expect(
      () => ChartManifest.print(
        id: '000000000001',
        setId: fixtureSetId,
        createdAtEpochMs: 1,
        mode: ChartPrintMode.all,
        entries: many,
      ),
      throwsA(isA<ChartManifestException>()),
    );
    expect(
      ChartManifest.print(
        id: '000000000001',
        setId: fixtureSetId,
        createdAtEpochMs: 1,
        mode: ChartPrintMode.all,
        entries: many.sublist(0, 32 * 36),
      ).pageCount,
      32,
    );
    expect(
      () => ChartManifest.print(
        id: '000000000001',
        setId: fixtureSetId,
        createdAtEpochMs: 1,
        mode: ChartPrintMode.all,
        entries: const <ReadableChartEntry>[],
      ),
      throwsA(isA<ChartManifestException>()),
    );
  });

  test('new ids are 12 hex digits and never collide with stored ones', () {
    // The first draw (all 0s) and the second (all 1s) are taken.
    final _ScriptedRandom random = _ScriptedRandom(<int>[
      ...List<int>.filled(12, 0),
      ...List<int>.filled(12, 1),
      ...List<int>.filled(12, 15),
    ]);
    final String id = newChartManifestId(random, <String>[
      '000000000000',
      '111111111111',
    ]);
    expect(id, 'ffffffffffff');
    expect(isChartManifestId(id), isTrue);
    final math.Random seeded = math.Random(3);
    final Set<String> ids = <String>{};
    for (int i = 0; i < 1000; i++) {
      final String next = newChartManifestId(seeded, ids);
      expect(isChartManifestId(next), isTrue);
      expect(ids.add(next), isTrue);
    }
  });

  test('kept: newest 3 per set, 10 in all, live sets only, no repeats', () {
    final List<ChartManifest> all = <ChartManifest>[
      for (int i = 0; i < 5; i++)
        _manifest('a0000000000$i', fixtureSetId, 100 + i),
      for (int i = 0; i < 5; i++)
        _manifest('b0000000000$i', otherSetId, 200 + i),
      for (int i = 0; i < 4; i++)
        _manifest('c0000000000$i', 's00000003', 300 + i),
      for (int i = 0; i < 4; i++)
        _manifest('d0000000000$i', 's00000004', 400 + i),
    ];
    final List<ChartManifest> kept = keepChartManifests(all);
    expect(kept, hasLength(10));
    expect(kept.map((m) => m.id).take(3), <String>[
      'd00000000003',
      'd00000000002',
      'd00000000001',
    ]);
    for (final String set in <String>[fixtureSetId, otherSetId]) {
      expect(kept.where((m) => m.setId == set).length, lessThanOrEqualTo(3));
    }
    expect(kept.any((m) => m.id == 'a00000000000'), isFalse);

    final List<ChartManifest> live = keepChartManifests(
      all,
      liveSetIds: <String>{fixtureSetId},
    );
    expect(live.map((m) => m.id), <String>[
      'a00000000004',
      'a00000000003',
      'a00000000002',
    ]);

    // Equal dates: the later one in the list is newer. A repeated id is
    // kept once.
    final ChartManifest first = _manifest('e00000000000', fixtureSetId, 5);
    final ChartManifest second = _manifest('e00000000001', fixtureSetId, 5);
    expect(
      keepChartManifests(<ChartManifest>[first, second, first])
          .map((m) => m.id),
      <String>['e00000000000', 'e00000000001'],
    );
  });

  test('printed codes must be canonical and distinct by identity (S3)', () {
    ChartManifest withCodes(List<String> codes) => ChartManifest(
      id: '000000000002',
      setId: fixtureSetId,
      createdAtEpochMs: 1,
      mode: ChartPrintMode.all,
      pages: <List<ChartBoxRef>>[
        <ChartBoxRef>[
          for (int i = 0; i < codes.length; i++)
            ChartBoxRef(code: codes[i], uid: fixtureUid(i)),
        ],
      ],
    );
    expect(withCodes(<String>['B.O.C', '006', 'A-1']).pageCount, 1);
    for (final List<String> bad in <List<String>>[
      <String>['b.o.c'],
      <String>['A B'],
      <String>['.A'],
      <String>['ABCDEFGHIJKLM'],
      <String>['006', '6'],
      <String>['A-1', 'A1'],
      <String>['C1', 'C1'],
    ]) {
      expect(
        () => withCodes(bad),
        throwsA(isA<ChartManifestException>()),
        reason: '$bad',
      );
    }
  });
}
