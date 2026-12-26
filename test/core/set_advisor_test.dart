import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/blending_chain.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/natural_sort.dart';
import 'package:ink_lab/core/purchase_advisor.dart';
import 'package:ink_lab/core/set_advisor.dart';

import 'fixtures.dart';

/// Extracts a plain comparable snapshot of a [SetAdvice] for equality checks.
Map<String, Object> _snapshot(SetAdvice advice) => <String, Object>{
  'ranked': <Map<String, Object>>[
    for (final SetAdviceEntry e in advice.ranked) _entrySnapshot(e),
  ],
  'noNewColors': <Map<String, Object>>[
    for (final SetAdviceEntry e in advice.noNewColors) _entrySnapshot(e),
  ],
};

Map<String, Object> _entrySnapshot(SetAdviceEntry e) => <String, Object>{
  'set': e.set.id,
  'totalColors': e.totalColors,
  'newColors': <String>[for (final MarkerColor c in e.newColors) c.colorId],
  'ownedCount': e.ownedCount,
  'ownedShare': e.ownedShare,
  'newShare': e.newShare,
  'freshColors': e.freshColors,
  'driedCount': e.driedCount,
  'identicalSets': <String>[for (final OhuhuSet s in e.identicalSets) s.id],
};

/// A distinct vivid colour for hue [hue] (0..360).
String _hex(double hue, [double s = 1.0, double v = 0.9]) =>
    rgbToHex(hsvToRgb(hue, s, v));

void main() {
  group('synthetic cases', () {
    // Distinct hues well above DuplicateRules.threshold (0.02 OKLab).
    final MarkerColor r2 = color(
      'R2',
      _hex(0),
      sets: const <String>['classic_40', 'classic_60'],
    );
    final MarkerColor r10 = color(
      'R10',
      _hex(40),
      sets: const <String>['classic_40', 'classic_60'],
    );
    final MarkerColor g1 = color(
      'G1',
      _hex(120),
      sets: const <String>['classic_60'],
    );
    final MarkerColor b1 = color(
      'B1',
      _hex(240),
      sets: const <String>['classic_60', 'classic_80'],
    );
    final MarkerColor y1 = color(
      'Y1',
      _hex(60),
      sets: const <String>['classic_80'],
    );
    final List<MarkerColor> smallCatalog = <MarkerColor>[r10, b1, r2, y1, g1];

    test('nothing owned gives the full ranking with natural code order', () {
      final SetAdvice advice = adviseSets(
        colors: smallCatalog,
        brand: MarkerBrand.ohuhuOahu,
      );
      expect(advice.isEmpty, isFalse);
      expect(advice.noNewColors, isEmpty);
      // classic_60 has 4 colours; classic_40 and classic_80 have 2 each
      // (declaration order breaks the 2-vs-2 tie).
      expect(advice.ranked.map((SetAdviceEntry e) => e.set), <OhuhuSet>[
        OhuhuSet.classic60,
        OhuhuSet.classic40,
        OhuhuSet.classic80,
      ]);

      final SetAdviceEntry top = advice.ranked.first;
      expect(top.totalColors, 4);
      expect(top.ownedCount, 0);
      expect(top.ownedShare, 0.0);
      expect(top.newCount, 4);
      expect(top.newShare, 1.0);
      expect(top.freshColors, 4);
      expect(top.driedCount, 0);
      expect(top.hasIdenticalSets, isFalse);
      expect(top.identicalSets, isEmpty);
      // Natural code order: B1, G1, R2, R10 (R2 before R10).
      expect(top.newColors.map((MarkerColor c) => c.newCode), <String>[
        'B1',
        'G1',
        'R2',
        'R10',
      ]);

      // Returned lists are unmodifiable.
      expect(() => advice.ranked.clear(), throwsUnsupportedError);
      expect(() => advice.noNewColors.clear(), throwsUnsupportedError);
      expect(() => top.newColors.clear(), throwsUnsupportedError);
      expect(() => top.identicalSets.clear(), throwsUnsupportedError);
    });

    test('everything owned leaves ranked empty and moves covered sets', () {
      // Owning classic_60 covers classic_40 completely, while classic_80 still
      // adds Y1.
      final SetAdvice partial = adviseSets(
        colors: smallCatalog,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: const <String>{'classic_60'},
      );
      expect(partial.ranked.map((SetAdviceEntry e) => e.set), <OhuhuSet>[
        OhuhuSet.classic80,
      ]);
      expect(partial.noNewColors.map((SetAdviceEntry e) => e.set), <OhuhuSet>[
        OhuhuSet.classic40,
      ]);
      final SetAdviceEntry covered = partial.noNewColors.single;
      expect(covered.totalColors, 2);
      expect(covered.ownedCount, 2);
      expect(covered.ownedShare, 1.0);
      expect(covered.newCount, 0);
      expect(covered.newShare, 0.0);
      expect(covered.newColors, isEmpty);
      expect(covered.freshColors, 0);

      // Owning every set in the catalogue leaves nothing unowned.
      final SetAdvice allOwnedSets = adviseSets(
        colors: smallCatalog,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: const <String>{'classic_40', 'classic_60', 'classic_80'},
      );
      expect(allOwnedSets.isEmpty, isTrue);
      expect(allOwnedSets.ranked, isEmpty);
      expect(allOwnedSets.noNewColors, isEmpty);

      // Owning every marker via extras puts all sets in noNewColors.
      final SetAdvice allOwnedExtras = adviseSets(
        colors: smallCatalog,
        brand: MarkerBrand.ohuhuOahu,
        ownedMarkerCodes: const <String>{'R2', 'R10', 'G1', 'B1', 'Y1'},
      );
      expect(allOwnedExtras.ranked, isEmpty);
      expect(
        allOwnedExtras.noNewColors.map((SetAdviceEntry e) => e.set),
        <OhuhuSet>[OhuhuSet.classic40, OhuhuSet.classic60, OhuhuSet.classic80],
      );
    });

    test('extras only are treated identically to owning through a set', () {
      final SetAdvice bySet = adviseSets(
        colors: smallCatalog,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: const <String>{'classic_40'},
      );
      final SetAdvice byExtras = adviseSets(
        colors: smallCatalog,
        brand: MarkerBrand.ohuhuOahu,
        // Mix of bare legacy code, scoped code, casing, whitespace and another
        // brand's code (which must be ignored).
        ownedMarkerCodes: const <String>{
          ' r2 ',
          'ohuhu_oahu:r10',
          'decotime:G1',
        },
      );

      // Ranked results are identical.
      expect(_snapshot(byExtras)['ranked'], equals(_snapshot(bySet)['ranked']));
      // classic_40 is not in ownedSetIds, so it goes to noNewColors (not
      // ranked and not silently dropped).
      expect(byExtras.noNewColors.map((SetAdviceEntry e) => e.set), <OhuhuSet>[
        OhuhuSet.classic40,
      ]);
      expect(byExtras.noNewColors.single.ownedCount, 2);
      expect(byExtras.noNewColors.single.ownedShare, 1.0);

      // missingFrom is identical for every set, owned or not.
      for (final OhuhuSet set in <OhuhuSet>[
        OhuhuSet.classic40,
        OhuhuSet.classic60,
        OhuhuSet.classic80,
      ]) {
        expect(
          missingFrom(
            set,
            colors: smallCatalog,
            brand: MarkerBrand.ohuhuOahu,
            ownedMarkerCodes: const <String>{'R2', 'ohuhu_oahu:R10'},
          ),
          missingFrom(
            set,
            colors: smallCatalog,
            brand: MarkerBrand.ohuhuOahu,
            ownedSetIds: const <String>{'classic_40'},
          ),
        );
      }
    });

    test(
      'dried markers count as owned and driedCount is reported separately',
      () {
        // Near-duplicate of R2 (#e60000): very close in OKLab (< 0.02).
        final MarkerColor r2Twin = color(
          'R3',
          'e40404',
          sets: const <String>['classic_80'],
        );
        expect(
          deltaEOklab(hexToOklab(r2.hex), hexToOklab(r2Twin.hex)),
          lessThan(DuplicateRules.threshold),
        );
        final List<MarkerColor> catalog = <MarkerColor>[
          r2,
          r10,
          g1,
          b1,
          y1,
          r2Twin,
        ];

        final SetAdvice advice = adviseSets(
          colors: catalog,
          brand: MarkerBrand.ohuhuOahu,
          ownedSetIds: const <String>{'classic_60'},
          // R2 is owned and dried; Y1 is NOT owned so its id in driedColorIds
          // must be ignored.
          driedColorIds: <String>{r2.colorId, y1.colorId},
        );

        // classic_40 is completely covered (R2 dried still counts as owned),
        // and reports driedCount == 1 because buying it would replace R2.
        expect(advice.noNewColors.map((SetAdviceEntry e) => e.set), <OhuhuSet>[
          OhuhuSet.classic40,
        ]);
        final SetAdviceEntry covered = advice.noNewColors.single;
        expect(covered.ownedCount, 2);
        expect(covered.newColors, isEmpty);
        expect(covered.driedCount, 1);

        // classic_80 has B1 (owned), Y1 (new, fresh) and R3 (new, near-dup of
        // owned dried R2 -> NOT fresh).
        final SetAdviceEntry c80 = advice.ranked.single;
        expect(c80.set, OhuhuSet.classic80);
        expect(c80.ownedCount, 1);
        expect(c80.newColors, <MarkerColor>[r2Twin, y1]);
        expect(c80.freshColors, 1);
        expect(c80.driedCount, 0);

        // missingFrom treats dried R2 as owned (not missing).
        expect(
          missingFrom(
            OhuhuSet.classic40,
            colors: catalog,
            brand: MarkerBrand.ohuhuOahu,
            ownedSetIds: const <String>{'classic_60'},
          ),
          isEmpty,
        );
      },
    );

    test('colourless blender is never counted in totals, new, owned or fresh', () {
      final MarkerColor blenderByCode = MarkerColor(
        newCode: '0',
        newName: 'Colorless Blender',
        oldCode: '0',
        oldName: 'Colorless Blender',
        hex: 'ffffff',
        sets: const <String>['classic_40', 'classic_60', 'classic_80'],
      );
      final MarkerColor blenderByName = MarkerColor(
        newCode: 'CB',
        newName: 'Alcohol Blender',
        oldCode: 'CB',
        oldName: 'Alcohol Blender',
        hex: 'ffffff',
        sets: const <String>['classic_60'],
      );
      final MarkerColor blenderByFlag = MarkerColor(
        newCode: 'X0',
        newName: 'Clear',
        oldCode: 'X0',
        oldName: 'Clear',
        hex: 'ffffff',
        sets: const <String>['classic_60'],
        blender: true,
      );
      // Very pale colour within 0.02 OKLab of pure white (#ffffff): an owned
      // colourless blender must NOT make this colour non-fresh!
      final MarkerColor paleWhite = color(
        'W1',
        'fdfdfd',
        sets: const <String>['classic_60'],
      );
      expect(
        deltaEOklab(hexToOklab('ffffff'), hexToOklab(paleWhite.hex)),
        lessThan(DuplicateRules.threshold),
      );
      final MarkerColor red = color(
        'R1',
        _hex(0),
        sets: const <String>['classic_40', 'classic_60'],
      );

      final List<MarkerColor> catalog = <MarkerColor>[
        blenderByCode,
        blenderByName,
        blenderByFlag,
        paleWhite,
        red,
      ];

      final SetAdvice advice = adviseSets(
        colors: catalog,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: const <String>{'classic_40'},
        driedColorIds: <String>{blenderByCode.colorId},
      );

      // classic_80 had ONLY the blender -> ignored (0 real colours).
      // classic_60 has 2 real colours (R1 owned, W1 new & fresh); blenders are
      // not counted in totalColors, ownedCount, newColors or driedCount.
      expect(advice.ranked.map((SetAdviceEntry e) => e.set), <OhuhuSet>[
        OhuhuSet.classic60,
      ]);
      expect(advice.noNewColors, isEmpty);
      final SetAdviceEntry c60 = advice.ranked.single;
      expect(c60.totalColors, 2);
      expect(c60.ownedCount, 1);
      expect(c60.newColors, <MarkerColor>[paleWhite]);
      expect(c60.freshColors, 1);
      expect(c60.driedCount, 0);

      // missingFrom also omits blenders.
      expect(
        missingFrom(
          OhuhuSet.classic60,
          colors: catalog,
          brand: MarkerBrand.ohuhuOahu,
          ownedMarkerCodes: const <String>{'R1'},
        ),
        <MarkerColor>[paleWhite],
      );
    });

    test('ranking order and every tie-break level', () {
      // Owned colour: pure red.
      final MarkerColor ownedRed = color(
        'O1',
        'e00000',
        sets: const <String>[
          'classic_40',
          'classic_60',
          'classic_80',
          'classic_100',
          'classic_120',
          'classic_160',
        ],
      );
      final MarkerColor ownedRed2 = color(
        'O2',
        '0000e0',
        sets: const <String>['classic_100', 'classic_120'],
      );
      // Near-duplicates of ownedRed (OKLab < 0.02 -> new but NOT fresh).
      final MarkerColor dup1 = color(
        'D1',
        'df0202',
        sets: const <String>['classic_40', 'classic_60'],
      );
      final MarkerColor dup2 = color(
        'D2',
        'e10101',
        sets: const <String>['classic_40'],
      );
      // Fresh colours (far from ownedRed and ownedRed2).
      final MarkerColor fresh1 = color(
        'F1',
        '00cc00',
        sets: const <String>[
          'classic_40',
          'classic_60',
          'classic_80',
          'classic_100',
          'classic_120',
          'classic_160',
        ],
      );
      final MarkerColor fresh2 = color(
        'F2',
        'cccc00',
        sets: const <String>['classic_160'],
      );
      final MarkerColor fresh3 = color(
        'F3',
        '00cccc',
        sets: const <String>['classic_120'],
      );

      // Verify near-dup setup.
      expect(
        deltaEOklab(hexToOklab(ownedRed.hex), hexToOklab(dup1.hex)),
        lessThan(DuplicateRules.threshold),
      );
      expect(
        deltaEOklab(hexToOklab(ownedRed.hex), hexToOklab(dup2.hex)),
        lessThan(DuplicateRules.threshold),
      );

      // Sets when owning O1 and O2:
      // - classic_160: O1 (owned), F1, F2          -> fresh=2, new=2, share=2/3
      // - classic_120: O1, O2 (owned), F1, F3      -> fresh=2, new=2, share=2/4
      // - classic_40:  O1 (owned), F1, D1, D2      -> fresh=1, new=3, share=3/4
      // - classic_60:  O1 (owned), F1, D1          -> fresh=1, new=2, share=2/3
      // - classic_80:  O1 (owned), F1              -> fresh=1, new=1, share=1/2
      // - classic_100: O1, O2 (owned), F1          -> fresh=1, new=1, share=1/3
      final List<MarkerColor> catalog = <MarkerColor>[
        ownedRed,
        ownedRed2,
        dup1,
        dup2,
        fresh1,
        fresh2,
        fresh3,
      ];

      final SetAdvice advice = adviseSets(
        colors: catalog,
        brand: MarkerBrand.ohuhuOahu,
        ownedMarkerCodes: const <String>{'O1', 'O2'},
      );

      expect(advice.ranked.map((SetAdviceEntry e) => e.set), <OhuhuSet>[
        // fresh=2, new=2, share=2/3 (beats classic_120 on share)
        OhuhuSet.classic160,
        // fresh=2, new=2, share=2/4 (beats classic_40 on fresh)
        OhuhuSet.classic120,
        // fresh=1, new=3 (beats classic_60 on newCount)
        OhuhuSet.classic40,
        // fresh=1, new=2 (beats classic_80 on newCount)
        OhuhuSet.classic60,
        // fresh=1, new=1, share=1/2 (beats classic_100 on share)
        OhuhuSet.classic80,
        // fresh=1, new=1, share=1/3
        OhuhuSet.classic100,
      ]);

      // Final tie-break: declaration order when fresh, new and share all tie.
      final MarkerColor a = color(
        'A1',
        '00cc00',
        sets: const <String>['classic_80'],
      );
      final MarkerColor b = color(
        'B1',
        '0000cc',
        sets: const <String>['classic_40'],
      );
      final SetAdvice tie = adviseSets(
        colors: <MarkerColor>[a, b],
        brand: MarkerBrand.ohuhuOahu,
      );
      expect(tie.ranked.map((SetAdviceEntry e) => e.set), <OhuhuSet>[
        OhuhuSet.classic40,
        OhuhuSet.classic80,
      ]);
    });

    test('line filter keeps only matching sets while preserving full ownership', () {
      final MarkerColor shared = color(
        'S1',
        _hex(0),
        sets: const <String>['classic_40', 'honolulu_24', 'kaala_basic_24'],
      );
      final MarkerColor oahuOnly = color(
        'O1',
        _hex(90),
        sets: const <String>['classic_40'],
      );
      final MarkerColor honoluluOnly = color(
        'H1',
        _hex(180),
        sets: const <String>['honolulu_24'],
      );
      final MarkerColor kaalaOnly = color(
        'K1',
        _hex(270),
        sets: const <String>['kaala_basic_24'],
      );
      final List<MarkerColor> catalog = <MarkerColor>[
        shared,
        oahuOnly,
        honoluluOnly,
        kaalaOnly,
      ];

      // Owning honolulu_24 means S1 is already owned when evaluating Oahu sets!
      final SetAdvice oahu = adviseSets(
        colors: catalog,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: const <String>{'honolulu_24'},
        line: MarkerLine.oahu,
      );
      expect(oahu.ranked.map((SetAdviceEntry e) => e.set), <OhuhuSet>[
        OhuhuSet.classic40,
      ]);
      expect(oahu.ranked.single.ownedCount, 1);
      expect(oahu.ranked.single.newColors, <MarkerColor>[oahuOnly]);

      final SetAdvice honolulu = adviseSets(
        colors: catalog,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: const <String>{'honolulu_24'},
        line: MarkerLine.honolulu,
      );
      expect(honolulu.isEmpty, isTrue);

      final SetAdvice kaala = adviseSets(
        colors: catalog,
        brand: MarkerBrand.ohuhuOahu,
        line: MarkerLine.kaala,
      );
      expect(kaala.ranked.map((SetAdviceEntry e) => e.set), <OhuhuSet>[
        OhuhuSet.kaalaBasic24,
      ]);
      expect(kaala.ranked.single.newCount, 2);
    });

    test('identical editions are both kept and marked for grouping', () {
      final MarkerColor c1 = color(
        'C1',
        _hex(10),
        sets: const <String>[
          'honolulu_white_24_v1',
          'honolulu_white_24_v2',
          'classic_40',
        ],
      );
      final MarkerColor c2 = color(
        'C2',
        _hex(130),
        sets: const <String>[
          'honolulu_white_24_v1',
          'honolulu_white_24_v2',
          'classic_40',
        ],
      );
      final MarkerColor c3 = color(
        'C3',
        _hex(250),
        sets: const <String>['honolulu_24'],
      );
      // Blender only in classic_40: classic_40 still has the exact same real
      // colours as the two white_24 editions.
      final MarkerColor blender = MarkerColor(
        newCode: '0',
        newName: 'Colorless Blender',
        oldCode: '0',
        oldName: 'Colorless Blender',
        hex: 'ffffff',
        sets: const <String>['classic_40'],
      );
      final List<MarkerColor> catalog = <MarkerColor>[c1, c2, c3, blender];

      final SetAdvice all = adviseSets(
        colors: catalog,
        brand: MarkerBrand.ohuhuOahu,
      );
      final Map<OhuhuSet, SetAdviceEntry> bySet = <OhuhuSet, SetAdviceEntry>{
        for (final SetAdviceEntry e in all.ranked) e.set: e,
      };
      expect(
        bySet.keys,
        containsAll(<OhuhuSet>[
          OhuhuSet.classic40,
          OhuhuSet.honoluluWhite24V1,
          OhuhuSet.honoluluWhite24V2,
          OhuhuSet.honolulu24,
        ]),
      );
      expect(bySet[OhuhuSet.classic40]!.identicalSets, <OhuhuSet>[
        OhuhuSet.honoluluWhite24V1,
        OhuhuSet.honoluluWhite24V2,
      ]);
      expect(bySet[OhuhuSet.honoluluWhite24V1]!.identicalSets, <OhuhuSet>[
        OhuhuSet.classic40,
        OhuhuSet.honoluluWhite24V2,
      ]);
      expect(bySet[OhuhuSet.honoluluWhite24V2]!.identicalSets, <OhuhuSet>[
        OhuhuSet.classic40,
        OhuhuSet.honoluluWhite24V1,
      ]);
      expect(bySet[OhuhuSet.honolulu24]!.hasIdenticalSets, isFalse);
      expect(bySet[OhuhuSet.honolulu24]!.identicalSets, isEmpty);

      // Line filter scopes identicalSets to the sets in the filtered result.
      final SetAdvice honoluluOnly = adviseSets(
        colors: catalog,
        brand: MarkerBrand.ohuhuOahu,
        line: MarkerLine.honolulu,
      );
      final Map<OhuhuSet, SetAdviceEntry> hBySet = <OhuhuSet, SetAdviceEntry>{
        for (final SetAdviceEntry e in honoluluOnly.ranked) e.set: e,
      };
      expect(hBySet[OhuhuSet.honoluluWhite24V1]!.identicalSets, <OhuhuSet>[
        OhuhuSet.honoluluWhite24V2,
      ]);
      expect(hBySet[OhuhuSet.honoluluWhite24V2]!.identicalSets, <OhuhuSet>[
        OhuhuSet.honoluluWhite24V1,
      ]);

      // Owning one edition moves the other identical edition(s) to noNewColors
      // and updates identicalSets to only unowned editions.
      final SetAdvice oneOwned = adviseSets(
        colors: catalog,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: const <String>{'honolulu_white_24_v1'},
        line: MarkerLine.honolulu,
      );
      expect(oneOwned.noNewColors.single.set, OhuhuSet.honoluluWhite24V2);
      expect(oneOwned.noNewColors.single.identicalSets, isEmpty);
    });

    test(
      'brands without retail sets return empty advice and empty missingFrom',
      () {
        for (final MarkerBrand brand in MarkerBrand.values.where(
          (MarkerBrand b) => !b.hasRetailSets,
        )) {
          final List<MarkerColor> catalog = <MarkerColor>[
            color(
              'A1',
              _hex(0),
              brandId: brand.id,
              sets: const <String>['classic_40'],
            ),
          ];
          final SetAdvice advice = adviseSets(colors: catalog, brand: brand);
          expect(advice.isEmpty, isTrue, reason: brand.id);
          expect(advice.ranked, isEmpty, reason: brand.id);
          expect(advice.noNewColors, isEmpty, reason: brand.id);
          expect(
            missingFrom(OhuhuSet.classic40, colors: catalog, brand: brand),
            isEmpty,
            reason: brand.id,
          );
        }
      },
    );

    test('malformed hexes do not crash freshness calculation', () {
      final MarkerColor badOwned = color(
        'B1',
        'not-hex',
        sets: const <String>['classic_40'],
      );
      final MarkerColor badNew = color(
        'B2',
        'also-bad',
        sets: const <String>['classic_60'],
      );
      final MarkerColor goodNew = color(
        'G1',
        _hex(120),
        sets: const <String>['classic_60'],
      );
      final SetAdvice advice = adviseSets(
        colors: <MarkerColor>[badOwned, badNew, goodNew],
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: const <String>{'classic_40'},
      );
      expect(advice.ranked.single.newCount, 2);
      expect(advice.ranked.single.freshColors, 2);
    });

    test('shuffled input gives the exact same output', () {
      final MarkerColor tieA = color(
        '01',
        _hex(15),
        sets: const <String>['classic_60'],
      );
      final MarkerColor tieB = color(
        '1',
        _hex(195),
        sets: const <String>['classic_60'],
      );
      final List<MarkerColor> catalog = <MarkerColor>[
        ...smallCatalog,
        tieA,
        tieB,
      ];
      const Set<String> ownedSets = <String>{'classic_40'};
      const Set<String> extras = <String>{'G1'};
      final Set<String> dried = <String>{r2.colorId};

      final Map<String, Object> baseline = _snapshot(
        adviseSets(
          colors: catalog,
          brand: MarkerBrand.ohuhuOahu,
          ownedSetIds: ownedSets,
          ownedMarkerCodes: extras,
          driedColorIds: dried,
        ),
      );
      final List<String> baselineMissing = missingFrom(
        OhuhuSet.classic60,
        colors: catalog,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: ownedSets,
        ownedMarkerCodes: extras,
      ).map((MarkerColor c) => c.colorId).toList();

      for (int seed = 1; seed <= 10; seed++) {
        final math.Random rng = math.Random(seed);
        final List<MarkerColor> shuffled = <MarkerColor>[...catalog]
          ..shuffle(rng);
        final Map<String, Object> got = _snapshot(
          adviseSets(
            colors: shuffled,
            brand: MarkerBrand.ohuhuOahu,
            ownedSetIds: ownedSets,
            ownedMarkerCodes: extras,
            driedColorIds: dried,
          ),
        );
        expect(got, equals(baseline), reason: 'seed=$seed');
        expect(
          missingFrom(
            OhuhuSet.classic60,
            colors: shuffled,
            brand: MarkerBrand.ohuhuOahu,
            ownedSetIds: ownedSets,
            ownedMarkerCodes: extras,
          ).map((MarkerColor c) => c.colorId).toList(),
          equals(baselineMissing),
          reason: 'missingFrom seed=$seed',
        );
      }
    });
  });

  group('with the real catalogues', () {
    List<MarkerColor> loadBrand(MarkerBrand brand) =>
        parseColors(File(brand.assetPath).readAsStringSync(), brand: brand);

    final List<MarkerColor> ohuhu = loadBrand(MarkerBrand.ohuhuOahu);

    test(
      'nothing owned ranks every Ohuhu set without counting the blender',
      () {
        final SetAdvice advice = adviseSets(
          colors: ohuhu,
          brand: MarkerBrand.ohuhuOahu,
        );
        expect(advice.ranked, hasLength(OhuhuSet.values.length));
        expect(advice.noNewColors, isEmpty);

        for (final SetAdviceEntry entry in advice.ranked) {
          expect(
            entry.totalColors,
            entry.set.colorCount,
            reason: '${entry.set.id} should exclude the blender',
          );
          expect(entry.ownedCount, 0);
          expect(entry.ownedShare, 0.0);
          expect(entry.newCount, entry.totalColors);
          expect(entry.newShare, 1.0);
          expect(entry.freshColors, entry.totalColors);
          expect(entry.driedCount, 0);
          expect(entry.newColors.any(isColourlessBlender), isFalse);
        }

        // Largest 320-colour sets lead when nothing is owned.
        expect(advice.ranked.first.totalColors, 320);
        expect(advice.ranked.first.set, OhuhuSet.classic320);
      },
    );

    test('Oahu 160 owned: counts, freshness, ranking, covered sets and '
        'missingFrom', () {
      const Set<String> ownedSets = <String>{'classic_160'};
      final SetAdvice advice = adviseSets(
        colors: ohuhu,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: ownedSets,
      );

      final List<SetAdviceEntry> allEntries = <SetAdviceEntry>[
        ...advice.ranked,
        ...advice.noNewColors,
      ];
      // Every set except classic_160 appears once.
      expect(allEntries, hasLength(OhuhuSet.values.length - 1));
      expect(
        allEntries.any((SetAdviceEntry e) => e.set == OhuhuSet.classic160),
        isFalse,
      );

      // Smaller Oahu classic sets are subsets of 160 and land in noNewColors.
      final Set<OhuhuSet> coveredSets = advice.noNewColors
          .map((SetAdviceEntry e) => e.set)
          .toSet();
      expect(
        coveredSets,
        containsAll(<OhuhuSet>[
          OhuhuSet.classic40,
          OhuhuSet.classic60,
          OhuhuSet.classic80,
          OhuhuSet.classic100,
          OhuhuSet.classic120,
        ]),
      );

      // Verify ranking invariants across adjacent pairs.
      for (int i = 1; i < advice.ranked.length; i++) {
        final SetAdviceEntry prev = advice.ranked[i - 1];
        final SetAdviceEntry curr = advice.ranked[i];
        final bool ordered =
            prev.freshColors > curr.freshColors ||
            (prev.freshColors == curr.freshColors &&
                prev.newCount > curr.newCount) ||
            (prev.freshColors == curr.freshColors &&
                prev.newCount == curr.newCount &&
                prev.newCount * curr.totalColors >
                    curr.newCount * prev.totalColors) ||
            (prev.freshColors == curr.freshColors &&
                prev.newCount == curr.newCount &&
                prev.newCount * curr.totalColors ==
                    curr.newCount * prev.totalColors &&
                prev.set.index < curr.set.index);
        expect(
          ordered,
          isTrue,
          reason: '${prev.set.id} should rank before ${curr.set.id}',
        );
      }

      // Cross-check freshness directly against findNearDuplicates.
      final List<MarkerColor> ownedNonBlenders = ownedColors(
        colors: ohuhu,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: ownedSets,
      ).where((MarkerColor c) => !isColourlessBlender(c)).toList();

      for (final SetAdviceEntry entry in allEntries) {
        expect(entry.totalColors, entry.set.colorCount);
        expect(entry.ownedCount + entry.newCount, entry.totalColors);
        expect(entry.freshColors, inInclusiveRange(0, entry.newCount));

        final int expectedFresh = entry.newColors
            .where(
              (MarkerColor c) =>
                  findNearDuplicates(c, ownedNonBlenders).isEmpty,
            )
            .length;
        expect(
          entry.freshColors,
          expectedFresh,
          reason: 'freshColors mismatch for ${entry.set.id}',
        );

        // Natural code order and agreement with missingFrom.
        for (int i = 1; i < entry.newColors.length; i++) {
          expect(
            naturalCodeComparator(
              entry.newColors[i - 1].newCode,
              entry.newColors[i].newCode,
            ),
            lessThanOrEqualTo(0),
          );
        }
        expect(
          missingFrom(
            entry.set,
            colors: ohuhu,
            brand: MarkerBrand.ohuhuOahu,
            ownedSetIds: ownedSets,
          ),
          equals(entry.newColors),
        );
      }

      // missingFrom on an owned set itself is empty.
      expect(
        missingFrom(
          OhuhuSet.classic160,
          colors: ohuhu,
          brand: MarkerBrand.ohuhuOahu,
          ownedSetIds: ownedSets,
        ),
        isEmpty,
      );
    });

    test(
      'real Ohuhu: owning 160 via extra codes matches owning classic_160',
      () {
        final Set<String> classic160Codes = <String>{
          for (final MarkerColor c in ohuhu)
            if (!isColourlessBlender(c) && c.sets.contains('classic_160'))
              c.colorId,
        };
        expect(classic160Codes, hasLength(160));

        final SetAdvice bySet = adviseSets(
          colors: ohuhu,
          brand: MarkerBrand.ohuhuOahu,
          ownedSetIds: const <String>{'classic_160'},
        );
        final SetAdvice byExtras = adviseSets(
          colors: ohuhu,
          brand: MarkerBrand.ohuhuOahu,
          ownedMarkerCodes: classic160Codes,
        );

        expect(
          _snapshot(byExtras)['ranked'],
          equals(_snapshot(bySet)['ranked']),
        );
        expect(
          byExtras.noNewColors.map((SetAdviceEntry e) => e.set),
          contains(OhuhuSet.classic160),
        );
      },
    );

    test(
      'real Ohuhu: dried markers keep counts intact and report replacements',
      () {
        final List<MarkerColor> classic40Colors = <MarkerColor>[
          for (final MarkerColor c in ohuhu)
            if (!isColourlessBlender(c) && c.sets.contains('classic_40')) c,
        ];
        final Set<String> dried = <String>{
          classic40Colors[0].colorId,
          classic40Colors[1].colorId,
          classic40Colors[2].colorId,
        };

        final SetAdvice withoutDried = adviseSets(
          colors: ohuhu,
          brand: MarkerBrand.ohuhuOahu,
          ownedSetIds: const <String>{'classic_160'},
        );
        final SetAdvice withDried = adviseSets(
          colors: ohuhu,
          brand: MarkerBrand.ohuhuOahu,
          ownedSetIds: const <String>{'classic_160'},
          driedColorIds: dried,
        );

        // Ranking order and newColors stay identical because dried counts as owned.
        expect(
          withDried.ranked.map((SetAdviceEntry e) => e.set).toList(),
          withoutDried.ranked.map((SetAdviceEntry e) => e.set).toList(),
        );
        // classic_40 is in noNewColors and would replace all 3 dried markers.
        final SetAdviceEntry c40 = withDried.noNewColors.firstWhere(
          (SetAdviceEntry e) => e.set == OhuhuSet.classic40,
        );
        expect(c40.driedCount, 3);
        expect(c40.newCount, 0);
        // classic_320 is in ranked and also contains all 3 dried markers.
        final SetAdviceEntry c320 = withDried.ranked.firstWhere(
          (SetAdviceEntry e) => e.set == OhuhuSet.classic320,
        );
        expect(c320.driedCount, 3);
      },
    );

    test('real Ohuhu: line filter partitions every OhuhuSet', () {
      for (final MarkerLine line in MarkerLine.values) {
        final SetAdvice advice = adviseSets(
          colors: ohuhu,
          brand: MarkerBrand.ohuhuOahu,
          line: line,
        );
        expect(advice.ranked, hasLength(OhuhuSet.forLine(line).length));
        for (final SetAdviceEntry entry in advice.ranked) {
          expect(entry.set.line, line);
          for (final OhuhuSet other in entry.identicalSets) {
            expect(other.line, line);
          }
        }
      }
    });

    test(
      'real Ohuhu: identical editions match exact non-blender membership',
      () {
        final SetAdvice advice = adviseSets(
          colors: ohuhu,
          brand: MarkerBrand.ohuhuOahu,
        );
        final Map<OhuhuSet, Set<String>> members = <OhuhuSet, Set<String>>{
          for (final OhuhuSet set in OhuhuSet.values)
            set: <String>{
              for (final MarkerColor c in ohuhu)
                if (!isColourlessBlender(c) && c.sets.contains(set.id))
                  c.colorId,
            },
        };
        for (final SetAdviceEntry entry in advice.ranked) {
          final Set<String> mine = members[entry.set]!;
          final List<OhuhuSet> expectedIdentical = <OhuhuSet>[
            for (final OhuhuSet other in OhuhuSet.values)
              if (other != entry.set &&
                  members[other]!.length == mine.length &&
                  members[other]!.containsAll(mine))
                other,
          ];
          expect(
            entry.identicalSets,
            equals(expectedIdentical),
            reason: 'identicalSets mismatch for ${entry.set.id}',
          );
        }
      },
    );

    test('real Ohuhu: new colours split into fresh ones and look-alikes', () {
      final SetAdvice advice = adviseSets(
        colors: ohuhu,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: const <String>{'classic_120'},
      );
      double distance(MarkerColor a, MarkerColor b) =>
          deltaEOklab(hexToOklab(a.hex), hexToOklab(b.hex));
      final List<MarkerColor> owned = <MarkerColor>[
        for (final MarkerColor c in ohuhu)
          if (c.sets.contains('classic_120') && !isColourlessBlender(c)) c,
      ];
      int similar = 0;
      for (final SetAdviceEntry e in advice.ranked) {
        expect(e.freshMarkers.length + e.similarMarkers.length, e.newCount);
        expect(
          <String>{
            for (final MarkerColor c in e.freshMarkers) c.colorId,
            for (final SimilarMarker s in e.similarMarkers) s.color.colorId,
          },
          <String>{for (final MarkerColor c in e.newColors) c.colorId},
        );
        for (final SimilarMarker s in e.similarMarkers) {
          similar++;
          final double d = distance(s.color, s.owned);
          expect(d, lessThan(DuplicateRules.threshold));
          expect(owned, contains(s.owned));
          for (final MarkerColor other in owned) {
            expect(distance(s.color, other), greaterThanOrEqualTo(d));
          }
        }
      }
      expect(similar, greaterThan(0));
    });

    test('real Ohuhu: shuffled catalogue produces identical output', () {
      final SetAdvice baseline = adviseSets(
        colors: ohuhu,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: const <String>{'classic_160'},
        ownedMarkerCodes: const <String>{'BV04'},
        driedColorIds: const <String>{'ohuhu_oahu:120'},
      );
      final List<MarkerColor> shuffled = <MarkerColor>[...ohuhu]
        ..shuffle(math.Random(42));
      final SetAdvice got = adviseSets(
        colors: shuffled,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: const <String>{'classic_160'},
        ownedMarkerCodes: const <String>{'BV04'},
        driedColorIds: const <String>{'ohuhu_oahu:120'},
      );
      expect(_snapshot(got), equals(_snapshot(baseline)));
    });

    test('real non-Ohuhu brands return empty advice', () {
      for (final MarkerBrand brand in <MarkerBrand>[
        MarkerBrand.decoTime,
        MarkerBrand.copic,
        MarkerBrand.finecolour,
      ]) {
        final List<MarkerColor> colors = loadBrand(brand);
        expect(adviseSets(colors: colors, brand: brand).isEmpty, isTrue);
        expect(
          missingFrom(OhuhuSet.classic40, colors: colors, brand: brand),
          isEmpty,
        );
      }
    });
  });
}
