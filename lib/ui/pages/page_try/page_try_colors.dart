import '../../../core/code_keys.dart';

import 'package:flutter/foundation.dart';

import '../../../app_scope.dart';
import '../../../core/blending_chain.dart';
import '../../../core/collection_selection.dart';
import '../../../core/color_utils.dart';
import '../../../core/model/custom_marker.dart';
import '../../../core/models.dart';
import '../tools/collection_snapshot.dart';

/// Where the markers to paint with come from.
enum PageTrySource {
  /// The markers the user owns: every brand mixed, or one brand, set or range.
  mine,

  /// The whole range of a brand, owned or not, to try before buying.
  range,

  /// A palette: the one the user came from, or a saved one.
  palette,
}

/// A set of Ohuhu or a product line of another brand: a way to narrow the
/// markers of one brand.
@immutable
final class PageTryGroup {
  const PageTryGroup({
    required this.id,
    required this.count,
    this.set,
    this.lineLabel,
  });

  /// The set id (Ohuhu) or the line id (the other brands).
  final String id;

  /// How many markers it holds in the list it was made from.
  final int count;

  /// The Ohuhu set, for brands with retail sets.
  final OahuSet? set;

  /// The name of the line, for the other brands (a proper name).
  final String? lineLabel;
}

/// A way to narrow a list of markers: a brand and, within it, a set or line.
@immutable
final class PageTryFilter {
  const PageTryFilter({this.brand, this.group});

  /// Everything.
  static const PageTryFilter all = PageTryFilter();

  /// The brand, or `null` for every brand of the list.
  final MarkerBrand? brand;

  /// The id of a [PageTryGroup] of [brand], or `null` for all of them.
  final String? group;

  PageTryFilter withBrand(MarkerBrand? value) => PageTryFilter(brand: value);

  PageTryFilter withGroup(String? value) =>
      PageTryFilter(brand: brand, group: value);

  @override
  bool operator ==(Object other) =>
      other is PageTryFilter && other.brand == brand && other.group == group;

  @override
  int get hashCode => Object.hash(brand, group);
}

/// A palette to paint with: its name and its pigments in order.
@immutable
final class PageTryPalette {
  PageTryPalette({
    this.id,
    required this.name,
    required List<MarkerColor> colors,
  }) : colors = List<MarkerColor>.unmodifiable(
         colors.where((MarkerColor c) => !isColourlessBlender(c)),
       );

  /// The saved palette id, or `null` for the one that came from the Palette
  /// tab.
  final String? id;
  final String name;
  final List<MarkerColor> colors;
}

/// The collection as the page offers it: the markers the user can paint with
/// and the catalogue of every brand.
final class PageTryCollection {
  PageTryCollection({
    required this.catalogues,
    required this.mine,
    required this.ownedSetIds,
    required this.activeBrand,
  });

  /// Every brand's colours (the user's own colours already in place).
  final Map<MarkerBrand, List<MarkerColor>> catalogues;

  /// The markers the user owns and that still have ink, every brand mixed,
  /// without the colourless blender: what `paletteCandidateColors` chooses.
  final List<MarkerColor> mine;

  /// The Ohuhu sets the user owns.
  final Set<String> ownedSetIds;

  /// The brand chosen in Settings.
  final MarkerBrand activeBrand;

  /// The brands the user owns a usable marker of, in the app's order.
  List<MarkerBrand> get ownedBrands => <MarkerBrand>[
    for (final MarkerBrand brand in MarkerBrand.values)
      if (mine.any((MarkerColor c) => c.brandId == brand.id)) brand,
  ];

  /// The markers of [brand] the user owns.
  List<MarkerColor> mineOf(MarkerBrand brand) => <MarkerColor>[
    for (final MarkerColor c in mine)
      if (c.brandId == brand.id) c,
  ];

  /// The whole range of [brand] without the colourless blender.
  List<MarkerColor> rangeOf(MarkerBrand brand) => <MarkerColor>[
    for (final MarkerColor c in brandRangeColors(
      colors: catalogues[brand] ?? const <MarkerColor>[],
      brand: brand,
    ))
      if (!isColourlessBlender(c)) c,
  ];

  /// The brand "Whole brand" opens on: the one of Settings, or a bundled
  /// brand when that is the custom one (see [rangeBrandFor]).
  MarkerBrand get defaultRangeBrand => rangeBrandFor(activeBrand, ownedBrands);

  /// Reads the catalogue of every brand and picks the markers the user can
  /// paint with. A brand whose catalogue cannot be read counts as empty.
  static Future<PageTryCollection> load(AppScope scope) async {
    final CollectionSnapshot snapshot = await CollectionSnapshot.load(scope);
    final AppSettings settings = scope.settings.settings;
    final List<MarkerColor> everything = <MarkerColor>[
      for (final MarkerBrand brand in MarkerBrand.values)
        ...snapshot.rangeOf(brand),
    ];
    final Set<String> sets = settings.effectiveSetIds();
    final List<MarkerBrand> brands = usableOwnedBrands(
      colors: everything,
      activeSetIds: sets,
      ownedMarkerCodes: settings.ownedMarkerCodes,
      driedColorIds: scope.dried.ids,
    );
    // One brand owned, whichever it is, is that brand alone: the mixed scope
    // would look for the brand of Settings.
    final List<MarkerColor> candidates = brands.isEmpty
        ? const <MarkerColor>[]
        : paletteCandidateColors(
            colors: everything,
            brand: brands.first,
            scope: brands.length > 1
                ? BrandScope.mixedBrands
                : BrandScope.singleBrand,
            activeSetIds: sets,
            ownedMarkerCodes: settings.ownedMarkerCodes,
            driedColorIds: scope.dried.ids,
          );
    return PageTryCollection(
      catalogues: snapshot.catalogues,
      mine: <MarkerColor>[
        for (final MarkerColor c in candidates)
          if (!isColourlessBlender(c)) c,
      ],
      ownedSetIds: sets,
      activeBrand: snapshot.activeBrand,
    );
  }
}

/// The markers available from one selector source before searching.
List<MarkerColor> pageTrySourceColors(
  PageTryCollection? collection,
  PageTrySource source,
  PageTryFilter mineFilter,
  PageTryFilter rangeFilter,
  PageTryPalette? palette,
) => switch (source) {
  PageTrySource.mine => pageTryFilterColors(
    collection?.mine ?? const [],
    mineFilter,
  ),
  PageTrySource.range => switch ((collection, rangeFilter.brand)) {
    // Custom markers are never a whole range.
    (final catalogue?, final brand?) when !brand.isCustom =>
      pageTryFilterColors(catalogue.rangeOf(brand), rangeFilter),
    _ => const [],
  },
  PageTrySource.palette => palette?.colors ?? const [],
};

/// The sets (Ohuhu) or product lines (the other brands) of [brand] that hold
/// at least one of [colors].
///
/// With [onlySets] only those Ohuhu sets are named: the user's own sets
/// when the list is theirs, since a set they do not own can still contain
/// markers they have.
///
/// For custom markers the groups are the user's own sets ([customCatalog]),
/// named as the user named them.
List<PageTryGroup> pageTryGroups(
  MarkerBrand brand,
  List<MarkerColor> colors, {
  Set<String>? onlySets,
  CustomCatalog? customCatalog,
}) {
  final List<MarkerColor> of = <MarkerColor>[
    for (final MarkerColor c in colors)
      if (c.brandId == brand.id) c,
  ];
  if (brand.hasRetailSets) {
    return <PageTryGroup>[
      for (final OahuSet set in OahuSet.values)
        if (onlySets == null || onlySets.contains(set.id))
          if (of.where((MarkerColor c) => c.sets.contains(set.id)).length
              case final int count when count > 0)
            PageTryGroup(id: set.id, count: count, set: set),
    ];
  }
  return <PageTryGroup>[
    for (final BrandLine line in brandGroups(
      brand,
      customCatalog ?? CustomCatalog.empty,
    ))
      if (of.where((MarkerColor c) => c.lines.contains(line.id)).length
          case final int count when count > 0)
        PageTryGroup(id: line.id, count: count, lineLabel: line.label),
  ];
}

/// [colors] narrowed by [filter] and by [query] (a part of the code, the
/// name or the hex).
List<MarkerColor> pageTryFilterColors(
  List<MarkerColor> colors,
  PageTryFilter filter, {
  String query = '',
}) {
  final MarkerBrand? brand = filter.brand;
  final String? group = filter.group;
  final String needle = query.trim().toLowerCase();
  return <MarkerColor>[
    for (final MarkerColor c in colors)
      if ((brand == null || c.brandId == brand.id) &&
          (group == null ||
              (brand?.hasRetailSets ?? false
                  ? c.sets.contains(group)
                  : c.lines.contains(group))) &&
          (needle.isEmpty ||
              codeContainsQuery(c.newCode, needle) ||
              codeContainsQuery(c.oldCode, needle) ||
              c.newName.toLowerCase().contains(needle) ||
              c.hex.toLowerCase().contains(needle.replaceAll('#', ''))))
        c,
  ];
}

/// The colour a marker paints with, as the opaque ARGB the engine takes. It is
/// the hex of the marker as it is (the user's own colour when they stored
/// one), with no change at all.
int pageTryColorInt(MarkerColor color) => hexToRgb(color.hex).colorInt;

/// The saved [palette] as paint colours. Only pigments that still resolve in
/// the catalogue are offered for painting.
Future<PageTryPalette> resolveSavedPalette(
  AppScope scope,
  SavedPalette palette,
) async {
  final Map<String, MarkerColor> byId = <String, MarkerColor>{};
  for (final String id in palette.brandIds) {
    try {
      for (final MarkerColor c in await scope.markers.loadColors(
        MarkerBrand.fromId(id),
      )) {
        byId[c.colorId.toUpperCase()] = c;
      }
    } catch (_) {
      // A brand whose catalogue cannot be read leaves its markers out.
    }
  }
  return PageTryPalette(
    id: palette.id,
    name: palette.name,
    colors: <MarkerColor>[
      for (final String id in palette.colorIds)
        if (byId[id.toUpperCase()] case final MarkerColor c) c,
    ],
  );
}

/// Every palette saved under any brand, newest first, each once.
List<SavedPalette> pageTrySavedPalettes(AppScope scope) {
  final Map<String, SavedPalette> byId = <String, SavedPalette>{};
  for (final MarkerBrand brand in MarkerBrand.values) {
    for (final SavedPalette palette in scope.savedPalettes.listedFor(brand)) {
      byId[palette.id] = palette;
    }
  }
  return byId.values.toList()..sort(
    (SavedPalette a, SavedPalette b) =>
        b.createdAtEpochMs.compareTo(a.createdAtEpochMs),
  );
}
