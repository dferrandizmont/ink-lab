import '../json_value.dart';
import 'custom_marker.dart'
    show CustomCatalog, CustomMarkerSet, customMarkersEnabled;
import 'marker_line.dart';

enum MarkerBrand {
  /// The Ohuhu brand. The constant and the stored id keep the historical
  /// "Oahu" spelling so colour ids (`ohuhu_oahu:BV04`), favourites, owned
  /// markers, saved palettes and backups keep working; the brand itself now
  /// covers the [MarkerLine]s Oahu, Honolulu and Kaala (`ohuhu_colors.json`).
  /// Its label is "Ohuhu": Oahu is one of its series, never the brand.
  ohuhuOahu('ohuhu_oahu', 'Ohuhu', 'ohuhu_colors.json', MarkerLine.values),
  decoTime('decotime', 'DecoTime', 'decotime_colors.json'),
  copic('copic', 'Copic', 'copic_colors.json'),
  finecolour('finecolour', 'Finecolour', 'finecolour_colors.json'),
  touchTwin('touch_twin', 'Touch Twin', 'touch_twin_colors.json'),
  promarker('promarker', 'Promarker', 'promarker_colors.json'),

  /// Winsor & Newton's Brushmarker range. It is its own brand, not a line of
  /// [promarker]: only 57 of its 72 codes exist in Promarker's 148 and eight of
  /// those share a code with a different name and colour.
  promarkerBrush(
    'promarker_brush',
    'Promarker Brush',
    'promarker_brush_colors.json',
  ),
  prismacolor('prismacolor', 'Prismacolor Premier', 'prismacolor_colors.json'),

  /// One brand for the whole Spectrum Noir ink-code system: its ranges are the
  /// lines `classic`, `illustrator` and `triblend` (see [productLines]).
  spectrumNoir('spectrum_noir', 'Spectrum Noir', 'spectrum_noir_colors.json'),

  /// Arrtx sells OROS and ALP, which share colour codes: lines `OROS`, `ALP`.
  arrtx('arrtx', 'Arrtx', 'arrtx_colors.json'),
  kurecolor('kurecolor', 'ZIG Kurecolor', 'kurecolor_colors.json'),
  graphit('graphit', "Graph'it", 'graphit_colors.json'),
  marvyLePlume(
    'marvy_le_plume',
    'Marvy Le Plume',
    'marvy_le_plume_colors.json',
  ),
  blickBrush('blick_brush', 'Blick Studio Brush', 'blick_brush_colors.json'),
  artistsLoft('artists_loft', "Artist's Loft", 'artists_loft_colors.json'),

  /// The user's own markers, in the sets they build (custom markers, spec
  /// `docs/ideas/custom-markers.md`). No asset: its catalogue comes from local
  /// storage through `MarkerRepository.customMarkers`. Last, so it sorts last
  /// wherever [values] gives the order; the id never changes.
  custom('custom', 'Custom markers', null);

  const MarkerBrand(
    this.id,
    this.label,
    this.assetFile, [
    this.lines = const <MarkerLine>[],
  ]);
  final String id;
  final String label;

  /// The catalogue file in `assets/data/`, or `null` for [custom], whose
  /// catalogue is the user's.
  final String? assetFile;

  /// Whether this is [custom]: the user's own markers, without an asset.
  bool get isCustom => this == custom;

  /// The brands that ship a catalogue asset: every value but [custom]. For
  /// catalogue validation and asset tests; general-purpose code keeps
  /// [values].
  static final List<MarkerBrand> bundled = List<MarkerBrand>.unmodifiable(
    values.where((MarkerBrand brand) => !brand.isCustom),
  );

  /// Whether this build offers custom markers: [customMarkersEnabled], unless
  /// a test chose either way through [debugOfferCustom].
  static bool get offersCustom => debugOfferCustom ?? customMarkersEnabled;

  /// For tests only: `true` offers custom markers, `false` hides them (the
  /// 1.7 behaviour, which must stay byte for byte what it was), whatever
  /// [customMarkersEnabled] says; `null` follows it. A test that sets it puts
  /// it back to `null` when it ends.
  static bool? debugOfferCustom;

  /// The brands a person can choose in a brand picker: [bundled] while
  /// custom markers are not offered ([offersCustom]), else [values].
  static List<MarkerBrand> get pickable => offersCustom ? values : bundled;

  /// The brand's name where there is room for one short word: over a segment
  /// of a palette strip, or in front of a code in a row. It is [label], or
  /// its recognisable part when that is longer than eleven characters.
  String get shortLabel => switch (this) {
    promarkerBrush => 'Brushmarker',
    prismacolor => 'Prismacolor',
    spectrumNoir => 'Spectrum N.',
    kurecolor => 'Kurecolor',
    marvyLePlume => 'Marvy',
    blickBrush => 'Blick',
    artistsLoft => "Artist's L.",
    custom => 'Custom',
    _ => label,
  };

  /// Selectable Ohuhu product lines (retail sets are per line). The line ids
  /// of every other brand are only metadata on its colours, see [productLines];
  /// ownership is selected marker by marker.
  final List<MarkerLine> lines;

  /// Every product line a colour of this brand can list in `lines`, with its
  /// label. Empty for brands that publish one range (DecoTime, Promarker...).
  /// The ids are stored in the catalogues, so they never change.
  List<BrandLine> get productLines => switch (this) {
    ohuhuOahu => <BrandLine>[
      for (final MarkerLine line in MarkerLine.values)
        BrandLine(line.id, line.label),
    ],
    copic => const <BrandLine>[
      BrandLine('sketch', 'Sketch'),
      BrandLine('ciao', 'Ciao'),
      BrandLine('classic', 'Classic'),
    ],
    finecolour => const <BrandLine>[
      BrandLine('EF100', 'EF100'),
      BrandLine('EF101', 'EF101'),
      BrandLine('EF102', 'EF102'),
      BrandLine('EF103', 'EF103'),
    ],
    touchTwin => const <BrandLine>[
      BrandLine('touchTwinMarker', 'Touch Twin Marker'),
      BrandLine('touchTwinBrush', 'Touch Twin Brush'),
    ],
    spectrumNoir => const <BrandLine>[
      BrandLine('classic', 'Classic'),
      BrandLine('illustrator', 'Illustrator'),
      BrandLine('triblend', 'TriBlend'),
    ],
    arrtx => const <BrandLine>[
      BrandLine('OROS', 'OROS'),
      BrandLine('ALP', 'ALP'),
    ],
    _ => const <BrandLine>[],
  };

  /// The names of the ranges of this brand a [colorLines] list puts a colour
  /// in, in the brand's order: "Sketch, Ciao", "Classic, Illustrator, TriBlend".
  /// Empty for the brands whose line ids are availability codes (Finecolour's
  /// EF100..EF103, Touch Twin's tips), which say nothing a person would read.
  ///
  /// For [custom] the lines are the ids of the user's sets, named from
  /// [customCatalog] (no catalogue, no names).
  List<String> rangeLabels(
    List<String> colorLines, {
    CustomCatalog? customCatalog,
  }) {
    if (this == finecolour || this == touchTwin) return const <String>[];
    return <String>[
      for (final BrandLine line in brandGroups(
        this,
        customCatalog ?? CustomCatalog.empty,
      ))
        if (colorLines.contains(line.id)) line.label,
    ];
  }

  /// Whether ownership can be selected through the catalogue's retail sets.
  /// Brands without these sets are collected one marker at a time.
  bool get hasRetailSets => this == ohuhuOahu;

  /// The path of the catalogue asset. Throws a [StateError] for [custom],
  /// which has none: check [isCustom] first.
  String get assetPath {
    final String? file = assetFile;
    if (file == null) {
      throw StateError('The brand $id has no catalogue asset');
    }
    return 'assets/data/$file';
  }

  static final Map<String, MarkerBrand> byId = {
    for (final value in values) value.id: value,
  };
  static MarkerBrand fromId(String? raw) => byId[raw?.trim()] ?? ohuhuOahu;

  /// The brands this build offers ([pickable]) by id. While custom markers
  /// are not offered `custom` is not one of them.
  static Map<String, MarkerBrand> get availableById =>
      offersCustom ? byId : _bundledById;

  static final Map<String, MarkerBrand> _bundledById = {
    for (final MarkerBrand value in bundled) value.id: value,
  };

  /// The brand a stored or received id names, as this build offers brands:
  /// [fromId], except that while custom markers are switched off `custom`
  /// reads as an unknown id (Ohuhu), exactly as before they existed. For data
  /// from storage, a backup, a draft or a pasted text, so a hidden brand is
  /// never reached through them.
  static MarkerBrand fromAvailableId(String? raw) =>
      availableById[raw?.trim()] ?? ohuhuOahu;
  String toJson() => enumJson(this);
  static MarkerBrand fromJson(Object? json) => decodeEnum(values, json);
}

/// The brand a "whole range" view opens on when [active] is chosen: [active]
/// itself, or, for [MarkerBrand.custom] (never a range brand), the first
/// bundled brand of [owned] and else Ohuhu.
MarkerBrand rangeBrandFor(MarkerBrand active, Iterable<MarkerBrand> owned) {
  if (!active.isCustom) return active;
  for (final MarkerBrand brand in owned) {
    if (!brand.isCustom) return brand;
  }
  return MarkerBrand.ohuhuOahu;
}

/// The groups a colour of [brand] can list in `lines`, with their labels:
/// the brand's [MarkerBrand.productLines], or for [MarkerBrand.custom] the
/// sets of [customCatalog] (id and name) in the user's order.
List<BrandLine> brandGroups(MarkerBrand brand, CustomCatalog customCatalog) {
  if (!brand.isCustom) return brand.productLines;
  return List<BrandLine>.unmodifiable(<BrandLine>[
    for (final CustomMarkerSet set in customCatalog.sets)
      BrandLine(set.id, set.name),
  ]);
}

/// A product line of a brand as the catalogues list it in `lines`: a stable
/// [id] and a [label] that is a proper name, shown as it is in every language.
final class BrandLine {
  const BrandLine(this.id, this.label);
  final String id;
  final String label;
}

enum BrandScope {
  singleBrand('Single brand'),
  mixedBrands('Mixed brands');

  const BrandScope(this.label);
  final String label;
  String toJson() => enumJson(this);
  static BrandScope fromJson(Object? json) => decodeEnum(values, json);
}
