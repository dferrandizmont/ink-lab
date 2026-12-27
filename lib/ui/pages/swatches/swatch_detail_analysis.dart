import 'package:flutter/foundation.dart';

import '../../../app_scope.dart';
import '../../../core/blending_chain.dart';
import '../../../core/collection_selection.dart';
import '../../../core/color_utils.dart';
import '../../../core/marker_repository.dart';
import '../../../core/match_quality.dart';
import '../../../core/models.dart';
import '../../../core/purchase_advisor.dart';
import '../../../core/shading_set.dart';
import '../../../core/shadow_light.dart';

/// A close catalogue alternative and its CIE76 distance.
@immutable
class SwatchAlternative {
  const SwatchAlternative({required this.color, required this.deltaE});

  final MarkerColor color;
  final double deltaE;
}

/// The closest catalogue alternatives, up to [limit] within [maxDeltaE].
List<SwatchAlternative> closestAlternatives(
  MarkerColor color,
  Iterable<MarkerColor> pool, {
  int limit = 3,
  double maxDeltaE = MatchQuality.noCloseMatchThreshold,
}) {
  if (isColourlessBlender(color)) return const <SwatchAlternative>[];
  final LabColor origin;
  try {
    origin = hexToLab(color.hex);
  } on FormatException {
    return const <SwatchAlternative>[];
  }
  final List<SwatchAlternative> found = <SwatchAlternative>[];
  for (final MarkerColor other in pool) {
    if (other.colorId == color.colorId || isColourlessBlender(other)) continue;
    try {
      found.add(
        SwatchAlternative(
          color: other,
          deltaE: deltaE76(origin, hexToLab(other.hex)),
        ),
      );
    } on FormatException {
      // A malformed catalogue entry is simply not offered.
    }
  }
  found.sort(
    (SwatchAlternative a, SwatchAlternative b) => a.deltaE.compareTo(b.deltaE),
  );
  return found
      .where((SwatchAlternative a) => a.deltaE <= maxDeltaE)
      .take(limit)
      .toList();
}

/// Keeps the detail's collection and catalogue results across sheet opens.
final class SwatchDetailAnalysis {
  @visibleForTesting
  static void Function()? debugOnPrepareNode;

  AppSettings? _seenSettings;
  AppSettings? _ownership;
  Object? _collectionKey;
  SwatchOwnedCollection? _collection;

  final _candidatePools =
      <MarkerBrand, ({List<MarkerColor> source, List<MarkerColor> sorted})>{};
  (MarkerRepository, int)? _alternativesRevision;
  final _alternatives =
      <(String, String, List<MarkerColor>), List<SwatchAlternative>>{};

  /// Uses the same identity while the effective ownership is equal.
  AppSettings ownership(AppSettings settings) {
    final AppSettings? kept = _ownership;
    if (identical(settings, _seenSettings)) return kept!;
    _seenSettings = settings;
    if (kept != null &&
        setEquals(kept.ownedSetIds, settings.ownedSetIds) &&
        setEquals(kept.extraMarkerIds, settings.extraMarkerIds)) {
      return kept;
    }
    return _ownership = settings;
  }

  Object collectionKey(AppScope scope) => (
    scope.markers,
    scope.markers.catalogRevision,
    scope.settings.brand,
    ownership(scope.settings.settings),
    scope.dried,
    scope.dried.revision,
  );

  SwatchOwnedCollection collectionFor(AppScope scope) {
    final Object key = collectionKey(scope);
    if (_collectionKey != key) {
      _collectionKey = key;
      _collection = SwatchOwnedCollection._(
        _loadOwned(
          scope.markers,
          scope.settings.brand,
          scope.settings.settings,
          scope.dried.ids,
        ),
      );
    }
    return _collection!;
  }

  static Future<List<MarkerColor>> _loadOwned(
    MarkerRepository markers,
    MarkerBrand brand,
    AppSettings settings,
    Set<String> driedIds,
  ) async {
    final List<MarkerColor> loaded = await markers.loadCollectionCatalog(
      brand: brand,
      settings: settings,
      allOwnedBrands: true,
    );
    final Map<MarkerBrand, List<MarkerColor>> byBrand =
        <MarkerBrand, List<MarkerColor>>{};
    for (final MarkerColor color in loaded) {
      (byBrand[MarkerBrand.fromId(color.brandId)] ??= <MarkerColor>[]).add(
        color,
      );
    }
    // The requested brand comes first from the repository. Neighbours have
    // always measured the brands in enum order and codes in natural order.
    return List<MarkerColor>.unmodifiable(<MarkerColor>[
      for (final MarkerBrand brand in MarkerBrand.values)
        if (byBrand[brand] case final colors?)
          for (final MarkerColor color in ownedColors(
            colors: colors,
            brand: brand,
            ownedSetIds: settings.ownedSetIds,
            ownedMarkerCodes: settings.extraMarkerIds,
            driedColorIds: driedIds,
          ))
            if (!isColourlessBlender(color)) color,
    ]);
  }

  List<MarkerColor> candidatesFor(MarkerBrand brand, List<MarkerColor> source) {
    final kept = _candidatePools[brand];
    if (kept != null && identical(kept.source, source)) return kept.sorted;
    final sorted = swatchCandidateColors(colors: source, brand: brand);
    _candidatePools[brand] = (source: source, sorted: sorted);
    return sorted;
  }

  List<SwatchAlternative> alternativesFor(
    MarkerColor marker,
    List<MarkerColor> pool,
    MarkerRepository markers,
  ) {
    final revision = (markers, markers.catalogRevision);
    if (_alternativesRevision != revision) {
      _alternativesRevision = revision;
      _alternatives.clear();
    }
    final key = (marker.colorId, marker.hex, pool);
    final kept = _alternatives[key];
    if (kept != null) return kept;
    if (_alternatives.length == 32) {
      _alternatives.remove(_alternatives.keys.first);
    }
    return _alternatives[key] = closestAlternatives(marker, pool);
  }

  static BlendingNode? _prepareNode(MarkerColor color) {
    assert(() {
      debugOnPrepareNode?.call();
      return true;
    }());
    return BlendingNode.tryOf(color);
  }
}

/// The usable markers and their shared prepared pool for a collection revision.
final class SwatchOwnedCollection {
  SwatchOwnedCollection._(this.markers);

  final Future<List<MarkerColor>> markers;
  late final Future<_PreparedOwned> _prepared = markers.then(
    _PreparedOwned.new,
  );
  SwatchMarkerAnalysis? _current;

  SwatchMarkerAnalysis forMarker(MarkerColor marker) {
    final SwatchMarkerAnalysis? kept = _current;
    if (kept != null &&
        kept._marker.colorId == marker.colorId &&
        kept._marker.hex == marker.hex) {
      return kept;
    }
    return _current = SwatchMarkerAnalysis._(marker, this);
  }
}

typedef SwatchDuplicateResults = ({int ownedCount, List<NearDuplicate> found});

/// Stable futures for the recommendations of one effective marker colour.
final class SwatchMarkerAnalysis {
  SwatchMarkerAnalysis._(this._marker, this._collection);

  final MarkerColor _marker;
  final SwatchOwnedCollection _collection;
  late final _input = _collection._prepared.then(
    (owned) => (owned: owned, base: owned.nodeFor(_marker)),
  );

  late final Future<ShadowLight> shadowLight = _input.then(
    (input) => input.base == null
        ? const ShadowLight()
        : findShadowAndLightPrepared(input.base!, input.owned.nodes),
    onError: (Object _) => const ShadowLight(),
  );

  late final Future<ShadingSet> shading = _input.then(
    (input) => input.base == null
        ? ShadingSet(base: _marker)
        : findShadingSetPrepared(input.base!, input.owned.shadingNodes),
    onError: (Object _) => ShadingSet(base: _marker),
  );

  late final Future<SwatchDuplicateResults> duplicates = _input.then(
    (input) => (
      ownedCount: input.owned.count,
      found: input.base == null
          ? const <NearDuplicate>[]
          : input.owned.duplicates.findPrepared(input.base!),
    ),
    onError: (Object _) => (ownedCount: 0, found: const <NearDuplicate>[]),
  );
}

final class _PreparedOwned {
  _PreparedOwned(List<MarkerColor> colors) : count = colors.length {
    final Map<String, BlendingNode?> firstById = <String, BlendingNode?>{};
    for (final MarkerColor color in colors) {
      final BlendingNode? node = _nodesByMarker.putIfAbsent(
        color,
        () => SwatchDetailAnalysis._prepareNode(color),
      );
      if (node != null) nodes.add(node);
      // For shading, even an unreadable first entry reserves its ID.
      firstById.putIfAbsent(color.colorId, () => node);
    }
    shadingNodes = firstById.values.nonNulls.toList();
  }

  final int count;
  final _nodesByMarker = Map<MarkerColor, BlendingNode?>.identity();
  final List<BlendingNode> nodes = <BlendingNode>[];
  late final List<BlendingNode> shadingNodes;
  late final NearDuplicateIndex duplicates = NearDuplicateIndex.prepared(nodes);

  BlendingNode? nodeFor(MarkerColor marker) =>
      _nodesByMarker.containsKey(marker)
      ? _nodesByMarker[marker]
      : SwatchDetailAnalysis._prepareNode(marker);
}
