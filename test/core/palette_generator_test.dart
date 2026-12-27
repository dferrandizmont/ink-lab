import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/blending_chain.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/palette_advisor.dart';
import 'package:ink_lab/core/palette_generator.dart';
import 'package:ink_lab/core/scene_catalog.dart';
import 'package:ink_lab/core/shading_set.dart';

import 'fixtures.dart';

void main() {
  group('catalogue colour quality', () {
    late Map<String, List<MarkerColor>> pools;
    late SceneCatalog scenes;

    setUpAll(() async {
      final repo = MarkerRepository(
        loadAsset: (path) => File(path).readAsStringSync(),
      );
      final ohuhu = await repo.loadColors(MarkerBrand.ohuhuOahu);
      pools = {
        '40': ownedColors(
          colors: ohuhu,
          brand: MarkerBrand.ohuhuOahu,
          ownedSetIds: {'classic_40'},
        ),
        '120': ownedColors(
          colors: ohuhu,
          brand: MarkerBrand.ohuhuOahu,
          ownedSetIds: {'classic_120'},
        ),
        'Ohuhu': brandRangeColors(colors: ohuhu, brand: MarkerBrand.ohuhuOahu),
        'Copic': brandRangeColors(
          colors: await repo.loadColors(MarkerBrand.copic),
          brand: MarkerBrand.copic,
        ),
      };
      scenes = await repo.loadScenes();
    });

    for (final (pool, code, mode, expected) in const [
      ('Ohuhu', 'B015', PaletteMode.shadow, 'B114 B115 BV312 BV311'),
      ('Ohuhu', 'E615', PaletteMode.shadow, 'E915 E515 E415 YR215'),
      ('Copic', 'E99', PaletteMode.shadow, 'E29 E79 E19 E87'),
      ('Ohuhu', 'B015', PaletteMode.recommended, 'B114 BV310 Y19 BV18'),
      ('Ohuhu', 'E615', PaletteMode.recommended, 'E415 R58 G113 R68'),
      ('120', 'E615', PaletteMode.recommended, 'E415 R510 G215 WG27'),
      ('Copic', 'E99', PaletteMode.recommended, 'E29 Y08 BG57 B23'),
      ('40', '120', PaletteMode.monochrome, 'B415 BGY05 WG27 GG10'),
      ('120', '120', PaletteMode.monochrome, 'E515 WG36 B415 E514'),
      ('Ohuhu', 'CG01', PaletteMode.monochrome, 'WG26 YGY05 CG16 YGY17'),
      ('Ohuhu', 'CG01', PaletteMode.shadow, 'CG26 WG27 CG18 BGY15'),
      ('Copic', '100', PaletteMode.monochrome, 'C-10 N-10 T-10 W-10'),
    ]) {
      test('$pool $code ${mode.name} uses perceptual tones', () {
        final colors = pools[pool]!;
        final base = colors.firstWhere((c) => c.newCode == code);
        final result = buildPalette(base, colors, mode, size: 4);
        expect(result.map((s) => s.color.newCode), expected.split(' '));
      });
    }

    for (final name in ['40', '120', 'Ohuhu', 'Copic']) {
      test('$name tonal palettes keep direction and role priority while regenerating', () {
        const roles = [
          'Shadow depth',
          'Soft nearby hue',
          'Controlled contrast',
          'Neutral balance',
          'Highlight lift',
          'Balanced pairing',
        ];
        final colors = pools[name]!
            .where((c) => !isColourlessBlender(c))
            .toList();
        final nodes = {for (final c in colors) c.colorId: BlendingNode(c)};
        for (final base in colors) {
          final origin = nodes[base.colorId]!;
          final neutral = origin.c < ShadingRules.neutralBaseChroma;
          final neutralOptions = nodes.values
              .where(
                (n) => n.color != base && n.c <= BlendingRules.neutralChroma,
              )
              .length;
          for (final mode in [
            PaletteMode.shadow,
            PaletteMode.monochrome,
            PaletteMode.recommended,
          ]) {
            final orders = <String>{};
            for (var size = 3; size <= 5; size++) {
              String? initial;
              for (var token = 0; token <= 8; token++) {
                final result = buildPalette(
                  base,
                  colors,
                  mode,
                  size: size,
                  variationToken: token,
                );
                final context =
                    '$name ${base.newCode} ${mode.name} size $size token $token';
                final ids = result.map((s) => s.color.colorId).toSet();
                if (ids.length != size || ids.contains(base.colorId)) {
                  fail(context);
                }
                var priorities = -1;
                var countNeutral = 0;
                for (final s in result) {
                  final node = nodes[s.color.colorId]!;
                  final neutralCompanion =
                      node.c <= BlendingRules.neutralChroma;
                  if (neutralCompanion) countNeutral++;
                  final d = origin.l - node.l;
                  if (mode == PaletteMode.recommended) {
                    final priority = roles.indexOf(s.reason);
                    if (priority < 0 ||
                        priority < priorities ||
                        (priority == priorities && priority != 5)) {
                      fail(context);
                    }
                    priorities = priority;
                    if (priority == 0 &&
                        (d <= BlendingRules.minStep ||
                            (neutral && !neutralCompanion))) {
                      fail(context);
                    }
                    if (priority == 4 &&
                        (d >= -BlendingRules.minStep ||
                            (neutral && !neutralCompanion))) {
                      fail(context);
                    }
                  } else {
                    final expected = neutral && !neutralCompanion || d == 0
                        ? 'Support tone'
                        : mode == PaletteMode.shadow
                        ? (d > 0 ? 'Shadow depth' : 'Support tone')
                        : (d > 0
                              ? 'Same family, deeper tone'
                              : 'Same family, lighter tone');
                    if (s.reason != expected) {
                      fail('$context: ${s.color.newCode} has ${s.reason}');
                    }
                  }
                }
                if (mode != PaletteMode.recommended &&
                    neutral &&
                    countNeutral != neutralOptions.clamp(0, size)) {
                  fail(context);
                }
                if (size == 4) {
                  final order = result.map((s) => s.color.colorId).join(',');
                  if (token == 0) initial = order;
                  if (token == 1 && order == initial) fail(context);
                  orders.add(order);
                }
              }
            }
            if (orders.length < 5) {
              fail(
                '$name ${base.newCode} ${mode.name} has ${orders.length} regenerations',
              );
            }
          }
        }
      }, timeout: const Timeout(Duration(minutes: 5)));
    }

    test('equal Copic blacks are support tones in both directions', () {
      final colors = pools['Copic']!;
      for (final (a, b) in [('100', '110'), ('110', '100')]) {
        final base = colors.firstWhere((c) => c.newCode == a);
        final same = colors.firstWhere((c) => c.newCode == b);
        for (final mode in [PaletteMode.monochrome, PaletteMode.shadow]) {
          expect(
            buildPalette(base, [same], mode).single.reason,
            'Support tone',
          );
        }
      }
    });

    for (final (pool, name, code, token, expected) in const [
      ('40', 'Deep Skin', 'E613', 0, 'YR04 R510 GG10 RV316'),
      ('120', 'Villain', 'RV316', 0, 'G310 V010 Y315 WG10'),
      ('Copic', 'Villain', 'V09', 0, 'G21 V99 E37 V000'),
      ('Copic', 'Villain', 'V09', 1, 'G85 RV99 YR24 V000'),
      ('120', 'Candy Stripes', 'FY03', 0, 'RV111 YG012 BG311 BV38'),
    ]) {
      test('$pool $name scene token $token', () {
        final colors = pools[pool]!;
        final scene = scenes.scenes.firstWhere((s) => s.label == name);
        final base = findScenarioDefaultBase(colors, scene)!;
        expect(base.newCode, code);
        final result = buildScenarioPalette(
          base,
          colors,
          scene,
          size: 4,
          variationToken: token,
        );
        expect(result.map((s) => s.color.newCode), expected.split(' '));
        if (token != 0) return;
        final unused = colors
            .where((c) => c != base && c.newCode != '0')
            .toSet();
        final hsv = hexToHsv(base.hex);
        for (var i = 0; i < result.length; i++) {
          final winner = result[i].color;
          final target = scene.targets[i];
          final score = scoreScenarioTarget(hsv, hexToHsv(winner.hex), target);
          expect(
            unused.any(
              (c) => scoreScenarioTarget(hsv, hexToHsv(c.hex), target) < score,
            ),
            isFalse,
          );
          unused.remove(winner);
        }
      });
    }

    for (final (pool, code, warm, cool) in const [
      ('Ohuhu', 'B015', 'BV310', 'BG011'),
      ('Ohuhu', 'B115', 'B115', 'B115'),
      ('Ohuhu', 'CG01', 'YGY21', 'BV31'),
      ('120', 'GG10', 'YGY11', 'GG03'),
      ('40', 'GG10', 'YGY11', 'GG10'),
      ('120', 'RV111', 'FY02', 'RV313'),
      ('120', 'R28', 'R210', 'RV08'),
    ]) {
      test('$pool $code temperature choices', () {
        final colors = pools[pool]!;
        final source = colors.firstWhere((c) => c.newCode == code);
        for (final (variation, expected) in [
          (QuickPaletteVariation.warmer, warm),
          (QuickPaletteVariation.cooler, cool),
        ]) {
          final result = remixPaletteWithVariation(
            [PaletteSuggestion(color: source, reason: 'Accent')],
            colors,
            {},
            null,
            variation,
            size: 3,
          );
          expect(result.first.color.newCode, expected, reason: variation.name);
        }
      });
    }

    test('Candy Stripes warming preserves later companions', () {
      final colors = pools['120']!;
      final scene = scenes.find('candyStripes')!;
      final base = findScenarioDefaultBase(colors, scene)!;
      final initial = buildScenarioPalette(base, colors, scene, size: 4);
      final result = remixPaletteWithVariation(
        initial,
        colors,
        {},
        base.colorId,
        QuickPaletteVariation.warmer,
        size: 4,
      );
      expect(base.newCode, 'FY03');
      expect(result.map((s) => s.color.newCode), [
        'FY02',
        'Y08',
        'BG311',
        'BV38',
      ]);
    });

    test('base exclusion covers locked and fallback companions by brand', () {
      final base = color('A', 'ff0000');
      final other = color('A', 'ff0000', brandId: 'copic');
      final current = [PaletteSuggestion(color: base, reason: 'Accent')];
      for (final variation in QuickPaletteVariation.values) {
        expect(
          remixPaletteWithVariation(
            current,
            [base],
            {base.colorId},
            base.colorId,
            variation,
            size: 3,
          ),
          isEmpty,
        );
        expect(
          remixPaletteWithVariation(
            current,
            [base, other],
            {base.colorId},
            base.colorId,
            variation,
            size: 3,
          ).single.color,
          other,
        );
        expect(
          remixPaletteWithVariation(
            current,
            [base, other],
            {},
            'A',
            variation,
            size: 3,
          ),
          isEmpty,
        );
      }
    });
  });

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
    PaletteMode.monochrome: 'shadow',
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
  test(
    'recommended preserves role priority, and retains each first assignment',
    () {
      final base = color('B', 'ff8080');
      final shadow = color('S', '803f3f');
      final highlight = color('H', 'ffcccc');
      final result = buildPalette(base, [
        base,
        shadow,
        highlight,
      ], PaletteMode.recommended);
      expect(result.map((s) => s.color.newCode).toSet(), {'S', 'H'});
      expect(result.first.reason, 'Shadow depth');
      expect(result.last.reason, 'Soft nearby hue');
      expect(
        result,
        buildPalette(base, [base, shadow, highlight], PaletteMode.recommended),
      );
    },
  );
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
