import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/blending_chain.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/gradient_preview.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/purchase_advisor.dart';
import 'package:ink_lab/core/shading_set.dart';
import 'package:ink_lab/core/shadow_light.dart';

/// A marker whose OKLCh colour is exactly [l], [c], [h] (degrees).
MarkerColor _marker(
  String code,
  double l,
  double c,
  double h, {
  String brandId = 'ohuhu_oahu',
}) {
  final double rad = h * math.pi / 180;
  final RgbColor rgb = oklabToRgb(
    OklabColor(l, c * math.cos(rad), c * math.sin(rad)),
  );
  return MarkerColor(
    brandId: brandId,
    newCode: code,
    newName: 'Name $code',
    oldCode: code,
    oldName: 'Name $code',
    hex: rgbToHex(rgb).toLowerCase(),
    sets: const <String>['classic_160'],
  );
}

List<String> _codes(Iterable<MarkerColor> colors) => <String>[
  for (final MarkerColor c in colors) c.newCode,
];

void main() {
  group('findNearDuplicates', () {
    test('lists the owned markers under the threshold, closest first', () {
      final MarkerColor wanted = _marker('W', 0.60, 0.12, 250);
      final List<MarkerColor> owned = <MarkerColor>[
        _marker('far', 0.60, 0.12, 300),
        _marker('b-near', 0.612, 0.12, 250),
        _marker('a-nearer', 0.604, 0.12, 250),
        _marker('edge-out', 0.60 + DuplicateRules.threshold + 0.01, 0.12, 250),
      ];
      final List<NearDuplicate> found = findNearDuplicates(wanted, owned);
      expect(_codes(found.map((NearDuplicate d) => d.color)), <String>[
        'a-nearer',
        'b-near',
      ]);
      expect(found.every((NearDuplicate d) => d.deltaE < 0.02), isTrue);
      expect(found.first.deltaE, lessThan(found.last.deltaE));
    });

    test('the marker itself, and an unreadable hex, are never listed', () {
      final MarkerColor wanted = _marker('W', 0.60, 0.12, 250);
      final MarkerColor broken = MarkerColor(
        newCode: 'X',
        newName: 'X',
        oldCode: 'X',
        oldName: 'X',
        hex: 'not a colour',
        sets: const <String>[],
      );
      expect(
        findNearDuplicates(wanted, <MarkerColor>[wanted, broken]),
        isEmpty,
      );
      expect(findNearDuplicates(broken, <MarkerColor>[wanted]), isEmpty);
    });

    test('equal distances are broken by code order', () {
      final MarkerColor wanted = _marker('W', 0.60, 0.12, 250);
      final MarkerColor same = _marker('B10', 0.60, 0.12, 250);
      final MarkerColor twin = _marker('B2', 0.60, 0.12, 250);
      expect(
        _codes(
          findNearDuplicates(wanted, <MarkerColor>[
            same,
            twin,
          ]).map((NearDuplicate d) => d.color),
        ),
        <String>['B2', 'B10'],
      );
    });

    test('a custom threshold widens or narrows the answer', () {
      final MarkerColor wanted = _marker('W', 0.60, 0.12, 250);
      final MarkerColor other = _marker('O', 0.64, 0.12, 250);
      expect(findNearDuplicates(wanted, <MarkerColor>[other]), isEmpty);
      expect(
        findNearDuplicates(wanted, <MarkerColor>[other], threshold: 0.05),
        hasLength(1),
      );
    });
  });

  group('findShadowAndLight', () {
    // A blue family from light to dark, 0.09 of lightness apart.
    final List<MarkerColor> blues = <MarkerColor>[
      for (int i = 0; i < 7; i++) _marker('B$i', 0.90 - i * 0.09, 0.10, 250),
    ];

    test('picks the closest darker and the closest lighter of the family', () {
      final MarkerColor base = blues[3];
      final ShadowLight result = findShadowAndLight(base, blues);
      expect(result.shadow!.color.newCode, 'B4');
      expect(result.light!.color.newCode, 'B2');
      expect(result.shadow!.lightnessStep, lessThan(0));
      expect(result.light!.lightnessStep, greaterThan(0));
      expect(result.isEmpty, isFalse);
    });

    test(
      'the lightest has a shadow but no light, and the darkest the reverse',
      () {
        expect(findShadowAndLight(blues.first, blues).light, isNull);
        expect(findShadowAndLight(blues.first, blues).shadow, isNotNull);
        expect(findShadowAndLight(blues.last, blues).shadow, isNull);
        expect(findShadowAndLight(blues.last, blues).light, isNotNull);
      },
    );

    test('another hue is not in the family', () {
      final MarkerColor base = blues[3];
      final List<MarkerColor> owned = <MarkerColor>[
        _marker('red-dark', 0.40, 0.12, 25),
        _marker('red-light', 0.80, 0.12, 25),
        _marker('green-dark', 0.40, 0.12, 145),
      ];
      expect(findShadowAndLight(base, owned).isEmpty, isTrue);
    });

    test('a marker that looks the same is neither a shadow nor a light', () {
      final MarkerColor base = blues[3];
      final MarkerColor twin = _marker(
        'twin',
        0.90 - 3 * 0.09 - BlendingRules.minStep / 2,
        0.10,
        250,
      );
      expect(findShadowAndLight(base, <MarkerColor>[twin]).isEmpty, isTrue);
    });

    test('a grey takes greys only', () {
      final MarkerColor grey = _marker('G5', 0.55, 0.005, 250);
      final List<MarkerColor> owned = <MarkerColor>[
        _marker('G2', 0.80, 0.004, 100),
        _marker('G8', 0.30, 0.004, 100),
        _marker('B-dark', 0.35, 0.10, 250),
      ];
      final ShadowLight result = findShadowAndLight(grey, owned);
      expect(result.light!.color.newCode, 'G2');
      expect(result.shadow!.color.newCode, 'G8');
    });

    test('the closest wins, not the first, and the blender is skipped', () {
      final MarkerColor base = _marker('M', 0.60, 0.10, 250);
      final MarkerColor blender = MarkerColor(
        newCode: '0',
        newName: 'Colorless Blender',
        oldCode: '0',
        oldName: 'Colorless Blender',
        hex: _marker('x', 0.55, 0.10, 250).hex,
        sets: const <String>[],
      );
      final ShadowLight result = findShadowAndLight(base, <MarkerColor>[
        _marker('D3', 0.30, 0.10, 250),
        blender,
        _marker('D1', 0.50, 0.10, 250),
        _marker('D2', 0.40, 0.10, 250),
      ]);
      expect(result.shadow!.color.newCode, 'D1');
      expect(result.shadow!.deltaE, closeTo(0.10, 0.01));
    });

    test('the hue window is the one of the blending chains', () {
      final MarkerColor base = _marker('M', 0.60, 0.12, 250);
      final MarkerColor inside = _marker(
        'in',
        0.40,
        0.12,
        250 + BlendingRules.narrowHue - 2,
      );
      final MarkerColor outside = _marker(
        'out',
        0.30,
        0.12,
        250 + BlendingRules.narrowHue + 6,
      );
      expect(inSameHueFamily(base, inside), isTrue);
      expect(inSameHueFamily(base, outside), isFalse);
      expect(
        findShadowAndLight(base, <MarkerColor>[
          inside,
          outside,
        ]).shadow!.color.newCode,
        'in',
      );
    });
  });

  group('buildGradientPreview', () {
    // Blues from light to dark, 0.09 apart, ten of them.
    final List<MarkerColor> blues = <MarkerColor>[
      for (int i = 0; i < 10; i++) _marker('B$i', 0.95 - i * 0.09, 0.10, 250),
    ];

    test('the strip goes from one marker to the other in OKLab', () {
      final GradientPreview preview = buildGradientPreview(
        blues.first,
        blues.last,
        owned: blues,
      );
      expect(preview.stops, hasLength(GradientRules.samples));
      expect(
        deltaEOklab(
          hexToOklab(preview.stops.first),
          hexToOklab(blues.first.hex),
        ),
        lessThan(0.005),
      );
      expect(
        deltaEOklab(hexToOklab(preview.stops.last), hexToOklab(blues.last.hex)),
        lessThan(0.005),
      );
      // Halfway the lightness is the mean: mixed in OKLab, not in sRGB.
      final double middle =
          (hexToOklab(blues.first.hex).l + hexToOklab(blues.last.hex).l) / 2;
      final double l =
          (hexToOklab(preview.stops[5]).l + hexToOklab(preview.stops[6]).l) / 2;
      expect(l, closeTo(middle, 0.02));
    });

    test('the owned markers between the two are the steps, in order', () {
      final GradientPreview preview = buildGradientPreview(
        blues.first,
        blues.last,
        owned: blues,
      );
      expect(preview.picks, isNotEmpty);
      expect(preview.picks.length, lessThanOrEqualTo(GradientRules.maxSteps));
      final List<double> lightness = <double>[
        for (final GradientPick p in preview.picks) hexToOklab(p.color.hex).l,
      ];
      expect(
        lightness,
        orderedEquals(<double>[...lightness]..sort((a, b) => b.compareTo(a))),
        reason: 'from the first marker to the second, light to dark',
      );
      // The ends are never their own steps, and a marker is used once.
      final Set<String> ids = <String>{
        for (final GradientPick p in preview.picks) p.color.colorId,
      };
      expect(ids, hasLength(preview.picks.length));
      expect(ids.contains(blues.first.colorId), isFalse);
      expect(ids.contains(blues.last.colorId), isFalse);
      expect(preview.missing, isNull, reason: 'a full family has no gap');
    });

    test('nearby blues of similar chroma blend directly', () {
      final GradientPreview preview = buildGradientPreview(
        blues[0],
        blues[1],
        owned: blues,
      );
      expect(preview.isDirect, isTrue);
      expect(preview.picks, isEmpty);
      expect(preview.missing, isNull);
    });

    test('a direct route checks both sides of the chroma jump cutoff', () {
      final a = _marker('A', 0.62, 0.04, 35);
      final middle = _marker('M', 0.62, 0.085, 35);
      final below = _marker('B1', 0.62, 0.128, 35);
      final above = _marker('B2', 0.62, 0.132, 35);
      expect(buildGradientPreview(a, below, owned: [middle]).isDirect, isTrue);
      expect(
        buildGradientPreview(a, above, owned: [middle]).picks.single.color,
        middle,
      );
    });

    test('a direct route checks both sides of the off-path cutoff', () {
      final a = _marker('A', 0.62, 0.04, 35);
      final b = _marker('B', 0.62, 0.16, 35);
      final inside = _marker('M1', 0.677, 0.10, 35);
      final outside = _marker('M2', 0.683, 0.10, 35);
      expect(
        buildGradientPreview(a, b, owned: [inside]).picks.single.color,
        inside,
      );
      expect(buildGradientPreview(a, b, owned: [outside]).isDirect, isTrue);
    });

    test(
      'a direct route checks both sides of the six-degree hue detour cutoff',
      () {
        final a = _marker('A', 0.62, 0.04, 30);
        final b = _marker('B', 0.62, 0.15, 34);
        final inside = _marker('M1', 0.62, 0.095, 25);
        final outside = _marker('M2', 0.62, 0.095, 23);
        expect(
          buildGradientPreview(a, b, owned: [inside]).picks.single.color,
          inside,
        );
        expect(buildGradientPreview(a, b, owned: [outside]).isDirect, isTrue);
      },
    );

    test('a gap is filled with the closest marker the user does not own', () {
      // The user owns only the ends and the second one from the dark end.
      final List<MarkerColor> owned = <MarkerColor>[
        blues.first,
        blues[8],
        blues.last,
      ];
      final GradientPreview preview = buildGradientPreview(
        blues.first,
        blues.last,
        owned: owned,
        catalogue: blues,
      );
      expect(preview.missing, isNotNull);
      expect(
        owned.map((c) => c.colorId),
        isNot(contains(preview.missing!.colorId)),
      );
      // It sits in the middle of the biggest gap: the light half of the path.
      expect(preview.missingT, lessThan(0.6));
      expect(
        preview.missingOffPath,
        lessThanOrEqualTo(GradientRules.maxOffPath),
      );
    });

    test('a marker far from the path is not a step', () {
      final MarkerColor red = _marker('R', 0.55, 0.15, 25);
      final GradientPreview preview = buildGradientPreview(
        blues.first,
        blues.last,
        owned: <MarkerColor>[red],
      );
      expect(preview.picks, isEmpty);
      expect(preview.isDirect, isFalse);
    });

    test('a blender is never a step or a purchase', () {
      final MarkerColor blender = MarkerColor(
        newCode: '0',
        newName: 'Colorless Blender',
        oldCode: '0',
        oldName: 'Colorless Blender',
        hex: blues[4].hex,
        sets: const <String>[],
      );
      final GradientPreview preview = buildGradientPreview(
        blues.first,
        blues.last,
        owned: <MarkerColor>[blender],
        catalogue: <MarkerColor>[blender],
      );
      expect(preview.picks, isEmpty);
      expect(preview.missing, isNull);
    });
  });

  group('with the real catalogues', () {
    late List<MarkerColor> oahu;
    late List<MarkerColor> everything;

    setUpAll(() async {
      final MarkerRepository repo = MarkerRepository(
        loadAsset: (String path) => File(path).readAsStringSync(),
      );
      oahu = ownedColors(
        colors: await repo.loadColors(MarkerBrand.ohuhuOahu),
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: const <String>{'classic_160'},
      );
      everything = <MarkerColor>[
        for (final MarkerBrand b in MarkerBrand.values)
          ...await repo.loadColors(b),
      ];
    });

    // Recorded from the original unprepared algorithms on the same fixtures.
    const baseline = <int, int>{
      100: 1297872682,
      859: 34190968,
      3405: 238543850,
    };
    for (final size in baseline.keys) {
      test('ordered neighbour results for a pool of $size', () {
        final pool = List<MarkerColor>.generate(
          size,
          (index) => everything[index % everything.length],
        );
        final prepared = pool.map(BlendingNode.tryOf).nonNulls.toList();
        final duplicates = NearDuplicateIndex.prepared(prepared);
        final fingerprint = StringBuffer();
        void add(MarkerColor color, double distance, [double? step]) {
          fingerprint.write('${color.colorId}:${distance.toStringAsFixed(10)}');
          if (step != null) fingerprint.write(':${step.toStringAsFixed(10)}');
          fingerprint.write(',');
        }

        for (var index = 0; index < 20; index++) {
          final marker = pool[index * (size - 1) ~/ 19];
          final node = BlendingNode(marker);
          final light = findShadowAndLightPrepared(node, prepared);
          final shade = findShadingSetPrepared(node, prepared);
          for (final step in [light.shadow, light.light]) {
            if (step != null) add(step.color, step.deltaE, step.lightnessStep);
            fingerprint.write('|');
          }
          for (final temperature in ShadowTemperature.values) {
            for (final option in shade.forTemperature(temperature)) {
              add(option.color, option.deltaE, option.lightnessStep);
            }
            fingerprint.write('|');
          }
          for (final duplicate in duplicates.findPrepared(node)) {
            add(duplicate.color, duplicate.deltaE);
          }
          fingerprint.write('\n');
        }

        var digest = 0;
        for (final codeUnit in fingerprint.toString().codeUnits) {
          digest = (digest * 31 + codeUnit) & 0x7fffffff;
        }
        expect(digest, baseline[size]);
      });
    }

    test(
      'a collection of 160 markers has few near-duplicates of a new one',
      () {
        int total = 0, with_ = 0, outside = 0;
        for (final MarkerColor c in everything) {
          if (oahu.any((MarkerColor o) => o.colorId == c.colorId)) continue;
          outside++;
          final int n = findNearDuplicates(c, oahu).length;
          total += n;
          if (n > 0) with_++;
        }
        // Documented in DuplicateRules: a handful at most, not a wall of them.
        expect(total / outside, lessThan(3));
        expect(with_ / outside, lessThan(0.9));
      },
    );

    test(
      'most Oahu markers have a shadow or a light in the same collection',
      () {
        int both = 0, either = 0;
        for (final MarkerColor c in oahu) {
          final ShadowLight r = findShadowAndLight(c, oahu);
          if (r.shadow != null && r.light != null) both++;
          if (!r.isEmpty) either++;
        }
        expect(either / oahu.length, greaterThan(0.9));
        expect(both / oahu.length, greaterThan(0.5));
      },
    );

    test(
      'direct chroma jumps choose the nearest continuous owned midpoint',
      () async {
        final repo = MarkerRepository(
          loadAsset: (path) => File(path).readAsStringSync(),
        );
        final ohuhu = await repo.loadColors(MarkerBrand.ohuhuOahu);
        final retail = ownedColors(
          colors: ohuhu,
          brand: MarkerBrand.ohuhuOahu,
          ownedSetIds: {'classic_120'},
        );
        final copic = await repo.loadColors(MarkerBrand.copic);
        MarkerColor lookup(List<MarkerColor> range, String code) =>
            range.firstWhere((c) => c.newCode == code);
        final a = lookup(retail, 'GG10');
        final b = lookup(retail, 'YR07');
        final middle = lookup(retail, 'Y66');
        for (final (from, to) in [(a, b), (b, a)]) {
          final result = buildGradientPreview(from, to, owned: retail);
          expect(result.isDirect, isFalse);
          expect(result.slots, 1);
          expect(result.missing, isNull);
          expect(result.stops, hasLength(12));
          expect(result.picks.single.color, middle);
          expect(result.picks.single.t, 0.5);
          expect(result.picks.single.offPath, closeTo(0.00841, 0.00001));
        }
        expect(
          deltaEOklab(hexToOklab(a.hex), hexToOklab(middle.hex)),
          closeTo(0.06785, 0.00001),
        );
        expect(
          deltaEOklab(hexToOklab(b.hex), hexToOklab(middle.hex)),
          closeTo(0.06457, 0.00001),
        );
        expect(
          buildGradientPreview(
            a,
            b,
            owned: [a, b],
            catalogue: [middle],
          ).isDirect,
          isTrue,
        );
        for (final (range, from, to) in [
          (retail, 'E513', 'V214'),
          (copic, 'C-6', 'G99'),
        ]) {
          final result = buildGradientPreview(
            lookup(range, from),
            lookup(range, to),
            owned: range,
          );
          expect(result.isDirect, isTrue, reason: '$from to $to');
          expect(result.picks, isEmpty);
        }
        final full = buildGradientPreview(
          lookup(ohuhu, 'BGY13'),
          lookup(ohuhu, 'R38'),
          owned: ohuhu,
        );
        expect(full.picks.single.color.newCode, 'RV58');
      },
    );

    test('a gradient from a light to a dark blue finds owned steps', () {
      final List<MarkerColor> blues = <MarkerColor>[
        for (final MarkerColor c in oahu)
          if (_isBlue(c)) c,
      ]..sort((a, b) => hexToOklab(b.hex).l.compareTo(hexToOklab(a.hex).l));
      final MarkerColor light = blues.first;
      final MarkerColor dark = blues.last;
      expect(
        hexToOklab(light.hex).l - hexToOklab(dark.hex).l,
        greaterThan(0.3),
      );
      final GradientPreview preview = buildGradientPreview(
        light,
        dark,
        owned: oahu,
        catalogue: everything,
      );
      expect(preview.picks, isNotEmpty);
      for (final GradientPick pick in preview.picks) {
        expect(pick.offPath, lessThanOrEqualTo(GradientRules.maxOffPath));
      }
    });
  });
}

bool _isBlue(MarkerColor c) {
  final OklabColor lab = hexToOklab(c.hex);
  final double chroma = math.sqrt(lab.a * lab.a + lab.b * lab.b);
  final double hue = (math.atan2(lab.b, lab.a) * 180 / math.pi + 360) % 360;
  return chroma > 0.02 && hue > 225 && hue < 270;
}
