import 'dart:math' as math;

import 'blending_chain.dart';
import 'collection_selection.dart';
import 'collection_utils.dart';
import 'color_utils.dart';
import 'models.dart';
import 'palette_advisor.dart';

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

final class _ScoredColor {
  const _ScoredColor(this.color, this.hsv, this.score, this.reason);
  final MarkerColor color;
  final List<double> hsv;
  final double score;
  final String reason;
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
  return minBy(candidates, (color) {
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
  if (mode == PaletteMode.customPalette) return [];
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
  final base = hexToHsv(baseColor.hex);
  final options = candidates
      .where((c) => c.colorId != baseColor.colorId)
      .toList();
  if (options.isEmpty) return [];
  if (mode == PaletteMode.recommended) {
    return _buildRecommended(base, options, wanted, variationToken);
  }
  final scored = options.map((c) {
    final hsv = hexToHsv(c.hex);
    return _ScoredColor(
      c,
      hsv,
      _scoreForMode(base, hsv, mode),
      _reasonForMode(mode, base, hsv),
    );
  });
  final sorted = stableSortedBy(scored, (c) => c.score);
  final picked = variationToken == 0
      ? _diversify(sorted, mode, wanted)
      : _diversifyVaried(sorted, mode, wanted, variationToken);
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
  final wanted = size.clamp(3, 5);
  final base = hexToHsv(baseColor.hex);
  final options = candidates
      .where((c) => c.colorId != baseColor.colorId)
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
    final offset = (variationToken + i).abs() % math.min(4, best.length);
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
  List<double> base,
  List<MarkerColor> options,
  int size,
  int variationToken,
) {
  final scored = options.map((c) {
    final hsv = hexToHsv(c.hex);
    return _ScoredColor(
      c,
      hsv,
      _recommendedScore(base, hsv),
      'Balanced pairing',
    );
  }).toList();
  final byCode = <String, PaletteSuggestion>{};
  var role = 0;
  void pick(
    bool Function(_ScoredColor) filter,
    double Function(_ScoredColor) score,
    String reason,
  ) {
    final _ScoredColor? best;
    if (variationToken == 0) {
      best = minBy(scored.where(filter), score);
    } else {
      // Another palette: this role takes one of its few best candidates that
      // no other role has taken.
      final top = stableSortedBy(
        scored.where((c) => filter(c) && !byCode.containsKey(c.color.colorId)),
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

  pick(
    (c) => c.hsv[2] < base[2] - 0.08,
    (c) => _scoreForMode(base, c.hsv, PaletteMode.shadow),
    'Shadow depth',
  );
  pick(
    (c) => true,
    (c) => _scoreForMode(base, c.hsv, PaletteMode.analogous),
    'Soft nearby hue',
  );
  pick(
    (c) => true,
    (c) => _scoreForMode(base, c.hsv, PaletteMode.splitComplementary),
    'Controlled contrast',
  );
  pick(
    (c) => c.hsv[1] < 0.28,
    (c) => ((base[2] - c.hsv[2]).abs() - 0.16).abs(),
    'Neutral balance',
  );
  pick(
    (c) => c.hsv[2] > base[2] + 0.1,
    (c) => _scoreForMode(base, c.hsv, PaletteMode.monochrome),
    'Highlight lift',
  );
  if (byCode.length < size) {
    for (final c in stableSortedBy(scored, (c) => c.score)) {
      if (byCode.length >= size) break;
      byCode.putIfAbsent(
        c.color.colorId,
        () => PaletteSuggestion(color: c.color, reason: 'Balanced pairing'),
      );
    }
  }
  return byCode.values.take(size).toList();
}

double _recommendedScore(List<double> base, List<double> candidate) {
  final scores = [
    _scoreForMode(base, candidate, PaletteMode.analogous) + 0.08,
    _scoreForMode(base, candidate, PaletteMode.splitComplementary) + 0.1,
    _scoreForMode(base, candidate, PaletteMode.monochrome) + 0.12,
    _scoreForMode(base, candidate, PaletteMode.shadow) + 0.22,
  ];
  return scores.reduce(math.min) + (candidate[1] < 0.28 ? 0 : 0.15);
}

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
      final distance = hueDistance(hue, base[0]);
      final penalty = distance > 20 ? 1.1 + (distance - 20) / 40 : 0;
      return distance / 180 * 2.2 +
          satDelta * 0.55 +
          (0.18 - valueDelta).abs() * 0.45 +
          penalty;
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
  List<double> base,
  List<double> candidate,
) {
  final distance = hueDistance(base[0], candidate[0]).toInt();
  final valueDiff = base[2] - candidate[2];
  return switch (mode) {
    PaletteMode.recommended => 'Balanced pairing',
    PaletteMode.complementary => 'Opposite hue contrast',
    PaletteMode.analogous => 'Nearby hue harmony (${distance}deg)',
    PaletteMode.splitComplementary => 'Split complement contrast',
    PaletteMode.triad => 'Triad balance',
    PaletteMode.square => 'Square harmony',
    PaletteMode.rectangle => 'Rectangle harmony',
    PaletteMode.monochrome =>
      valueDiff > 0 ? 'Same family, deeper tone' : 'Same family, lighter tone',
    PaletteMode.customPalette => 'Manual palette',
    PaletteMode.blendingChain => 'Blending chain step',
    PaletteMode.shadow =>
      valueDiff > 0
          ? 'Shadow tone (${(valueDiff * 100).toInt()}% darker)'
          : 'Support tone',
  };
}

/// Like [_diversify], but each slot takes one of the best remaining candidates
/// (see [_variationOffset]) instead of always the best.
List<_ScoredColor> _diversifyVaried(
  List<_ScoredColor> scored,
  PaletteMode mode,
  int size,
  int token,
) {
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
  if (currentPalette.isEmpty || candidates.isEmpty) return currentPalette;
  final wanted = size.clamp(3, 5);
  final pool = candidates
      .where(
        (c) =>
            baseCode == null ||
            c.colorId.toUpperCase() != baseCode.toUpperCase() &&
                c.newCode.toUpperCase() != baseCode.toUpperCase(),
      )
      .toList();
  if (pool.isEmpty) return currentPalette.take(wanted).toList();
  final selected = <String>{};
  final result = <PaletteSuggestion>[];
  for (final locked in currentPalette.where(
    (s) =>
        (lockedCodes.contains(s.color.colorId) ||
        lockedCodes.contains(s.color.newCode)),
  )) {
    if (result.length >= wanted) break;
    if (selected.add(locked.color.colorId.toUpperCase())) {
      result.add(PaletteSuggestion(color: locked.color, reason: 'Locked'));
    }
  }
  for (final s in currentPalette.where(
    (s) =>
        !(lockedCodes.contains(s.color.colorId) ||
            lockedCodes.contains(s.color.newCode)),
  )) {
    if (result.length >= wanted) break;
    final target = _shiftedHsv(hexToHsv(s.color.hex), variation);
    final best = minBy(
      pool.where((c) => !selected.contains(c.colorId.toUpperCase())),
      (c) => _scoreVariationTarget(target, hexToHsv(c.hex), variation),
    );
    if (best != null) {
      selected.add(best.colorId.toUpperCase());
      result.add(
        PaletteSuggestion(
          color: best,
          reason:
              '${variation.reasonPrefix}: ${_stripVariationPrefixes(s.reason)}',
        ),
      );
    }
  }
  for (final s in currentPalette) {
    if (result.length >= wanted) break;
    if (selected.add(s.color.colorId.toUpperCase())) {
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
    if (selected.add(c.colorId.toUpperCase())) {
      result.add(PaletteSuggestion(color: c, reason: 'Variation support'));
    }
  }
  return result.take(wanted).toList();
}

List<double> _shiftedHsv(List<double> hsv, QuickPaletteVariation variation) {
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
    QuickPaletteVariation.warmer => [(h - 18) % 360, (s + 0.04).clamp(0, 1), v],
    QuickPaletteVariation.cooler => [(h + 18) % 360, (s + 0.02).clamp(0, 1), v],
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
