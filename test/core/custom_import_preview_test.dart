import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/custom_import_preview.dart';
import 'package:ink_lab/core/custom_marker_codes.dart';
import 'package:ink_lab/core/model/custom_marker.dart';

int _uidCounter = 0;

CustomMarker _marker(
  String code, {
  String name = '',
  String? hex,
  bool blender = false,
  bool ownPending = false,
}) => CustomMarker(
  uid: (_uidCounter++).toRadixString(36).padLeft(13, '0'),
  code: code,
  name: name,
  hex: hex,
  source: hex == null ? null : CustomColorSource.typed,
  blender: blender,
  ownPending: ownPending,
  updatedAtEpochMs: 1,
);

CustomMarkerSet _set(String id, String name, List<String> codes) =>
    CustomMarkerSet(id: id, name: name, codes: codes, createdAtEpochMs: 1);

CustomCatalog _catalog(
  List<CustomMarker> markers,
  List<CustomMarkerSet> sets, {
  int revision = 4,
}) => CustomCatalog(
  revision: revision,
  sets: sets,
  markers: <String, CustomMarker>{
    for (final CustomMarker m in markers) m.code: m,
  },
);

/// "Studio 48" (3572 Pink, 193 Red pending, 006 Black, BOC1 unnamed without
/// colour, W1 white) and "Mine" (X1).
CustomCatalog _studio() => _catalog(
  <CustomMarker>[
    _marker('3572', name: 'Pink', hex: 'e8a0a8'),
    _marker('193', name: 'Red', ownPending: true),
    _marker('006', name: 'Black', hex: '2b2a2c'),
    _marker('BOC1', name: 'Titian'),
    _marker('W1', name: 'White', hex: 'ffffff'),
    _marker('X1', hex: '111111'),
  ],
  <CustomMarkerSet>[
    _set('s00000001', 'Studio 48', <String>[
      '3572',
      '193',
      '006',
      'BOC1',
      'W1',
    ]),
    _set('s00000002', 'Mine', <String>['X1']),
  ],
);

const String _pasted = '''
3572 Incarnadine Pink #E8A0A8
193 Red #D8333F
006 Black #000000
006 Again
6 Six
A/B Bad
N1 New one #123456
N2
"open
BOC1
X-1 Close
0 Colorless Blender
W1 Blender #FFFFFF
''';

List<ParsedMarkerLine> _lines(String text) => parseMarkerText(text).lines;

void main() {
  group('previewCustomImport', () {
    test('every status into a new set', () {
      final CustomCatalog catalog = _studio();
      final CustomImportPreview preview = previewCustomImport(
        catalog,
        const CustomImportTarget.newSet('Studio 48'),
        _lines(_pasted),
      );
      expect(
        preview.rows.map((CustomImportRow r) => (r.code, r.status, r.reason)),
        <(String?, CustomImportStatus, CustomImportReason?)>[
          ('3572', CustomImportStatus.updatesName, null),
          ('193', CustomImportStatus.getsColor, null),
          ('006', CustomImportStatus.differentColor, null),
          ('006', CustomImportStatus.repeated, null),
          ('6', CustomImportStatus.notRead, CustomImportReason.tooClose),
          (null, CustomImportStatus.notRead, CustomImportReason.invalidCode),
          ('N1', CustomImportStatus.newMarker, null),
          ('N2', CustomImportStatus.newMarker, null),
          (null, CustomImportStatus.notRead, CustomImportReason.openQuote),
          ('BOC1', CustomImportStatus.same, null),
          ('X-1', CustomImportStatus.notRead, CustomImportReason.tooClose),
          ('0', CustomImportStatus.newMarker, null),
          ('W1', CustomImportStatus.differentColor, null),
        ],
      );
      expect(preview.rows[4].clashWith, '006');
      expect(preview.rows[5].codeProblem, CustomCodeProblem.character);
      expect(preview.rows[10].clashWith, 'X1');
      expect(preview.rows[11].hex, 'ffffff');
      expect(preview.rows[11].blender, isTrue);
      expect(preview.targetName, 'Studio 48 (2)');
      expect(preview.newCount, 3);
      expect(preview.yoursCount, 5);
      expect(preview.failedCount, 4);
      expect(preview.repeatedCount, 1);
      expect(preview.differentCount, 2);
      expect(preview.noFitCount, 0);
      expect(preview.fitCount, 8);
      expect(preview.addCount, 8);
      expect(preview.sharedWithSets, <String, int>{'s00000001': 5});
      expect(preview.offersPrefix, isTrue);
    });

    test('a prefix makes every code new; too long codes are not read', () {
      final CustomImportPreview preview = previewCustomImport(
        _studio(),
        const CustomImportTarget.newSet('Ohuhu'),
        _lines(
          '006 Black\n6 Six\nX-1 Close\nABCDEFGHIJ Ten\nABCDEFGHIJK Eleven',
        ),
        prefix: ' oh ',
      );
      expect(preview.prefix, 'OH');
      expect(
        preview.rows.map((CustomImportRow r) => (r.code, r.status, r.reason)),
        <(String?, CustomImportStatus, CustomImportReason?)>[
          ('OH006', CustomImportStatus.newMarker, null),
          ('OH6', CustomImportStatus.newMarker, null),
          ('OHX-1', CustomImportStatus.newMarker, null),
          ('OHABCDEFGHIJ', CustomImportStatus.newMarker, null),
          (
            'OHABCDEFGHIJK',
            CustomImportStatus.notRead,
            CustomImportReason.prefixTooLong,
          ),
        ],
      );
      expect(preview.sharedWithSets, isEmpty);
      expect(preview.offersPrefix, isFalse);
    });

    test('into an existing set: markers already there add nothing', () {
      final CustomImportPreview preview = previewCustomImport(
        _studio(),
        const CustomImportTarget.existing('s00000002'),
        _lines('X1 #111111\n3572\nX2 Other'),
      );
      expect(preview.targetName, 'Mine');
      expect(
        preview.rows.map((CustomImportRow r) => r.status),
        <CustomImportStatus>[
          CustomImportStatus.same,
          CustomImportStatus.same,
          CustomImportStatus.newMarker,
        ],
      );
      expect(preview.rows.map((CustomImportRow r) => r.joinsTarget), <bool>[
        false,
        true,
        true,
      ]);
      expect(preview.rows[1].otherSetIds, <String>['s00000001']);
      expect(preview.addCount, 2);
      expect(preview.sharedWithSets, <String, int>{'s00000001': 1});
    });

    test('an unknown target set is an error', () {
      expect(
        () => previewCustomImport(
          _studio(),
          const CustomImportTarget.existing('s0000000z'),
          const <ParsedMarkerLine>[],
        ),
        throwsArgumentError,
      );
    });

    group('limits name exactly what fits, in order', () {
      List<CustomMarker> many(String prefix, int n) => <CustomMarker>[
        for (int i = 0; i < n; i++) _marker('$prefix$i', hex: '101010'),
      ];
      List<String> codes(String prefix, int from, int n) => <String>[
        for (int i = from; i < from + n; i++) '$prefix$i',
      ];

      test('500 markers per set', () {
        final CustomCatalog catalog = _catalog(
          many('M', 499),
          <CustomMarkerSet>[_set('s00000001', 'Full', codes('M', 0, 499))],
        );
        final CustomImportPreview preview = previewCustomImport(
          catalog,
          const CustomImportTarget.existing('s00000001'),
          _lines('A1\nA2\nM3 Renamed\nA3'),
        );
        expect(
          preview.rows.map((CustomImportRow r) => r.status),
          <CustomImportStatus>[
            CustomImportStatus.newMarker,
            CustomImportStatus.noFit,
            CustomImportStatus.updatesName,
            CustomImportStatus.noFit,
          ],
        );
        expect(preview.fitCount, 2);
        expect(preview.noFitCount, 2);
      });

      test('2,000 markers', () {
        final CustomCatalog catalog = _catalog(
          many('M', 1999),
          <CustomMarkerSet>[
            for (int s = 0; s < 4; s++)
              _set(
                's0000000$s',
                'S$s',
                codes('M', s * 500, s == 3 ? 499 : 500),
              ),
          ],
        );
        final CustomImportPreview preview = previewCustomImport(
          catalog,
          const CustomImportTarget.newSet('New'),
          _lines('A1\nA2\nM7'),
        );
        expect(
          preview.rows.map((CustomImportRow r) => r.status),
          <CustomImportStatus>[
            CustomImportStatus.newMarker,
            CustomImportStatus.noFit,
            CustomImportStatus.same,
          ],
        );
      });

      test('5,000 memberships', () {
        final CustomCatalog catalog = _catalog(
          many('M', 2000),
          <CustomMarkerSet>[
            for (int s = 0; s < 4; s++)
              _set('s0000000$s', 'S$s', codes('M', s * 500, 500)),
            for (int s = 4; s < 10; s++)
              _set('s0000000$s', 'S$s', codes('M', 0, 500)),
          ],
        );
        expect(catalog.membershipCount, 5000);
        final CustomImportPreview preview = previewCustomImport(
          catalog,
          const CustomImportTarget.newSet('New'),
          _lines('M1999'),
        );
        expect(preview.rows.single.status, CustomImportStatus.noFit);
      });

      test('50 sets', () {
        final CustomCatalog catalog = _catalog(
          const <CustomMarker>[],
          <CustomMarkerSet>[
            for (int s = 0; s < customMaxSets; s++)
              _set(
                's000000${s.toString().padLeft(2, '0')}',
                'S$s',
                const <String>[],
              ),
          ],
        );
        final CustomImportPreview preview = previewCustomImport(
          catalog,
          const CustomImportTarget.newSet('One more'),
          _lines('A1'),
        );
        expect(preview.setLimitReached, isTrue);
        expect(preview.rows.single.status, CustomImportStatus.noFit);
      });
    });
  });

  group('applyCustomImport', () {
    CustomImportResult apply(
      CustomImportPreview preview,
      CustomCatalog catalog, {
      bool useShared = false,
    }) => applyCustomImport(
      catalog,
      preview,
      useSharedColors: useShared,
      nowEpochMs: 99,
      ids: CustomIdSource(math.Random(3)),
    );

    test('keeps your colours, fills the empty ones, owns what it should', () {
      final CustomCatalog catalog = _studio();
      final CustomImportPreview preview = previewCustomImport(
        catalog,
        const CustomImportTarget.newSet('Studio 48'),
        _lines(_pasted),
      );
      final CustomImportResult result = apply(preview, catalog);
      final CustomCatalog next = result.catalog;
      expect(next.revision, catalog.revision + 1);
      final CustomMarkerSet set = next.setById(result.targetSetId)!;
      expect(set.name, 'Studio 48 (2)');
      expect(set.codes, <String>[
        '3572',
        '193',
        '006',
        'N1',
        'N2',
        'BOC1',
        '0',
        'W1',
      ]);
      expect(result.addedCodes, set.codes);
      expect(result.createdCodes, <String>['N1', 'N2', '0']);
      expect(result.ownershipToAdd, <String>['193', 'N1', '0']);

      expect(next.markers['3572']!.name, 'Incarnadine Pink');
      expect(next.markers['3572']!.hex, 'e8a0a8');
      expect(next.markers['193']!.hex, 'd8333f');
      expect(next.markers['193']!.source, CustomColorSource.imported);
      expect(next.markers['193']!.ownPending, isFalse);
      expect(next.markers['006']!.hex, '2b2a2c', reason: 'yours by default');
      expect(next.markers['W1']!.blender, isFalse);
      expect(next.markers['W1']!.name, 'White', reason: 'kept with yours');
      expect(
        next.markers['BOC1']!.name,
        'Titian',
        reason: 'blank never clears',
      );
      expect(next.markers['N2']!.ownPending, isTrue);
      expect(next.markers['N2']!.hex, isNull);
      expect(next.markers['0']!.blender, isTrue);
      expect(next.markers['0']!.hex, 'ffffff');
      expect(isCustomMarkerUid(next.markers['N1']!.uid), isTrue);
      expect(next.markers['3572']!.uid, catalog.markers['3572']!.uid);
      expect(result.previous.keys, unorderedEquals(<String>['3572', '193']));
      expect(result.previous['193'], catalog.markers['193']);
    });

    test('the shared colours replace yours when asked', () {
      final CustomCatalog catalog = _studio();
      final CustomImportPreview preview = previewCustomImport(
        catalog,
        const CustomImportTarget.newSet('S'),
        _lines(_pasted),
      );
      final CustomCatalog next = apply(
        preview,
        catalog,
        useShared: true,
      ).catalog;
      expect(next.markers['006']!.hex, '000000');
      expect(next.markers['006']!.source, CustomColorSource.imported);
      expect(next.markers['W1']!.blender, isTrue);
      expect(next.markers['W1']!.name, 'Blender');
    });

    test('ownNew only touches new markers', () {
      final CustomCatalog catalog = _studio();
      final CustomImportPreview preview = previewCustomImport(
        catalog,
        const CustomImportTarget.newSet('S'),
        _lines(_pasted),
        ownNew: false,
      );
      final CustomImportResult result = apply(preview, catalog);
      expect(result.ownershipToAdd, <String>['193']);
      expect(result.catalog.markers['N2']!.ownPending, isFalse);
    });

    test('into an existing set, appended in order', () {
      final CustomCatalog catalog = _studio();
      final CustomImportPreview preview = previewCustomImport(
        catalog,
        const CustomImportTarget.existing('s00000002'),
        _lines('X1\n3572\nX2 Other'),
      );
      final CustomImportResult result = apply(preview, catalog);
      expect(result.targetSetId, 's00000002');
      expect(result.catalog.setById('s00000002')!.codes, <String>[
        'X1',
        '3572',
        'X2',
      ]);
      expect(result.addedCodes, <String>['3572', 'X2']);
      expect(result.catalog.sets, hasLength(2));
    });

    test('refuses a catalogue that changed since the preview', () {
      final CustomCatalog catalog = _studio();
      final CustomImportPreview preview = previewCustomImport(
        catalog,
        const CustomImportTarget.newSet('S'),
        _lines('A1'),
      );
      expect(
        () => apply(preview, catalog.copyWith(revision: 5)),
        throwsStateError,
      );
    });
  });

  test('freeCustomSetName adds a number and stays within 40 scalars', () {
    final String long = 'é' * 40;
    final CustomCatalog catalog = _catalog(
      const <CustomMarker>[],
      <CustomMarkerSet>[
        _set('s00000001', 'Ohuhu', const <String>[]),
        _set('s00000002', 'Ohuhu (2)', const <String>[]),
        _set('s00000003', long, const <String>[]),
      ],
    );
    expect(freeCustomSetName(catalog, ' Ohuhu '), 'Ohuhu (3)');
    expect(freeCustomSetName(catalog, 'Copic'), 'Copic');
    final String renamed = freeCustomSetName(catalog, long);
    expect(scalarLength(renamed), 40);
    expect(renamed.endsWith(' (2)'), isTrue);
  });
}
