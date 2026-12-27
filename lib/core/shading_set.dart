import 'dart:math' as math;

import 'blending_chain.dart';
import 'color_utils.dart';
import 'model/marker_color.dart';
import 'natural_sort.dart';

// "Shading set": for a base marker and the markers the user owns, up to three
// shadow options for each temperature — warm, cool and neutral — ordered from
// the lightest shadow to the darkest.
//
// Everything is measured in OKLab / OKLCh so lightness steps and chroma mean
// the same thing across hues. Every candidate darker than the base is assigned
// at most one temperature intrinsically, so the three lists never share a
// marker. Each temperature then builds the longest smooth light-to-dark
// progression (up to [ShadingRules.maxOptions]) respecting [BlendingRules]'s
// lightness and chroma step limits.

/// The temperature direction of a shadow progression relative to its base.
enum ShadowTemperature {
  /// Darker and shifted toward the warm pole of the colour wheel (or a warm
  /// grey when the base is neutral).
  warm,

  /// Darker and shifted toward the cool pole of the colour wheel (or a cool
  /// grey when the base is neutral).
  cool,

  /// Darker while keeping nearly the base's hue (or desaturating in the same
  /// hue family), or a neutral grey when the base is neutral.
  neutral,
}

/// Named thresholds governing [findShadingSet].
///
/// Lightness and chroma step limits reuse [BlendingRules] where they share the
/// same alcohol-ink blending physics.
abstract final class ShadingRules {
  /// Maximum number of shadow options returned for each temperature.
  static const int maxOptions = 3;

  /// Smallest OKLab lightness drop from the previous marker (from the base for
  /// the first option). Reuses [BlendingRules.minStep].
  static const double minStep = BlendingRules.minStep;

  /// Largest OKLab lightness drop from the previous marker. Reuses
  /// [BlendingRules.maxStep].
  static const double maxStep = BlendingRules.maxStep;

  /// Target OKLab lightness drop between consecutive shadows. Reuses
  /// [BlendingRules.idealStep].
  static const double idealStep = BlendingRules.idealStep;

  /// Largest OKLCh chroma change allowed between consecutive shadows in a
  /// progression. Reuses [BlendingRules.maxChromaStep].
  static const double maxChromaStep = BlendingRules.maxChromaStep;

  /// Chroma below which OKLCh hue is numerical noise and cannot carry a
  /// reliable hue difference. Reuses [BlendingRules.hueNoiseChroma].
  static const double hueNoiseChroma = BlendingRules.hueNoiseChroma;

  /// Chroma below which a base is treated as a neutral (grey, black or
  /// off-white). Slightly tighter than [BlendingRules.neutralChroma] (0.03) so
  /// all bundled Ohuhu and Copic greys (max C ≈ 0.022) remain neutral bases
  /// while pale ivory/skin tones (C ≈ 0.026–0.030) keep chromatic shadows.
  static const double neutralBaseChroma = 0.025;

  /// Maximum chroma allowed on a shadow of a neutral base (reuses
  /// [BlendingRules.neutralChroma] so tinted warm/cool greys qualify while
  /// chromatic colours stay out).
  static const double maxNeutralBaseShadowChroma = BlendingRules.neutralChroma;

  /// Chroma threshold on a neutral base's shadow below which the marker reads
  /// as a neutral grey and at or above which its hue classifies it as a warm
  /// or cool grey. Tuned on Copic `N`/`W`/`C`/`T` and Ohuhu `WG`/`CG`/`GG`.
  static const double neutralTintChroma = 0.0045;

  /// Target chroma for a tinted warm or cool grey shadow of a neutral base
  /// (sits in the middle of Copic `W`/`C` and Ohuhu `WG`/`CG` grey chromas).
  static const double idealGreyTintChroma = 0.011;

  /// Start (inclusive, degrees) of the warm tint sector for neutral-base
  /// shadows (wraps through 0°: rosy taupe, warm brown-grey, yellow-grey).
  static const double neutralWarmHueStart = 340;

  /// End (inclusive, degrees) of the warm tint sector for neutral-base shadows.
  static const double neutralWarmHueEnd = 115;

  /// Start (inclusive, degrees) of the cool tint sector for neutral-base
  /// shadows (green-grey, teal-grey, blue-grey, slate, violet-grey).
  static const double neutralCoolHueStart = 125;

  /// End (inclusive, degrees) of the cool tint sector for neutral-base shadows.
  static const double neutralCoolHueEnd = 330;

  /// OKLCh hue angle (degrees) of the warm pole (red-orange / vermilion).
  ///
  /// On the OKLCh wheel red sits near 29°, red-orange near 37°–46°, orange
  /// near 55°–75° and yellow near 98°–110°. Placing the warm pole at red-orange
  /// sends yellow warm shadows through ochre/orange, greens through olive,
  /// pinks through coral/warm red, and violets through plum/magenta.
  static const double warmPoleHue = 42;

  /// OKLCh hue angle (degrees) of the cool pole (cobalt / true blue).
  ///
  /// Placing the cool pole at true blue sends yellow cool shadows through
  /// olive/green, greens through teal/pine, turquoises through cerulean/cobalt,
  /// reds through crimson/burgundy, and violets through indigo/blue-violet.
  static const double coolPoleHue = 256;

  /// Half-width (degrees) around [warmPoleHue] and [coolPoleHue] inside which
  /// a chromatic base is already at a temperature extreme.
  ///
  /// At either pole the direction "warmer" or "cooler" is ambiguous (moving
  /// clockwise and counter-clockwise both leave the pole along different colour
  /// paths, flipping discontinuously across the pole), so both [ShadingSet.warm]
  /// and [ShadingSet.cool] return empty lists while [ShadingSet.neutral] still
  /// provides darker shadows of the same hue.
  static const double poleExclusionHalfAngle = 8;

  /// First hue (degrees, inclusive) of the sky and cobalt blues that end at
  /// the cool pole's exclusion zone.
  ///
  /// Next to true blue nobody reads teal as the warm side, although the arc to
  /// the warm pole runs that way: painters call the violet-leaning blue warm
  /// and the teal-leaning one cool. Inside this range the two directions swap,
  /// a warm shadow must lie past the pole ([blueWarmMinHue]) and a cool one
  /// before the range starts; the blues in between are only neutral.
  static const double blueBiasStart = 230;

  /// Smallest hue (degrees) of a warm shadow of a blue in the
  /// [blueBiasStart] range: just past the cool pole's exclusion zone.
  static const double blueWarmMinHue = coolPoleHue + poleExclusionHalfAngle;

  /// Maximum overshoot (degrees) past [warmPoleHue] or [coolPoleHue] allowed
  /// for a warm or cool shadow. Prevents a shadow from wrapping through a pole
  /// into an unrelated hue (for example sky blue into purple, or orange into
  /// crimson).
  static const double maxPoleOvershoot = 15;

  /// Minimum hue shift (degrees) toward the warm or cool pole required for a
  /// shadow of a chromatic base to read as visibly warm or cool rather than
  /// neutral. Guarantees warm and cool shadows differ by at least 16° from
  /// each other.
  static const double minTemperatureHueShift = 8;

  /// Maximum hue shift (degrees) from the base for a warm or cool shadow so
  /// the shadow still blends with the base instead of jumping to another hue.
  static const double maxTemperatureHueShift = 42;

  /// Target hue shift (degrees) for the first warm/cool shadow; each deeper
  /// option shifts the target further by [hueShiftStepProgression], capped at
  /// [maxTemperatureHueShift].
  static const double idealFirstHueShift = 18;

  /// Additional target hue shift (degrees) per deeper step in a warm or cool
  /// progression.
  static const double hueShiftStepProgression = 6;

  /// Tolerance (degrees) before a deeper warm/cool step that bends back toward
  /// the base's hue incurs a reversal penalty.
  static const double hueReversalTolerance = 4;

  /// Maximum hue change (degrees) allowed between two consecutive options of
  /// the same temperature progression so adjacent steps blend smoothly.
  static const double maxConsecutiveHueStep = 26;

  /// Minimum chroma share of the base required for a warm or cool shadow of a
  /// chromatic base, clamped to `[minTemperatureChromaFloor,
  /// minTemperatureChromaCap]`. Ensures the shifted hue is perceptually visible
  /// rather than a barely tinted grey (such as a warm grey drifting onto a pale
  /// skin tone's cool side).
  static const double temperatureChromaShare = 0.25;

  /// Lower floor on the chroma required for a warm or cool shadow of a
  /// chromatic base so near-neutral greys never classify as chromatic hue
  /// shifts on pale bases.
  static const double minTemperatureChromaFloor = 0.015;

  /// Upper cap on the minimum chroma required for a warm or cool shadow so
  /// deep shadows of vivid markers (where the sRGB gamut narrows) still qualify.
  static const double minTemperatureChromaCap = 0.025;

  /// Minimum chroma share of the base required for a neutral shadow of a
  /// chromatic base, clamped to `[hueNoiseChroma, minNeutralChromaCap]` so
  /// chromatic bases never pull in hue-less unrelated greys while still
  /// allowing muted same-hue darks.
  static const double neutralChromaShare = 0.20;

  /// Upper cap on the minimum chroma required for a neutral shadow of a
  /// chromatic base.
  static const double minNeutralChromaCap = 0.015;

  /// Maximum hue shift (degrees) allowed for a strongly desaturated shadow of
  /// a chromatic base (chroma below the warm/cool chroma floor) to qualify as
  /// a neutral shadow of the same hue family.
  static const double maxDesaturatedNeutralHueShift = 18;

  /// Maximum chroma above the base allowed for any shadow of a chromatic base.
  /// Pale tints naturally gain some chroma as they darken, but a shadow should
  /// not jump into a much more vivid colour than the base.
  static const double maxShadowChromaGain = 0.075;

  /// Chroma gain above the base allowed without penalty in shadow scoring;
  /// gains above this (up to [maxShadowChromaGain]) are progressively penalised
  /// so muted bases prefer harmonious shadows over overly vivid ones.
  static const double freeChromaGain = 0.025;
}

/// One shadow marker in a [ShadingSet].
final class ShadowOption {
  const ShadowOption({
    required this.color,
    required this.deltaE,
    required this.lightnessStep,
    required this.hueShift,
  });

  /// The shadow marker.
  final MarkerColor color;

  /// Euclidean OKLab distance from the base marker (native `[0, 1]` units).
  final double deltaE;

  /// OKLab lightness change from the previous marker in the progression
  /// (from the base for the first option, from the previous option for later
  /// ones). Always negative because every option is darker than the previous.
  final double lightnessStep;

  /// Signed OKLCh hue shift from the base marker in degrees (`(-180, 180]`),
  /// positive in the direction of increasing OKLCh hue angle. Zero when either
  /// the base or this marker has chroma below [ShadingRules.hueNoiseChroma].
  final double hueShift;
}

/// Warm, cool and neutral shadow progressions for one base marker.
///
/// Each list holds up to [ShadingRules.maxOptions] options ordered from the
/// lightest shadow to the darkest. A marker appears in at most one list.
final class ShadingSet {
  ShadingSet({
    required this.base,
    List<ShadowOption> warm = const <ShadowOption>[],
    List<ShadowOption> cool = const <ShadowOption>[],
    List<ShadowOption> neutral = const <ShadowOption>[],
  }) : warm = List<ShadowOption>.unmodifiable(warm),
       cool = List<ShadowOption>.unmodifiable(cool),
       neutral = List<ShadowOption>.unmodifiable(neutral);

  /// The base marker the shadows were built for.
  final MarkerColor base;

  /// Shadows shifted toward the warm side of the wheel (or warm greys for a
  /// neutral base), lightest to darkest.
  final List<ShadowOption> warm;

  /// Shadows shifted toward the cool side of the wheel (or cool greys for a
  /// neutral base), lightest to darkest.
  final List<ShadowOption> cool;

  /// Shadows keeping the base's hue or desaturating (or neutral greys for a
  /// neutral base), lightest to darkest.
  final List<ShadowOption> neutral;

  /// The options for [temperature], lightest to darkest.
  List<ShadowOption> forTemperature(ShadowTemperature temperature) =>
      switch (temperature) {
        ShadowTemperature.warm => warm,
        ShadowTemperature.cool => cool,
        ShadowTemperature.neutral => neutral,
      };

  /// Whether none of the three temperatures has any option.
  bool get isEmpty => warm.isEmpty && cool.isEmpty && neutral.isEmpty;

  /// Whether at least one temperature has an option.
  bool get isNotEmpty => !isEmpty;
}

/// Builds warm, cool and neutral shadow progressions for [base] from [owned].
///
/// Returns up to [ShadingRules.maxOptions] options per temperature, ordered
/// from the lightest shadow to the darkest, with every step respecting
/// [ShadingRules.minStep]..[ShadingRules.maxStep] in OKLab lightness from the
/// previous marker.
///
/// [base] itself, colourless blenders ([isColourlessBlender]), duplicate
/// `colorId` entries, and markers with unreadable hex strings are ignored.
/// Markers from multiple brands may be mixed. Dried-out markers should be
/// removed from [owned] by the caller.
ShadingSet findShadingSet(MarkerColor base, Iterable<MarkerColor> owned) {
  final BlendingNode? node = BlendingNode.tryOf(base);
  if (node == null) return ShadingSet(base: base);
  return findShadingSetPrepared(node, _shadingNodes(base, owned));
}

Iterable<BlendingNode> _shadingNodes(
  MarkerColor base,
  Iterable<MarkerColor> owned,
) sync* {
  final Set<String> seenIds = <String>{base.colorId};
  for (final MarkerColor marker in owned) {
    if (!seenIds.add(marker.colorId) || isColourlessBlender(marker)) continue;
    final BlendingNode? node = BlendingNode.tryOf(marker);
    if (node != null) yield node;
  }
}

/// Builds the progressions from previously prepared coordinates. If an ID
/// occurs more than once, supply the node for its first occurrence only.
ShadingSet findShadingSetPrepared(
  BlendingNode baseColor,
  Iterable<BlendingNode> owned,
) {
  final bool baseAtPole =
      !baseColor.isNeutralBase && _isAtTemperaturePole(baseColor.h);
  final int warmSign = baseColor.isNeutralBase || baseAtPole
      ? 0
      : warmDirectionSign(baseColor.h);

  final List<_Candidate> warmPool = <_Candidate>[];
  final List<_Candidate> coolPool = <_Candidate>[];
  final List<_Candidate> neutralPool = <_Candidate>[];

  final Set<String> seenIds = <String>{baseColor.color.colorId};
  for (final BlendingNode candidate in owned) {
    if (!seenIds.add(candidate.color.colorId) ||
        isColourlessBlender(candidate.color)) {
      continue;
    }
    // Must be meaningfully darker than the base (first step lower bound).
    if (baseColor.l - candidate.l < ShadingRules.minStep) continue;

    final ShadowTemperature? temp = baseColor.isNeutralBase
        ? _classifyForNeutralBase(candidate)
        : _classifyForChromaticBase(
            baseColor,
            candidate,
            baseAtPole: baseAtPole,
            warmSign: warmSign,
          );
    if (temp == null) continue;

    final double shift =
        math.min(baseColor.c, candidate.c) < ShadingRules.hueNoiseChroma
        ? 0.0
        : signedHueDelta(baseColor.h, candidate.h);
    final _Candidate entry = _Candidate(
      oklch: candidate,
      deltaE: deltaEOklab(baseColor.lab, candidate.lab),
      hueShift: shift,
    );
    switch (temp) {
      case ShadowTemperature.warm:
        warmPool.add(entry);
      case ShadowTemperature.cool:
        coolPool.add(entry);
      case ShadowTemperature.neutral:
        neutralPool.add(entry);
    }
  }

  return ShadingSet(
    base: baseColor.color,
    warm: _selectProgression(
      baseColor,
      warmPool,
      ShadowTemperature.warm,
      warmSign: warmSign,
    ),
    cool: _selectProgression(
      baseColor,
      coolPool,
      ShadowTemperature.cool,
      warmSign: warmSign,
    ),
    neutral: _selectProgression(
      baseColor,
      neutralPool,
      ShadowTemperature.neutral,
      warmSign: warmSign,
    ),
  );
}

extension on BlendingNode {
  bool get isNeutralBase => c < ShadingRules.neutralBaseChroma;
}

final class _Candidate {
  const _Candidate({
    required this.oklch,
    required this.deltaE,
    required this.hueShift,
  });

  final BlendingNode oklch;
  final double deltaE;
  final double hueShift;
}

/// Signed shortest angular difference from [from] to [to] in `(-180, 180]`.
double signedHueDelta(double from, double to) {
  double delta = (to - from) % 360;
  if (delta > 180) delta -= 360;
  if (delta <= -180) delta += 360;
  return delta;
}

/// Whether [hue] lies within [ShadingRules.poleExclusionHalfAngle] of either
/// [ShadingRules.warmPoleHue] or [ShadingRules.coolPoleHue].
bool _isAtTemperaturePole(double hue) =>
    hueDistance(hue, ShadingRules.warmPoleHue) <=
        ShadingRules.poleExclusionHalfAngle ||
    hueDistance(hue, ShadingRules.coolPoleHue) <=
        ShadingRules.poleExclusionHalfAngle;

/// Direction of increasing warmth from [hue] on the OKLCh wheel:
/// `-1` on the yellow-green arc (`warmPoleHue < h < coolPoleHue`, where
/// decreasing hue moves toward red-orange and increasing hue moves toward
/// blue), `+1` on the red-violet arc (where increasing hue moves toward
/// red-orange and decreasing hue moves toward blue) and for the blues of
/// [ShadingRules.blueBiasStart].
int warmDirectionSign(double hue) =>
    hue > ShadingRules.warmPoleHue && hue < ShadingRules.blueBiasStart ? -1 : 1;

/// Whether [hue] is a sky or cobalt blue (see [ShadingRules.blueBiasStart]).
bool _isBiasedBlue(double hue) =>
    hue >= ShadingRules.blueBiasStart && hue < ShadingRules.coolPoleHue;

/// Angular distance from [hue] to [pole] along the arc in direction [dir]
/// (`+1` increasing hue, `-1` decreasing hue), in `[0, 360)`.
double directedArcDistance(double hue, double pole, int dir) =>
    dir > 0 ? (pole - hue + 360) % 360 : (hue - pole + 360) % 360;

/// Classifies a darker [candidate] for a neutral [base] solely by the
/// candidate's own chroma and tint hue.
ShadowTemperature? _classifyForNeutralBase(BlendingNode candidate) =>
    neutralTintTemperature(candidate.c, candidate.h);

/// Classifies a near-neutral marker by its own chroma and tint hue.
ShadowTemperature? neutralTintTemperature(double chroma, double hue) {
  if (chroma > ShadingRules.maxNeutralBaseShadowChroma) return null;
  if (chroma < ShadingRules.neutralTintChroma) {
    return ShadowTemperature.neutral;
  }
  if (_inArc(
    hue,
    ShadingRules.neutralWarmHueStart,
    ShadingRules.neutralWarmHueEnd,
  )) {
    return ShadowTemperature.warm;
  }
  if (_inArc(
    hue,
    ShadingRules.neutralCoolHueStart,
    ShadingRules.neutralCoolHueEnd,
  )) {
    return ShadowTemperature.cool;
  }
  return null;
}

/// Whether [hue] lies in the counter-clockwise inclusive arc `[start, end]`.
bool _inArc(double hue, double start, double end) =>
    start <= end ? hue >= start && hue <= end : hue >= start || hue <= end;

/// Classifies a darker [candidate] into at most one [ShadowTemperature] for a
/// chromatic [base].
ShadowTemperature? _classifyForChromaticBase(
  BlendingNode base,
  BlendingNode candidate, {
  required bool baseAtPole,
  required int warmSign,
}) {
  // Every shadow of a chromatic base must carry verifiable hue rather than
  // hue-less grey noise, and must not jump to a far more vivid colour.
  final double neutralFloor = math.max(
    ShadingRules.hueNoiseChroma,
    math.min(
      base.c * ShadingRules.neutralChromaShare,
      ShadingRules.minNeutralChromaCap,
    ),
  );
  if (candidate.c < neutralFloor) return null;
  if (candidate.c > base.c + ShadingRules.maxShadowChromaGain) return null;

  final double tempFloor = math.max(
    ShadingRules.minTemperatureChromaFloor,
    math.min(
      base.c * ShadingRules.temperatureChromaShare,
      ShadingRules.minTemperatureChromaCap,
    ),
  );

  final double signedShift = signedHueDelta(base.h, candidate.h);
  final double absShift = signedShift.abs();

  // Neutral shadow: nearly the same hue.
  if (absShift < ShadingRules.minTemperatureHueShift) {
    return ShadowTemperature.neutral;
  }

  // Strongly desaturated shadow of the same hue family (too muted to carry a
  // clear warm/cool hue shift) also serves as a neutral shadow.
  if (candidate.c < tempFloor) {
    return absShift <= ShadingRules.maxDesaturatedNeutralHueShift
        ? ShadowTemperature.neutral
        : null;
  }

  // If the base sits at a temperature pole, neither warm nor cool is
  // unambiguous; only neutral shadows are offered.
  if (baseAtPole) return null;

  if (absShift > ShadingRules.maxTemperatureHueShift) return null;

  final double towardWarm = signedShift * warmSign;
  if (_isBiasedBlue(base.h)) {
    if (towardWarm > 0) {
      return candidate.h >= ShadingRules.blueWarmMinHue
          ? ShadowTemperature.warm
          : null;
    }
    return candidate.h <= ShadingRules.blueBiasStart
        ? ShadowTemperature.cool
        : null;
  }
  if (towardWarm > 0) {
    // Do not overshoot the warm pole beyond maxPoleOvershoot.
    final double distToWarm = directedArcDistance(
      base.h,
      ShadingRules.warmPoleHue,
      warmSign,
    );
    if (absShift > distToWarm + ShadingRules.maxPoleOvershoot) return null;
    return ShadowTemperature.warm;
  } else {
    // Do not overshoot the cool pole beyond maxPoleOvershoot.
    final double distToCool = directedArcDistance(
      base.h,
      ShadingRules.coolPoleHue,
      -warmSign,
    );
    if (absShift > distToCool + ShadingRules.maxPoleOvershoot) return null;
    return ShadowTemperature.cool;
  }
}

/// Maximum branches explored per step when searching for progressions.
const int _branching = 10;

/// Selects the best progression of up to [ShadingRules.maxOptions] markers
/// (lightest to darkest) from [pool] for [temperature].
List<ShadowOption> _selectProgression(
  BlendingNode base,
  List<_Candidate> pool,
  ShadowTemperature temperature, {
  required int warmSign,
}) {
  if (pool.isEmpty) return const <ShadowOption>[];

  // Canonical sort of the pool guarantees input-order independence even before
  // branching truncation.
  final List<_Candidate> sortedPool = <_Candidate>[...pool]
    ..sort((_Candidate a, _Candidate b) {
      final int byL = b.oklch.l.compareTo(a.oklch.l);
      if (byL != 0) return byL;
      return _compareMarkers(a.oklch.color, b.oklch.color);
    });

  final Map<int, List<List<_Candidate>>> grouped =
      <int, List<List<_Candidate>>>{
        for (int len = 1; len <= ShadingRules.maxOptions; len++)
          len: <List<_Candidate>>[],
      };

  void walk(List<_Candidate> path, BlendingNode prev) {
    final int depth = path.length;
    if (depth > 0) {
      grouped[depth]!.add(path);
    }
    if (depth >= ShadingRules.maxOptions) return;

    final List<({_Candidate candidate, double localScore})> next =
        <({_Candidate candidate, double localScore})>[];
    for (final _Candidate cand in sortedPool) {
      if (!_canFollow(base, prev, cand, depth)) continue;
      final double score = _stepCost(
        base,
        prev,
        cand,
        depth,
        temperature,
        warmSign: warmSign,
      );
      next.add((candidate: cand, localScore: score));
    }
    next.sort((a, b) {
      final int byScore = a.localScore.compareTo(b.localScore);
      if (byScore != 0) return byScore;
      return _compareMarkers(a.candidate.oklch.color, b.candidate.oklch.color);
    });
    for (final item in next.take(_branching)) {
      walk(<_Candidate>[...path, item.candidate], item.candidate.oklch);
    }
  }

  walk(const <_Candidate>[], base);

  // Prefer the longest valid progression (3, then 2, then 1).
  List<List<_Candidate>> bestLengthPaths = const <List<_Candidate>>[];
  for (int length = ShadingRules.maxOptions; length >= 1; length--) {
    final List<List<_Candidate>> candidates = grouped[length]!;
    if (candidates.isNotEmpty) {
      bestLengthPaths = candidates;
      break;
    }
  }
  if (bestLengthPaths.isEmpty) return const <ShadowOption>[];

  List<_Candidate> best = bestLengthPaths.first;
  double bestCost = _progressionCost(
    base,
    best,
    temperature,
    warmSign: warmSign,
  );
  for (final List<_Candidate> path in bestLengthPaths.skip(1)) {
    final double cost = _progressionCost(
      base,
      path,
      temperature,
      warmSign: warmSign,
    );
    final int byCost = cost.compareTo(bestCost);
    if (byCost < 0 || (byCost == 0 && _comparePaths(path, best) < 0)) {
      best = path;
      bestCost = cost;
    }
  }

  final List<ShadowOption> result = <ShadowOption>[];
  double prevL = base.l;
  for (final _Candidate c in best) {
    result.add(
      ShadowOption(
        color: c.oklch.color,
        deltaE: c.deltaE,
        lightnessStep: c.oklch.l - prevL,
        hueShift: c.hueShift,
      ),
    );
    prevL = c.oklch.l;
  }
  return result;
}

/// Whether [cand] can follow [prev] at zero-based index [depth] in a
/// progression.
bool _canFollow(
  BlendingNode base,
  BlendingNode prev,
  _Candidate cand,
  int depth,
) {
  final double step = prev.l - cand.oklch.l;
  if (step < ShadingRules.minStep || step > ShadingRules.maxStep) return false;
  if ((prev.c - cand.oklch.c).abs() > ShadingRules.maxChromaStep) return false;

  // Consecutive options in a chromatic progression should stay hue-compatible
  // so adjacent steps blend smoothly.
  if (depth > 0 &&
      !base.isNeutralBase &&
      math.min(prev.c, cand.oklch.c) >= ShadingRules.hueNoiseChroma) {
    if (hueDistance(prev.h, cand.oklch.h) >
        ShadingRules.maxConsecutiveHueStep) {
      return false;
    }
  }
  return true;
}

/// Local score for choosing [cand] after [prev] at index [depth] (lower is
/// better).
double _stepCost(
  BlendingNode base,
  BlendingNode prev,
  _Candidate cand,
  int depth,
  ShadowTemperature temperature, {
  required int warmSign,
}) {
  final double lStep = prev.l - cand.oklch.l;
  final double stepOff =
      (lStep - ShadingRules.idealStep) / ShadingRules.idealStep;
  final double chromaOff =
      (prev.c - cand.oklch.c).abs() / ShadingRules.maxChromaStep;

  double chromaGainPenalty = 0;
  if (!base.isNeutralBase &&
      cand.oklch.c > base.c + ShadingRules.freeChromaGain) {
    chromaGainPenalty =
        (cand.oklch.c - base.c - ShadingRules.freeChromaGain) /
        ShadingRules.maxChromaStep;
  }

  double huePenalty = 0;
  if (base.isNeutralBase) {
    // For neutral bases: neutral greys prefer minimal chroma; warm/cool greys
    // prefer a gentle, clear tint near the middle of the grey chroma range.
    if (temperature == ShadowTemperature.neutral) {
      huePenalty = cand.oklch.c / ShadingRules.neutralTintChroma;
    } else {
      huePenalty =
          (cand.oklch.c - ShadingRules.idealGreyTintChroma).abs() /
          ShadingRules.maxNeutralBaseShadowChroma;
    }
  } else if (temperature == ShadowTemperature.neutral) {
    // Neutral shadow of a chromatic base: smaller hue drift is better.
    huePenalty = cand.hueShift.abs() / ShadingRules.minTemperatureHueShift;
  } else {
    // Warm or cool shadow of a chromatic base: aim for a clear, progressive
    // shift (gentle on step 0, allowing slightly deeper shift on steps 1..2).
    final double targetShift = math.min(
      ShadingRules.idealFirstHueShift +
          depth * ShadingRules.hueShiftStepProgression,
      ShadingRules.maxTemperatureHueShift,
    );
    huePenalty =
        (cand.hueShift.abs() - targetShift).abs() /
        ShadingRules.idealFirstHueShift;
    if (depth > 0 &&
        math.min(prev.c, cand.oklch.c) >= ShadingRules.hueNoiseChroma) {
      final int dir = temperature == ShadowTemperature.warm
          ? warmSign
          : -warmSign;
      final double prevShift = signedHueDelta(base.h, prev.h) * dir;
      final double currShift = cand.hueShift * dir;
      // Penalise a deeper shadow snapping back toward the base's hue.
      if (currShift < prevShift - ShadingRules.hueReversalTolerance) {
        huePenalty += (prevShift - currShift) / ShadingRules.idealFirstHueShift;
      }
    }
  }

  return stepOff * stepOff +
      chromaOff * 0.6 +
      chromaGainPenalty * 0.9 +
      huePenalty * 0.9;
}

/// Overall cost of a progression (lower is better).
double _progressionCost(
  BlendingNode base,
  List<_Candidate> path,
  ShadowTemperature temperature, {
  required int warmSign,
}) {
  double total = 0;
  BlendingNode prev = base;
  final List<double> steps = <double>[];
  for (int i = 0; i < path.length; i++) {
    final _Candidate cand = path[i];
    steps.add(prev.l - cand.oklch.l);
    total += _stepCost(base, prev, cand, i, temperature, warmSign: warmSign);
    prev = cand.oklch;
  }
  // Reward even lightness spacing across multi-step progressions.
  if (steps.length > 1) {
    final double mean =
        steps.reduce((double a, double b) => a + b) / steps.length;
    double variance = 0;
    for (final double s in steps) {
      variance += (s - mean) * (s - mean);
    }
    total += (math.sqrt(variance / steps.length) / mean) * 1.2;
  }
  return total / path.length;
}

int _comparePaths(List<_Candidate> a, List<_Candidate> b) {
  final int len = math.min(a.length, b.length);
  for (int i = 0; i < len; i++) {
    final int cmp = _compareMarkers(a[i].oklch.color, b[i].oklch.color);
    if (cmp != 0) return cmp;
  }
  return a.length.compareTo(b.length);
}

int _compareMarkers(MarkerColor a, MarkerColor b) {
  final int byCode = naturalCodeComparator(a.newCode, b.newCode);
  if (byCode != 0) return byCode;
  return a.colorId.compareTo(b.colorId);
}
