/// Blend chart: every smooth, distinct three-marker light-to-dark blend a
/// collection of markers can make, grouped by colour family.
///
/// Pure Dart, no Flutter imports, immutable and sendable across `Isolate.run`.
/// Reuses the tuned OKLab / OKLCh rules of [BlendingRules] and the colour
/// family classification of [compactFamilyFromOklch].
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'blending_chain.dart';
import 'color_utils.dart';
import 'compact_chart_layout.dart';
import 'models.dart';
import 'natural_sort.dart';

/// The thresholds behind [buildBlendChart].
abstract final class BlendChartRules {
  /// Every blend in the chart has exactly three markers (light, middle, dark).
  static const int blendLength = 3;

  /// Maximum hue detour (degrees) allowed for a coloured blend.
  ///
  /// For a coloured path `light -> middle -> dark`, the detour is how far the
  /// middle marker's hue leaves the shortest arc between its light and dark
  /// ends (see [blendHueDetour]). `0°` means the hue shifts monotonically from
  /// light to dark.
  ///
  /// Tuned on the Ohuhu (503) and Copic (358) catalogues: `6°` (one quarter of
  /// [BlendingRules.narrowHue]) preserves natural single-family ink blends
  /// with minor pigment/swatch hue jitter (such as Ohuhu `R50 -> R54 -> R38`
  /// at 5.3°, `YG66 -> YG610 -> YG313` at 4.6°, and Copic `B18 -> B39 -> B99`
  /// at 6.0°), while rejecting cross-family hue zigzags above `6°` (such as
  /// Copic `R43 -> YR27 -> E18` at 6.1°, Ohuhu `BG311 -> G210 -> BG213` at
  /// 7.2°, Copic `RV93 -> V95 -> R39` at 9.9°, Ohuhu `RV19 -> FY02 -> R414` at
  /// 11.0°, and `red -> magenta -> red` detours of 15–35°).
  static const double maxHueDetour = 6.0;

  /// How much duller (OKLCh chroma) the middle marker may be than the duller
  /// end. Past it the strip goes vivid, muddy and vivid again (pink, brownish
  /// mauve, red), which nobody would pick as a blend.
  static const double maxChromaDip = 0.02;

  /// Two blends that share at least this many markers are treated as
  /// near-duplicates; only the lower-cost blend is kept.
  static const int duplicateSharedMarkers = 2;

  /// Maximum per-position OKLab distance (native `[0, 1]` units) at which two
  /// blends are treated as perceptual duplicates.
  ///
  /// When a candidate's light, middle and dark markers are each within this
  /// OKLab distance (roughly one [BlendingRules.idealStep] of `0.09`) of the
  /// matching marker in an already-kept, lower-cost blend, a person sees the
  /// same gradient strip and the candidate is dropped. On the real catalogues
  /// this yields ~109 distinct blends across the full 503-marker Ohuhu range,
  /// ~83 for full Copic (358) and ~53 for Honolulu 120—browsable without
  /// repetitive near-identical strips.
  static const double duplicateOklabDistance = 0.10;
}

/// One three-marker light-to-dark blend in a [BlendChart].
final class BlendChartEntry {
  /// Creates an entry from a three-marker [chain] (lightest first, centred on
  /// its middle marker) and its colour [family].
  BlendChartEntry({required this.chain, required this.family})
    : assert(chain.colors.length == BlendChartRules.blendLength),
      assert(chain.baseIndex == 1);

  /// The underlying three-marker [BlendingChain], lightest first.
  final BlendingChain chain;

  /// The colour family of the blend (from the middle marker via
  /// [compactFamily]).
  final CompactFamily family;

  /// The three markers of the blend, lightest first.
  List<MarkerColor> get colors => chain.colors;

  /// The lightest marker.
  MarkerColor get light => chain.colors[0];

  /// The middle marker (also [BlendingChain.base] and the source of [family]).
  MarkerColor get middle => chain.colors[1];

  /// The darkest marker.
  MarkerColor get dark => chain.colors[2];

  /// The two lightness steps `[light - middle, middle - dark]`.
  List<double> get steps => chain.steps;

  /// The search cost from [BlendingChain.cost]: lower is smoother.
  double get cost => chain.cost;
}

/// The immutable result of [buildBlendChart]: all kept three-marker blends,
/// plus the blends grouped and counted per [CompactFamily].
final class BlendChart {
  BlendChart({
    required List<BlendChartEntry> blends,
    required Map<CompactFamily, List<BlendChartEntry>> byFamily,
  }) : blends = List<BlendChartEntry>.unmodifiable(blends),
       byFamily = Map<CompactFamily, List<BlendChartEntry>>.unmodifiable(
         <CompactFamily, List<BlendChartEntry>>{
           for (final CompactFamily family in CompactFamily.values)
             family: List<BlendChartEntry>.unmodifiable(
               byFamily[family] ?? const <BlendChartEntry>[],
             ),
         },
       ),
       counts = Map<CompactFamily, int>.unmodifiable(<CompactFamily, int>{
         for (final CompactFamily family in CompactFamily.values)
           family: (byFamily[family] ?? const <BlendChartEntry>[]).length,
       });

  /// An empty blend chart.
  static final BlendChart empty = BlendChart(
    blends: const <BlendChartEntry>[],
    byFamily: const <CompactFamily, List<BlendChartEntry>>{},
  );

  /// All kept blends, ordered by [CompactFamily], then by hue, then lightness
  /// (lightest first), then natural code order and `colorId`.
  final List<BlendChartEntry> blends;

  /// The kept blends grouped by [CompactFamily] (every family is present in
  /// [CompactFamily.values] order; empty families hold an empty list).
  final Map<CompactFamily, List<BlendChartEntry>> byFamily;

  /// Number of kept blends per [CompactFamily] (every family is present in
  /// [CompactFamily.values] order).
  final Map<CompactFamily, int> counts;

  /// The families that contain at least one blend, in [CompactFamily.values]
  /// order.
  List<CompactFamily> get families => <CompactFamily>[
    for (final CompactFamily family in CompactFamily.values)
      if (counts[family]! > 0) family,
  ];

  /// Total number of kept blends.
  int get length => blends.length;

  /// Whether the chart has no blends.
  bool get isEmpty => blends.isEmpty;

  /// Whether the chart has at least one blend.
  bool get isNotEmpty => blends.isNotEmpty;

  /// The blends in [family], in chart order.
  List<BlendChartEntry> forFamily(CompactFamily family) =>
      byFamily[family] ?? const <BlendChartEntry>[];

  /// The number of blends in [family].
  int countFor(CompactFamily family) => counts[family] ?? 0;
}

/// How far [middleHue] leaves the shortest hue arc between [lightHue] and
/// [darkHue], in degrees (`0` when it lies on or between the two ends).
///
/// Exact whenever `hueDistance(lightHue, middleHue) + hueDistance(middleHue,
/// darkHue) < 180`, which always holds for valid blends under [BlendingRules].
double blendHueDetour(double lightHue, double middleHue, double darkHue) {
  final double d1 = hueDistance(lightHue, middleHue);
  final double d2 = hueDistance(middleHue, darkHue);
  final double ends = hueDistance(lightHue, darkHue);
  return math.max(0.0, (d1 + d2 - ends) / 2);
}

/// Builds the blend chart of [markers]: every smooth, distinct three-marker
/// light-to-dark blend the collection can make.
///
/// * Colourless blenders, markers with unparseable hex values and repeated
///   `colorId`s are left out. Markers of several brands may be mixed.
/// * Fewer than three usable markers produce [BlendChart.empty].
/// * Every blend satisfies the family, step, chroma, step-ratio and cost rules
///   of [BlendingRules] centred on its middle marker, plus the hue-detour bound
///   [maxHueDetour] for coloured blends and [BlendChartRules.maxChromaDip].
/// * Near-duplicates are removed greedily from lowest cost: a candidate that
///   shares at least [BlendChartRules.duplicateSharedMarkers] markers with an
///   already-kept blend, or whose three markers are each within
///   [duplicateOklabDistance] (OKLab) of the matching marker of a kept blend,
///   is dropped.
/// * Output order is deterministic regardless of input order: [CompactFamily]
///   order, then hue, then lightness (lightest first), then natural code order
///   and `colorId`.
BlendChart buildBlendChart(
  Iterable<MarkerColor> markers, {
  double maxHueDetour = BlendChartRules.maxHueDetour,
  double duplicateOklabDistance = BlendChartRules.duplicateOklabDistance,
}) {
  final List<_MarkerEntry> entries = _prepareEntries(markers);
  final int n = entries.length;
  if (n < BlendChartRules.blendLength) return BlendChart.empty;

  // Sort lightest first so the lightness window for every middle marker is a
  // contiguous slice that advances monotonically.
  entries.sort((_MarkerEntry a, _MarkerEntry b) {
    final int byL = b.l.compareTo(a.l);
    if (byL != 0) return byL;
    return _compareEntries(a, b);
  });

  // Precompute valid lighter and darker neighbours once per middle marker
  // using a sliding lightness window.
  final List<List<_Neighbour>?> lightsByMid = List<List<_Neighbour>?>.filled(
    n,
    null,
  );
  final List<List<_Neighbour>?> darksByMid = List<List<_Neighbour>?>.filled(
    n,
    null,
  );

  int lightStart = 0;
  int lightEnd = 0;
  int darkStart = 0;
  int darkEnd = 0;

  for (int mi = 1; mi < n - 1; mi++) {
    final _MarkerEntry mid = entries[mi];
    final double midL = mid.l;

    // Advance sliding window for lighter markers (index < mi):
    // midL + minStep <= L <= midL + maxStep.
    final double maxLightL = midL + BlendingRules.maxStep + _windowEpsilon;
    final double minLightL = midL + BlendingRules.minStep - _windowEpsilon;
    while (lightStart < mi && entries[lightStart].l > maxLightL) {
      lightStart++;
    }
    if (lightEnd < lightStart) lightEnd = lightStart;
    while (lightEnd < mi && entries[lightEnd].l >= minLightL) {
      lightEnd++;
    }
    if (lightStart >= lightEnd) continue;

    // Advance sliding window for darker markers (index > mi):
    // midL - maxStep <= D <= midL - minStep.
    final double maxDarkL = midL - BlendingRules.minStep + _windowEpsilon;
    final double minDarkL = midL - BlendingRules.maxStep - _windowEpsilon;
    if (darkStart <= mi) darkStart = mi + 1;
    while (darkStart < n && entries[darkStart].l > maxDarkL) {
      darkStart++;
    }
    if (darkEnd < darkStart) darkEnd = darkStart;
    while (darkEnd < n && entries[darkEnd].l >= minDarkL) {
      darkEnd++;
    }
    if (darkStart >= darkEnd) continue;

    final BlendingNode midNode = mid.node;
    final bool midNeutral = midNode.neutral;
    final double midC = midNode.c;
    final double midH = midNode.h;

    final List<_Neighbour> lights = <_Neighbour>[];
    for (int li = lightStart; li < lightEnd; li++) {
      final _MarkerEntry light = entries[li];
      if (!blendingInFamily(midNode, light.node) ||
          !blendingCanFollow(light.node, midNode)) {
        continue;
      }
      final double step = light.l - midL;
      final double off =
          (step - BlendingRules.idealStep) / BlendingRules.idealStep;
      double dh = 0.0;
      double drift = 0.0;
      if (!midNeutral) {
        final double minC = math.min(midC, light.c);
        if (minC >= BlendingRules.hueNoiseChroma) {
          dh = hueDistance(midH, light.h);
          drift = dh / blendingHueWindow(minC);
        }
      }
      lights.add(_Neighbour(li, step, off * off, drift, dh));
    }
    if (lights.isEmpty) continue;

    final List<_Neighbour> darks = <_Neighbour>[];
    for (int di = darkStart; di < darkEnd; di++) {
      final _MarkerEntry dark = entries[di];
      if (!blendingInFamily(midNode, dark.node) ||
          !blendingCanFollow(midNode, dark.node)) {
        continue;
      }
      final double step = midL - dark.l;
      final double off =
          (step - BlendingRules.idealStep) / BlendingRules.idealStep;
      double dh = 0.0;
      double drift = 0.0;
      if (!midNeutral) {
        final double minC = math.min(midC, dark.c);
        if (minC >= BlendingRules.hueNoiseChroma) {
          dh = hueDistance(midH, dark.h);
          drift = dh / blendingHueWindow(minC);
        }
      }
      darks.add(_Neighbour(di, step, off * off, drift, dh));
    }
    if (darks.isEmpty) continue;

    lightsByMid[mi] = lights;
    darksByMid[mi] = darks;
  }

  // Exact greedy deduplication in two cost bands: [0, _fastPassCutoff) first,
  // then [_fastPassCutoff, BlendingRules.maxCost]. Every blend kept in pass 1
  // has strictly lower cost than every candidate in pass 2, so pass 2 can
  // prune against pass 1's kept blends on the fly (pre-filtered per middle
  // marker and per (light, middle) pair) without allocating millions of
  // redundant triplets on large multi-brand catalogues.
  final List<_KeptBlend> kept = <_KeptBlend>[];
  final Set<int> keptPairs = <int>{};
  final double dupDist = math.max(0.0, duplicateOklabDistance);
  final double dupDistSq = dupDist * dupDist;
  final int lBinCount = dupDist > 0 ? (1.0 / dupDist).ceil() + 2 : 1;
  final List<List<_KeptBlend>> lBins = List<List<_KeptBlend>>.generate(
    lBinCount,
    (_) => <_KeptBlend>[],
  );

  int binOf(double l) =>
      dupDist > 0 ? (l / dupDist).floor().clamp(0, lBinCount - 1) : 0;

  void runCostBand({
    required double minCost,
    required double maxCost,
    required bool includeMax,
    required int bucketCount,
  }) {
    final List<_CandidateBucket> buckets = List<_CandidateBucket>.generate(
      bucketCount,
      (_) => _CandidateBucket(),
    );
    final double bandWidth = maxCost - minCost;
    final double bucketScale = bucketCount / bandWidth;
    final bool hasPriorKept = kept.isNotEmpty;
    final List<_KeptBlend> midMatches = <_KeptBlend>[];
    final List<_KeptBlend> lmMatches = <_KeptBlend>[];

    // If cost < maxCost, then evenness * 2 <= maxCost, so s1/s0 is bounded
    // tighter than maxStepRatio when maxCost < 0.89.
    final double maxEvenness = maxCost * 0.5;
    final double ratioLimit = maxEvenness < 1.0
        ? math.min(
            BlendingRules.maxStepRatio,
            (1.0 + maxEvenness) / (1.0 - maxEvenness) + 1e-9,
          )
        : BlendingRules.maxStepRatio;

    for (int mi = 1; mi < n - 1; mi++) {
      final List<_Neighbour>? lights = lightsByMid[mi];
      if (lights == null) continue;
      final List<_Neighbour> darks = darksByMid[mi]!;
      final _MarkerEntry mid = entries[mi];
      final bool midNeutral = mid.node.neutral;

      midMatches.clear();
      if (hasPriorKept) {
        final int bin = binOf(mid.l);
        final int startBin = bin > 0 ? bin - 1 : 0;
        final int endBin = bin + 1 < lBinCount ? bin + 1 : lBinCount - 1;
        final double ml = mid.l, ma = mid.a, mb = mid.b;
        for (int b = startBin; b <= endBin; b++) {
          final List<_KeptBlend> list = lBins[b];
          for (int i = 0; i < list.length; i++) {
            final _KeptBlend k = list[i];
            final double dml = ml - k.ml;
            if (dml.abs() > dupDist) continue;
            final double dma = ma - k.ma;
            if (dma.abs() > dupDist) continue;
            final double dmb = mb - k.mb;
            if (dmb.abs() > dupDist) continue;
            if (dml * dml + dma * dma + dmb * dmb <= dupDistSq) {
              midMatches.add(k);
            }
          }
        }
      }

      final int lightCount = lights.length;
      final int darkCount = darks.length;

      for (int a = 0; a < lightCount; a++) {
        final _Neighbour ln = lights[a];
        final int li = ln.index;
        // Skip any (light, middle) pair already used in an earlier pass.
        if (hasPriorKept && keptPairs.contains(li * n + mi)) continue;

        final double baseLightCost = ln.offSq * 0.5 + ln.drift * 0.2;
        if (baseLightCost > maxCost) continue;

        final _MarkerEntry light = entries[li];
        lmMatches.clear();
        if (midMatches.isNotEmpty) {
          final double ll = light.l, la = light.a, lb = light.b;
          for (int i = 0; i < midMatches.length; i++) {
            final _KeptBlend k = midMatches[i];
            final double dll = ll - k.ll;
            if (dll.abs() > dupDist) continue;
            final double dla = la - k.la;
            if (dla.abs() > dupDist) continue;
            final double dlb = lb - k.lb;
            if (dlb.abs() > dupDist) continue;
            if (dll * dll + dla * dla + dlb * dlb <= dupDistSq) {
              lmMatches.add(k);
            }
          }
        }

        final double s0 = ln.step;
        final double maxS1 = s0 * ratioLimit;
        final bool lightHasHue = light.c >= BlendingRules.hueNoiseChroma;
        final double lightH = light.h;
        final int lmCount = lmMatches.length;

        for (int b = 0; b < darkCount; b++) {
          final _Neighbour dn = darks[b];
          final double s1 = dn.step;
          // darks are ordered lightest-to-darkest, so s1 only increases.
          if (s1 > maxS1) break;
          if (s0 > s1 * ratioLimit) continue;
          if (s1 > s0 * BlendingRules.maxStepRatio) break;
          if (s0 > s1 * BlendingRules.maxStepRatio) continue;

          // Exact cost of blendingChainCost([light, mid, dark], 1, mid):
          // evenness = |s0 - s1| / (s0 + s1), distance / 2, drift / 3 * 0.6.
          final double evenness = (s0 - s1).abs() / (s0 + s1);
          final double cost =
              evenness * 2 + baseLightCost + dn.offSq * 0.5 + dn.drift * 0.2;
          if (cost < minCost) continue;
          if (includeMax ? cost > maxCost : cost >= maxCost) continue;

          final int di = dn.index;
          if (hasPriorKept &&
              (keptPairs.contains(mi * n + di) ||
                  keptPairs.contains(li * n + di))) {
            continue;
          }

          if (math.min(light.c, entries[di].c) - mid.c >
              BlendChartRules.maxChromaDip) {
            continue;
          }

          if (lmCount > 0) {
            final _MarkerEntry dark = entries[di];
            final double dl = dark.l, da = dark.a, db = dark.b;
            bool dup = false;
            for (int i = 0; i < lmCount; i++) {
              final _KeptBlend k = lmMatches[i];
              final double ddl = dl - k.dl;
              if (ddl.abs() > dupDist) continue;
              final double dda = da - k.da;
              if (dda.abs() > dupDist) continue;
              final double ddb = db - k.db;
              if (ddb.abs() > dupDist) continue;
              if (ddl * ddl + dda * dda + ddb * ddb <= dupDistSq) {
                dup = true;
                break;
              }
            }
            if (dup) continue;
          }

          if (!midNeutral && lightHasHue) {
            final _MarkerEntry dark = entries[di];
            if (dark.c >= BlendingRules.hueNoiseChroma) {
              final double ends = hueDistance(lightH, dark.h);
              final double detour = (ln.dh + dn.dh - ends) * 0.5;
              if (detour > maxHueDetour) continue;
            }
          }

          final int bucketIndex = ((cost - minCost) * bucketScale)
              .floor()
              .clamp(0, bucketCount - 1);
          buckets[bucketIndex].add(li, mi, di, cost);
        }
      }
    }

    for (int bi = 0; bi < bucketCount; bi++) {
      final _CandidateBucket bucket = buckets[bi];
      final int count = bucket.length;
      if (count == 0) continue;

      final int keptBefore = kept.length;
      final List<int> survivors = <int>[];
      for (int k = 0; k < count; k++) {
        final int li = bucket.light[k];
        final int mi = bucket.middle[k];
        final int di = bucket.dark[k];
        if (_sharesTwo(keptPairs, n, li, mi, di)) continue;
        if (keptBefore > 0 &&
            _isPerceptualDuplicateBinned(
              entries,
              lBins,
              binOf(entries[mi].l),
              li,
              mi,
              di,
              dupDist,
              dupDistSq,
            )) {
          continue;
        }
        survivors.add(k);
      }
      if (survivors.isEmpty) continue;

      survivors.sort((int a, int b) {
        final int byCost = bucket.cost[a].compareTo(bucket.cost[b]);
        if (byCost != 0) return byCost;
        int r = _compareEntries(
          entries[bucket.light[a]],
          entries[bucket.light[b]],
        );
        if (r != 0) return r;
        r = _compareEntries(
          entries[bucket.middle[a]],
          entries[bucket.middle[b]],
        );
        if (r != 0) return r;
        return _compareEntries(
          entries[bucket.dark[a]],
          entries[bucket.dark[b]],
        );
      });

      for (final int k in survivors) {
        final int li = bucket.light[k];
        final int mi = bucket.middle[k];
        final int di = bucket.dark[k];
        if (_sharesTwo(keptPairs, n, li, mi, di)) continue;
        if (_isPerceptualDuplicateSlice(
          entries,
          kept,
          keptBefore,
          kept.length,
          li,
          mi,
          di,
          dupDist,
          dupDistSq,
        )) {
          continue;
        }
        keptPairs
          ..add(li * n + mi)
          ..add(mi * n + di)
          ..add(li * n + di);
        final _KeptBlend added = _KeptBlend.of(
          entries,
          li,
          mi,
          di,
          bucket.cost[k],
        );
        kept.add(added);
        lBins[binOf(added.ml)].add(added);
      }
    }
  }

  runCostBand(
    minCost: 0.0,
    maxCost: _fastPassCutoff,
    includeMax: false,
    bucketCount: _fastPassBuckets,
  );
  runCostBand(
    minCost: _fastPassCutoff,
    maxCost: BlendingRules.maxCost,
    includeMax: true,
    bucketCount: _slowPassBuckets,
  );

  if (kept.isEmpty) return BlendChart.empty;

  // Final display order: CompactFamily, then hue, then lightness (lightest
  // first), then deterministic code + colorId tie-breaks.
  kept.sort((_KeptBlend a, _KeptBlend b) {
    int r = a.family.index.compareTo(b.family.index);
    if (r != 0) return r;
    r = a.hueOrder.compareTo(b.hueOrder);
    if (r != 0) return r;
    r = b.ml.compareTo(a.ml);
    if (r != 0) return r;
    r = _compareEntries(entries[a.li], entries[b.li]);
    if (r != 0) return r;
    r = _compareEntries(entries[a.mi], entries[b.mi]);
    if (r != 0) return r;
    return _compareEntries(entries[a.di], entries[b.di]);
  });

  final List<BlendChartEntry> blends = <BlendChartEntry>[];
  final Map<CompactFamily, List<BlendChartEntry>> byFamily =
      <CompactFamily, List<BlendChartEntry>>{
        for (final CompactFamily f in CompactFamily.values)
          f: <BlendChartEntry>[],
      };

  for (final _KeptBlend k in kept) {
    final MarkerColor light = entries[k.li].color;
    final MarkerColor middle = entries[k.mi].color;
    final MarkerColor dark = entries[k.di].color;
    final BlendChartEntry entry = BlendChartEntry(
      chain: BlendingChain(
        colors: <MarkerColor>[light, middle, dark],
        base: middle,
        cost: k.cost,
      ),
      family: k.family,
    );
    blends.add(entry);
    byFamily[k.family]!.add(entry);
  }

  return BlendChart(blends: blends, byFamily: byFamily);
}

const double _windowEpsilon = 1e-9;
const double _fastPassCutoff = 0.20;
const int _fastPassBuckets = 8;
const int _slowPassBuckets = 24;

/// Filters blenders, malformed hex values and duplicate `colorId`s,
/// precomputing OKLab / OKLCh and [CompactFamily] once per marker.
List<_MarkerEntry> _prepareEntries(Iterable<MarkerColor> markers) {
  final Map<String, _MarkerEntry> byId = <String, _MarkerEntry>{};
  for (final MarkerColor marker in markers) {
    if (isColourlessBlender(marker)) continue;
    final BlendingNode? node = BlendingNode.tryOf(marker);
    if (node == null) continue;
    final _MarkerEntry candidate = _MarkerEntry(node);
    final _MarkerEntry? existing = byId[candidate.colorId];
    if (existing == null || _compareDuplicate(candidate, existing) < 0) {
      byId[candidate.colorId] = candidate;
    }
  }
  return byId.values.toList();
}

/// Deterministic tie-break when two inputs share the exact same `colorId`, so
/// shuffling the input never changes which copy is kept.
int _compareDuplicate(_MarkerEntry a, _MarkerEntry b) {
  int r = a.color.hex.compareTo(b.color.hex);
  if (r != 0) return r;
  r = a.color.oldCode.compareTo(b.color.oldCode);
  if (r != 0) return r;
  r = a.color.newCode.compareTo(b.color.newCode);
  if (r != 0) return r;
  return a.color.newName.compareTo(b.color.newName);
}

int _compareEntries(_MarkerEntry a, _MarkerEntry b) {
  final int byCode = naturalCodeCompareUpper(a.upperCode, b.upperCode);
  if (byCode != 0) return byCode;
  return a.colorId.compareTo(b.colorId);
}

/// Whether `(li, mi, di)` (with `li < mi < di`) shares at least two markers
/// with any already-kept blend.
bool _sharesTwo(Set<int> keptPairs, int n, int li, int mi, int di) =>
    keptPairs.contains(li * n + mi) ||
    keptPairs.contains(mi * n + di) ||
    keptPairs.contains(li * n + di);

bool _isPerceptualDuplicateBinned(
  List<_MarkerEntry> entries,
  List<List<_KeptBlend>> lBins,
  int bin,
  int li,
  int mi,
  int di,
  double dupDist,
  double dupDistSq,
) {
  final _MarkerEntry light = entries[li];
  final _MarkerEntry mid = entries[mi];
  final _MarkerEntry dark = entries[di];
  final double ll = light.l, la = light.a, lb = light.b;
  final double ml = mid.l, ma = mid.a, mb = mid.b;
  final double dl = dark.l, da = dark.a, db = dark.b;

  final int startBin = bin > 0 ? bin - 1 : 0;
  final int endBin = bin + 1 < lBins.length ? bin + 1 : lBins.length - 1;
  for (int b = startBin; b <= endBin; b++) {
    final List<_KeptBlend> list = lBins[b];
    for (int i = 0; i < list.length; i++) {
      if (_matchesPerceptually(
        list[i],
        ll,
        la,
        lb,
        ml,
        ma,
        mb,
        dl,
        da,
        db,
        dupDist,
        dupDistSq,
      )) {
        return true;
      }
    }
  }
  return false;
}

bool _isPerceptualDuplicateSlice(
  List<_MarkerEntry> entries,
  List<_KeptBlend> kept,
  int start,
  int end,
  int li,
  int mi,
  int di,
  double dupDist,
  double dupDistSq,
) {
  if (start >= end) return false;
  final _MarkerEntry light = entries[li];
  final _MarkerEntry mid = entries[mi];
  final _MarkerEntry dark = entries[di];
  final double ll = light.l, la = light.a, lb = light.b;
  final double ml = mid.l, ma = mid.a, mb = mid.b;
  final double dl = dark.l, da = dark.a, db = dark.b;

  for (int i = start; i < end; i++) {
    if (_matchesPerceptually(
      kept[i],
      ll,
      la,
      lb,
      ml,
      ma,
      mb,
      dl,
      da,
      db,
      dupDist,
      dupDistSq,
    )) {
      return true;
    }
  }
  return false;
}

bool _matchesPerceptually(
  _KeptBlend k,
  double ll,
  double la,
  double lb,
  double ml,
  double ma,
  double mb,
  double dl,
  double da,
  double db,
  double dupDist,
  double dupDistSq,
) {
  final double dml = ml - k.ml;
  if (dml.abs() > dupDist) return false;
  final double dma = ma - k.ma;
  if (dma.abs() > dupDist) return false;
  final double dmb = mb - k.mb;
  if (dmb.abs() > dupDist) return false;
  if (dml * dml + dma * dma + dmb * dmb > dupDistSq) return false;

  final double dll = ll - k.ll;
  if (dll.abs() > dupDist) return false;
  final double dla = la - k.la;
  if (dla.abs() > dupDist) return false;
  final double dlb = lb - k.lb;
  if (dlb.abs() > dupDist) return false;
  if (dll * dll + dla * dla + dlb * dlb > dupDistSq) return false;

  final double ddl = dl - k.dl;
  if (ddl.abs() > dupDist) return false;
  final double dda = da - k.da;
  if (dda.abs() > dupDist) return false;
  final double ddb = db - k.db;
  if (ddb.abs() > dupDist) return false;
  return ddl * ddl + dda * dda + ddb * ddb <= dupDistSq;
}

final class _MarkerEntry {
  _MarkerEntry(this.node)
    : colorId = node.color.colorId,
      upperCode = node.color.newCode.toUpperCase(),
      family = compactFamilyFromOklch(node.l, node.c, node.h),
      hueOrder = node.c < BlendingRules.hueNoiseChroma
          ? 0.0
          : (node.h + 30) % 360;

  final BlendingNode node;
  final String colorId;
  final String upperCode;
  final CompactFamily family;

  /// Hue order starting in the pinks (`(h + 30) % 360`), matching
  /// `compact_chart_layout.dart`; `0.0` for true greys whose hue is noise.
  final double hueOrder;

  MarkerColor get color => node.color;
  double get l => node.lab.l;
  double get a => node.lab.a;
  double get b => node.lab.b;
  double get c => node.c;
  double get h => node.h;
}

final class _Neighbour {
  const _Neighbour(this.index, this.step, this.offSq, this.drift, this.dh);

  final int index;
  final double step;
  final double offSq;
  final double drift;
  final double dh;
}

final class _KeptBlend {
  const _KeptBlend({
    required this.li,
    required this.mi,
    required this.di,
    required this.cost,
    required this.family,
    required this.hueOrder,
    required this.ll,
    required this.la,
    required this.lb,
    required this.ml,
    required this.ma,
    required this.mb,
    required this.dl,
    required this.da,
    required this.db,
  });

  factory _KeptBlend.of(
    List<_MarkerEntry> entries,
    int li,
    int mi,
    int di,
    double cost,
  ) {
    final _MarkerEntry l = entries[li];
    final _MarkerEntry m = entries[mi];
    final _MarkerEntry d = entries[di];
    return _KeptBlend(
      li: li,
      mi: mi,
      di: di,
      cost: cost,
      family: m.family,
      hueOrder: m.hueOrder,
      ll: l.l,
      la: l.a,
      lb: l.b,
      ml: m.l,
      ma: m.a,
      mb: m.b,
      dl: d.l,
      da: d.a,
      db: d.b,
    );
  }

  final int li, mi, di;
  final double cost;
  final CompactFamily family;
  final double hueOrder;
  final double ll, la, lb, ml, ma, mb, dl, da, db;
}

/// Growable struct-of-arrays buffer for candidate triplets in one cost bucket.
final class _CandidateBucket {
  static const int _initialCapacity = 32;

  Int32List light = Int32List(0);
  Int32List middle = Int32List(0);
  Int32List dark = Int32List(0);
  Float64List cost = Float64List(0);
  int length = 0;

  void add(int li, int mi, int di, double c) {
    if (length == light.length) {
      final int nextCapacity = light.isEmpty
          ? _initialCapacity
          : light.length * 2;
      light = _growInt32(light, nextCapacity);
      middle = _growInt32(middle, nextCapacity);
      dark = _growInt32(dark, nextCapacity);
      cost = _growFloat64(cost, nextCapacity);
    }
    light[length] = li;
    middle[length] = mi;
    dark[length] = di;
    cost[length] = c;
    length++;
  }

  static Int32List _growInt32(Int32List old, int nextCapacity) {
    final Int32List grown = Int32List(nextCapacity);
    grown.setRange(0, old.length, old);
    return grown;
  }

  static Float64List _growFloat64(Float64List old, int nextCapacity) {
    final Float64List grown = Float64List(nextCapacity);
    grown.setRange(0, old.length, old);
    return grown;
  }
}
