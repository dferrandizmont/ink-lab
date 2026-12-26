import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/blending_chain.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/shading_set.dart';

/// Builds a synthetic marker at exact OKLCh coordinates ([l], [c], [h] degrees).
MarkerColor _marker(
  String code,
  double l,
  double c,
  double h, {
  String brandId = 'ohuhu_oahu',
  String? name,
  bool? blender,
}) {
  final double rad = h * math.pi / 180;
  final RgbColor rgb = oklabToRgb(
    OklabColor(l, c * math.cos(rad), c * math.sin(rad)),
  );
  return MarkerColor(
    brandId: brandId,
    newCode: code,
    newName: name ?? 'Name $code',
    oldCode: code,
    oldName: name ?? 'Name $code',
    hex: rgbToHex(rgb).toLowerCase(),
    sets: const <String>['classic_160'],
    blender: blender,
  );
}

double _lightness(MarkerColor color) => hexToOklab(color.hex).l;

double _chroma(MarkerColor color) {
  final OklabColor lab = hexToOklab(color.hex);
  return math.sqrt(lab.a * lab.a + lab.b * lab.b);
}

double _hue(MarkerColor color) {
  final OklabColor lab = hexToOklab(color.hex);
  return (math.atan2(lab.b, lab.a) * 180 / math.pi + 360) % 360;
}

double _signedHueDelta(double from, double to) {
  double delta = (to - from) % 360;
  if (delta > 180) delta -= 360;
  if (delta <= -180) delta += 360;
  return delta;
}

List<String> _codes(List<ShadowOption> options) => <String>[
  for (final ShadowOption o in options) o.color.newCode,
];

List<String> _ids(List<ShadowOption> options) => <String>[
  for (final ShadowOption o in options) o.color.colorId,
];

/// Verifies every structural and colour-math invariant of [set] relative to
/// [base] and [pool].
void _expectValidShadingSet(
  ShadingSet set,
  MarkerColor base,
  Iterable<MarkerColor> pool,
) {
  final Set<String> poolIds = <String>{
    for (final MarkerColor c in pool) c.colorId,
  };
  final OklabColor baseLab = hexToOklab(base.hex);
  final double baseC = math.sqrt(
    baseLab.a * baseLab.a + baseLab.b * baseLab.b,
  );
  final double baseH =
      (math.atan2(baseLab.b, baseLab.a) * 180 / math.pi + 360) % 360;
  final bool isNeutralBase = baseC < ShadingRules.neutralBaseChroma;
  final bool atPole =
      !isNeutralBase &&
      (hueDistance(baseH, ShadingRules.warmPoleHue) <=
              ShadingRules.poleExclusionHalfAngle ||
          hueDistance(baseH, ShadingRules.coolPoleHue) <=
              ShadingRules.poleExclusionHalfAngle);
  final int warmSign =
      baseH > ShadingRules.warmPoleHue && baseH < ShadingRules.blueBiasStart
      ? -1
      : 1;

  expect(set.base.colorId, base.colorId);
  expect(
    set.isEmpty,
    set.warm.isEmpty && set.cool.isEmpty && set.neutral.isEmpty,
  );
  expect(
    set.isNotEmpty,
    set.warm.isNotEmpty || set.cool.isNotEmpty || set.neutral.isNotEmpty,
  );

  if (atPole) {
    expect(set.warm, isEmpty, reason: 'warm must be empty at pole: ${base.colorId}');
    expect(set.cool, isEmpty, reason: 'cool must be empty at pole: ${base.colorId}');
  }

  final Set<String> seenAcrossLists = <String>{};
  for (final ShadowTemperature temp in ShadowTemperature.values) {
    final List<ShadowOption> list = set.forTemperature(temp);
    expect(list.length, lessThanOrEqualTo(ShadingRules.maxOptions));

    double prevL = baseLab.l;
    for (final ShadowOption opt in list) {
      expect(opt.color.colorId, isNot(base.colorId));
      expect(poolIds.contains(opt.color.colorId), isTrue);
      expect(isColourlessBlender(opt.color), isFalse);
      // Disjoint across all three lists and no duplicates within a list.
      expect(
        seenAcrossLists.add(opt.color.colorId),
        isTrue,
        reason: 'duplicate marker ${opt.color.colorId} for base ${base.colorId}',
      );

      final OklabColor lab = hexToOklab(opt.color.hex);
      final double c = math.sqrt(lab.a * lab.a + lab.b * lab.b);
      final double h = (math.atan2(lab.b, lab.a) * 180 / math.pi + 360) % 360;
      final double expectedStep = lab.l - prevL;
      expect(opt.lightnessStep, closeTo(expectedStep, 1e-9));
      expect(opt.lightnessStep, lessThan(0));
      expect(
        -opt.lightnessStep,
        inInclusiveRange(
          ShadingRules.minStep - 1e-9,
          ShadingRules.maxStep + 1e-9,
        ),
        reason: '${base.colorId} -> ${opt.color.colorId} ($temp)',
      );
      expect(opt.deltaE, closeTo(deltaEOklab(baseLab, lab), 1e-9));

      final double expectedShift =
          math.min(baseC, c) < ShadingRules.hueNoiseChroma
          ? 0.0
          : _signedHueDelta(baseH, h);
      expect(opt.hueShift, closeTo(expectedShift, 1e-9));

      if (isNeutralBase) {
        expect(
          c,
          lessThanOrEqualTo(ShadingRules.maxNeutralBaseShadowChroma + 1e-9),
        );
        if (temp == ShadowTemperature.neutral) {
          expect(c, lessThan(ShadingRules.neutralTintChroma + 1e-9));
        } else {
          expect(c, greaterThanOrEqualTo(ShadingRules.neutralTintChroma - 1e-9));
        }
      } else if (temp == ShadowTemperature.warm) {
        expect(
          opt.hueShift * warmSign,
          inInclusiveRange(
            ShadingRules.minTemperatureHueShift - 1e-9,
            ShadingRules.maxTemperatureHueShift + 1e-9,
          ),
          reason: 'warm shift for ${base.colorId} -> ${opt.color.colorId}',
        );
      } else if (temp == ShadowTemperature.cool) {
        expect(
          opt.hueShift * -warmSign,
          inInclusiveRange(
            ShadingRules.minTemperatureHueShift - 1e-9,
            ShadingRules.maxTemperatureHueShift + 1e-9,
          ),
          reason: 'cool shift for ${base.colorId} -> ${opt.color.colorId}',
        );
      }

      prevL = lab.l;
    }
  }
}

void main() {
  group('findShadingSet — synthetic rules', () {
    test('separates warm, cool and neutral shadows ordered light to dark', () {
      // Green base (H = 145): warm shifts toward yellow/olive (-H), cool
      // shifts toward teal/blue (+H), neutral stays near 145.
      final MarkerColor base = _marker('G0', 0.78, 0.10, 145);
      final List<MarkerColor> pool = <MarkerColor>[
        base,
        // Warm (olive / yellow-green, decreasing H)
        _marker('W1', 0.69, 0.10, 128),
        _marker('W2', 0.60, 0.10, 122),
        _marker('W3', 0.51, 0.10, 116),
        // Cool (emerald / pine / teal, increasing H)
        _marker('C1', 0.69, 0.10, 162),
        _marker('C2', 0.60, 0.10, 168),
        _marker('C3', 0.51, 0.10, 174),
        // Neutral (same hue)
        _marker('N1', 0.69, 0.09, 145),
        _marker('N2', 0.60, 0.08, 147),
        _marker('N3', 0.51, 0.07, 143),
      ];

      final ShadingSet result = findShadingSet(base, pool);
      _expectValidShadingSet(result, base, pool);
      expect(_codes(result.warm), <String>['W1', 'W2', 'W3']);
      expect(_codes(result.cool), <String>['C1', 'C2', 'C3']);
      expect(_codes(result.neutral), <String>['N1', 'N2', 'N3']);

      // Warm hue shifts are negative (toward 42°), cool are positive (toward 256°).
      for (final ShadowOption o in result.warm) {
        expect(o.hueShift, lessThan(-ShadingRules.minTemperatureHueShift));
      }
      for (final ShadowOption o in result.cool) {
        expect(o.hueShift, greaterThan(ShadingRules.minTemperatureHueShift));
      }
      for (final ShadowOption o in result.neutral) {
        expect(o.hueShift.abs(), lessThan(ShadingRules.minTemperatureHueShift));
      }
    });

    test('yellow shifts warm through ochre/orange and cool through olive/green', () {
      final MarkerColor yellow = _marker('Y0', 0.90, 0.14, 104);
      final List<MarkerColor> pool = <MarkerColor>[
        yellow,
        // Ochre / amber / orange (warm shadows of yellow)
        _marker('OCH1', 0.81, 0.13, 88),
        _marker('OCH2', 0.72, 0.12, 76),
        _marker('OCH3', 0.63, 0.11, 66),
        // Olive / green (cool shadows of yellow)
        _marker('OLV1', 0.81, 0.12, 120),
        _marker('OLV2', 0.72, 0.11, 130),
        _marker('OLV3', 0.63, 0.10, 140),
        // Same-hue dark yellow / muted mustard
        _marker('YN1', 0.81, 0.12, 103),
        _marker('YN2', 0.72, 0.10, 105),
      ];

      final ShadingSet result = findShadingSet(yellow, pool);
      _expectValidShadingSet(result, yellow, pool);
      expect(_codes(result.warm), <String>['OCH1', 'OCH2', 'OCH3']);
      expect(_codes(result.cool), <String>['OLV1', 'OLV2', 'OLV3']);
      expect(_codes(result.neutral), <String>['YN1', 'YN2']);
    });

    test('handles hue wrap-around across 0°/360° on pink and red bases', () {
      // Pink at H = 356°: warm goes through 0° toward red-orange (+H), cool
      // goes toward magenta/violet (-H).
      final MarkerColor pink = _marker('P0', 0.82, 0.09, 356);
      final List<MarkerColor> pool = <MarkerColor>[
        pink,
        _marker('PW1', 0.73, 0.09, 14), // +18° across 0°
        _marker('PW2', 0.64, 0.09, 24), // +28° across 0°
        _marker('PC1', 0.73, 0.09, 338), // -18°
        _marker('PC2', 0.64, 0.09, 328), // -28°
        _marker('PN1', 0.73, 0.08, 359), // +3° across 0°
      ];

      final ShadingSet result = findShadingSet(pink, pool);
      _expectValidShadingSet(result, pink, pool);
      expect(_codes(result.warm), <String>['PW1', 'PW2']);
      expect(_codes(result.cool), <String>['PC1', 'PC2']);
      expect(_codes(result.neutral), <String>['PN1']);
      expect(result.warm.first.hueShift, closeTo(18, 2));
      expect(result.cool.first.hueShift, closeTo(-18, 2));
    });

    test('enforces hue shift bounds and refuses jumps to unrelated colours', () {
      final MarkerColor base = _marker('G0', 0.78, 0.10, 145);
      final List<MarkerColor> pool = <MarkerColor>[
        base,
        // Shift too small (< minTemperatureHueShift = 8°): goes to neutral, not warm/cool.
        _marker('NEAR_W', 0.69, 0.10, 140),
        _marker('NEAR_C', 0.60, 0.10, 150),
        // Shift too large (> maxTemperatureHueShift = 42°): excluded completely.
        _marker('FAR_W', 0.69, 0.10, 90), // -55°
        _marker('FAR_C', 0.69, 0.10, 200), // +55°
      ];

      final ShadingSet result = findShadingSet(base, pool);
      _expectValidShadingSet(result, base, pool);
      expect(result.warm, isEmpty);
      expect(result.cool, isEmpty);
      expect(_codes(result.neutral), <String>['NEAR_W', 'NEAR_C']);
    });

    test('prevents a warm shadow from overshooting past the pole', () {
      // Orange at H = 60 (18° from warmPoleHue = 42°): -36° is within
      // maxTemperatureHueShift, but overshoots the pole by 18° into crimson.
      final MarkerColor orange = _marker('O0', 0.78, 0.08, 60);
      final List<MarkerColor> pool = <MarkerColor>[
        orange,
        _marker('OK_WARM', 0.69, 0.08, 38), // overshoot 4° <= 15°
        _marker('CRIMSON', 0.69, 0.08, 24), // overshoot 18° > 15°
      ];

      final ShadingSet result = findShadingSet(orange, pool);
      _expectValidShadingSet(result, orange, pool);
      expect(_codes(result.warm), <String>['OK_WARM']);
      expect(result.cool, isEmpty);
    });

    test('sky blues warm toward violet and cool toward teal', () {
      final MarkerColor sky = _marker('B0', 0.78, 0.08, 240);
      final List<MarkerColor> pool = <MarkerColor>[
        sky,
        _marker('TEAL', 0.69, 0.08, 222),
        _marker('SAME', 0.69, 0.08, 242),
        _marker('COBALT', 0.69, 0.08, 256), // at the pole: neither
        _marker('VIOLET', 0.69, 0.08, 268),
      ];

      final ShadingSet result = findShadingSet(sky, pool);
      _expectValidShadingSet(result, sky, pool);
      expect(_codes(result.warm), <String>['VIOLET']);
      expect(_codes(result.cool), <String>['TEAL']);
      expect(_codes(result.neutral), <String>['SAME']);
    });

    test('accepts desaturated same-hue darks as neutral, rejects pure greys on vivid base', () {
      // Base C = 0.09 -> neutralFloor = 0.015, tempFloor = 0.0225.
      final MarkerColor base = _marker('R0', 0.70, 0.09, 15);
      final List<MarkerColor> pool = <MarkerColor>[
        base,
        // Pure achromatic grey (C < hueNoiseChroma): must not shadow a chromatic base.
        _marker('GREY', 0.61, 0.002, 15),
        // Muted same-family dark (C = 0.018: >= neutralFloor, < tempFloor,
        // chroma step 0.072 <= maxChromaStep 0.09, hue shift 12° <= 18°):
        // neutral, never warm.
        _marker('MUTED', 0.61, 0.018, 27),
      ];

      final ShadingSet result = findShadingSet(base, pool);
      _expectValidShadingSet(result, base, pool);
      expect(result.warm, isEmpty);
      expect(result.cool, isEmpty);
      expect(_codes(result.neutral), <String>['MUTED']);
    });

    test('enforces minStep, maxStep, maxOptions and prefers even progressions', () {
      final MarkerColor base = _marker('G0', 0.85, 0.10, 145);
      final List<MarkerColor> pool = <MarkerColor>[
        base,
        _marker('LIGHTER', 0.92, 0.10, 145), // lighter than base
        _marker('TOO_CLOSE', 0.83, 0.10, 145), // drop 0.02 < 0.04
        _marker('TOO_FAR', 0.30, 0.10, 145), // unreachable gap
        // Four valid steps at 0.09 spacing; only up to 3 are returned.
        _marker('N1', 0.76, 0.10, 145),
        _marker('N2', 0.67, 0.10, 145),
        _marker('N3', 0.58, 0.10, 145),
        _marker('N4', 0.49, 0.10, 145),
        // Uneven alternative at 0.80 (drop 0.05) should lose to N1 (drop 0.09).
        _marker('UNEVEN', 0.80, 0.10, 145),
      ];

      final ShadingSet result = findShadingSet(base, pool);
      _expectValidShadingSet(result, base, pool);
      expect(result.neutral, hasLength(ShadingRules.maxOptions));
      expect(_codes(result.neutral), <String>['N1', 'N2', 'N3']);
    });

    test('rejects chroma jumps above maxChromaStep or maxShadowChromaGain', () {
      final MarkerColor pale = _marker('P0', 0.84, 0.04, 145);
      final List<MarkerColor> pool = <MarkerColor>[
        pale,
        // Vivid green with C = 0.14 (+0.10 gain > maxShadowChromaGain 0.075).
        _marker('NEON', 0.75, 0.14, 165),
        // Gentle cool shadow with C = 0.06 (+0.02 gain).
        _marker('SOFT', 0.75, 0.06, 165),
      ];

      final ShadingSet result = findShadingSet(pale, pool);
      _expectValidShadingSet(result, pale, pool);
      expect(_codes(result.cool), <String>['SOFT']);
    });

    test('never shares a marker across warm, cool and neutral in a dense pool', () {
      final MarkerColor base = _marker('BASE', 0.82, 0.10, 150);
      final List<MarkerColor> pool = <MarkerColor>[base];
      int id = 0;
      for (final double l in <double>[0.75, 0.68, 0.61, 0.54, 0.47]) {
        for (int h = 0; h < 360; h += 5) {
          for (final double c in <double>[0.018, 0.06, 0.10]) {
            pool.add(_marker('M${id++}', l, c, h.toDouble()));
          }
        }
      }

      final ShadingSet result = findShadingSet(base, pool);
      _expectValidShadingSet(result, base, pool);
      expect(result.warm, hasLength(3));
      expect(result.cool, hasLength(3));
      expect(result.neutral, hasLength(3));
    });
  });

  group('findShadingSet — neutral bases', () {
    test('neutral grey base receives warm, cool and neutral greys by tint', () {
      final MarkerColor grey = _marker('NG0', 0.85, 0.0, 0);
      final List<MarkerColor> pool = <MarkerColor>[
        grey,
        // Warm greys (warm hue sector, subtle chroma)
        _marker('WG1', 0.76, 0.011, 85),
        _marker('WG2', 0.67, 0.011, 85),
        _marker('WG3', 0.58, 0.011, 85),
        // Cool greys (cool hue sector, subtle chroma)
        _marker('CG1', 0.76, 0.011, 235),
        _marker('CG2', 0.67, 0.011, 235),
        _marker('CG3', 0.58, 0.011, 235),
        // Neutral greys (achromatic, C < neutralTintChroma)
        _marker('NG1', 0.76, 0.001, 0),
        _marker('NG2', 0.67, 0.001, 0),
        _marker('NG3', 0.58, 0.001, 0),
        // Vivid colours must be excluded for a neutral base.
        _marker('VIVID_RED', 0.76, 0.12, 30),
        _marker('VIVID_BLUE', 0.76, 0.12, 240),
      ];

      final ShadingSet result = findShadingSet(grey, pool);
      _expectValidShadingSet(result, grey, pool);
      expect(_codes(result.warm), <String>['WG1', 'WG2', 'WG3']);
      expect(_codes(result.cool), <String>['CG1', 'CG2', 'CG3']);
      expect(_codes(result.neutral), <String>['NG1', 'NG2', 'NG3']);
      // Base has C = 0 (< hueNoiseChroma), so every hueShift is 0.
      for (final ShadowOption o in <ShadowOption>[
        ...result.warm,
        ...result.cool,
        ...result.neutral,
      ]) {
        expect(o.hueShift, 0.0);
      }
    });

    test('warm grey and cool grey bases still classify shadows by candidate tint', () {
      final MarkerColor warmGrey = _marker('WG0', 0.85, 0.010, 95);
      final MarkerColor coolGrey = _marker('CG0', 0.85, 0.010, 240);
      final List<MarkerColor> pool = <MarkerColor>[
        warmGrey,
        coolGrey,
        _marker('WG1', 0.76, 0.010, 95),
        _marker('CG1', 0.76, 0.010, 240),
        _marker('NG1', 0.76, 0.001, 0),
      ];

      final ShadingSet fromWarm = findShadingSet(warmGrey, pool);
      _expectValidShadingSet(fromWarm, warmGrey, pool);
      expect(_codes(fromWarm.warm), <String>['WG1']);
      expect(_codes(fromWarm.cool), <String>['CG1']);
      expect(_codes(fromWarm.neutral), <String>['NG1']);

      final ShadingSet fromCool = findShadingSet(coolGrey, pool);
      _expectValidShadingSet(fromCool, coolGrey, pool);
      expect(_codes(fromCool.warm), <String>['WG1']);
      expect(_codes(fromCool.cool), <String>['CG1']);
      expect(_codes(fromCool.neutral), <String>['NG1']);
    });
  });

  group('findShadingSet — ambiguous bases at temperature extremes', () {
    test('red-orange at the warm pole returns empty warm and cool, keeps neutral', () {
      final MarkerColor redOrange = _marker(
        'RO0',
        0.72,
        0.14,
        ShadingRules.warmPoleHue,
      );
      final List<MarkerColor> pool = <MarkerColor>[
        redOrange,
        _marker('CRIMSON', 0.63, 0.14, ShadingRules.warmPoleHue - 20),
        _marker('OCHRE', 0.63, 0.14, ShadingRules.warmPoleHue + 20),
        _marker('NEUT1', 0.63, 0.13, ShadingRules.warmPoleHue + 2),
        _marker('NEUT2', 0.54, 0.12, ShadingRules.warmPoleHue - 2),
      ];

      final ShadingSet result = findShadingSet(redOrange, pool);
      _expectValidShadingSet(result, redOrange, pool);
      expect(result.warm, isEmpty);
      expect(result.cool, isEmpty);
      expect(_codes(result.neutral), <String>['NEUT1', 'NEUT2']);
    });

    test('pure blue at the cool pole returns empty warm and cool, keeps neutral', () {
      final MarkerColor blue = _marker(
        'B0',
        0.72,
        0.12,
        ShadingRules.coolPoleHue,
      );
      final List<MarkerColor> pool = <MarkerColor>[
        blue,
        _marker('TEAL', 0.63, 0.12, ShadingRules.coolPoleHue - 20),
        _marker('VIOLET', 0.63, 0.12, ShadingRules.coolPoleHue + 20),
        _marker('NAVY1', 0.63, 0.11, ShadingRules.coolPoleHue - 1),
        _marker('NAVY2', 0.54, 0.10, ShadingRules.coolPoleHue + 1),
      ];

      final ShadingSet result = findShadingSet(blue, pool);
      _expectValidShadingSet(result, blue, pool);
      expect(result.warm, isEmpty);
      expect(result.cool, isEmpty);
      expect(_codes(result.neutral), <String>['NAVY1', 'NAVY2']);
    });

    test('bases clearly outside the pole exclusion zones get warm and cool', () {
      // Just outside warm pole (42 + 16 = 58°: orange).
      final MarkerColor orange = _marker('O0', 0.78, 0.12, 58);
      final List<MarkerColor> pool = <MarkerColor>[
        orange,
        _marker('WARM', 0.69, 0.12, 42),
        _marker('COOL', 0.69, 0.12, 76),
        _marker('NEUT', 0.69, 0.11, 58),
      ];

      final ShadingSet result = findShadingSet(orange, pool);
      _expectValidShadingSet(result, orange, pool);
      expect(_codes(result.warm), <String>['WARM']);
      expect(_codes(result.cool), <String>['COOL']);
      expect(_codes(result.neutral), <String>['NEUT']);
    });
  });

  group('findShadingSet — filtering, edge cases, brands and determinism', () {
    test('empty collection, base-only, and black return empty shading sets', () {
      final MarkerColor base = _marker('G0', 0.75, 0.10, 145);
      expect(findShadingSet(base, const <MarkerColor>[]).isEmpty, isTrue);
      expect(findShadingSet(base, <MarkerColor>[base]).isEmpty, isTrue);

      final MarkerColor black = MarkerColor(
        newCode: '120',
        newName: 'Black',
        oldCode: '120',
        oldName: 'Black',
        hex: '000000',
        sets: const <String>['classic_160'],
      );
      expect(findShadingSet(black, <MarkerColor>[black, base]).isEmpty, isTrue);
    });

    test('leaves out colourless blenders and unreadable hex values', () {
      final MarkerColor base = _marker('G0', 0.80, 0.10, 145);
      final MarkerColor good = _marker('G1', 0.71, 0.10, 145);
      final MarkerColor codeZeroBlender = MarkerColor(
        newCode: '0',
        newName: 'Colorless Blender',
        oldCode: '0',
        oldName: 'Colorless Blender',
        hex: good.hex,
        sets: const <String>['classic_160'],
      );
      final MarkerColor namedBlender = MarkerColor(
        newCode: 'BL1',
        newName: 'Magic Blender',
        oldCode: 'BL1',
        oldName: 'Magic Blender',
        hex: good.hex,
        sets: const <String>['classic_160'],
      );
      final MarkerColor explicitBlender = _marker(
        'CUSTOM_BL',
        0.71,
        0.10,
        145,
        brandId: 'custom',
        blender: true,
      );
      final MarkerColor customNonBlenderZero = _marker(
        '0',
        0.62,
        0.10,
        145,
        brandId: 'custom',
        name: 'Custom Dark Green',
        blender: false,
      );
      final MarkerColor badHex = MarkerColor(
        newCode: 'BAD',
        newName: 'Broken',
        oldCode: 'BAD',
        oldName: 'Broken',
        hex: 'zzzzzz',
        sets: const <String>['classic_160'],
      );

      final ShadingSet result = findShadingSet(base, <MarkerColor>[
        base,
        codeZeroBlender,
        namedBlender,
        explicitBlender,
        badHex,
        good,
        customNonBlenderZero,
      ]);
      expect(_codes(result.neutral), <String>['G1', '0']);
      expect(result.neutral.last.color.brandId, 'custom');

      // Invalid base hex returns an empty ShadingSet without throwing.
      final ShadingSet invalidBase = findShadingSet(badHex, <MarkerColor>[good]);
      expect(invalidBase.isEmpty, isTrue);
      expect(invalidBase.base, same(badHex));
    });

    test('mixes brands, deduplicates by colorId and returns unmodifiable lists', () {
      final MarkerColor base = _marker('G0', 0.82, 0.10, 145, brandId: 'copic');
      final MarkerColor step1 = _marker(
        'G1',
        0.73,
        0.10,
        165,
        brandId: 'ohuhu_oahu',
      );
      final MarkerColor step2 = _marker('G2', 0.64, 0.10, 170, brandId: 'copic');
      // Same newCode as step1, different brand and darker: must not collide.
      final MarkerColor step3 = _marker(
        'G1',
        0.55,
        0.10,
        175,
        brandId: 'finecolour',
      );

      final ShadingSet result = findShadingSet(base, <MarkerColor>[
        base,
        step1,
        step1, // duplicate colorId
        step2,
        step3,
      ]);
      expect(_ids(result.cool), <String>[
        'ohuhu_oahu:G1',
        'copic:G2',
        'finecolour:G1',
      ]);
      expect(() => result.warm.add(result.cool.first), throwsUnsupportedError);
      expect(() => result.cool.clear(), throwsUnsupportedError);
      expect(() => result.neutral.clear(), throwsUnsupportedError);
    });

    test('is deterministic across shuffled inputs and exact ties across brands', () {
      final MarkerColor base = _marker('G0', 0.82, 0.10, 145);
      // Exact same hex across two brands and codes to exercise tie-breakers
      // (natural code order, then colorId).
      final MarkerColor tieA = _marker('B2', 0.73, 0.10, 165, brandId: 'copic');
      final MarkerColor tieB = _marker(
        'B2',
        0.73,
        0.10,
        165,
        brandId: 'ohuhu_oahu',
      );
      final MarkerColor tieC = _marker('B10', 0.73, 0.10, 165, brandId: 'copic');
      final MarkerColor tieW1 = _marker('W2', 0.73, 0.10, 125, brandId: 'copic');
      final MarkerColor tieW2 = _marker(
        'W10',
        0.73,
        0.10,
        125,
        brandId: 'copic',
      );
      final MarkerColor deepC = _marker(
        'B20',
        0.64,
        0.10,
        170,
        brandId: 'copic',
      );
      final MarkerColor deepN = _marker(
        'N1',
        0.73,
        0.10,
        145,
        brandId: 'ohuhu_oahu',
      );

      final List<MarkerColor> original = <MarkerColor>[
        base,
        tieC,
        tieB,
        tieA,
        tieW2,
        tieW1,
        deepC,
        deepN,
      ];
      final ShadingSet baseline = findShadingSet(base, original);
      // Natural sort puts B2 before B10, and colorId puts copic:B2 before ohuhu_oahu:B2.
      expect(_ids(baseline.cool), <String>['copic:B2', 'copic:B20']);
      expect(_ids(baseline.warm), <String>['copic:W2']);

      for (int seed = 1; seed <= 25; seed++) {
        final List<MarkerColor> shuffled = <MarkerColor>[...original]
          ..shuffle(math.Random(seed));
        final ShadingSet run = findShadingSet(base, shuffled);
        expect(_ids(run.warm), _ids(baseline.warm), reason: 'seed $seed warm');
        expect(_ids(run.cool), _ids(baseline.cool), reason: 'seed $seed cool');
        expect(
          _ids(run.neutral),
          _ids(baseline.neutral),
          reason: 'seed $seed neutral',
        );
      }
    });
  });

  group('findShadingSet — real Ohuhu and Copic catalogues', () {
    final List<MarkerColor> ohuhu = parseColors(
      File(MarkerBrand.ohuhuOahu.assetPath).readAsStringSync(),
      brand: MarkerBrand.ohuhuOahu,
    );
    final List<MarkerColor> copic = parseColors(
      File(MarkerBrand.copic.assetPath).readAsStringSync(),
      brand: MarkerBrand.copic,
    );

    for (final (String name, List<MarkerColor> catalogue)
        in <(String, List<MarkerColor>)>[
          ('Ohuhu', ohuhu),
          ('Copic', copic),
        ]) {
      test('$name: every marker satisfies all shading invariants', () {
        int total = 0;
        int withWarm = 0;
        int withCool = 0;
        int withNeutral = 0;

        for (final MarkerColor base in catalogue) {
          if (isColourlessBlender(base)) continue;
          total++;
          final ShadingSet result = findShadingSet(base, catalogue);
          _expectValidShadingSet(result, base, catalogue);
          if (result.warm.isNotEmpty) withWarm++;
          if (result.cool.isNotEmpty) withCool++;
          if (result.neutral.isNotEmpty) withNeutral++;
        }

        // Most markers in a full catalogue should get real suggestions.
        expect(withWarm / total, greaterThan(0.75), reason: '$name warm');
        expect(withCool / total, greaterThan(0.75), reason: '$name cool');
        expect(withNeutral / total, greaterThan(0.75), reason: '$name neutral');
      });
    }

    test('Copic greys map to W- warm, C- cool and N- neutral progressions', () {
      for (final String code in <String>['W-3', 'C-3', 'N-3']) {
        final MarkerColor base = copic.firstWhere(
          (MarkerColor c) => c.newCode == code,
        );
        final ShadingSet result = findShadingSet(base, copic);
        _expectValidShadingSet(result, base, copic);
        expect(result.warm, hasLength(3), reason: code);
        expect(result.cool, hasLength(3), reason: code);
        expect(result.neutral, hasLength(3), reason: code);
        expect(
          result.warm.every((ShadowOption o) => o.color.newCode.startsWith('W-')),
          isTrue,
          reason: '$code warm: ${_codes(result.warm)}',
        );
        expect(
          result.cool.every((ShadowOption o) => o.color.newCode.startsWith('C-')),
          isTrue,
          reason: '$code cool: ${_codes(result.cool)}',
        );
        expect(
          result.neutral.every(
            (ShadowOption o) => o.color.newCode.startsWith('N-'),
          ),
          isTrue,
          reason: '$code neutral: ${_codes(result.neutral)}',
        );
      }
    });

    test('Copic yellow Y15 goes warm through ochre/orange and cool through olive/green', () {
      final MarkerColor y15 = copic.firstWhere(
        (MarkerColor c) => c.newCode == 'Y15',
      );
      final ShadingSet result = findShadingSet(y15, copic);
      _expectValidShadingSet(result, y15, copic);
      expect(result.warm, hasLength(3));
      expect(result.cool, hasLength(3));
      expect(result.neutral, hasLength(3));
      // Warm shadows of yellow sit on the orange/ochre side (lower OKLCh hue);
      // cool shadows sit on the olive/green side (higher OKLCh hue).
      for (final ShadowOption o in result.warm) {
        expect(_hue(o.color), lessThan(_hue(y15)));
      }
      for (final ShadowOption o in result.cool) {
        expect(_hue(o.color), greaterThan(_hue(y15)));
      }
    });

    test('pole bases in Copic (YR07 red-orange) and Ohuhu (BV09 blue) leave warm/cool empty', () {
      final MarkerColor yr07 = copic.firstWhere(
        (MarkerColor c) => c.newCode == 'YR07',
      );
      final ShadingSet roResult = findShadingSet(yr07, copic);
      _expectValidShadingSet(roResult, yr07, copic);
      expect(roResult.warm, isEmpty);
      expect(roResult.cool, isEmpty);
      expect(roResult.neutral, isNotEmpty);

      final MarkerColor bv09 = ohuhu.firstWhere(
        (MarkerColor c) => c.newCode == 'BV09',
      );
      final ShadingSet blueResult = findShadingSet(bv09, ohuhu);
      _expectValidShadingSet(blueResult, bv09, ohuhu);
      expect(blueResult.warm, isEmpty);
      expect(blueResult.cool, isEmpty);
      expect(blueResult.neutral, isNotEmpty);
    });

    test('mixed Ohuhu + Copic collection is valid and invariant under shuffling', () {
      final List<MarkerColor> combined = <MarkerColor>[...ohuhu, ...copic];
      final MarkerColor base = copic.firstWhere(
        (MarkerColor c) => c.newCode == 'Y15',
      );
      final ShadingSet baseline = findShadingSet(base, combined);
      _expectValidShadingSet(baseline, base, combined);
      expect(baseline.warm, hasLength(3));
      expect(baseline.cool, hasLength(3));
      expect(baseline.neutral, hasLength(3));

      final List<MarkerColor> shuffled = <MarkerColor>[...combined]
        ..shuffle(math.Random(42));
      final ShadingSet second = findShadingSet(base, shuffled);
      expect(_ids(second.warm), _ids(baseline.warm));
      expect(_ids(second.cool), _ids(baseline.cool));
      expect(_ids(second.neutral), _ids(baseline.neutral));

      // Verify lightness monotonically decreases and chroma stays bounded.
      for (final ShadowTemperature t in ShadowTemperature.values) {
        final List<ShadowOption> opts = baseline.forTemperature(t);
        for (int i = 0; i + 1 < opts.length; i++) {
          expect(_lightness(opts[i].color), greaterThan(_lightness(opts[i + 1].color)));
          expect(
            (_chroma(opts[i].color) - _chroma(opts[i + 1].color)).abs(),
            lessThanOrEqualTo(ShadingRules.maxChromaStep + 1e-9),
          );
        }
      }
    });
  });
}
