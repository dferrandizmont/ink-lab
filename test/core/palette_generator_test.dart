import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/palette_advisor.dart';
import 'package:ink_lab/core/palette_generator.dart';
import 'package:ink_lab/core/scene_catalog.dart';

import 'fixtures.dart';

void main() {
  test('resolves a localized brand prefix', () {
    final custom = color('C1', '123456', brandId: 'custom', sets: []);
    String label(MarkerBrand brand) =>
        brand == MarkerBrand.custom ? 'Rotuladores propios' : brand.label;
    expect(
      resolveBaseColor('Rotuladores propios C1', [custom], brandLabel: label),
      custom,
    );
    expect(
      resolveBrandedBaseColor('custom:C1', [custom], brandLabel: label),
      custom,
    );
  });

  test('a base written with its brand names one marker', () {
    final ohuhu = color('120', '000000', sets: ['classic_160']);
    final deco = color('120', '999999', brandId: 'decotime', sets: []);
    final brush = color('B12', '0000ff', brandId: 'promarker_brush', sets: []);
    final all = [ohuhu, deco, brush];
    expect(resolveBrandedBaseColor('decotime:120', all), deco);
    expect(resolveBrandedBaseColor(' DECOTIME 120 ', all), deco);
    expect(resolveBrandedBaseColor('ohuhu 120', all), ohuhu);
    // A brand whose name starts like another one's.
    expect(resolveBrandedBaseColor('Promarker Brush B12', all), brush);
    expect(resolveBrandedBaseColor('Promarker B12', all), isNull);
    expect(resolveBrandedBaseColor('120', all), isNull);
    expect(resolveBrandedBaseColor('copic:120', all), isNull);
    // The bare code says which markers share it.
    expect(baseCodeMatches('120', all), [ohuhu, deco]);
    expect(baseCodeMatches('b 12', all), [brush]);
    expect(baseCodeMatches('', all), isEmpty);
    expect(resolveBaseColor('B12', all), brush);
  });

  test('mixed generation and base resolution distinguish shared codes', () {
    final base = color('B08', '6666ff', sets: ['classic_160']);
    final ohuhu = color('120', '000000', sets: ['classic_160']);
    final deco = color('120', '999999', brandId: 'decotime', sets: []);
    final green = color('G1', '00ff00', sets: ['classic_160']);
    final all = [base, ohuhu, deco, green];
    expect(resolveBaseColor('120', all), isNull);
    expect(resolveBaseColor('Ohuhu 120', all), ohuhu);
    expect(resolveBaseColor('decotime:120', all), deco);
    final advice = const PaletteGenerator().advise(
      PaletteAdvisorRequest(
        baseColor: base,
        availableColors: all,
        activeSetIds: {'classic_160'},
        ownedMarkerCodes: {'decotime:120'},
        scope: BrandScope.mixedBrands,
        paletteSize: 3,
      ),
    ) as PaletteAdviceSuccess;
    expect(
      advice.suggestions.map((s) => s.color.colorId),
      containsAll(['ohuhu_oahu:120', 'decotime:120']),
    );
  });
  final ohuhu = parseColors(
    File(MarkerBrand.ohuhuOahu.assetPath).readAsStringSync(),
    brand: MarkerBrand.ohuhuOahu,
  );
  final deco = parseColors(
    File(MarkerBrand.decoTime.assetPath).readAsStringSync(),
    brand: MarkerBrand.decoTime,
  );
  final collection = paletteCandidateColors(
    colors: ohuhu,
    brand: MarkerBrand.ohuhuOahu,
    activeSetIds: {'classic_40'},
  );
  final base = collection.firstWhere((c) => c.newCode != '0');
  for (final mode in PaletteMode.values) {
    for (final size in [1, 3, 4, 5, 10]) {
      test(
        '${mode.name} size $size uses only active collection codes, excludes base',
        () {
          final result = buildPalette(base, collection, mode, size: size);
          expect(
            result.length,
            mode == PaletteMode.customPalette
                ? 0
                // A blending chain is never padded: it is as long as the
                // family allows (see blending_chain_test.dart).
                : mode == PaletteMode.blendingChain
                ? lessThanOrEqualTo(size.clamp(3, 5))
                : size.clamp(3, 5),
          );
          expect(
            result.map((s) => s.color.colorId).toSet().length,
            result.length,
          );
          expect(
            result.every(
              (s) => collection.contains(s.color) && s.color != base,
            ),
            isTrue,
          );
          expect(result.every((s) => s.reason.isNotEmpty), isTrue);
          expect(result, buildPalette(base, collection, mode, size: size));
        },
      );
    }
  }
  group('variation token (Regenerate)', () {
    final varying = [
      for (final mode in PaletteMode.values)
        if (mode != PaletteMode.customPalette &&
            mode != PaletteMode.blendingChain)
          mode,
    ];
    List<String> codes(List<PaletteSuggestion> s) =>
        s.map((e) => e.color.newCode).toList();

    for (final mode in varying) {
      test('${mode.name}: token 0 is the palette without a token', () {
        for (final size in [3, 4, 5]) {
          expect(
            buildPalette(base, collection, mode, size: size, variationToken: 0),
            buildPalette(base, collection, mode, size: size),
          );
        }
      });
      test('${mode.name}: another token gives another good palette', () {
        for (final size in [3, 4, 5]) {
          final first = buildPalette(base, collection, mode, size: size);
          final seen = <String>{codes(first).join(',')};
          for (final token in [1, 2, 3, 4, 5, 6, 7, 8]) {
            final result = buildPalette(
              base,
              collection,
              mode,
              size: size,
              variationToken: token,
            );
            // The size is respected, no marker twice, never the base, and
            // always a marker of the collection.
            expect(result, hasLength(size));
            expect(codes(result).toSet(), hasLength(size));
            expect(codes(result), isNot(contains(base.newCode)));
            expect(result.every((s) => collection.contains(s.color)), isTrue);
            expect(result.every((s) => s.reason.isNotEmpty), isTrue);
            // Deterministic: the same token, the same palette.
            expect(
              result,
              buildPalette(
                base,
                collection,
                mode,
                size: size,
                variationToken: token,
              ),
            );
            seen.add(codes(result).join(','));
          }
          // Token 1 is not the best palette, and the tokens do not all give
          // the same one.
          expect(
            codes(
              buildPalette(
                base,
                collection,
                mode,
                size: size,
                variationToken: 1,
              ),
            ),
            isNot(codes(first)),
            reason: '${mode.name} size $size',
          );
          expect(seen.length, greaterThan(2));
        }
      });
      test(
        '${mode.name}: a pool as small as the size cannot repeat markers',
        () {
          final tiny = harmonyColors.take(4).toList();
          final result = buildPalette(
            tiny.first,
            tiny,
            mode,
            size: 3,
            variationToken: 3,
          );
          expect(result, hasLength(3));
          expect(codes(result).toSet(), hasLength(3));
          expect(codes(result), isNot(contains('base')));
        },
      );
    }

    test('the advisor passes the token on to every type', () {
      const generator = PaletteGenerator();
      for (final mode in varying) {
        PaletteAdvice advise(int token) => generator.advise(
          PaletteAdvisorRequest(
            baseColor: base,
            availableColors: collection,
            paletteSize: 5,
            mode: mode,
            brand: MarkerBrand.ohuhuOahu,
            activeSetIds: {'classic_40'},
            variationToken: token,
          ),
        );
        final zero = advise(0) as PaletteAdviceSuccess;
        final one = advise(1) as PaletteAdviceSuccess;
        expect(
          codes(one.suggestions),
          isNot(codes(zero.suggestions)),
          reason: mode.name,
        );
        expect(zero.suggestions, buildPalette(base, collection, mode, size: 5));
      }
    });

    test('a blending chain ignores the token', () {
      expect(
        buildPalette(
          base,
          collection,
          PaletteMode.blendingChain,
          variationToken: 5,
        ),
        buildPalette(base, collection, PaletteMode.blendingChain),
      );
    });
  });
  final expectedFirst = {
    PaletteMode.complementary: 'opposite',
    PaletteMode.analogous: 'nearA',
    PaletteMode.splitComplementary: 'splitA',
    PaletteMode.triad: 'triadA',
    PaletteMode.square: 'squareA',
    PaletteMode.rectangle: 'rectangleA',
    PaletteMode.monochrome: 'mono',
    PaletteMode.shadow: 'shadow',
  };
  for (final entry in expectedFirst.entries) {
    test(
      '${entry.key.name} prioritizes the expected source-formula target',
      () {
        expect(
          buildPalette(
            harmonyColors.first,
            harmonyColors,
            entry.key,
          ).first.color.newCode,
          entry.value,
        );
      },
    );
  }
  test('recommended preserves role priority, fallback and duplicate-role overwrite', () {
    final base = color('B', 'ff8080');
    final shadow = color('S', '803f3f');
    final highlight = color('H', 'ffcccc');
    final result = buildPalette(base, [
      base,
      shadow,
      highlight,
    ], PaletteMode.recommended);
    expect(result.map((s) => s.color.newCode).toSet(), {'S', 'H'});
    expect(result.first.reason, 'Controlled contrast');
    expect(result.last.reason, 'Neutral balance');
    expect(
      result,
      buildPalette(base, [base, shadow, highlight], PaletteMode.recommended),
    );
  });
  test('stable ties retain input order and tiny candidate pools do not invent colors', () {
    final same = [
      color('first', '00ffff'),
      color('second', '00ffff'),
      color('third', '00ffff'),
    ];
    expect(
      buildPalette(
        harmonyColors.first,
        same,
        PaletteMode.complementary,
      ).map((s) => s.color.newCode),
      ['first', 'second', 'third'],
    );
    expect(buildPalette(base, [base], PaletteMode.shadow), isEmpty);
    expect(findScenarioDefaultBase([], Scene.byId('forestScene')), isNull);
    expect(buildScenarioPalette(base, [], Scene.byId('forestScene')), isEmpty);
  });
  test('collection validation preserves MainActivity natural order and equal-code stability', () {
    final first = color('R02', 'ff0000');
    final second = color('r2', '00ff00');
    final sorted = paletteCandidateColors(
      colors: [color('R10', 'ffffff'), first, second, color('R1', '000000')],
      brand: MarkerBrand.ohuhuOahu,
      activeSetIds: {'classic_40'},
    );
    expect(sorted.map((c) => c.newCode), ['R1', 'R02', 'r2', 'R10']);
    expect(sorted[1], same(first));
    expect(sorted[2], same(second));
  });
  for (final scenario in SceneCatalog.current.scenes) {
    test(
      '${scenario.id} default seed and scenario palette stay inside collection',
      () {
        final seed = findScenarioDefaultBase(collection, scenario)!;
        expect(collection, contains(seed));
        for (final token in [0, 7, -7]) {
          final result = buildScenarioPalette(
            seed,
            collection,
            scenario,
            size: 5,
            variationToken: token,
          );
          expect(result.length, 5);
          expect(
            result.every(
              (s) => collection.contains(s.color) && s.color != seed,
            ),
            isTrue,
          );
          expect(result.map((s) => s.color.colorId).toSet().length, 5);
          expect(
            result,
            buildScenarioPalette(
              seed,
              collection,
              scenario,
              variationToken: token,
            ),
          );
        }
      },
    );
  }
  test(
    'Ghost scenario seed, role labels and token rotations follow Kotlin',
    () {
      final seed = color('seed', 'b8cce0'); // H=210, S~.18, V~.88.
      expect(
        findScenarioDefaultBase([
          harmonyColors.first,
          seed,
        ], Scene.byId('ghostCharacter')),
        seed,
      );
      final result = buildScenarioPalette(seed, [
        seed,
        ...harmonyColors,
      ], Scene.byId('ghostCharacter'));
      expect(result.map((s) => s.reason), [
        'Soft shadow',
        'Deep shadow',
        'Highlight',
        'Accent',
        'Background',
      ]);
      expect(
        buildScenarioPalette(
          seed,
          [seed, ...harmonyColors],
          Scene.byId('ghostCharacter'),
          variationToken: 1,
        ),
        isNot(result),
      );
    },
  );
  for (final variation in QuickPaletteVariation.values) {
    test(
      '${variation.name} retains locks, strips repeated prefixes, excludes base',
      () {
        final current = [
          PaletteSuggestion(color: harmonyColors[1], reason: 'Accent'),
          PaletteSuggestion(
            color: harmonyColors[2],
            reason: 'Soft: Vibrant: Warm: Original',
          ),
          PaletteSuggestion(color: harmonyColors[3], reason: ''),
        ];
        final result = remixPaletteWithVariation(
          current,
          harmonyColors,
          {current.first.color.newCode},
          harmonyColors.first.newCode,
          variation,
          size: 3,
        );
        expect(result.length, 3);
        expect(result.first.color, current.first.color);
        expect(result.first.reason, 'Locked');
        expect(result[1].reason, '${variation.reasonPrefix}: Original');
        expect(result[2].reason, '${variation.reasonPrefix}: AI suggestion');
        expect(
          result.every(
            (s) =>
                harmonyColors.contains(s.color) &&
                s.color != harmonyColors.first,
          ),
          isTrue,
        );
        expect(result.map((s) => s.color.colorId).toSet().length, 3);
        expect(
          remixPaletteWithVariation(current, [], {}, null, variation, size: 3),
          current,
        );
      },
    );
  }
  test('brand scopes and source owned-marker rules never leak matching codes between brands', () {
    expect(
      scopedCodesForBrand({
        ' r1 ',
        'decotime:01',
        'ohuhu_oahu:r2',
        '',
        'unknown:r3',
      }, 'ohuhu_oahu'),
      {'R1', 'R2', 'R3'},
    );
    expect(
      scopedCodesForBrand({'01', 'decotime: 01 ', 'ohuhu_oahu:02'}, 'decotime'),
      {'01'},
    );
    expect(
      paletteCandidateColors(
        colors: [...ohuhu, ...deco],
        brand: MarkerBrand.decoTime,
      ).toSet(),
      // Not set up yet: nothing to offer, never the whole range.
      isEmpty,
    );
    final owned = paletteCandidateColors(
      colors: [...ohuhu, ...deco],
      brand: MarkerBrand.decoTime,
      ownedMarkerCodes: {'decotime:01', 'decotime:02', 'ohuhu_oahu:03'},
      activeSetIds: {'classic_40'},
    );
    expect(owned.map((c) => c.newCode), ['01', '02']);
    expect(owned.every((c) => c.brandId == 'decotime'), isTrue);
    // Ohuhu: owned = the owned sets + the extra markers (a union).
    final extra = ohuhu.firstWhere((c) => !c.sets.contains('classic_40'));
    final selectedOhuhu = paletteCandidateColors(
      colors: ohuhu,
      brand: MarkerBrand.ohuhuOahu,
      ownedMarkerCodes: {extra.colorId},
      activeSetIds: {'classic_40'},
    );
    expect(selectedOhuhu.toSet(), {...collection, extra});
    expect(
      paletteCandidateColors(
        colors: ohuhu,
        brand: MarkerBrand.ohuhuOahu,
        ownedMarkerCodes: {base.colorId},
      ),
      [base],
    );
  });
  for (final mode in PaletteMode.values) {
    test(
      'DecoTime ${mode.name} advisor enforces owned markers on full mixed catalog',
      () {
        final owned = deco.take(7).map((c) => c.colorId).toSet();
        const PaletteAdvisor advisor = PaletteGenerator();
        final result = advisor.advise(
          PaletteAdvisorRequest(
            brand: MarkerBrand.decoTime,
            baseColor: deco[1],
            availableColors: [...ohuhu, ...deco],
            ownedMarkerCodes: owned,
            mode: mode,
          ),
        );
        if (mode == PaletteMode.blendingChain &&
            result is PaletteAdviceFailure) {
          // Seven owned markers may not chain around this base: the honest
          // answer is that there are no suggestions.
          expect(result.reason, PaletteFailureReason.noSuggestions);
          return;
        }
        expect(result, isA<PaletteAdviceSuccess>());
        final suggestions = (result as PaletteAdviceSuccess).suggestions;
        expect(
          suggestions.length,
          mode == PaletteMode.customPalette
              ? 0
              : mode == PaletteMode.blendingChain
              ? lessThanOrEqualTo(5)
              : 5,
        );
        expect(
          suggestions.every(
            (s) => owned.contains(s.color.colorId) && s.color != deco[1],
          ),
          isTrue,
        );
      },
    );
  }
  test(
    'advisor reports typed failures and can choose a scenario base locally',
    () {
      const advisor = PaletteGenerator();
      PaletteFailureReason failure(PaletteAdvisorRequest request) =>
          (advisor.advise(request) as PaletteAdviceFailure).reason;
      expect(
        failure(PaletteAdvisorRequest(availableColors: [])),
        PaletteFailureReason.noAvailableColors,
      );
      expect(
        failure(
          PaletteAdvisorRequest(
            availableColors: ohuhu,
            activeSetIds: {'classic_40'},
          ),
        ),
        PaletteFailureReason.missingBaseColor,
      );
      expect(
        failure(
          PaletteAdvisorRequest(
            availableColors: ohuhu,
            baseColor: deco[1],
            activeSetIds: {'classic_40'},
          ),
        ),
        PaletteFailureReason.invalidBaseColor,
      );
      expect(
        failure(
          PaletteAdvisorRequest(
            availableColors: <MarkerColor>[],
            brand: MarkerBrand.decoTime,
            baseColor: deco[1],
          ),
        ),
        PaletteFailureReason.noAvailableColors,
      );
      // The request carries the collection: the engine never widens it.
      expect(
        advisor.advise(
          PaletteAdvisorRequest(
            availableColors: deco,
            brand: MarkerBrand.decoTime,
            baseColor: deco[1],
            ownedMarkerCodes: {for (final MarkerColor c in deco) c.colorId},
          ),
        ),
        isA<PaletteAdviceSuccess>(),
      );
      expect(
        failure(
          PaletteAdvisorRequest(
            availableColors: [base],
            baseColor: base,
            activeSetIds: {'classic_40'},
          ),
        ),
        PaletteFailureReason.noSuggestions,
      );
      final success = advisor.advise(
        PaletteAdvisorRequest(
          availableColors: collection,
          activeSetIds: {'classic_40'},
          scenario: Scene.byId('forestScene'),
        ),
      );
      expect(success, isA<PaletteAdviceSuccess>());
      expect(
        (success as PaletteAdviceSuccess).suggestions.every(
          (s) => collection.contains(s.color),
        ),
        isTrue,
      );
    },
  );
  test('a base the user owns but that ran dry has its own reason', () {
    const advisor = PaletteGenerator();
    PaletteFailureReason failure(PaletteAdvisorRequest request) =>
        (advisor.advise(request) as PaletteAdviceFailure).reason;
    // The base ran dry, so it is left out of the usable collection; the
    // engine says so, instead of saying it is not in the collection.
    expect(
      failure(
        PaletteAdvisorRequest(
          availableColors: collection
              .where((MarkerColor c) => c.colorId != base.colorId)
              .toList(),
          baseColor: base,
          activeSetIds: {'classic_40'},
          driedColorIds: {base.colorId},
        ),
      ),
      PaletteFailureReason.baseDried,
    );
    // A base the user does not own at all keeps the old reason.
    expect(
      failure(
        PaletteAdvisorRequest(
          availableColors: collection,
          baseColor: deco[1],
          activeSetIds: {'classic_40'},
        ),
      ),
      PaletteFailureReason.invalidBaseColor,
    );
  });
  test('base input resolves current and legacy codes case-insensitively', () {
    final first = color('R1', 'ff0000').copyWith(oldCode: 'OLD7');
    final later = color('OLD7', '00ff00');
    expect(resolveBaseColor(' r1 ', [first, later]), same(first));
    expect(resolveBaseColor(' oLd7 ', [first, later]), same(first));
    expect(resolveBaseColor('missing', [first, later]), isNull);
    expect(resolveBaseColor('', [first, later]), isNull);
    expect(resolveBaseColor('R1', []), isNull);
  });
  test('palette builders accept supplied candidates from other brands', () {
    final seed = color('base', 'ff0000');
    final foreign = color('companion', '00ffff', brandId: 'decotime');
    // Another brand's marker with the code of the base is another marker
    // ("Mix my brands"): only the base itself is left out.
    final duplicateCode = foreign.copyWith(newCode: seed.newCode);
    final candidates = [seed, duplicateCode, foreign];
    expect(
      buildPalette(
        seed,
        candidates,
        PaletteMode.triad,
      ).map((s) => s.color.colorId).toSet(),
      {duplicateCode.colorId, foreign.colorId},
    );
    expect(
      buildScenarioPalette(
        seed,
        candidates,
        Scene.byId('forestScene'),
      ).map((s) => s.color.colorId).toSet(),
      {duplicateCode.colorId, foreign.colorId},
    );
  });
  test('scenario minimum saturation adds Kotlin penalty only below bound', () {
    const unbounded = ScenarioTarget(
      'test',
      [0],
      valueDelta: 0,
      saturationDelta: 0,
    );
    const bounded = ScenarioTarget(
      'test',
      [0],
      valueDelta: 0,
      saturationDelta: 0,
      minSaturation: 0.4,
    );
    const bothBounds = ScenarioTarget(
      'test',
      [0],
      valueDelta: 0,
      saturationDelta: 0,
      minSaturation: 0.4,
      maxSaturation: 0.6,
    );
    final base = [30.0, 0.5, 0.7];
    for (final saturation in [0.0, 0.2, 0.4, 0.8]) {
      final candidate = [30.0, saturation, 0.7];
      final score = scoreScenarioTarget(base, candidate, unbounded);
      final minPenalty = saturation < 0.4 ? (0.4 - saturation) * 0.5 : 0;
      final maxPenalty = saturation > 0.6 ? (saturation - 0.6) * 0.5 : 0;
      expect(
        scoreScenarioTarget(base, candidate, bounded),
        closeTo(score + minPenalty, 1e-12),
      );
      expect(
        scoreScenarioTarget(base, candidate, bothBounds),
        closeTo(score + minPenalty + maxPenalty, 1e-12),
      );
    }
  });
}
