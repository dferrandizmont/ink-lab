import '../../widgets/brand_label.dart';
import '../../../core/collection_selection.dart';
import '../../../core/model/custom_marker.dart';
import '../../../core/models.dart';
import '../../../data/data.dart';
import '../../../l10n/l10n.dart';

/// The colour families of the DecoTime card (`sets` of
/// `decotime_colors.json`). DecoTime publishes no set contents, so these
/// families are the only grouping the app offers ("add by family").
const List<String> decoTimeFamilyIds = <String>[
  'decotime_base',
  'decotime_warm_grey',
  'decotime_cool_grey',
  'decotime_blue_grey',
  'decotime_green_grey',
];

/// Human labels of the collection concepts.
extension CollectionLabels on AppLocalizations {
  String individualMarkersHint(MarkerBrand brand) => switch (brand) {
    MarkerBrand.ohuhuOahu || MarkerBrand.decoTime => collectionDecoHint,
    MarkerBrand.copic => collectionCopicHint,
    MarkerBrand.finecolour => collectionFinecolourHint,
    MarkerBrand.touchTwin => collectionTouchTwinHint,
    MarkerBrand.promarker => collectionPromarkerHint,
    MarkerBrand.promarkerBrush => collectionPromarkerBrushHint,
    MarkerBrand.prismacolor => collectionPrismacolorHint,
    MarkerBrand.spectrumNoir => collectionSpectrumNoirHint,
    MarkerBrand.arrtx => collectionArrtxHint,
    MarkerBrand.kurecolor => collectionKurecolorHint,
    MarkerBrand.graphit => collectionGraphitHint,
    MarkerBrand.marvyLePlume => collectionMarvyLePlumeHint,
    MarkerBrand.blickBrush => collectionBlickBrushHint,
    MarkerBrand.artistsLoft => collectionArtistsLoftHint,
    MarkerBrand.custom => collectionCustomHint,
  };

  /// The second line of a brand's card in the first-run setup ("358 colours
  /// · Mark the markers you own"). No default branch: a new brand must get
  /// its own text.
  String onboardingBrandLine(MarkerBrand brand) => switch (brand) {
    MarkerBrand.ohuhuOahu => onboardingOhuhuLine,
    MarkerBrand.decoTime => onboardingDecoLine,
    MarkerBrand.copic => onboardingCopicLine,
    MarkerBrand.finecolour => onboardingFinecolourLine,
    MarkerBrand.touchTwin => onboardingTouchTwinLine,
    MarkerBrand.promarker => onboardingPromarkerLine,
    MarkerBrand.promarkerBrush => onboardingPromarkerBrushLine,
    MarkerBrand.prismacolor => onboardingPrismacolorLine,
    MarkerBrand.spectrumNoir => onboardingSpectrumNoirLine,
    MarkerBrand.arrtx => onboardingArrtxLine,
    MarkerBrand.kurecolor => onboardingKurecolorLine,
    MarkerBrand.graphit => onboardingGraphitLine,
    MarkerBrand.marvyLePlume => onboardingMarvyLePlumeLine,
    MarkerBrand.blickBrush => onboardingBlickBrushLine,
    MarkerBrand.artistsLoft => onboardingArtistsLoftLine,
    MarkerBrand.custom => onboardingCustomLine,
  };

  /// What the tips of an Ohuhu series are ("Fine and chisel tips").
  String seriesTips(MarkerLine line) => switch (line) {
    MarkerLine.oahu => collectionSeriesOahuTips,
    MarkerLine.honolulu => collectionSeriesHonoluluTips,
    MarkerLine.kaala => collectionSeriesKaalaTips,
  };

  /// "Colours", "Warm greys"... for a DecoTime family id, or `null`.
  String? decoFamilyLabel(String id) => switch (id) {
    'decotime_base' => collectionFamilyColours,
    'decotime_warm_grey' => collectionFamilyWarmGrey,
    'decotime_cool_grey' => collectionFamilyCoolGrey,
    'decotime_blue_grey' => collectionFamilyBlueGrey,
    'decotime_green_grey' => collectionFamilyGreenGrey,
    _ => null,
  };

  /// Human label of a set or family id of any brand ("Honolulu 48",
  /// "Classic 160", "DecoTime range", "Warm greys"), or `null` for an id the
  /// app does not know: a raw id is never shown.
  String? setLabel(String id) {
    final OahuSet? set = OahuSet.byId[id];
    if (set != null) return packSetFullLabel(set);
    if (id == 'decotime_base') return collectionDecoRange;
    return decoFamilyLabel(id);
  }
}

/// What the user owns of one brand, in numbers: the summary shown in
/// Settings, Swatches and at the end of the first-run setup.
final class CollectionSummary {
  const CollectionSummary({
    required this.brand,
    required this.series,
    required this.setCount,
    required this.markerCount,
  });

  /// Summarises [state]'s collection of its active brand over [colors] (the
  /// catalogue of that brand). For the custom brand the numbers are the
  /// user's: their sets and all their markers, with and without colour, from
  /// [custom]. A caller that has already counted the owned catalogue colours
  /// can pass [ownedMarkerCount].
  factory CollectionSummary.of(
    AppSettingsState state,
    List<MarkerColor> colors, {
    CustomCatalog? custom,
    int? ownedMarkerCount,
  }) {
    final MarkerBrand brand = state.brand;
    if (brand.isCustom) {
      final CustomCatalog catalog = custom ?? CustomCatalog.empty;
      return CollectionSummary(
        brand: brand,
        series: const <MarkerLine>[],
        setCount: catalog.sets.length,
        markerCount: catalog.markers.length,
      );
    }
    final List<OahuSet> sets = brand.hasRetailSets
        ? <OahuSet>[
            for (final OahuSet set in OahuSet.values)
              if (state.settings.ownedSetIds.contains(set.id)) set,
          ]
        : const <OahuSet>[];
    return CollectionSummary(
      brand: brand,
      series: brand.hasRetailSets
          ? <MarkerLine>[
              for (final MarkerLine line in MarkerLine.values)
                if (state.settings.ownedSeries.contains(line)) line,
            ]
          : const <MarkerLine>[],
      setCount: sets.length,
      markerCount:
          ownedMarkerCount ??
          ownedColors(
            colors: colors,
            brand: brand,
            ownedSetIds: state.settings.ownedSetIds,
            ownedMarkerCodes: state.settings.extraMarkerIds,
          ).length,
    );
  }

  final MarkerBrand brand;

  /// Ohuhu series that hold an owned set, in catalogue order.
  final List<MarkerLine> series;
  final int setCount;
  final int markerCount;

  bool get isEmpty => markerCount == 0;

  /// A custom brand whose sets exist but hold no marker yet: it still has
  /// something to count ("1 set · 0 markers"), not "No sets yet".
  bool get _onlyEmptyCustomSets => brand.isCustom && setCount > 0;

  /// "Oahu + Honolulu · 3 sets · 214 markers", "40 markers" (DecoTime), or
  /// what is true while nothing is owned yet: a brand with retail sets uses
  /// its whole range ("Whole range · no sets yet"), any other has no markers
  /// ticked ("No markers ticked yet"). An active brand is always available
  /// (Ohuhu by default).
  String detail(AppLocalizations l10n) {
    if (isEmpty && !_onlyEmptyCustomSets) {
      if (brand.isCustom) return l10n.customSetsEmptyTitle;
      return brand.hasRetailSets
          ? l10n.collectionDetailWholeRange
          : l10n.collectionDetailNoMarkers;
    }
    return <String>[
      if (series.isNotEmpty)
        series.map((MarkerLine line) => line.label).join(' + '),
      if (setCount > 0) l10n.collectionSets(setCount),
      l10n.collectionMarkers(markerCount),
    ].join(' · ');
  }

  /// "Ohuhu · Oahu + Honolulu": the brand and, for Ohuhu, the series.
  String headline([AppLocalizations? l10n]) => <String>[
    l10n == null ? brand.label : brandLabel(l10n, brand),
    if (series.isNotEmpty) series.map((MarkerLine l) => l.label).join(' + '),
  ].join(' · ');

  /// "3 sets · 214 markers", or what happens while nothing is chosen yet:
  /// Ohuhu uses the whole range, DecoTime has nothing to show.
  String counts(AppLocalizations l10n) {
    final List<String> parts = <String>[
      if (setCount > 0) l10n.collectionSets(setCount),
      if (markerCount > 0 || _onlyEmptyCustomSets)
        l10n.collectionMarkers(markerCount),
    ];
    if (parts.isNotEmpty) return parts.join(' · ');
    if (brand.isCustom) return l10n.customSetsEmptyTitle;
    return brand.hasRetailSets
        ? l10n.collectionSummaryNoSets
        : l10n.collectionSummaryNoMarkers;
  }

  /// "Ohuhu · Oahu + Honolulu · 3 sets · 214 markers".
  String full(AppLocalizations l10n) =>
      '${brandLabel(l10n, brand)} · ${detail(l10n)}';
}
