import 'dart:math' as math;

import 'blending_chain.dart';
import 'collection_selection.dart';
import 'collection_utils.dart';
import 'color_utils.dart';
import 'models.dart';
import 'palette_advisor.dart';
import 'shading_set.dart';

export 'model/scene.dart' show ScenarioTarget;
export 'palette_advisor.dart' show PaletteSuggestion;

part 'palette_scenarios.dart';

enum QuickPaletteVariation {
  moreVibrant('More vibrant', 'Vibrant'),
  softer('Softer', 'Soft'),
  higherContrast('Higher contrast', 'Contrast'),
  warmer('Warmer', 'Warm'),
  cooler('Cooler', 'Cool');

  const QuickPaletteVariation(this.label, this.reasonPrefix);
  final String label, reasonPrefix;
}

final class _PaletteColor {
  _PaletteColor(this.node) : hsv = hexToHsv(node.color.hex);

  final BlendingNode node;
  final List<double> hsv;
  MarkerColor get color => node.color;
  bool get neutralBase => node.c < ShadingRules.neutralBaseChroma;
  bool get neutralCompanion => node.c <= BlendingRules.neutralChroma;
}

final class _ScoredColor {
  const _ScoredColor(this.sample, this.score, this.reason);

  final _PaletteColor sample;
  final double score;
  final String reason;
  MarkerColor get color => sample.color;
  List<double> get hsv => sample.hsv;
}

/// Default, entirely local implementation. Callers supply collection state;
/// every result is selected from the validated active collection.
final class PaletteGenerator implements PaletteAdvisor {
  const PaletteGenerator();
  @override
  PaletteAdvice advise(PaletteAdvisorRequest request) {
    // The collection of the request, narrowed to the markers the user owns:
    // there is no fallback to the whole range, so an empty collection simply
    // has nothing to offer.
    final available = paletteCandidateColors(
      colors: request.availableColors,
      brand: request.brand,
      scope: request.scope,
      driedColorIds: request.driedColorIds,
      activeSetIds: request.activeSetIds,
      ownedMarkerCodes: request.ownedMarkerCodes,
    );
    if (available.isEmpty) {
      return const PaletteAdviceFailure(PaletteFailureReason.noAvailableColors);
    }
    MarkerColor? base;
    if (request.baseColor != null) {
      // Resolve to the catalog object; a fabricated base must not bypass brand
      // or ownership restrictions.
      base = available
          .where((c) => c.colorId == request.baseColor!.colorId)
          .firstOrNull;
      if (base == null) {
        // A marker the user owns but that ran dry is not out of the
        // collection: it has its own reason, so the page can say so.
        final bool dried = request.driedColorIds.contains(
          request.baseColor!.colorId,
        );
        return PaletteAdviceFailure(
          dried
              ? PaletteFailureReason.baseDried
              : PaletteFailureReason.invalidBaseColor,
        );
      }
    } else if (request.scenario != null) {
      base = findScenarioDefaultBase(available, request.scenario!);
    }
    if (base == null) {
      return const PaletteAdviceFailure(PaletteFailureReason.missingBaseColor);
    }
    final suggestions = request.scenario == null
        ? buildPalette(
            base,
            available,
            request.mode,
            size: request.paletteSize,
            variationToken: request.variationToken,
          )
        : buildScenarioPalette(
            base,
            available,
            request.scenario!,
            size: request.paletteSize,
            variationToken: request.variationToken,
          );
    return suggestions.isEmpty && request.mode != PaletteMode.customPalette
        ? const PaletteAdviceFailure(PaletteFailureReason.noSuggestions)
        : PaletteAdviceSuccess(suggestions);
  }
}

/// Resolves a base typed by the user, by its current or its legacy code.
///
/// A base written with its brand (see [resolveBrandedBaseColor]) is that
/// marker. A bare code is the marker of [colors] with that code; when
/// markers of two brands share it ("Mix my brands"), the code alone says
/// nothing and `null` is returned, so the page can ask which one.
///
/// Spaces inside [input] are ignored when nothing matches as typed, so `PM 23`
/// finds Prismacolor's `PM23`.
MarkerColor? resolveBaseColor(
  String input,
  List<MarkerColor> colors, {
  String Function(MarkerBrand)? brandLabel,
}) {
  final branded = resolveBrandedBaseColor(
    input,
    colors,
    brandLabel: brandLabel,
  );
  if (branded != null) return branded;
  final matches = baseCodeMatches(input, colors);
  return matches.isEmpty || hasMixedBrands(matches) ? null : matches.first;
}

/// The marker of [colors] that [input] names together with its brand: a
/// colour id (`decotime:91`) or the label a mixed list shows (`DecoTime 91`),
/// in any letter case. `null` when [input] names no brand, or no such marker.
MarkerColor? resolveBrandedBaseColor(
  String input,
  List<MarkerColor> colors, {
  String Function(MarkerBrand)? brandLabel,
}) {
  final normalized = input.trim().toUpperCase();
  for (final brand in MarkerBrand.values) {
    for (final prefix in <String>[
      '${brand.id.toUpperCase()}:',
      '${(brandLabel?.call(brand) ?? brand.label).toUpperCase()} ',
    ]) {
      if (!normalized.startsWith(prefix)) continue;
      final code = normalized.substring(prefix.length).trim();
      if (code.isEmpty) continue;
      for (final c in colors) {
        if (c.brandId == brand.id &&
            (c.newCode.toUpperCase() == code ||
                c.oldCode.toUpperCase() == code)) {
          return c;
        }
      }
    }
  }
  return null;
}

/// Every marker of [colors] whose current or legacy code is the bare code
/// [input] (as typed, else without its inner spaces). More than one brand
/// among them means the code is shared.
List<MarkerColor> baseCodeMatches(String input, List<MarkerColor> colors) {
  final normalized = input.trim().toUpperCase();
  if (normalized.isEmpty) return const <MarkerColor>[];
  List<MarkerColor> find(String code) => <MarkerColor>[
    for (final c in colors)
      if (c.newCode.toUpperCase() == code || c.oldCode.toUpperCase() == code) c,
  ];
  final matches = find(normalized);
  if (matches.isNotEmpty) return matches;
  final compact = normalized.replaceAll(RegExp(r'\s+'), '');
  return compact == normalized ? matches : find(compact);
}

MarkerColor? findScenarioDefaultBase(
  List<MarkerColor> candidates,
  Scene scenario,
) {
  final seed = _scenarioSeed(scenario);
  return minBy(candidates.where((c) => !isColourlessBlender(c)), (color) {
    final hsv = hexToHsv(color.hex);
    return hueDistance(hsv[0], seed.$1) / 180 * 0.55 +
        (hsv[1] - seed.$2).abs() * 0.2 +
        (hsv[2] - seed.$3).abs() * 0.25;
  });
}

/// Like Kotlin, size is the number of companions, excluding the base.
/// Candidates here are already available markers; use [PaletteGenerator] to
/// apply pack/ownership validation to a whole catalog.
///
/// [variationToken] 0 is the best palette. A higher token picks, for each
/// role, among the few best candidates instead of always the best one (the
/// same idea as [buildScenarioPalette]), so Regenerate gives another palette
/// that is still good. A blending chain ignores it: its alternatives are the
/// chains of the result.
List<PaletteSuggestion> buildPalette(
  MarkerColor baseColor,
  List<MarkerColor> candidates,
  PaletteMode mode, {
  int size = 5,
  int variationToken = 0,
}) {
  if (mode == PaletteMode.customPalette || isColourlessBlender(baseColor)) {
    return [];
  }
  final wanted = size.clamp(3, 5);
  if (mode == PaletteMode.blendingChain) {
    // Size counts the companions; the chain counts the base too. The chain
    // can be shorter than asked: it never invents a marker to fill it.
    final chain = buildBlendingChains(
      baseColor,
      candidates,
      length: wanted + 1,
    ).best;
    if (chain == null) return [];
    final roles = blendingChainRoles(chain);
    return [
      for (var i = 0; i < chain.colors.length; i++)
        if (i != chain.baseIndex)
          PaletteSuggestion(color: chain.colors[i], reason: roles[i]),
    ];
  }
  final base = _PaletteColor(BlendingNode(baseColor));
  final seen = {baseColor.colorId};
  final options = [
    for (final c in candidates)
      if (!isColourlessBlender(c) && seen.add(c.colorId))
        _PaletteColor(BlendingNode(c)),
  ];
  if (options.isEmpty) return [];
  if (mode == PaletteMode.recommended) {
    return _buildRecommended(base, options, wanted, variationToken);
  }
  final scored = options.map(
    (c) => _ScoredColor(
      c,
      _scorePaletteMode(base, c, mode),
      _reasonForMode(mode, base, c),
    ),
  );
  final sorted = stableSortedBy(scored, (c) => c.score);
  final picked = variationToken == 0
      ? _diversify(sorted, mode, wanted)
      : _diversifyVaried(
          sorted,
          mode,
          wanted,
          variationToken,
          preferNeutrals: base.neutralBase && _isTonalMode(mode),
        );
  return picked
      .map((c) => PaletteSuggestion(color: c.color, reason: c.reason))
      .toList();
}

/// How many of the best candidates a varied pick chooses from.
const int _variationDepth = 4;

/// Which of the [count] best candidates the role [role] takes for [token].
int _variationOffset(int token, int role, int count) =>
    count <= 1 ? 0 : (token.abs() + role) % math.min(_variationDepth, count);

List<PaletteSuggestion> buildScenarioPalette(
  MarkerColor baseColor,
  List<MarkerColor> candidates,
  Scene scenario, {
  int size = 5,
  int variationToken = 0,
}) {
  if (isColourlessBlender(baseColor)) return [];
  final wanted = size.clamp(3, 5);
  final base = hexToHsv(baseColor.hex);
  final options = candidates
      .where((c) => c.colorId != baseColor.colorId && !isColourlessBlender(c))
      .toList();
  if (options.isEmpty) return [];
  final selected = <String>{};
  final result = <PaletteSuggestion>[];
  final targets = _scenarioTargets(scenario).take(wanted).toList();
  for (var i = 0; i < targets.length; i++) {
    final target = targets[i];
    final best = stableSortedBy(
      options.where((c) => !selected.contains(c.colorId)),
      (c) => scoreScenarioTarget(base, hexToHsv(c.hex), target),
    ).take(5).toList();
    if (best.isEmpty) continue;
    final offset = variationToken == 0
        ? 0
        : (variationToken + i).abs() % math.min(4, best.length);
    final color = best[offset.toInt()];
    selected.add(color.colorId);
    result.add(PaletteSuggestion(color: color, reason: target.role));
  }
  if (result.length < wanted) {
    final fallback = stableSortedBy(
      options.where((c) => !selected.contains(c.colorId)),
      (c) => _recommendedScore(base, hexToHsv(c.hex)),
    );
    for (final c in fallback) {
      if (result.length >= wanted) break;
      if (selected.add(c.colorId)) {
        result.add(PaletteSuggestion(color: c, reason: 'Scenario support'));
      }
    }
  }
  return result.take(wanted).toList();
}

/// Kotlin scenario score for HSV triples, including optional bound penalties.
double scoreScenarioTarget(
  List<double> base,
  List<double> candidate,
  ScenarioTarget target,
) {
  final hue = target.hueOffsets
      .map(
        (offset) => hueDistance(candidate[0], (base[0] + offset) % 360) / 180,
      )
      .reduce(math.min);
  final value = (base[2] + target.valueDelta).clamp(0.0, 1.0);
  final saturation = (base[1] + target.saturationDelta).clamp(0.0, 1.0);
  var score =
      hue * target.weightHue +
      (candidate[2] - value).abs() * target.weightValue +
      (candidate[1] - saturation).abs() * target.weightSaturation;
  if (target.preferNeutral && candidate[1] > 0.38) {
    score += (candidate[1] - 0.38) * 0.5;
  }
  if (target.minSaturation != null && candidate[1] < target.minSaturation!) {
    score += (target.minSaturation! - candidate[1]) * 0.5;
  }
  if (target.maxSaturation != null && candidate[1] > target.maxSaturation!) {
    score += (candidate[1] - target.maxSaturation!) * 0.5;
  }
  return score;
}

List<PaletteSuggestion> _buildRecommended(
  _PaletteColor base,
  List<_PaletteColor> options,
  int size,
  int variationToken,
) {
  final byCode = <String, PaletteSuggestion>{};
  var role = 0;
  void pick(
    bool Function(_PaletteColor) filter,
    double Function(_PaletteColor) score,
    String reason,
  ) {
    final eligible = options.where(
      (c) => !byCode.containsKey(c.color.colorId) && filter(c),
    );
    final _PaletteColor? best;
    if (variationToken == 0) {
      best = minBy(eligible, score);
    } else {
      final top = stableSortedBy(
        eligible,
        score,
      ).take(_variationDepth).toList();
      best = top.isEmpty
          ? null
          : top[_variationOffset(variationToken, role, top.length)];
    }
    role++;
    if (best != null) {
      byCode[best.color.colorId] = PaletteSuggestion(
        color: best.color,
        reason: reason,
      );
    }
  }

  bool tonalCandidate(_PaletteColor c) =>
      !base.neutralBase || c.neutralCompanion;

  pick(
    (c) => c.node.l < base.node.l - BlendingRules.minStep && tonalCandidate(c),
    (c) => _scorePaletteMode(base, c, PaletteMode.shadow),
    'Shadow depth',
  );
  pick(
    (c) => true,
    (c) => _scoreForMode(base.hsv, c.hsv, PaletteMode.analogous),
    'Soft nearby hue',
  );
  pick(
    (c) => true,
    (c) => _scoreForMode(base.hsv, c.hsv, PaletteMode.splitComplementary),
    'Controlled contrast',
  );
  pick(
    (c) => c.hsv[1] < 0.28,
    (c) => ((base.hsv[2] - c.hsv[2]).abs() - 0.16).abs(),
    'Neutral balance',
  );
  pick(
    (c) => c.node.l > base.node.l + BlendingRules.minStep && tonalCandidate(c),
    (c) => _scorePaletteMode(base, c, PaletteMode.monochrome),
    'Highlight lift',
  );
  if (byCode.length < size) {
    final fallback = stableSortedBy(
      options.where((c) => !byCode.containsKey(c.color.colorId)),
      (c) => _recommendedScore(
        base.hsv,
        c.hsv,
        monochrome: _scorePaletteMode(base, c, PaletteMode.monochrome),
        shadow: _scorePaletteMode(base, c, PaletteMode.shadow),
      ),
    );
    for (final c in fallback) {
      if (byCode.length >= size) break;
      byCode[c.color.colorId] = PaletteSuggestion(
        color: c.color,
        reason: 'Balanced pairing',
      );
    }
  }
  return byCode.values.take(size).toList();
}

double _recommendedScore(
  List<double> base,
  List<double> candidate, {
  double? monochrome,
  double? shadow,
}) {
  final scores = [
    _scoreForMode(base, candidate, PaletteMode.analogous) + 0.08,
    _scoreForMode(base, candidate, PaletteMode.splitComplementary) + 0.1,
    (monochrome ?? _scoreForMode(base, candidate, PaletteMode.monochrome)) +
        0.12,
    (shadow ?? _scoreForMode(base, candidate, PaletteMode.shadow)) + 0.22,
  ];
  return scores.reduce(math.min) + (candidate[1] < 0.28 ? 0 : 0.15);
}

bool _isTonalMode(PaletteMode mode) =>
    mode == PaletteMode.monochrome || mode == PaletteMode.shadow;

double _scorePaletteMode(
  _PaletteColor base,
  _PaletteColor candidate,
  PaletteMode mode,
) {
  if (!_isTonalMode(mode)) return _scoreForMode(base.hsv, candidate.hsv, mode);

  final d = base.node.l - candidate.node.l;
  final monochrome = mode == PaletteMode.monochrome;
  if (base.neutralBase) {
    final chromaDelta = (base.node.c - candidate.node.c).abs();
    final fallback = candidate.neutralCompanion ? 0 : 10;
    return fallback +
        (monochrome
            ? 0.45 * (0.18 - d.abs()).abs() + 0.55 * chromaDelta
            : (d > 0 ? 0.90 * (0.24 - d).abs() : 2 - d) + 0.45 * chromaDelta);
  }
  final h = hueDistance(base.hsv[0], candidate.hsv[0]);
  if (monochrome) {
    return _monochromeScore(h, (base.hsv[1] - candidate.hsv[1]).abs(), d.abs());
  }
  if (d <= 0) return 4 - d;
  final floor = math.min(
    BlendingRules.chromaShare * base.node.c,
    BlendingRules.paleChroma,
  );
  final family =
      candidate.node.c >= floor && blendingHueOk(base.node, candidate.node);
  return (family ? 0 : 2) +
      0.70 * h / 180 +
      0.45 * (candidate.hsv[1] - 0.95 * base.hsv[1]).abs() +
      0.90 * (0.24 - d).abs();
}

double _monochromeScore(double hue, double saturationDelta, double separation) {
  final penalty = hue > 20 ? 1.1 + (hue - 20) / 40 : 0;
  return hue / 180 * 2.2 +
      saturationDelta * 0.55 +
      (0.18 - separation).abs() * 0.45 +
      penalty;
}

// Scenario support retains its original HSV-based scores.
double _scoreForMode(
  List<double> base,
  List<double> candidate,
  PaletteMode mode,
) {
  final hue = candidate[0];
  final satDelta = (base[1] - candidate[1]).abs();
  final valueDelta = (base[2] - candidate[2]).abs();
  double targets(List<double> offsets) =>
      offsets
          .map((offset) => hueDistance(hue, (base[0] + offset) % 360))
          .reduce(math.min) /
      180;
  switch (mode) {
    case PaletteMode.recommended:
      return _recommendedScore(base, candidate);
    case PaletteMode.complementary:
      return targets([180]) +
          satDelta * 0.28 +
          (0.22 - valueDelta).abs() * 0.25;
    case PaletteMode.analogous:
      return targets([28, 332]) +
          satDelta * 0.28 +
          (0.18 - valueDelta).abs() * 0.2;
    case PaletteMode.splitComplementary:
      return targets([150, 210]) +
          satDelta * 0.3 +
          (0.2 - valueDelta).abs() * 0.2;
    case PaletteMode.triad:
      return targets([120, 240]) +
          satDelta * 0.3 +
          (0.2 - valueDelta).abs() * 0.2;
    case PaletteMode.square:
      return targets([90, 180, 270]) +
          satDelta * 0.3 +
          (0.18 - valueDelta).abs() * 0.2;
    case PaletteMode.rectangle:
      return targets([60, 180, 240]) +
          satDelta * 0.3 +
          (0.2 - valueDelta).abs() * 0.2;
    case PaletteMode.monochrome:
      return _monochromeScore(hueDistance(hue, base[0]), satDelta, valueDelta);
    case PaletteMode.customPalette:
    case PaletteMode.blendingChain:
      return 10;
    case PaletteMode.shadow:
      if (candidate[2] >= base[2]) return 2 + candidate[2] - base[2];
      final satTarget = (base[1] * 0.95).clamp(0.0, 1.0);
      return hueDistance(hue, base[0]) / 180 * 0.7 +
          (candidate[1] - satTarget).abs() * 0.45 +
          (0.24 - (base[2] - candidate[2])).abs() * 0.9;
  }
}

String _reasonForMode(
  PaletteMode mode,
  _PaletteColor base,
  _PaletteColor candidate,
) {
  final distance = hueDistance(base.hsv[0], candidate.hsv[0]).toInt();
  final d = base.node.l - candidate.node.l;
  if (_isTonalMode(mode) && base.neutralBase && !candidate.neutralCompanion) {
    return 'Support tone';
  }
  return switch (mode) {
    PaletteMode.recommended => 'Balanced pairing',
    PaletteMode.complementary => 'Opposite hue contrast',
    PaletteMode.analogous => 'Nearby hue harmony (${distance}deg)',
    PaletteMode.splitComplementary => 'Split complement contrast',
    PaletteMode.triad => 'Triad balance',
    PaletteMode.square => 'Square harmony',
    PaletteMode.rectangle => 'Rectangle harmony',
    PaletteMode.monochrome =>
      d > 0
          ? 'Same family, deeper tone'
          : d < 0
          ? 'Same family, lighter tone'
          : 'Support tone',
    PaletteMode.customPalette => 'Manual palette',
    PaletteMode.blendingChain => 'Blending chain step',
    PaletteMode.shadow => d > 0 ? 'Shadow depth' : 'Support tone',
  };
}

/// Like [_diversify], but each slot takes one of the best remaining candidates
/// (see [_variationOffset]) instead of always the best.
List<_ScoredColor> _diversifyVaried(
  List<_ScoredColor> scored,
  PaletteMode mode,
  int size,
  int token, {
  required bool preferNeutrals,
}) {
  final spread = ![
    PaletteMode.monochrome,
    PaletteMode.shadow,
    PaletteMode.customPalette,
    PaletteMode.blendingChain,
  ].contains(mode);
  final gap = mode == PaletteMode.analogous
      ? 8
      : mode == PaletteMode.splitComplementary
      ? 12
      : 14;
  final selected = <_ScoredColor>[];
  for (var slot = 0; slot < size; slot++) {
    final left = scored.where(
      (c) => !selected.any((s) => s.color.colorId == c.color.colorId),
    );
    var pool = spread
        ? left
              .where(
                (c) => !selected.any(
                  (s) =>
                      hueDistance(s.hsv[0], c.hsv[0]) < gap &&
                      (s.hsv[2] - c.hsv[2]).abs() < 0.07,
                ),
              )
              .take(_variationDepth)
              .toList()
        : <_ScoredColor>[];
    if (preferNeutrals) {
      pool = left
          .where((c) => c.sample.neutralCompanion)
          .take(_variationDepth)
          .toList();
    }
    if (pool.isEmpty) pool = left.take(_variationDepth).toList();
    if (pool.isEmpty) break;
    selected.add(pool[_variationOffset(token, slot, pool.length)]);
  }
  return selected;
}

List<_ScoredColor> _diversify(
  List<_ScoredColor> scored,
  PaletteMode mode,
  int size,
) {
  if ([
    PaletteMode.monochrome,
    PaletteMode.shadow,
    PaletteMode.customPalette,
    PaletteMode.blendingChain,
  ].contains(mode)) {
    return scored.take(size).toList();
  }
  final gap = mode == PaletteMode.analogous
      ? 8
      : mode == PaletteMode.splitComplementary
      ? 12
      : 14;
  final selected = <_ScoredColor>[];
  for (final c in scored) {
    if (selected.length >= size) break;
    if (!selected.any(
      (current) =>
          hueDistance(current.hsv[0], c.hsv[0]) < gap &&
          (current.hsv[2] - c.hsv[2]).abs() < 0.07,
    )) {
      selected.add(c);
    }
  }
  for (final c in scored) {
    if (selected.length >= size) break;
    if (!selected.any((current) => current.color.colorId == c.color.colorId)) {
      selected.add(c);
    }
  }
  return selected.take(size).toList();
}

List<PaletteSuggestion> remixPaletteWithVariation(
  List<PaletteSuggestion> currentPalette,
  List<MarkerColor> candidates,
  Set<String> lockedCodes,
  String? baseCode,
  QuickPaletteVariation variation, {
  required int size,
}) {
  final wanted = size.clamp(3, 5);
  final excluded = baseCode?.toUpperCase();
  final branded = excluded?.contains(':') ?? false;
  bool allowed(MarkerColor c) =>
      !isColourlessBlender(c) &&
      (branded ? c.colorId.toUpperCase() : c.newCode.toUpperCase()) != excluded;
  bool isLocked(PaletteSuggestion s) =>
      lockedCodes.contains(s.color.colorId) ||
      lockedCodes.contains(s.color.newCode);

  if (currentPalette.isEmpty) return currentPalette;
  final current = currentPalette.where((s) => allowed(s.color)).toList();
  final pool = candidates
      .where(allowed)
      .map((c) => _PaletteColor(BlendingNode(c)))
      .toList();
  if (pool.isEmpty) return current.take(wanted).toList();
  final temperature =
      variation == QuickPaletteVariation.warmer ||
      variation == QuickPaletteVariation.cooler;
  final selected = <String>{};
  final result = <PaletteSuggestion>[];
  for (final locked in current.where(isLocked)) {
    if (result.length >= wanted) break;
    if (selected.add(locked.color.colorId)) {
      result.add(PaletteSuggestion(color: locked.color, reason: 'Locked'));
    }
  }
  final unlocked = current.where((s) => !isLocked(s)).toList();
  final pending = temperature
      ? unlocked.map((s) => s.color.colorId).toSet()
      : <String>{};
  final samples = {for (final c in pool) c.color.colorId: c};

  for (final s in unlocked) {
    if (result.length >= wanted) break;
    final id = s.color.colorId;
    pending.remove(id);
    final available = pool.where(
      (c) =>
          !selected.contains(c.color.colorId) &&
          !pending.contains(c.color.colorId),
    );
    final _PaletteColor? best;
    if (temperature) {
      final source = samples[id] ?? _PaletteColor(BlendingNode(s.color));
      best = _temperatureVariation(
        source,
        available,
        variation,
        retainSource: !selected.contains(id),
      );
    } else {
      final target = _shiftedHsv(hexToHsv(s.color.hex), variation);
      best = minBy(
        available,
        (c) => _scoreVariationTarget(target, c.hsv, variation),
      );
    }
    if (best != null) {
      selected.add(best.color.colorId);
      result.add(
        PaletteSuggestion(
          color: best.color,
          reason:
              '${variation.reasonPrefix}: ${_stripVariationPrefixes(s.reason)}',
        ),
      );
    }
  }
  for (final s in current) {
    if (result.length >= wanted) break;
    if (selected.add(s.color.colorId)) {
      result.add(
        PaletteSuggestion(
          color: s.color,
          reason: _stripVariationPrefixes(s.reason),
        ),
      );
    }
  }
  for (final c in pool) {
    if (result.length >= wanted) break;
    if (selected.add(c.color.colorId)) {
      result.add(
        PaletteSuggestion(color: c.color, reason: 'Variation support'),
      );
    }
  }
  return result.take(wanted).toList();
}

_PaletteColor? _temperatureVariation(
  _PaletteColor source,
  Iterable<_PaletteColor> pool,
  QuickPaletteVariation variation, {
  required bool retainSource,
}) {
  final warmer = variation == QuickPaletteVariation.warmer;
  final pole = warmer ? ShadingRules.warmPoleHue : ShadingRules.coolPoleHue;
  final original = retainSource ? source : null;
  final node = source.node;
  if (source.neutralBase) {
    final tint = warmer ? ShadowTemperature.warm : ShadowTemperature.cool;
    final radians = pole * math.pi / 180;
    final target = OklabColor(
      node.l,
      ShadingRules.idealGreyTintChroma * math.cos(radians),
      ShadingRules.idealGreyTintChroma * math.sin(radians),
    );
    final candidates = pool.where(
      (c) =>
          c.color.colorId != source.color.colorId &&
          (c.node.l - node.l).abs() <= 0.09 &&
          neutralTintTemperature(c.node.c, c.node.h) == tint,
    );
    return minBy(candidates, (c) => deltaEOklab(target, c.node.lab)) ??
        original;
  }

  final h = node.h;
  const cobaltStart =
      ShadingRules.coolPoleHue - ShadingRules.poleExclusionHalfAngle;
  if (h >= cobaltStart && h <= ShadingRules.blueWarmMinHue) return original;

  final direction = (warmer ? 1 : -1) * warmDirectionSign(h);
  final arc = directedArcDistance(h, pole, direction);
  final target = _shiftedHsv(
    source.hsv,
    variation,
    hueShift: direction * math.min(ShadingRules.idealFirstHueShift, arc),
  );
  final nearWarmPole =
      warmer && hueDistance(h, pole) <= ShadingRules.poleExclusionHalfAngle;

  bool eligible(_PaletteColor candidate) {
    final c = candidate.node;
    if (c.color.colorId == source.color.colorId) return retainSource;
    final shift = signedHueDelta(h, c.h);
    final displacement = shift.abs();
    if ((c.l - node.l).abs() > BlendingRules.maxStep ||
        c.c < ShadingRules.hueNoiseChroma ||
        displacement > ShadingRules.maxTemperatureHueShift) {
      return false;
    }
    if (h >= ShadingRules.blueBiasStart && h < cobaltStart) {
      return warmer
          ? c.h >= ShadingRules.blueWarmMinHue
          : c.h <= ShadingRules.blueBiasStart;
    }
    return shift * direction > 0 &&
        displacement <= arc + ShadingRules.maxPoleOvershoot &&
        (!nearWarmPole || hueDistance(c.h, pole) <= hueDistance(h, pole));
  }

  final best = minBy(
    pool.where(eligible),
    (c) => _scoreVariationTarget(target, c.hsv, variation),
  );
  if (original == null || best == null) return best ?? original;
  return _scoreVariationTarget(target, original.hsv, variation) <
          _scoreVariationTarget(target, best.hsv, variation)
      ? original
      : best;
}

List<double> _shiftedHsv(
  List<double> hsv,
  QuickPaletteVariation variation, {
  double hueShift = 0,
}) {
  final h = hsv[0], s = hsv[1], v = hsv[2];
  return switch (variation) {
    QuickPaletteVariation.moreVibrant => [
      h,
      (s + 0.18).clamp(0, 1),
      (v + 0.02).clamp(0, 1),
    ],
    QuickPaletteVariation.softer => [
      h,
      (s - 0.2).clamp(0, 1),
      (v + 0.08).clamp(0, 1),
    ],
    QuickPaletteVariation.higherContrast => [
      h,
      (s + 0.08).clamp(0, 1),
      (v >= 0.5 ? v + 0.16 : v - 0.16).clamp(0, 1),
    ],
    QuickPaletteVariation.warmer => [
      (h + hueShift) % 360,
      (s + 0.04).clamp(0, 1),
      v,
    ],
    QuickPaletteVariation.cooler => [
      (h + hueShift) % 360,
      (s + 0.02).clamp(0, 1),
      v,
    ],
  };
}

double _scoreVariationTarget(
  List<double> target,
  List<double> c,
  QuickPaletteVariation variation,
) {
  final score =
      hueDistance(target[0], c[0]) / 180 * 0.55 +
      (target[1] - c[1]).abs() * 0.25 +
      (target[2] - c[2]).abs() * 0.2;
  return switch (variation) {
    QuickPaletteVariation.moreVibrant => score + (0.82 - c[1]).abs() * 0.08,
    QuickPaletteVariation.softer => score + c[1] * 0.08,
    QuickPaletteVariation.higherContrast => score - (c[2] - 0.5).abs() * 0.06,
    QuickPaletteVariation.warmer || QuickPaletteVariation.cooler => score,
  };
}

String _stripVariationPrefixes(String reason) {
  var value = reason.trim();
  var changed = true;
  while (changed) {
    changed = false;
    for (final variation in QuickPaletteVariation.values) {
      final prefix = '${variation.reasonPrefix}:';
      if (value.toLowerCase().startsWith(prefix.toLowerCase())) {
        value = value.substring(prefix.length).trimLeft();
        changed = true;
      }
    }
  }
  return value.isEmpty ? 'AI suggestion' : value;
}
