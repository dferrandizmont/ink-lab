import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/blend_chart.dart';
import 'package:ink_lab/core/blending_chain.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/natural_sort.dart';

List<MarkerColor> loadBrand(MarkerBrand brand) =>
    parseColors(File(brand.assetPath).readAsStringSync(), brand: brand);

/// The rules of the blend chart written the slow, obvious way: every triple,
/// sorted by cost, kept unless it repeats one already kept. The engine prunes
/// and buckets for speed; it must give exactly the same blends.
Set<String> _obvious(Iterable<MarkerColor> markers) {
  final List<BlendingNode> nodes = <BlendingNode>[
    for (final MarkerColor c in <String, MarkerColor>{
      for (final MarkerColor c in markers) c.colorId: c,
    }.values)
      if (!isColourlessBlender(c)) BlendingNode(c),
  ];
  final List<({List<BlendingNode> nodes, double cost})> all =
      <({List<BlendingNode> nodes, double cost})>[];
  for (final BlendingNode m in nodes) {
    final List<BlendingNode> family = <BlendingNode>[
      for (final BlendingNode n in nodes)
        if (!identical(n, m) && blendingInFamily(m, n)) n,
    ];
    for (final BlendingNode l in family) {
      if (!blendingCanFollow(l, m)) continue;
      for (final BlendingNode d in family) {
        if (!blendingCanFollow(m, d)) continue;
        final double? cost = blendingChainCost(<BlendingNode>[l, m, d], 1, m);
        if (cost == null || cost > BlendingRules.maxCost) continue;
        final bool coloured =
            !m.neutral &&
            <BlendingNode>[
              l,
              m,
              d,
            ].every((BlendingNode n) => n.c >= BlendingRules.hueNoiseChroma);
        if (coloured &&
            blendHueDetour(l.h, m.h, d.h) > BlendChartRules.maxHueDetour) {
          continue;
        }
        if (math.min(l.c, d.c) - m.c > BlendChartRules.maxChromaDip) continue;
        all.add((nodes: <BlendingNode>[l, m, d], cost: cost));
      }
    }
  }
  int byCode(BlendingNode a, BlendingNode b) {
    final int c = naturalCodeComparator(a.color.newCode, b.color.newCode);
    return c != 0 ? c : a.color.colorId.compareTo(b.color.colorId);
  }

  all.sort((
    ({List<BlendingNode> nodes, double cost}) a,
    ({List<BlendingNode> nodes, double cost}) b,
  ) {
    int r = a.cost.compareTo(b.cost);
    for (int i = 0; r == 0 && i < 3; i++) {
      r = byCode(a.nodes[i], b.nodes[i]);
    }
    return r;
  });
  final List<List<BlendingNode>> kept = <List<BlendingNode>>[];
  for (final ({List<BlendingNode> nodes, double cost}) c in all) {
    final bool repeats = kept.any((List<BlendingNode> k) {
      if (c.nodes.where(k.contains).length >=
          BlendChartRules.duplicateSharedMarkers) {
        return true;
      }
      for (int i = 0; i < 3; i++) {
        if (deltaEOklab(c.nodes[i].lab, k[i].lab) >
            BlendChartRules.duplicateOklabDistance) {
          return false;
        }
      }
      return true;
    });
    if (!repeats) kept.add(c.nodes);
  }
  return <String>{
    for (final List<BlendingNode> k in kept)
      k.map((BlendingNode n) => n.color.colorId).join(' '),
  };
}

void main() {
  for (final (String name, List<MarkerBrand> brands)
      in <(String, List<MarkerBrand>)>[
        ('Ohuhu', <MarkerBrand>[MarkerBrand.ohuhuOahu]),
        ('Copic', <MarkerBrand>[MarkerBrand.copic]),
        ('Finecolour', <MarkerBrand>[MarkerBrand.finecolour]),
        (
          'Ohuhu and Copic together',
          <MarkerBrand>[MarkerBrand.ohuhuOahu, MarkerBrand.copic],
        ),
      ]) {
    test('$name: the same blends as the obvious search', () {
      final List<MarkerColor> markers = <MarkerColor>[
        for (final MarkerBrand b in brands) ...loadBrand(b),
      ];
      final Set<String> engine = <String>{
        for (final BlendChartEntry e in buildBlendChart(markers).blends)
          e.colors.map((MarkerColor c) => c.colorId).join(' '),
      };
      expect(engine, _obvious(markers));
    });
  }
}
