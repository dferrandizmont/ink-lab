import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/brand_equivalents.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/collection_wheel.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/hex_search.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/palette_advisor.dart';
import 'package:ink_lab/core/palette_generator.dart';
import 'package:ink_lab/core/photo_palette.dart';
import 'package:ink_lab/core/purchase_advisor.dart';
import 'package:ink_lab/core/recipe_codes.dart';

// The colourless blender is a tool of the collection, not a colour: no colour
// calculation may return it, and every inventory rule keeps it.

MarkerColor _marker(
  String code,
  String hex, {
  String brand = 'custom',
  String? name,
  bool? blender,
}) => MarkerColor(
  brandId: brand,
  newCode: code,
  newName: name ?? code,
  oldCode: code,
  oldName: name ?? code,
  hex: hex,
  sets: const <String>[],
  blender: blender,
);

// The shared fixtures of the rule.
final MarkerColor bundledZero = _marker(
  '0',
  'ffffff',
  brand: 'ohuhu_oahu',
  name: 'Colorless Blender',
);
final MarkerColor prefixedBlender = _marker('OH0', 'ffffff', blender: true);
final MarkerColor redZero = _marker('0', 'cc2222', blender: false);
final MarkerColor white = _marker('E424', 'ffffff', brand: 'finecolour');
final MarkerColor red = _marker('R1', 'cc2222', brand: 'ohuhu_oahu');
final MarkerColor blue = _marker('B1', '2848c0', brand: 'ohuhu_oahu');

const int _white = 0xffffffff;

void main() {
  test('the prepared Match index leaves the blender out', () {
    final MarkerColor white = _marker('E424', 'fffffe', blender: false);
    final MarkerMatchIndex index = MarkerMatchIndex(<MarkerColor>[
      _marker('0', 'ffffff'),
      white,
    ]);
    final result = index.rank(0xffffffff, null, const <String>{});
    expect(result.matches.map((m) => m.color), <MarkerColor>[white]);
    expect(result.rangeBest?.color, white);
  });

  final List<MarkerColor> blenders = <MarkerColor>[
    bundledZero,
    prefixedBlender,
  ];
  final List<MarkerColor> everything = <MarkerColor>[
    ...blenders,
    redZero,
    white,
    red,
    blue,
  ];

  List<String> ids(Iterable<MarkerColor> colors) => <String>[
    for (final MarkerColor c in colors) c.colorId,
  ];

  void expectNoBlender(Iterable<MarkerColor> colors, String reason) {
    for (final MarkerColor blender in blenders) {
      expect(ids(colors), isNot(contains(blender.colorId)), reason: reason);
    }
  }

  test('a white sample matches the genuine white ink, never the blender', () {
    final List<ColorDistanceMatch> found = findClosestMarkerMatches(
      _white,
      everything,
    );
    expectNoBlender(found.map((m) => m.color), 'match');
    expect(found.first.color, white);
    expect(found.first.deltaE, 0);
    expect(findClosestMarkerMatches(_white, blenders), isEmpty);
  });

  test('hex search, photo palette, map and near duplicates skip it', () {
    final List<MarkerColor> near = nearestMarkers(_white, everything, limit: 1);
    expect(near, <MarkerColor>[white]);
    expect(nearestMarkers(_white, blenders), isEmpty);

    final List<PhotoMarkerPick> picks = matchPhotoColorsToMarkers(
      const <PhotoColor>[PhotoColor(colorInt: _white, share: 1)],
      everything,
    );
    expect(picks.single.marker, white);
    expect(
      matchPhotoColorsToMarkers(const <PhotoColor>[
        PhotoColor(colorInt: _white, share: 1),
      ], blenders),
      isEmpty,
    );

    final CollectionWheel wheel = CollectionWheel.of(everything);
    expectNoBlender(<MarkerColor>[
      for (final WheelDot d in wheel.greys) d.color,
      for (final WheelDot d in wheel.coloured) d.color,
    ], 'wheel');
    expect(wheel.greys.single.color, white);

    expect(findNearDuplicates(white, blenders), isEmpty);
    expect(findNearDuplicates(bundledZero, everything), isEmpty);
    expect(findNearDuplicates(prefixedBlender, everything), isEmpty);
  });

  test('brand equivalents never start from or return a blender', () {
    final BrandEquivalentFinder finder = BrandEquivalentFinder(everything);
    expect(finder.closestTo(bundledZero), isEmpty);
    expect(finder.closestTo(prefixedBlender), isEmpty);
    expectNoBlender(<MarkerColor>[
      for (final BrandEquivalentGroup g in finder.closestTo(white))
        for (final BrandEquivalent e in g.matches) e.color,
    ], 'equivalents');
  });

  test('a recipe never translates a blender to or from white ink', () {
    final RecipeTranslator translator = RecipeTranslator(
      owned: <MarkerColor>[...blenders, white],
      range: everything,
    );
    for (final MarkerColor blender in blenders) {
      final RecipeLine line = translator.translate(blender.newCode, blender);
      expect(line.source, blender);
      expect(line.blender, isTrue);
      expect(line.mine, isNull);
      expect(line.range, isNull);
      expect(line.missing, isFalse);
      expect(line.unknown, isFalse);
    }
    final RecipeLine fromWhite = translator.translate('E424', white);
    expect(fromWhite.blender, isFalse);
    expect(fromWhite.mine!.color, white);
    final RecipeLine onlyBlender = RecipeTranslator(
      owned: blenders,
      range: blenders,
    ).translate('E424', white);
    expect(onlyBlender.mine, isNull);
    expect(onlyBlender.range, isNull);
    expect(onlyBlender.missing, isTrue);
  });

  test('purchases neither offer a blender nor count it as a colour', () async {
    final MarkerRepository repository = MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    );
    final List<Scene> scenes = (await repository.loadScenes()).scenes;
    final List<PurchaseSuggestion> offered = suggestPurchases(
      range: everything,
      owned: const <MarkerColor>[],
      scenes: scenes,
    );
    expectNoBlender(offered.map((s) => s.color), 'purchase');
    List<(String, double)> gaps(List<MarkerColor> owned) => <(String, double)>[
      for (final PurchaseSuggestion s in suggestPurchases(
        range: everything,
        owned: owned,
        scenes: scenes,
      ))
        (s.color.colorId, s.gap),
    ];
    expect(
      gaps(<MarkerColor>[bundledZero, red]),
      gaps(<MarkerColor>[red]),
      reason: 'an owned blender is not part of the colours the user has',
    );
  });

  test('every palette entry point guards itself', () async {
    final MarkerRepository repository = MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    );
    final Scene scene = (await repository.loadScenes()).scenes.first;
    final List<MarkerColor> pool = <MarkerColor>[...everything];
    expect(findScenarioDefaultBase(blenders, scene), isNull);
    for (final PaletteMode mode in PaletteMode.values) {
      expectNoBlender(
        buildPalette(white, pool, mode).map((s) => s.color),
        mode.name,
      );
      expect(buildPalette(bundledZero, pool, mode), isEmpty, reason: mode.name);
    }
    expectNoBlender(
      buildScenarioPalette(white, pool, scene).map((s) => s.color),
      'scene',
    );
    expect(buildScenarioPalette(prefixedBlender, pool, scene), isEmpty);
    expectNoBlender(
      remixPaletteWithVariation(
        <PaletteSuggestion>[
          PaletteSuggestion(color: bundledZero, reason: 'x'),
          PaletteSuggestion(color: red, reason: 'x'),
          PaletteSuggestion(color: prefixedBlender, reason: 'x'),
        ],
        pool,
        <String>{bundledZero.colorId},
        white.colorId,
        QuickPaletteVariation.softer,
        size: 5,
      ).map((s) => s.color),
      'remix',
    );
    expect(
      const PaletteGenerator().advise(
        PaletteAdvisorRequest(
          availableColors: blenders,
          brand: MarkerBrand.ohuhuOahu,
          ownedMarkerCodes: const <String>{'ohuhu_oahu:0'},
          paletteSize: 5,
          mode: PaletteMode.recommended,
        ),
      ),
      isA<PaletteAdviceFailure>().having(
        (f) => f.reason,
        'reason',
        PaletteFailureReason.noAvailableColors,
      ),
    );
  });

  group('the collection', () {
    const Set<String> owned = <String>{'ohuhu_oahu:0', 'custom:OH0'};
    final List<MarkerColor> catalogue = <MarkerColor>[
      ...blenders,
      red,
      redZero,
    ];

    test('keeps the blender; the colour candidates do not', () {
      expect(
        ids(
          ownedColors(
            colors: catalogue,
            brand: MarkerBrand.ohuhuOahu,
            ownedMarkerCodes: owned,
          ),
        ),
        <String>[bundledZero.colorId],
      );
      for (final BrandScope scope in BrandScope.values) {
        expect(
          paletteCandidateColors(
            colors: catalogue,
            brand: MarkerBrand.ohuhuOahu,
            scope: scope,
            ownedMarkerCodes: owned,
          ),
          isEmpty,
          reason: scope.name,
        );
        // Nothing ran dry: an empty list here is what stops the pages from
        // saying that every marker did.
        expect(
          ownedCandidateColors(
            colors: catalogue,
            brand: MarkerBrand.ohuhuOahu,
            scope: scope,
            ownedMarkerCodes: owned,
          ),
          isEmpty,
          reason: scope.name,
        );
      }
      expect(
        usableOwnedBrands(colors: catalogue, ownedMarkerCodes: owned),
        isEmpty,
      );
    });

    test('a brand of blenders alone cannot activate mixed mode', () {
      const Set<String> both = <String>{'ohuhu_oahu:R1', 'custom:OH0'};
      expect(
        usableOwnedBrands(colors: catalogue, ownedMarkerCodes: both),
        <MarkerBrand>[MarkerBrand.ohuhuOahu],
      );
      expect(
        ids(
          paletteCandidateColors(
            colors: catalogue,
            brand: MarkerBrand.ohuhuOahu,
            scope: BrandScope.mixedBrands,
            ownedMarkerCodes: both,
          ),
        ),
        <String>[red.colorId],
      );
    });

    test('a dried pigment beside a blender is still all dried', () {
      const Set<String> both = <String>{'ohuhu_oahu:R1', 'ohuhu_oahu:0'};
      final Set<String> dried = <String>{red.colorId};
      expect(
        paletteCandidateColors(
          colors: catalogue,
          brand: MarkerBrand.ohuhuOahu,
          ownedMarkerCodes: both,
          driedColorIds: dried,
        ),
        isEmpty,
      );
      expect(
        ids(
          ownedCandidateColors(
            colors: catalogue,
            brand: MarkerBrand.ohuhuOahu,
            ownedMarkerCodes: both,
            driedColorIds: dried,
          ),
        ),
        <String>[red.colorId],
      );
    });
  });

  test('Copic B0000 against the Ohuhu catalogue skips blender 0', () async {
    final MarkerRepository repository = MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    );
    final List<MarkerColor> ohuhu = await repository.loadColors(
      MarkerBrand.ohuhuOahu,
    );
    final MarkerColor source = (await repository.loadColors(MarkerBrand.copic))
        .singleWhere((MarkerColor c) => c.newCode == 'B0000');
    final int sample = hexToColorInt(source.hex);

    final ColorDistanceMatch match = findClosestMarkerMatches(
      sample,
      ohuhu,
      limit: 1,
    ).single;
    expect(match.color.newCode, 'WG10');
    expect(match.deltaE, closeTo(5.0359, 0.0005));

    final BrandEquivalent equivalent = BrandEquivalentFinder(<MarkerColor>[
      source,
      ...ohuhu,
    ]).closestTo(source).single.closest!;
    expect(equivalent.color.newCode, 'WG10');

    expect(
      matchPhotoColorsToMarkers(<PhotoColor>[
        PhotoColor(colorInt: sample, share: 1),
      ], ohuhu).single.marker.newCode,
      'WG10',
    );

    final RecipeLine line = RecipeTranslator(
      owned: ohuhu,
      range: const <MarkerColor>[],
    ).translate('B0000', source);
    expect(line.mine!.color.newCode, 'WG10');

    expect(nearestMarkers(sample, ohuhu, limit: 1).single.newCode, 'RV01');

    final List<MarkerColor> oahu40 = <MarkerColor>[
      for (final MarkerColor c in ohuhu)
        if (c.sets.contains('classic_40')) c,
    ];
    final ColorDistanceMatch small = findClosestMarkerMatches(
      sample,
      oahu40,
      limit: 1,
    ).single;
    expect(small.color.newCode, 'GG10');
    expect(small.deltaE, closeTo(14.9885, 0.0005));
  });
}
