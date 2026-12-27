import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/core/models.dart';

CustomMarker _marker(
  String code, {
  String? uid,
  String name = '',
  String? hex,
  CustomColorSource? source,
  bool blender = false,
  bool ownPending = false,
}) => CustomMarker(
  uid: uid ?? code.toLowerCase().padRight(13, 'x').substring(0, 13),
  code: code,
  name: name,
  hex: hex,
  source: source ?? (hex == null ? null : CustomColorSource.typed),
  blender: blender,
  ownPending: ownPending,
  updatedAtEpochMs: 1,
);

CustomMarkerSet _set(String id, List<String> codes, {String name = 'Set'}) =>
    CustomMarkerSet(id: id, name: name, codes: codes, createdAtEpochMs: 1);

CustomCatalog _catalog(
  List<CustomMarker> markers,
  List<CustomMarkerSet> sets,
) => CustomCatalog(
  revision: 1,
  sets: sets,
  markers: <String, CustomMarker>{for (final m in markers) m.code: m},
);

/// The example document of spec §5.3.
const String _specDocument = '''
{
  "version": 1,
  "sets": [
    { "id": "s4k2p9x1a", "name": "Ohuhu Amazon 80", "createdAt": 1765900000000,
      "codes": ["3572", "193", "B.O.C", "006", "0"] }
  ],
  "markers": [
    { "uid": "k2m9x0a1b2c3d", "code": "0", "name": "Colorless Blender",
      "hex": "ffffff", "source": "typed", "blender": true,
      "updatedAt": 1765900500000 },
    { "uid": "p8q7r6s5t4u3v", "code": "006", "name": "Black", "hex": "2b2a2c",
      "source": "chart", "updatedAt": 1765900500000 },
    { "uid": "a1b2c3d4e5f6g", "code": "193", "name": "Red", "ownPending": true,
      "updatedAt": 1765900000000 },
    { "uid": "z9y8x7w6v5u4t", "code": "3572", "name": "Incarnadine Pink",
      "hex": "e8a0a8", "source": "photo", "updatedAt": 1765900400000 },
    { "uid": "m1n2o3p4q5r6s", "code": "B.O.C", "name": "Titian",
      "ownPending": true, "updatedAt": 1765900000000 }
  ]
}
''';

void main() {
  test('the feature flag is on (1.8.0)', () {
    expect(customMarkersEnabled, isTrue);
    expect(customColorId('B.O.C'), 'custom:B.O.C');
  });

  group('CustomCatalog JSON', () {
    test('reads the spec document and writes the same bytes again', () {
      final CustomCatalog catalog = CustomCatalog.fromJson(
        jsonDecode(_specDocument) as Map<String, dynamic>,
        revision: 3,
      );
      expect(catalog.revision, 3);
      expect(catalog.sets.single.codes, <String>[
        '3572',
        '193',
        'B.O.C',
        '006',
        '0',
      ]);
      expect(catalog.markers['0']!.blender, isTrue);
      expect(catalog.markers['193']!.ownPending, isTrue);
      expect(catalog.markers['006']!.source, CustomColorSource.chart);

      final String once = jsonEncode(catalog.toJson());
      final String twice = jsonEncode(
        CustomCatalog.fromJson(jsonDecode(once) as Map<String, dynamic>)
            .toJson(),
      );
      expect(twice, once);
      expect(
        jsonDecode(once),
        jsonDecode(_specDocument),
        reason: 'markers sorted by code, optional keys only when set',
      );
    });

    test('refuses other versions and wrong types, naming the field', () {
      Map<String, dynamic> doc() =>
          jsonDecode(_specDocument) as Map<String, dynamic>;
      CustomCatalogException refusal(Map<String, dynamic> json) {
        try {
          CustomCatalog.fromJson(json);
        } on CustomCatalogException catch (e) {
          return e;
        }
        fail('accepted');
      }

      expect(refusal(doc()..['version'] = 2).field, 'version');
      expect(refusal(doc()..remove('version')).field, 'version');
      final Map<String, dynamic> badHex = doc();
      ((badHex['markers'] as List<dynamic>)[1] as Map<String, dynamic>)['hex'] =
          12;
      expect(refusal(badHex).field, 'markers[1].hex');
      final Map<String, dynamic> badSource = doc();
      ((badSource['markers'] as List<dynamic>)[1]
              as Map<String, dynamic>)['source'] =
          'scanner';
      expect(refusal(badSource).field, 'markers[1].source');
      final Map<String, dynamic> noUid = doc();
      ((noUid['markers'] as List<dynamic>)[0] as Map<String, dynamic>).remove(
        'uid',
      );
      expect(refusal(noUid).field, 'markers[0].uid');
      final Map<String, dynamic> twice = doc();
      (twice['markers'] as List<dynamic>).add(
        (twice['markers'] as List<dynamic>).first,
      );
      expect(refusal(twice).field, 'markers[5].code');
    });
  });

  group('CustomCatalog invariants', () {
    final CustomMarkerSet one = _set('s00000001', <String>['A1']);

    void refused(CustomCatalog Function() build, String field) {
      expect(
        build,
        throwsA(
          isA<CustomCatalogException>().having(
            (CustomCatalogException e) => e.field,
            'field',
            field,
          ),
        ),
      );
    }

    test('an empty catalogue is valid', () {
      expect(CustomCatalog.empty.isEmpty, isTrue);
      expect(CustomCatalog.empty.toMarkerColors(), isEmpty);
    });

    test('a set may be empty, a marker must be in a set', () {
      expect(
        _catalog(const <CustomMarker>[], <CustomMarkerSet>[
          _set('s00000001', const <String>[]),
        ]).sets,
        hasLength(1),
      );
      refused(
        () => _catalog(
          <CustomMarker>[_marker('A1')],
          <CustomMarkerSet>[_set('s00000001', const <String>[])],
        ),
        'markers.A1',
      );
    });

    test('every rule of a marker', () {
      refused(
        () => _catalog(
          <CustomMarker>[_marker('a1')],
          <CustomMarkerSet>[
            _set('s00000001', <String>['a1']),
          ],
        ),
        'markers.a1.code',
      );
      refused(
        () => _catalog(
          <CustomMarker>[_marker('A1', uid: 'short')],
          <CustomMarkerSet>[one],
        ),
        'markers.A1.uid',
      );
      refused(
        () => _catalog(
          <CustomMarker>[
            _marker('A1', uid: 'aaaaaaaaaaaaa'),
            _marker('B1', uid: 'aaaaaaaaaaaaa'),
          ],
          <CustomMarkerSet>[
            _set('s00000001', <String>['A1', 'B1']),
          ],
        ),
        'markers.B1.uid',
      );
      refused(
        () => _catalog(
          <CustomMarker>[_marker('A1', name: 'a\nb')],
          <CustomMarkerSet>[one],
        ),
        'markers.A1.name',
      );
      refused(
        () => _catalog(
          <CustomMarker>[_marker('A1', hex: 'E8A0A8')],
          <CustomMarkerSet>[one],
        ),
        'markers.A1.hex',
      );
      refused(
        () => _catalog(
          <CustomMarker>[
            CustomMarker(
              uid: 'aaaaaaaaaaaaa',
              code: 'A1',
              hex: 'e8a0a8',
              updatedAtEpochMs: 1,
            ),
          ],
          <CustomMarkerSet>[one],
        ),
        'markers.A1.source',
      );
      refused(
        () => _catalog(
          <CustomMarker>[_marker('A1', hex: 'fefefe', blender: true)],
          <CustomMarkerSet>[one],
        ),
        'markers.A1.blender',
      );
      refused(
        () => _catalog(
          <CustomMarker>[_marker('A1', hex: 'e8a0a8', ownPending: true)],
          <CustomMarkerSet>[one],
        ),
        'markers.A1.ownPending',
      );
    });

    test('codes unique by identity key', () {
      refused(
        () => _catalog(
          <CustomMarker>[_marker('006'), _marker('6')],
          <CustomMarkerSet>[
            _set('s00000001', <String>['006', '6']),
          ],
        ),
        'markers.6.code',
      );
      refused(
        () => CustomCatalog(
          revision: 0,
          sets: <CustomMarkerSet>[one],
          markers: <String, CustomMarker>{'B1': _marker('A1')},
        ),
        'markers.B1.code',
      );
    });

    test('every rule of a set', () {
      refused(
        () => _catalog(
          <CustomMarker>[_marker('A1')],
          <CustomMarkerSet>[
            _set('x00000001', <String>['A1']),
          ],
        ),
        'sets[0].id',
      );
      refused(
        () => _catalog(
          <CustomMarker>[_marker('A1')],
          <CustomMarkerSet>[one, _set('s00000001', const <String>[])],
        ),
        'sets[1].id',
      );
      refused(
        () => _catalog(
          <CustomMarker>[_marker('A1')],
          <CustomMarkerSet>[
            _set('s00000001', <String>['A1'], name: ' '),
          ],
        ),
        'sets[0].name',
      );
      refused(
        () => _catalog(
          <CustomMarker>[_marker('A1')],
          <CustomMarkerSet>[
            _set('s00000001', <String>['A1', 'A1']),
          ],
        ),
        'sets[0].codes',
      );
      refused(
        () => _catalog(
          <CustomMarker>[_marker('A1')],
          <CustomMarkerSet>[
            _set('s00000001', <String>['A1', 'B1']),
          ],
        ),
        'sets[0].codes',
      );
    });

    test('limits: sets, markers per set, markers, memberships', () {
      final CustomIdSource ids = CustomIdSource(math.Random(1));
      List<CustomMarker> markers(int n) => <CustomMarker>[
        for (int i = 0; i < n; i++) _marker('M$i', uid: ids.markerUid()),
      ];
      List<String> codes(int from, int n) => <String>[
        for (int i = from; i < from + n; i++) 'M$i',
      ];

      refused(
        () => _catalog(const <CustomMarker>[], <CustomMarkerSet>[
          for (int i = 0; i < 51; i++) _set(ids.setId(), const <String>[]),
        ]),
        'sets',
      );
      refused(
        () => _catalog(markers(501), <CustomMarkerSet>[
          _set('s00000001', codes(0, 501)),
        ]),
        'sets[0].codes',
      );
      refused(
        () => _catalog(markers(2001), <CustomMarkerSet>[
          for (int s = 0; s < 5; s++)
            _set('s0000000$s', codes(s * 400, s == 4 ? 401 : 400)),
        ]),
        'markers',
      );
      // 2,000 markers in 11 sets: 5,500 memberships.
      final List<CustomMarker> all = markers(2000);
      refused(
        () => _catalog(all, <CustomMarkerSet>[
          for (int s = 0; s < 4; s++) _set('s0000000$s', codes(s * 500, 500)),
          for (int s = 4; s < 11; s++)
            _set('s00000${s.toString().padLeft(3, '0')}', codes(0, 500)),
        ]),
        'sets',
      );
      expect(
        _catalog(all, <CustomMarkerSet>[
          for (int s = 0; s < 4; s++) _set('s0000000$s', codes(s * 500, 500)),
          for (int s = 4; s < 10; s++)
            _set('s00000${s.toString().padLeft(3, '0')}', codes(0, 500)),
        ]).membershipCount,
        5000,
      );
    });
  });

  group('toMarkerColors', () {
    final CustomCatalog catalog = _catalog(
      <CustomMarker>[
        _marker('3572', name: 'Incarnadine Pink', hex: 'e8a0a8'),
        _marker('193', ownPending: true),
        _marker('0', name: 'Colorless Blender', hex: 'ffffff', blender: true),
        _marker('X1', hex: '102030'),
      ],
      <CustomMarkerSet>[
        _set('s00000001', <String>['3572', '193', '0']),
        _set('s00000002', <String>['X1', '3572']),
      ],
    );

    test('coloured markers only, in set order, with their sets as lines', () {
      final List<MarkerColor> colors = catalog.toMarkerColors();
      expect(colors.map((MarkerColor c) => c.newCode), <String>[
        '3572',
        '0',
        'X1',
      ]);
      final MarkerColor pink = colors.first;
      expect(pink.brandId, customBrandId);
      expect(pink.colorId, 'custom:3572');
      expect(pink.oldCode, '3572');
      expect(pink.newName, 'Incarnadine Pink');
      expect(pink.catalogHex, isNull);
      expect(pink.sets, isEmpty);
      expect(pink.lines, <String>['s00000001', 's00000002']);
      expect(pink.blender, isFalse);
      expect(colors[1].blender, isTrue);
      expect(colors[2].newName, 'X1', reason: 'an empty name shows the code');
    });

    test('one list per snapshot; a new snapshot gives new objects', () {
      expect(
        identical(catalog.toMarkerColors(), catalog.toMarkerColors()),
        isTrue,
      );
      final CustomCatalog next = catalog.copyWith(revision: 2);
      expect(
        identical(next.toMarkerColors(), catalog.toMarkerColors()),
        isFalse,
      );
      expect(next.toMarkerColors(), catalog.toMarkerColors());
      expect(
        () => catalog.sets.add(_set('s00000009', const <String>[])),
        throwsUnsupportedError,
      );
      expect(() => catalog.markers.clear(), throwsUnsupportedError);
    });

    test('lookups', () {
      expect(catalog.setById('s00000002')!.codes, <String>['X1', '3572']);
      expect(catalog.setById('s00000009'), isNull);
      expect(
        catalog.setsHolding('3572').map((CustomMarkerSet s) => s.id),
        <String>['s00000001', 's00000002'],
      );
      // The blender '0' stores white, and is not a colour: it stays in the
      // catalogue and leaves the count.
      expect(catalog.coloredCount, 2);
      final CustomMarker blender = catalog.markers['0']!;
      expect(blender.hasColor, isTrue);
      expect(blender.isPigment, isFalse);
      expect(CustomMarker.fromJson(blender.toJson()).isPigment, isFalse);
      expect(catalog.toMarkerColors().map((c) => c.newCode), contains('0'));
      expect(catalog.membershipCount, 5);
      expect(catalog.clash('3572')!.code, '3572');
      expect(catalog.clash('X-1')!.code, 'X1');
      expect(catalog.clash('Z9'), isNull);
    });
  });

  group('ids', () {
    test('uids and set ids have their shape and avoid taken ones', () {
      final CustomIdSource ids = CustomIdSource(math.Random(7));
      final String uid = ids.markerUid();
      expect(isCustomMarkerUid(uid), isTrue);
      expect(isCustomSetId(ids.setId()), isTrue);
      expect(isCustomMarkerUid('ABCDEFGHIJKLM'), isFalse);
      expect(isCustomSetId('s1234567'), isFalse);
      final CustomIdSource same = CustomIdSource(math.Random(7));
      expect(same.markerUid(<String>{uid}), isNot(uid));
    });
  });

  group('colour and ownership intent', () {
    test('a pending marker takes ownership with its first colour', () {
      final CustomColoring colored = colorCustomMarker(
        _marker('193', name: 'Red', ownPending: true),
        '#D8333F',
        CustomColorSource.chart,
        atEpochMs: 9,
      );
      expect(colored.takesOwnership, isTrue);
      expect(colored.marker.hex, 'd8333f');
      expect(colored.marker.source, CustomColorSource.chart);
      expect(colored.marker.ownPending, isFalse);
      expect(colored.marker.uid, '193xxxxxxxxxx');
      expect(colored.marker.name, 'Red');
      expect(colored.marker.updatedAtEpochMs, 9);
    });

    test('an explicit untick is never undone by a colour change', () {
      final CustomColoring colored = colorCustomMarker(
        _marker('193', hex: '111111'),
        '222222',
        CustomColorSource.photo,
        atEpochMs: 9,
      );
      expect(colored.takesOwnership, isFalse);
      expect(colored.marker.ownPending, isFalse);
    });

    test('blenders stay white', () {
      final CustomMarker blender = _marker('0', hex: 'ffffff', blender: true);
      expect(
        colorCustomMarker(
          blender,
          'ffffff',
          CustomColorSource.typed,
          atEpochMs: 1,
        ).marker.blender,
        isTrue,
      );
      expect(
        colorCustomMarker(
          blender,
          '123456',
          CustomColorSource.typed,
          atEpochMs: 1,
        ).marker.blender,
        isFalse,
      );
      expect(
        () => colorCustomMarker(
          blender,
          '123456',
          CustomColorSource.typed,
          blender: true,
          atEpochMs: 1,
        ),
        throwsArgumentError,
      );
      expect(
        () => colorCustomMarker(
          blender,
          'fff',
          CustomColorSource.typed,
          atEpochMs: 1,
        ),
        throwsArgumentError,
      );
    });

    test('taking the colour away keeps the ownership as an intent', () {
      final CustomUncoloring owned = uncolorCustomMarker(
        _marker('193', hex: '111111'),
        owned: true,
        atEpochMs: 2,
      );
      expect(owned.releasesOwnership, isTrue);
      expect(owned.marker.hex, isNull);
      expect(owned.marker.source, isNull);
      expect(owned.marker.ownPending, isTrue);
      final CustomUncoloring unticked = uncolorCustomMarker(
        _marker('0', hex: 'ffffff', blender: true),
        owned: false,
        atEpochMs: 2,
      );
      expect(unticked.releasesOwnership, isFalse);
      expect(unticked.marker.ownPending, isFalse);
      expect(unticked.marker.blender, isFalse);
    });
  });

  group('value equality', () {
    test('markers and sets compare by value', () {
      expect(_marker('A1', hex: '123456'), _marker('A1', hex: '123456'));
      expect(_marker('A1', hex: '123456'), isNot(_marker('A1', hex: '123457')));
      expect(
        _set('s00000001', <String>['A1']),
        _set('s00000001', <String>['A1']),
      );
    });
  });
}
