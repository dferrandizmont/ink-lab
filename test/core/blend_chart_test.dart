import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/blend_chart.dart';
import 'package:ink_lab/core/blending_chain.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/compact_chart_layout.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/natural_sort.dart';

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
    sets: const <String>[],
    blender: blender,
  );
}

MarkerColor _hexMarker(
  String code,
  String hex, {
  String brandId = 'ohuhu_oahu',
  String? name,
  bool? blender,
}) => MarkerColor(
  brandId: brandId,
  newCode: code,
  newName: name ?? 'Name $code',
  oldCode: code,
  oldName: name ?? 'Name $code',
  hex: hex,
  sets: const <String>[],
  blender: blender,
);

List<String> _signature(BlendChart chart) => <String>[
  for (final BlendChartEntry e in chart.blends)
    '${e.family.name}:${e.light.colorId}/${e.middle.colorId}/${e.dark.colorId}',
];

/// Verifies every invariant of [chart] produced from [pool].
void _expectValidChart(
  BlendChart chart,
  Iterable<MarkerColor> pool, {
  double maxHueDetour = BlendChartRules.maxHueDetour,
  double duplicateOklabDistance = BlendChartRules.duplicateOklabDistance,
}) {
  final Set<String> poolIds = <String>{
    for (final MarkerColor m in pool) m.colorId,
  };

  // Grouping, counts and family order consistency.
  expect(chart.byFamily.keys.toList(), CompactFamily.values);
  expect(chart.counts.keys.toList(), CompactFamily.values);
  int totalCount = 0;
  final List<BlendChartEntry> flattened = <BlendChartEntry>[];
  for (final CompactFamily family in CompactFamily.values) {
    final List<BlendChartEntry> group = chart.forFamily(family);
    expect(chart.countFor(family), group.length);
    expect(chart.counts[family], group.length);
    expect(chart.byFamily[family], group);
    totalCount += group.length;
    flattened.addAll(group);
  }
  expect(totalCount, chart.length);
  expect(flattened, chart.blends);
  expect(chart.families, <CompactFamily>[
    for (final CompactFamily f in CompactFamily.values)
      if (chart.countFor(f) > 0) f,
  ]);

  // Every individual blend satisfies every rule of BlendingRules + hue detour.
  final List<List<BlendingNode>> keptNodes = <List<BlendingNode>>[];
  for (final BlendChartEntry entry in chart.blends) {
    expect(entry.colors, hasLength(BlendChartRules.blendLength));
    expect(entry.chain.baseIndex, 1);
    expect(entry.light.colorId, entry.colors[0].colorId);
    expect(entry.middle.colorId, entry.colors[1].colorId);
    expect(entry.dark.colorId, entry.colors[2].colorId);
    expect(entry.chain.base.colorId, entry.middle.colorId);
    expect(entry.colors.map((c) => c.colorId).toSet(), hasLength(3));
    for (final MarkerColor c in entry.colors) {
      expect(poolIds, contains(c.colorId));
      expect(isColourlessBlender(c), isFalse);
    }

    final BlendingNode light = BlendingNode(entry.light);
    final BlendingNode mid = BlendingNode(entry.middle);
    final BlendingNode dark = BlendingNode(entry.dark);

    expect(entry.family, compactFamily(entry.middle.hex));
    expect(blendingInFamily(mid, light), isTrue);
    expect(blendingInFamily(mid, dark), isTrue);
    expect(blendingCanFollow(light, mid), isTrue);
    expect(blendingCanFollow(mid, dark), isTrue);

    expect(entry.steps, hasLength(2));
    for (final double step in entry.steps) {
      expect(
        step,
        inInclusiveRange(
          BlendingRules.minStep - 1e-9,
          BlendingRules.maxStep + 1e-9,
        ),
      );
    }
    expect(
      entry.steps.reduce(math.max),
      lessThanOrEqualTo(
        entry.steps.reduce(math.min) * BlendingRules.maxStepRatio + 1e-12,
      ),
    );

    final double? referenceCost = blendingChainCost(
      <BlendingNode>[light, mid, dark],
      1,
      mid,
    );
    expect(referenceCost, isNotNull);
    expect(referenceCost!, lessThanOrEqualTo(BlendingRules.maxCost + 1e-12));
    expect(entry.cost, closeTo(referenceCost, 1e-12));

    if (!mid.neutral &&
        light.c >= BlendingRules.hueNoiseChroma &&
        dark.c >= BlendingRules.hueNoiseChroma) {
      expect(
        blendHueDetour(light.h, mid.h, dark.h),
        lessThanOrEqualTo(maxHueDetour + 1e-9),
        reason:
            '${entry.light.newCode}->${entry.middle.newCode}->${entry.dark.newCode}',
      );
    }

    keptNodes.add(<BlendingNode>[light, mid, dark]);
  }

  // Pairwise near-duplicate invariants.
  for (int i = 0; i < keptNodes.length; i++) {
    final Set<String> idsA = <String>{
      for (final BlendingNode n in keptNodes[i]) n.color.colorId,
    };
    for (int j = i + 1; j < keptNodes.length; j++) {
      final int shared = keptNodes[j]
          .where((BlendingNode n) => idsA.contains(n.color.colorId))
          .length;
      expect(
        shared,
        lessThan(BlendChartRules.duplicateSharedMarkers),
        reason: 'blends $i and $j share $shared markers',
      );
      final double dL = deltaEOklab(keptNodes[i][0].lab, keptNodes[j][0].lab);
      final double dM = deltaEOklab(keptNodes[i][1].lab, keptNodes[j][1].lab);
      final double dD = deltaEOklab(keptNodes[i][2].lab, keptNodes[j][2].lab);
      final bool allClose =
          dL <= duplicateOklabDistance &&
          dM <= duplicateOklabDistance &&
          dD <= duplicateOklabDistance;
      expect(
        allClose,
        isFalse,
        reason:
            'blends $i and $j are perceptual duplicates (dL=$dL, dM=$dM, dD=$dD)',
      );
    }
  }

  // Ordering inside each family: hue ascending, then middle lightness
  // descending, then natural code + colorId tie-breaks.
  for (final CompactFamily family in CompactFamily.values) {
    final List<BlendChartEntry> group = chart.forFamily(family);
    for (int i = 0; i + 1 < group.length; i++) {
      final BlendingNode a = BlendingNode(group[i].middle);
      final BlendingNode b = BlendingNode(group[i + 1].middle);
      final double hueA = a.c < BlendingRules.hueNoiseChroma
          ? 0.0
          : (a.h + 30) % 360;
      final double hueB = b.c < BlendingRules.hueNoiseChroma
          ? 0.0
          : (b.h + 30) % 360;
      if (hueA != hueB) {
        expect(hueA, lessThan(hueB));
      } else if (a.l != b.l) {
        expect(a.l, greaterThan(b.l));
      } else {
        int cmp = 0;
        for (int pos = 0; pos < 3 && cmp == 0; pos++) {
          cmp = naturalCodeComparator(
            group[i].colors[pos].newCode,
            group[i + 1].colors[pos].newCode,
          );
          if (cmp == 0) {
            cmp = group[i].colors[pos].colorId.compareTo(
              group[i + 1].colors[pos].colorId,
            );
          }
        }
        expect(cmp, lessThan(0));
      }
    }
  }
}

void main() {
  group('hue detour rule', () {
    test('rejects red -> magenta -> red detour even when chain rules pass', () {
      final MarkerColor lightRed = _marker('R1', 0.75, 0.14, 25);
      final MarkerColor midMagenta = _marker('M2', 0.66, 0.14, 5);
      final MarkerColor darkRed = _marker('R3', 0.57, 0.14, 25);

      // Confirm this triplet passes every rule of the base chain search.
      final BlendingNode l = BlendingNode(lightRed);
      final BlendingNode m = BlendingNode(midMagenta);
      final BlendingNode d = BlendingNode(darkRed);
      expect(blendingInFamily(m, l), isTrue);
      expect(blendingInFamily(m, d), isTrue);
      expect(blendingCanFollow(l, m), isTrue);
      expect(blendingCanFollow(m, d), isTrue);
      expect(blendingChainCost(<BlendingNode>[l, m, d], 1, m), isNotNull);
      expect(
        blendingChainCost(<BlendingNode>[l, m, d], 1, m)!,
        lessThanOrEqualTo(BlendingRules.maxCost),
      );
      expect(blendHueDetour(l.h, m.h, d.h), greaterThan(15));

      final BlendChart chart = buildBlendChart(<MarkerColor>[
        lightRed,
        midMagenta,
        darkRed,
      ]);
      expect(chart.isEmpty, isTrue);
    });

    test('accepts monotonic hue shift and small jitter within tolerance', () {
      // Monotonic 25 -> 15 -> 5 (detour == 0).
      final List<MarkerColor> monotonic = <MarkerColor>[
        _marker('C1', 0.75, 0.14, 25),
        _marker('C2', 0.66, 0.14, 15),
        _marker('C3', 0.57, 0.14, 5),
      ];
      expect(blendHueDetour(25, 15, 5), closeTo(0, 1e-9));
      final BlendChart monoChart = buildBlendChart(monotonic);
      expect(monoChart.length, 1);
      _expectValidChart(monoChart, monotonic);

      // Small jitter (4 deg <= maxHueDetour) is kept; 10 deg (> maxHueDetour)
      // is rejected.
      final List<MarkerColor> slightJitter = <MarkerColor>[
        _marker('J1', 0.75, 0.14, 250),
        _marker('J2', 0.66, 0.14, 246),
        _marker('J3', 0.57, 0.14, 250),
      ];
      expect(buildBlendChart(slightJitter).length, 1);

      final List<MarkerColor> bigJitter = <MarkerColor>[
        _marker('K1', 0.75, 0.14, 250),
        _marker('K2', 0.66, 0.14, 240),
        _marker('K3', 0.57, 0.14, 250),
      ];
      expect(buildBlendChart(bigJitter).isEmpty, isTrue);
    });

    test('handles hue wrap-around across 0 / 360 degrees cleanly', () {
      expect(blendHueDetour(355, 2, 10), closeTo(0, 1e-9));
      expect(blendHueDetour(355, 345, 5), closeTo(10, 1e-9));

      final List<MarkerColor> wrapSmooth = <MarkerColor>[
        _marker('P1', 0.76, 0.12, 355),
        _marker('P2', 0.67, 0.12, 2),
        _marker('P3', 0.58, 0.12, 10),
      ];
      expect(buildBlendChart(wrapSmooth).length, 1);

      final List<MarkerColor> wrapDetour = <MarkerColor>[
        _marker('P1', 0.76, 0.12, 355),
        _marker('P2', 0.67, 0.12, 340),
        _marker('P3', 0.58, 0.12, 5),
      ];
      expect(buildBlendChart(wrapDetour).isEmpty, isTrue);
    });

    test('neutral blends are not rejected by hue detour', () {
      final List<MarkerColor> greys = <MarkerColor>[
        _marker('G1', 0.80, 0.015, 20),
        _marker('G2', 0.71, 0.015, 40),
        _marker('G3', 0.62, 0.015, 20),
      ];
      final BlendChart chart = buildBlendChart(greys);
      expect(chart.length, 1);
      expect(chart.blends.single.family, CompactFamily.greys);
    });
  });

  group('family assignment and deduplication', () {
    test('a blend spanning two families takes the middle marker family', () {
      // Light is pale pink (L > 0.76, h=22), middle & dark are red.
      final MarkerColor palePink = _marker('P1', 0.79, 0.10, 22);
      final MarkerColor midRed = _marker('R1', 0.70, 0.12, 22);
      final MarkerColor darkRed = _marker('R2', 0.61, 0.12, 22);
      expect(compactFamily(palePink.hex), CompactFamily.pinks);
      expect(compactFamily(midRed.hex), CompactFamily.reds);
      expect(compactFamily(darkRed.hex), CompactFamily.reds);

      final BlendChart chart = buildBlendChart(<MarkerColor>[
        palePink,
        midRed,
        darkRed,
      ]);
      expect(chart.length, 1);
      expect(chart.blends.single.family, CompactFamily.reds);
      expect(chart.countFor(CompactFamily.reds), 1);
      expect(chart.countFor(CompactFamily.pinks), 0);
    });

    test('drops candidates that share two markers with a smoother blend', () {
      final List<MarkerColor> pool = <MarkerColor>[
        _marker('B1', 0.80, 0.10, 250),
        _marker('B2', 0.71, 0.10, 250), // ideal 0.09 step
        _marker('B3', 0.62, 0.10, 250), // ideal 0.09 step
        _marker('B4', 0.56, 0.10, 250), // 0.15 step from B2 -> higher cost
      ];
      final BlendChart chart = buildBlendChart(pool);
      expect(chart.length, 1);
      expect(
        chart.blends.single.colors.map((c) => c.newCode).toList(),
        <String>['B1', 'B2', 'B3'],
      );
    });

    test(
      'drops disjoint perceptual duplicates within OKLab distance threshold',
      () {
        // Two completely disjoint triplets ~0.02 OKLab apart; first has ideal
        // steps (0.09, 0.09), second has uneven steps (0.07, 0.11).
        final List<MarkerColor> pool = <MarkerColor>[
          _marker('A1', 0.80, 0.10, 250),
          _marker('A2', 0.71, 0.10, 250),
          _marker('A3', 0.62, 0.10, 250),
          _marker('B1', 0.79, 0.105, 252),
          _marker('B2', 0.72, 0.105, 252),
          _marker('B3', 0.61, 0.105, 252),
        ];
        final BlendChart chart = buildBlendChart(pool);
        expect(chart.length, 1);
        expect(
          chart.blends.single.colors.map((c) => c.newCode).toList(),
          <String>['A1', 'A2', 'A3'],
        );
      },
    );

    test('keeps distinct blends in different lightness bands or hues', () {
      final List<MarkerColor> pool = <MarkerColor>[
        // Light blue ramp
        _marker('BL1', 0.86, 0.08, 250),
        _marker('BL2', 0.77, 0.08, 250),
        _marker('BL3', 0.68, 0.08, 250),
        // Dark blue ramp (distinct lightness band)
        _marker('BD1', 0.50, 0.10, 250),
        _marker('BD2', 0.41, 0.10, 250),
        _marker('BD3', 0.32, 0.10, 250),
        // Green ramp
        _marker('G1', 0.80, 0.11, 145),
        _marker('G2', 0.71, 0.11, 145),
        _marker('G3', 0.62, 0.11, 145),
      ];
      final BlendChart chart = buildBlendChart(pool);
      expect(chart.length, 3);
      expect(chart.families, <CompactFamily>[
        CompactFamily.greens,
        CompactFamily.blues,
      ]);
      expect(chart.countFor(CompactFamily.greens), 1);
      expect(chart.countFor(CompactFamily.blues), 2);
      // Inside blues, same hue -> lighter blend first.
      final List<BlendChartEntry> blues = chart.forFamily(CompactFamily.blues);
      expect(blues[0].middle.newCode, 'BL2');
      expect(blues[1].middle.newCode, 'BD2');
      _expectValidChart(chart, pool);
    });
  });

  group('input hygiene and edge cases', () {
    test('ignores colourless blenders (by code, name or explicit flag)', () {
      final List<MarkerColor> pool = <MarkerColor>[
        _hexMarker('0', 'ffffff', name: 'Colorless Blender'),
        _hexMarker('BL1', 'e0e0e0', name: 'Alcohol Blender'),
        _hexMarker('C1', 'b0b0b0', name: 'Clear Ink', blender: true),
        _marker('G1', 0.75, 0.005, 0),
        _marker('G2', 0.66, 0.005, 0),
        _marker('G3', 0.57, 0.005, 0),
      ];
      final BlendChart chart = buildBlendChart(pool);
      expect(chart.length, 1);
      expect(
        chart.blends.single.colors.map((c) => c.newCode).toList(),
        <String>['G1', 'G2', 'G3'],
      );
      // A custom marker with code '0' explicitly marked blender: false is kept.
      final List<MarkerColor> customZero = <MarkerColor>[
        _marker('0', 0.75, 0.10, 250, brandId: 'custom', blender: false),
        _marker('1', 0.66, 0.10, 250, brandId: 'custom', blender: false),
        _marker('2', 0.57, 0.10, 250, brandId: 'custom', blender: false),
      ];
      expect(buildBlendChart(customZero).length, 1);
    });

    test('skips markers with unparseable hex without throwing', () {
      final List<MarkerColor> pool = <MarkerColor>[
        _hexMarker('BAD1', ''),
        _hexMarker('BAD2', 'not-a-hex'),
        _hexMarker('BAD3', '#GG0000'),
        _hexMarker('BAD4', '12345'),
        _marker('B1', 0.80, 0.10, 250),
        _marker('B2', 0.71, 0.10, 250),
        _marker('B3', 0.62, 0.10, 250),
      ];
      final BlendChart chart = buildBlendChart(pool);
      expect(chart.length, 1);
      expect(
        chart.blends.single.colors.map((c) => c.newCode).toList(),
        <String>['B1', 'B2', 'B3'],
      );
    });

    test('deduplicates repeated colorIds', () {
      final MarkerColor b1 = _marker('B1', 0.80, 0.10, 250);
      final MarkerColor b2 = _marker('B2', 0.71, 0.10, 250);
      final MarkerColor b3 = _marker('B3', 0.62, 0.10, 250);
      final List<MarkerColor> repeated = <MarkerColor>[b1, b1, b2, b2, b3, b3];
      final BlendChart chart = buildBlendChart(repeated);
      expect(chart.length, 1);
      _expectValidChart(chart, repeated);

      // Only 2 distinct colorIds even though 6 entries were passed -> empty.
      expect(
        buildBlendChart(<MarkerColor>[b1, b1, b2, b2, b1, b2]).isEmpty,
        isTrue,
      );
    });

    test('mixes markers of several brands and keeps same codes apart', () {
      final List<MarkerColor> mixed = <MarkerColor>[
        _marker('B01', 0.80, 0.10, 250, brandId: MarkerBrand.ohuhuOahu.id),
        _marker('B01', 0.71, 0.10, 250, brandId: MarkerBrand.copic.id),
        _marker('B01', 0.62, 0.10, 250, brandId: MarkerBrand.decoTime.id),
      ];
      final BlendChart chart = buildBlendChart(mixed);
      expect(chart.length, 1);
      expect(
        chart.blends.single.colors.map((c) => c.colorId).toList(),
        <String>['ohuhu_oahu:B01', 'copic:B01', 'decotime:B01'],
      );
      _expectValidChart(chart, mixed);
    });

    test('fewer than three usable markers return an empty chart', () {
      for (final List<MarkerColor> small in <List<MarkerColor>>[
        const <MarkerColor>[],
        <MarkerColor>[_marker('B1', 0.80, 0.10, 250)],
        <MarkerColor>[
          _marker('B1', 0.80, 0.10, 250),
          _marker('B2', 0.71, 0.10, 250),
        ],
        <MarkerColor>[
          _marker('B1', 0.80, 0.10, 250),
          _marker('B2', 0.71, 0.10, 250),
          _hexMarker('0', 'ffffff', name: 'Colorless Blender'),
          _hexMarker('BAD', 'zzzzzz'),
        ],
      ]) {
        final BlendChart chart = buildBlendChart(small);
        expect(chart.isEmpty, isTrue);
        expect(chart.length, 0);
        expect(chart.families, isEmpty);
        for (final CompactFamily f in CompactFamily.values) {
          expect(chart.countFor(f), 0);
          expect(chart.forFamily(f), isEmpty);
        }
      }
    });

    test(
      'result collections are immutable and sendable across Isolate.run',
      () async {
        final List<MarkerColor> pool = <MarkerColor>[
          _marker('B1', 0.80, 0.10, 250),
          _marker('B2', 0.71, 0.10, 250),
          _marker('B3', 0.62, 0.10, 250),
        ];
        final BlendChart syncChart = buildBlendChart(pool);
        final BlendChart isolateChart = await Isolate.run(
          () => buildBlendChart(pool),
        );
        expect(_signature(isolateChart), _signature(syncChart));
        expect(isolateChart.counts, syncChart.counts);

        final BlendChart emptyIsolate = await Isolate.run(
          () => buildBlendChart(const <MarkerColor>[]),
        );
        expect(emptyIsolate.isEmpty, isTrue);

        expect(
          () => syncChart.blends.add(syncChart.blends.first),
          throwsUnsupportedError,
        );
        expect(
          () => syncChart.byFamily[CompactFamily.blues] =
              const <BlendChartEntry>[],
          throwsUnsupportedError,
        );
        expect(
          () => syncChart.counts[CompactFamily.blues] = 99,
          throwsUnsupportedError,
        );
        expect(
          () => syncChart.blends.first.colors.add(pool.first),
          throwsUnsupportedError,
        );
      },
    );
  });

  group('real catalogues', () {
    final List<MarkerColor> ohuhu = parseColors(
      File(MarkerBrand.ohuhuOahu.assetPath).readAsStringSync(),
      brand: MarkerBrand.ohuhuOahu,
    );
    final List<MarkerColor> copic = parseColors(
      File(MarkerBrand.copic.assetPath).readAsStringSync(),
      brand: MarkerBrand.copic,
    );
    final List<MarkerColor> deco = parseColors(
      File(MarkerBrand.decoTime.assetPath).readAsStringSync(),
      brand: MarkerBrand.decoTime,
    );
    final List<MarkerColor> finecolour = parseColors(
      File(MarkerBrand.finecolour.assetPath).readAsStringSync(),
      brand: MarkerBrand.finecolour,
    );
    final List<MarkerColor> honolulu120 = paletteCandidateColors(
      colors: ohuhu,
      brand: MarkerBrand.ohuhuOahu,
      activeSetIds: const <String>{'honolulu_120'},
    );
    final List<MarkerColor> classic80 = paletteCandidateColors(
      colors: ohuhu,
      brand: MarkerBrand.ohuhuOahu,
      activeSetIds: const <String>{'classic_80'},
    );

    test('compactFamilyFromOklch agrees with compactFamily on every bundled marker', () {
      for (final MarkerBrand brand in MarkerBrand.bundled) {
        final List<MarkerColor> colors = parseColors(
          File(brand.assetPath).readAsStringSync(),
          brand: brand,
        );
        for (final MarkerColor c in colors) {
          final BlendingNode node = BlendingNode(c);
          expect(
            compactFamilyFromOklch(node.l, node.c, node.h),
            compactFamily(c.hex),
            reason: c.colorId,
          );
        }
      }
    });

    for (final (String name, List<MarkerColor> pool)
        in <(String, List<MarkerColor>)>[
          ('Ohuhu full (503)', ohuhu),
          ('Ohuhu Honolulu 120', honolulu120),
          ('Ohuhu Oahu Classic 80', classic80),
          ('Copic full (358)', copic),
          ('DecoTime', deco),
          ('Finecolour', finecolour),
        ]) {
      test('$name: every blend is valid, distinct and browsable', () {
        final Stopwatch watch = Stopwatch()..start();
        final BlendChart chart = buildBlendChart(pool);
        watch.stop();
        _expectValidChart(chart, pool);
        expect(chart.isNotEmpty, isTrue);
        final String breakdown = CompactFamily.values
            .map((f) => '${f.name}:${chart.countFor(f)}')
            .join(', ');
        // ignore: avoid_print
        print(
          '$name (${pool.length} markers) -> ${chart.length} blends '
          'in ${watch.elapsedMilliseconds} ms | $breakdown',
        );
      });
    }

    test('all bundled brands combined: every blend is valid and distinct', () {
      final List<MarkerColor> all = <MarkerColor>[
        for (final MarkerBrand brand in MarkerBrand.bundled)
          ...parseColors(
            File(brand.assetPath).readAsStringSync(),
            brand: brand,
          ),
      ];
      final Stopwatch watch = Stopwatch()..start();
      final BlendChart chart = buildBlendChart(all);
      watch.stop();
      _expectValidChart(chart, all);
      expect(chart.isNotEmpty, isTrue);
      // Cross-brand blends actually appear when brands are combined.
      final bool hasMixedBlend = chart.blends.any(
        (BlendChartEntry e) =>
            e.colors.map((c) => c.brandId).toSet().length > 1,
      );
      expect(hasMixedBlend, isTrue);
      // ignore: avoid_print
      print(
        'All bundled (${all.length} markers) -> ${chart.length} blends '
        'in ${watch.elapsedMilliseconds} ms',
      );
    });

    test('stable order for shuffled input (single and mixed brands)', () {
      final List<MarkerColor> mixed = <MarkerColor>[
        ...honolulu120,
        ...copic.take(80),
        // Include repeated colorIds to verify deduplication is order-invariant.
        honolulu120.first,
        copic.first,
      ];
      final BlendChart baseline = buildBlendChart(mixed);
      final List<String> expected = _signature(baseline);
      for (final int seed in <int>[1, 7, 42]) {
        final List<MarkerColor> shuffled = mixed.toList()
          ..shuffle(math.Random(seed));
        final BlendChart run = buildBlendChart(shuffled);
        expect(_signature(run), expected, reason: 'seed $seed');
        expect(run.counts, baseline.counts, reason: 'seed $seed');
      }
    });
  });
}
