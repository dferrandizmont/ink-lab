import 'blending_chain.dart';
import 'collection_selection.dart';
import 'color_utils.dart';
import 'models.dart';
import 'natural_sort.dart';
import 'purchase_advisor.dart';

// "Which retail set adds the most new colours?": ranks every retail set the
// user does not own by how many genuinely new colours it adds to their
// collection.
//
// Pure Dart, no I/O. Only brands with retail set membership (`hasRetailSets`,
// today Ohuhu) have sets to advise on; every other brand gets an empty answer.
// The colourless blender is never counted as a colour of a set, and dried-out
// markers still count as owned (they need a refill, not a set), while the
// number of dried markers a set would replace is reported alongside.

/// A new colour of a set that looks the same as a marker the user owns.
typedef SimilarMarker = ({MarkerColor color, MarkerColor owned});

/// What one unowned retail set would add to the user's collection.
final class SetAdviceEntry {
  SetAdviceEntry({
    required this.set,
    required this.totalColors,
    required List<MarkerColor> newColors,
    required this.ownedCount,
    required List<MarkerColor> freshMarkers,
    required List<SimilarMarker> similarMarkers,
    required this.driedCount,
    List<OhuhuSet> identicalSets = const <OhuhuSet>[],
  }) : newColors = List<MarkerColor>.unmodifiable(newColors),
       freshMarkers = List<MarkerColor>.unmodifiable(freshMarkers),
       similarMarkers = List<SimilarMarker>.unmodifiable(similarMarkers),
       identicalSets = List<OhuhuSet>.unmodifiable(identicalSets);

  /// The retail set.
  final OhuhuSet set;

  /// Total colours in [set], excluding the colourless blender.
  final int totalColors;

  /// Markers of [set] the user does not own, in natural code order
  /// (excluding the colourless blender).
  final List<MarkerColor> newColors;

  /// How many markers of [set] the user does not own (`newColors.length`).
  int get newCount => newColors.length;

  /// How many colours of [set] the user already owns (dried-out markers count
  /// as owned; excludes the colourless blender).
  final int ownedCount;

  /// Share of [set]'s colours the user already owns, in `[0, 1]`.
  double get ownedShare => totalColors == 0 ? 0.0 : ownedCount / totalColors;

  /// Share of [set]'s colours that are new to the user, in `[0, 1]`.
  double get newShare => totalColors == 0 ? 0.0 : newCount / totalColors;

  /// The [newColors] with no owned marker within the near-duplicate distance
  /// ([DuplicateRules.threshold] in OKLab), in the same order.
  final List<MarkerColor> freshMarkers;

  /// The rest of [newColors], each with the closest marker the user owns.
  final List<SimilarMarker> similarMarkers;

  /// How many of [newColors] are really different from what the user has.
  int get freshColors => freshMarkers.length;

  /// How many dried-out markers of the user's collection appear in [set] and
  /// would be replaced by buying it.
  final int driedCount;

  /// Other unowned sets in the same result that contain the exact same
  /// non-blender markers (editions), in [OhuhuSet] declaration order. Empty
  /// when no other set in the result shares the same markers.
  final List<OhuhuSet> identicalSets;

  /// Whether at least one other set in the result has the exact same markers
  /// as [set].
  bool get hasIdenticalSets => identicalSets.isNotEmpty;
}

/// Ranked retail sets the user does not own, separated into sets that add at
/// least one new colour and sets whose colours are all already owned.
final class SetAdvice {
  SetAdvice({
    required List<SetAdviceEntry> ranked,
    required List<SetAdviceEntry> noNewColors,
  }) : ranked = List<SetAdviceEntry>.unmodifiable(ranked),
       noNewColors = List<SetAdviceEntry>.unmodifiable(noNewColors);

  /// Empty advice, returned for brands without retail sets or when no unowned
  /// sets remain.
  static final SetAdvice empty = SetAdvice(
    ranked: const <SetAdviceEntry>[],
    noNewColors: const <SetAdviceEntry>[],
  );

  /// Unowned sets that add at least one new colour, ranked by most
  /// [SetAdviceEntry.freshColors], then most [SetAdviceEntry.newCount], then
  /// highest [SetAdviceEntry.newShare], then [OhuhuSet] declaration order.
  final List<SetAdviceEntry> ranked;

  /// Unowned sets that add zero new colours (every non-blender colour of the
  /// set is already owned), in [OhuhuSet] declaration order.
  final List<SetAdviceEntry> noNewColors;

  /// Whether there are no unowned sets in either list.
  bool get isEmpty => ranked.isEmpty && noNewColors.isEmpty;
}

/// Ranks the retail sets of [brand] that the user does not own by how many
/// genuinely new colours each set would add.
///
/// * [colors] is the catalogue (markers of other brands are ignored).
/// * [brand] chooses the brand; brands without retail sets
///   (`!brand.hasRetailSets`) return [SetAdvice.empty].
/// * [ownedSetIds] are the retail set ids the user already owns (excluded from
///   the result).
/// * [ownedMarkerCodes] are extra markers owned individually, brand-scoped
///   (see [scopedCodesForBrand]). Owning markers one by one is treated the
///   same as owning them through a set.
/// * [driedColorIds] (`brandId:CODE`) are owned markers that ran dry; they
///   still count as owned (they need a refill, not a set), and each entry
///   reports separately how many dried markers the set would replace.
/// * [line] restricts the result to sets of that [MarkerLine] when non-null;
///   ownership is still evaluated across the user's whole collection of
///   [brand].
/// * [nearDuplicateThreshold] is the OKLab distance below which a new marker
///   counts as the same colour as an owned one (defaults to
///   [DuplicateRules.threshold]).
SetAdvice adviseSets({
  required List<MarkerColor> colors,
  required MarkerBrand brand,
  Set<String> ownedSetIds = const <String>{},
  Set<String> ownedMarkerCodes = const <String>{},
  Set<String> driedColorIds = const <String>{},
  MarkerLine? line,
  double nearDuplicateThreshold = DuplicateRules.threshold,
}) {
  if (!brand.hasRetailSets) return SetAdvice.empty;

  final List<OhuhuSet> candidateSets = <OhuhuSet>[
    for (final OhuhuSet set
        in line == null ? OhuhuSet.values : OhuhuSet.forLine(line))
      if (!ownedSetIds.contains(set.id)) set,
  ];
  if (candidateSets.isEmpty) return SetAdvice.empty;

  final List<MarkerColor> brandColors = <MarkerColor>[
    for (final MarkerColor c in colors)
      if (c.brandId == brand.id && !isColourlessBlender(c)) c,
  ]..sort(_compareMarkerColor);
  if (brandColors.isEmpty) return SetAdvice.empty;

  final Set<String> extras = scopedCodesForBrand(ownedMarkerCodes, brand.id);

  final Set<String> ownedIds = <String>{};
  final Set<String> ownedDriedIds = <String>{};
  final List<({MarkerColor color, OklabColor lab})> ownedLabs =
      <({MarkerColor color, OklabColor lab})>[];
  final Map<String, List<MarkerColor>> membersBySetId =
      <String, List<MarkerColor>>{};

  for (final MarkerColor color in brandColors) {
    if (isOwnedColor(color, ownedSetIds: ownedSetIds, extraCodes: extras)) {
      ownedIds.add(color.colorId);
      if (driedColorIds.contains(color.colorId)) {
        ownedDriedIds.add(color.colorId);
      }
      final OklabColor? lab = _oklabOf(color);
      if (lab != null) ownedLabs.add((color: color, lab: lab));
    }
    if (color.sets.isNotEmpty) {
      for (final String setId in color.sets.toSet()) {
        (membersBySetId[setId] ??= <MarkerColor>[]).add(color);
      }
    }
  }

  final List<({OhuhuSet set, List<MarkerColor> members, String signature})>
  present = <({OhuhuSet set, List<MarkerColor> members, String signature})>[];
  final Map<String, List<OhuhuSet>> editionGroups = <String, List<OhuhuSet>>{};
  for (final OhuhuSet set in candidateSets) {
    final List<MarkerColor>? members = membersBySetId[set.id];
    if (members == null || members.isEmpty) continue;
    final String signature = members
        .map((MarkerColor c) => c.colorId)
        .join('\u0000');
    present.add((set: set, members: members, signature: signature));
    (editionGroups[signature] ??= <OhuhuSet>[]).add(set);
  }
  if (present.isEmpty) return SetAdvice.empty;

  // The closest owned marker that looks the same, or null for a fresh colour.
  final Map<String, MarkerColor?> twins = <String, MarkerColor?>{};
  MarkerColor? twinOf(MarkerColor color) =>
      twins.putIfAbsent(color.colorId, () {
        final OklabColor? origin = _oklabOf(color);
        if (origin == null) return null;
        MarkerColor? closest;
        double best = nearDuplicateThreshold;
        for (final ({MarkerColor color, OklabColor lab}) other in ownedLabs) {
          final double distance = deltaEOklab(origin, other.lab);
          if (distance < best) {
            best = distance;
            closest = other.color;
          }
        }
        return closest;
      });

  final List<SetAdviceEntry> ranked = <SetAdviceEntry>[];
  final List<SetAdviceEntry> noNewColors = <SetAdviceEntry>[];

  for (final item in present) {
    final List<MarkerColor> newColors = <MarkerColor>[];
    int ownedCount = 0;
    final List<MarkerColor> freshMarkers = <MarkerColor>[];
    final List<SimilarMarker> similarMarkers = <SimilarMarker>[];
    int driedCount = 0;
    for (final MarkerColor color in item.members) {
      if (ownedIds.contains(color.colorId)) {
        ownedCount++;
        if (ownedDriedIds.contains(color.colorId)) driedCount++;
      } else {
        newColors.add(color);
        final MarkerColor? twin = twinOf(color);
        if (twin == null) {
          freshMarkers.add(color);
        } else {
          similarMarkers.add((color: color, owned: twin));
        }
      }
    }
    final List<OhuhuSet> group = editionGroups[item.signature]!;
    final List<OhuhuSet> identicalSets = group.length > 1
        ? <OhuhuSet>[
            for (final OhuhuSet other in group)
              if (other != item.set) other,
          ]
        : const <OhuhuSet>[];
    final SetAdviceEntry entry = SetAdviceEntry(
      set: item.set,
      totalColors: item.members.length,
      newColors: newColors,
      ownedCount: ownedCount,
      freshMarkers: freshMarkers,
      similarMarkers: similarMarkers,
      driedCount: driedCount,
      identicalSets: identicalSets,
    );
    if (newColors.isEmpty) {
      noNewColors.add(entry);
    } else {
      ranked.add(entry);
    }
  }

  ranked.sort(_compareRankedEntries);

  return SetAdvice(ranked: ranked, noNewColors: noNewColors);
}

/// The non-blender markers of [set] that the user does not own, in natural
/// code order (tie-break by [MarkerColor.colorId]).
///
/// Works for any [set], whether it is in [ownedSetIds] or not: an owned set
/// returns an empty list because all of its markers are owned. Dried-out
/// markers still count as owned and are never reported as missing. Brands
/// without retail sets (`!brand.hasRetailSets`) return an empty list.
List<MarkerColor> missingFrom(
  OhuhuSet set, {
  required List<MarkerColor> colors,
  required MarkerBrand brand,
  Set<String> ownedSetIds = const <String>{},
  Set<String> ownedMarkerCodes = const <String>{},
}) {
  if (!brand.hasRetailSets) return const <MarkerColor>[];
  final Set<String> extras = scopedCodesForBrand(ownedMarkerCodes, brand.id);
  final List<MarkerColor> missing = <MarkerColor>[
    for (final MarkerColor color in colors)
      if (color.brandId == brand.id &&
          !isColourlessBlender(color) &&
          color.sets.contains(set.id) &&
          !isOwnedColor(color, ownedSetIds: ownedSetIds, extraCodes: extras))
        color,
  ]..sort(_compareMarkerColor);
  return List<MarkerColor>.unmodifiable(missing);
}

/// Ranking comparator: most [SetAdviceEntry.freshColors], then most
/// [SetAdviceEntry.newCount], then highest [SetAdviceEntry.newShare], then
/// declaration order of [OhuhuSet].
int _compareRankedEntries(SetAdviceEntry a, SetAdviceEntry b) {
  int c = b.freshColors.compareTo(a.freshColors);
  if (c != 0) return c;
  c = b.newCount.compareTo(a.newCount);
  if (c != 0) return c;
  c = (b.newCount * a.totalColors).compareTo(a.newCount * b.totalColors);
  if (c != 0) return c;
  return a.set.index.compareTo(b.set.index);
}

/// Natural code order with deterministic tie-breaks.
int _compareMarkerColor(MarkerColor a, MarkerColor b) {
  final int byCode = naturalCodeComparator(a.newCode, b.newCode);
  if (byCode != 0) return byCode;
  final int byId = a.colorId.compareTo(b.colorId);
  if (byId != 0) return byId;
  return a.newCode.compareTo(b.newCode);
}

/// The OKLab colour of [color], or `null` when its hex is malformed.
OklabColor? _oklabOf(MarkerColor color) {
  try {
    return hexToOklab(color.hex);
  } on FormatException {
    return null;
  }
}
