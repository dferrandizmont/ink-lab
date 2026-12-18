import 'dart:async';
import 'dart:convert';

import 'json_value.dart';
import 'collection_selection.dart';
import 'custom_marker_source.dart';
import 'model/custom_marker.dart';
import 'models.dart';
import 'own_colors.dart';
import 'scene_catalog.dart';
import 'swatch_card_location.dart';

/// The required brand chooses the catalog format and overrides stored brand IDs.
List<MarkerColor> parseColors(String json, {required MarkerBrand brand}) {
  final payload = jsonDecode(json) as List;
  return List.unmodifiable(
    payload.map((value) {
      final item = value as Map<String, dynamic>;
      if (brand == MarkerBrand.ohuhuOahu) {
        final color = MarkerColor.fromJson(item).copyWith(brandId: brand.id);
        // Catalogs written before product lines existed only held Oahu.
        return color.lines.isEmpty
            ? color.copyWith(lines: [MarkerLine.oahu.id])
            : color;
      }
      final code = (item['code'] as String).trim().toUpperCase();
      final name = (item['name'] as String).trim();
      var hex = (item['hex'] as String).trim();
      if (hex.startsWith('#')) hex = hex.substring(1);
      hex = hex.toLowerCase();
      return MarkerColor(
        brandId: brand.id,
        newCode: code,
        newName: name.isEmpty ? code : name,
        // Prismacolor's PB codes are aliases of its primary PM codes, using
        // the same alternative-code field as Ohuhu's historical codes.
        oldCode: jsonDefault<String>(
          item,
          'oldCode',
          code,
        ).trim().toUpperCase(),
        oldName: name.isEmpty ? code : name,
        hex: hex.isEmpty ? 'cfcfcf' : hex,
        sets: jsonDefault<List<dynamic>>(item, 'sets', const []).cast<String>(),
        lines: jsonDefault<List<dynamic>>(
          item,
          'lines',
          const [],
        ).cast<String>(),
      );
    }),
  );
}

/// Inject `rootBundle.loadString` from the Flutter layer, or a disk reader in
/// tests. No Flutter dependency is required by this module.
typedef AssetTextLoader = FutureOr<String> Function(String path);

final class MarkerRepository {
  MarkerRepository({required this.loadAsset});
  final AssetTextLoader loadAsset;
  final _cache = <MarkerBrand, Future<List<MarkerColor>>>{};
  Future<Map<String, Map<String, int>>>? _cardLocations;

  /// Asset that maps each Oahu pack's marker codes to their swatch card.
  static const cardLocationsAssetPath = 'assets/data/oahu_card_locations.json';

  /// Swatch card catalogue (`setId -> code -> card`), loaded once.
  ///
  /// The data is optional: if the asset is missing or malformed the result is
  /// empty and no location is shown.
  Future<Map<String, Map<String, int>>> loadCardLocations() =>
      _cardLocations ??= _loadCardLocations();

  Future<Map<String, Map<String, int>>> _loadCardLocations() async {
    try {
      final raw = await Future<String>.sync(
        () => loadAsset(cardLocationsAssetPath),
      );
      return decodeSwatchCardLocationCatalog(raw);
    } catch (_) {
      return const {};
    }
  }

  Future<SceneCatalog>? _scenes;

  /// The drawing scenes (scenes.json), loaded once and installed
  /// as the catalogue that [Scene.fromJson] resolves ids against.
  Future<SceneCatalog> loadScenes() => _scenes ??= _loadScenes();

  Future<SceneCatalog> _loadScenes() async {
    try {
      final catalog = SceneCatalog.parse(
        await Future<String>.sync(() => loadAsset(SceneCatalog.assetPath)),
      );
      SceneCatalog.install(catalog);
      return catalog;
    } catch (_) {
      _scenes = null;
      rethrow;
    }
  }

  /// Where the user's own colours come from, if the app has them.
  ///
  /// The composition root sets it once. With it, [loadColors] is the single
  /// point where own colours replace the catalogue ones, so every screen
  /// (Match, Palette, Ideas, Swatches) sees the same effective colours.
  /// Setting it drops the subscription to the old source and listens to the
  /// new one, so [catalogChanges] follows it.
  OwnColorSource? get ownColors => _ownColors;
  set ownColors(OwnColorSource? source) {
    unawaited(_ownSubscription?.cancel());
    _ownColors = source;
    // Work started for the old source never fills the caches of the new one,
    // even at the same revision.
    _ownBinding++;
    _effectiveFutures.clear();
    _effectiveValues.clear();
    _ownSubscription = source?.changes.listen((_) => _sourceChanged());
    _seenRevisions = null;
    _sourceChanged();
  }

  OwnColorSource? _ownColors;
  StreamSubscription<void>? _ownSubscription;

  /// Which [ownColors] source the effective caches belong to.
  int _ownBinding = 0;

  /// Where the user's custom markers come from (the catalogue of
  /// [MarkerBrand.custom]), if the app has them. Without one the brand has no
  /// colours. Setting it works as [ownColors] does.
  CustomMarkerSource? get customMarkers => _customMarkers;
  set customMarkers(CustomMarkerSource? source) {
    unawaited(_customSubscription?.cancel());
    _customMarkers = source;
    _customColors = null;
    _customSubscription = source?.changes.listen((_) => _sourceChanged());
    _seenRevisions = null;
    _sourceChanged();
  }

  CustomMarkerSource? _customMarkers;
  StreamSubscription<void>? _customSubscription;

  /// The custom catalogue in force now: sets and markers with or without
  /// colour. Empty without a [customMarkers] source.
  CustomCatalog get customCatalog =>
      _customMarkers?.snapshot ?? CustomCatalog.empty;

  int _catalogRevision = 0;
  int _notifiedRevision = 0;
  (int, int)? _seenRevisions = (0, 0);
  final StreamController<void> _catalogChanges =
      StreamController<void>.broadcast();

  /// Changes whenever the colours [loadColors] returns may have changed: an
  /// own colour, the "Use my colours" switch, a custom marker or set, or a
  /// new source. A counter that only grows (never a sum of the sources'
  /// revisions, because the own-colour revision goes down when "Use my
  /// colours" is switched off), so a value is never seen twice.
  int get catalogRevision {
    final (int, int) revisions = (
      _ownColors?.revision ?? 0,
      _customMarkers?.snapshot.revision ?? 0,
    );
    if (revisions != _seenRevisions) {
      _seenRevisions = revisions;
      _catalogRevision++;
    }
    return _catalogRevision;
  }

  /// The same as [catalogRevision].
  int get colorRevision => catalogRevision;

  /// Fires after [catalogRevision] moved (never before, so a listener reads
  /// the new revision), and once to every new listener. Listen to it instead
  /// of the sources: it covers own colours, the switch and custom markers.
  ///
  /// Always the same stream object (it can be listened to any number of
  /// times), so a `StreamBuilder` does not resubscribe on every build.
  late final Stream<void> catalogChanges = Stream<void>.multi((
    MultiStreamController<void> controller,
  ) {
    controller.add(null);
    final StreamSubscription<void> subscription = _catalogChanges.stream.listen(
      (_) => controller.addSync(null),
      onError: controller.addError,
      onDone: controller.close,
    );
    controller.onCancel = subscription.cancel;
  });

  void _sourceChanged() {
    final int revision = catalogRevision;
    if (revision == _notifiedRevision) return;
    _notifiedRevision = revision;
    _catalogChanges.add(null);
  }

  final _loaded = <MarkerBrand, List<MarkerColor>>{};
  final _effectiveFutures =
      <MarkerBrand, ({int revision, Future<List<MarkerColor>> future})>{};
  final _effectiveValues =
      <MarkerBrand, ({int revision, List<MarkerColor> value})>{};
  ({int revision, List<MarkerColor> value, Future<List<MarkerColor>> future})?
  _customColors;
  late final Future<List<MarkerColor>> _noCustomColors =
      Future<List<MarkerColor>>.value(const <MarkerColor>[]);

  /// The colours of [brand]: the catalogue's, with the user's own colours
  /// in place of the ones they set (see [ownColors]). For
  /// [MarkerBrand.custom], the custom markers that have a colour (see
  /// [customMarkers]).
  ///
  /// The same future comes back until the colours change, so a
  /// `FutureBuilder` does not restart on every rebuild.
  Future<List<MarkerColor>> loadColors(MarkerBrand brand) {
    if (brand.isCustom) {
      return _customMarkers == null ? _noCustomColors : _custom().future;
    }
    final Future<List<MarkerColor>> catalogue = _cache.putIfAbsent(
      brand,
      () => _load(brand),
    );
    final OwnColorSource? source = ownColors;
    final Map<String, String> own = source?.activeOwnColors ?? const {};
    if (source == null || own.isEmpty) return catalogue;
    final int revision = source.revision;
    final cached = _effectiveFutures[brand];
    if (cached != null && cached.revision == revision) return cached.future;
    final int binding = _ownBinding;
    final Future<List<MarkerColor>> future = catalogue.then(
      (List<MarkerColor> all) => _applied(brand, binding, revision, all, own),
    );
    _effectiveFutures[brand] = (revision: revision, future: future);
    return future;
  }

  /// The coloured custom markers of the current snapshot, with one future
  /// per custom revision.
  ({int revision, List<MarkerColor> value, Future<List<MarkerColor>> future})
  _custom() {
    final CustomCatalog catalog = customCatalog;
    final cached = _customColors;
    if (cached != null && cached.revision == catalog.revision) return cached;
    final List<MarkerColor> value = catalog.toMarkerColors();
    return _customColors = (
      revision: catalog.revision,
      value: value,
      future: Future<List<MarkerColor>>.value(value),
    );
  }

  /// The colours of [brand] and, with [BrandScope.mixedBrands] ("Mix my
  /// brands") or [allOwnedBrands], of every other brand the user owns a
  /// marker of: what `paletteCandidateColors` chooses from. [brand] comes
  /// first. With the single scope it is the catalogue of [brand] alone.
  ///
  /// Each brand is read through [loadColors] (the same cache, the user's own
  /// colours applied); a brand that cannot be read adds nothing.
  Future<List<MarkerColor>> loadCollectionCatalog({
    required MarkerBrand brand,
    required AppSettings settings,
    bool allOwnedBrands = false,
    BrandScope scope = BrandScope.singleBrand,
  }) async {
    final brands = <MarkerBrand>{brand};
    if (allOwnedBrands || scope == BrandScope.mixedBrands) {
      for (final b in MarkerBrand.values) {
        if ((b.hasRetailSets && settings.effectiveSetIds().isNotEmpty) ||
            scopedCodesForBrand(settings.ownedMarkerCodes, b.id).isNotEmpty) {
          brands.add(b);
        }
      }
    }
    return <MarkerColor>[
      for (final colors in await Future.wait(
        brands.map((b) async {
          try {
            return await loadColors(b);
          } catch (_) {
            return <MarkerColor>[];
          }
        }),
      ))
        ...colors,
    ];
  }

  /// The colours of [brand] when they are already in memory, else `null`.
  ///
  /// Same colours as [loadColors], without waiting: a screen can start from
  /// them instead of blinking when an own colour is saved. The custom
  /// markers are always in memory.
  List<MarkerColor>? peekColors(MarkerBrand brand) {
    if (brand.isCustom) {
      return _customMarkers == null ? const <MarkerColor>[] : _custom().value;
    }
    final List<MarkerColor>? all = _loaded[brand];
    final OwnColorSource? source = ownColors;
    final Map<String, String> own = source?.activeOwnColors ?? const {};
    if (all == null || source == null || own.isEmpty) return all;
    return _applied(brand, _ownBinding, source.revision, all, own);
  }

  /// [all] with [own] applied, cached per source binding and revision. A
  /// result for a source that was replaced meanwhile is returned to its
  /// caller but never cached.
  List<MarkerColor> _applied(
    MarkerBrand brand,
    int binding,
    int revision,
    List<MarkerColor> all,
    Map<String, String> own,
  ) {
    final cached = _effectiveValues[brand];
    if (binding == _ownBinding &&
        cached != null &&
        cached.revision == revision) {
      return cached.value;
    }
    final List<MarkerColor> value = applyOwnColors(all, own);
    if (binding == _ownBinding) {
      _effectiveValues[brand] = (revision: revision, value: value);
    }
    return value;
  }

  Future<List<MarkerColor>> _load(MarkerBrand brand) async {
    // No asset: the custom catalogue comes from [customMarkers].
    if (brand.isCustom) return const <MarkerColor>[];
    try {
      final List<MarkerColor> parsed = parseColors(
        await Future<String>.sync(() => loadAsset(brand.assetPath)),
        brand: brand,
      );
      _loaded[brand] = parsed;
      return parsed;
    } catch (_) {
      // The cache holds the future, so removing it hands back the failed
      // future; nobody waits on it because the caller already got the error.
      unawaited(_cache.remove(brand));
      _effectiveFutures.remove(brand);
      rethrow;
    }
  }
}
