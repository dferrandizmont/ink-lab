import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../app_scope.dart';
import '../../../core/blending_chain.dart' show isColourlessBlender;
import '../../../core/collection_selection.dart';
import '../../../core/models.dart';
import '../../../core/set_advisor.dart';

/// Whether the Set advisor has something to say to this user: the active brand
/// sells sets with published contents (Ohuhu), or the user owns Ohuhu markers
/// while another brand is active.
bool setAdvisorSupported(MarkerBrand brand, AppSettings settings) =>
    brand.hasRetailSets ||
    settings.ownedSetIds.isNotEmpty ||
    scopedCodesForBrand(
      settings.extraMarkerIds,
      MarkerBrand.ohuhuOahu.id,
    ).isNotEmpty;

/// The sets of one view of the ranking (every line, or one), with identical
/// editions told once.
typedef SetAdvisorView = ({
  List<SetAdviceEntry> ranked,
  List<SetAdviceEntry> noNew,
  List<SetAdviceEntry> olderRanked,
  List<SetAdviceEntry> olderNoNew,
});

/// What the Set advisor pages show, read once per change of what it depends on.
final class SetAdvisorData {
  SetAdvisorData({
    required this.brand,
    required this.supported,
    required this.nameDisplayMode,
    SetAdvice? advice,
    this.colors = const <MarkerColor>[],
    this.ownedSetIds = const <String>{},
    this.ownedCodes = const <String>{},
    this.driedIds = const <String>{},
    this.ownsNothing = true,
  }) : advice = advice ?? SetAdvice.empty;

  /// The active brand of the app (not necessarily the brand of the sets).
  final MarkerBrand brand;

  /// See [setAdvisorSupported].
  final bool supported;

  final NameDisplayMode nameDisplayMode;
  final SetAdvice advice;

  /// The Ohuhu catalogue the advice was computed with.
  final List<MarkerColor> colors;

  final Set<String> ownedSetIds;

  /// Loose Ohuhu codes the user owns.
  final Set<String> ownedCodes;

  final Set<String> driedIds;

  /// Whether the user owns no Ohuhu colour at all.
  final bool ownsNothing;

  /// The size of the largest set of the result: the full width of the bars.
  late final int largestSet =
      <SetAdviceEntry>[...advice.ranked, ...advice.noNewColors].fold<int>(0, (
        int max,
        SetAdviceEntry e,
      ) {
        return e.totalColors > max ? e.totalColors : max;
      });

  /// The entry of [set], or `null` when the user owns it.
  SetAdviceEntry? entryOf(OhuhuSet set) {
    for (final SetAdviceEntry entry in advice.ranked) {
      if (entry.set == set) return entry;
    }
    for (final SetAdviceEntry entry in advice.noNewColors) {
      if (entry.set == set) return entry;
    }
    return null;
  }

  /// The dried-out markers of the user that buying [set] would replace.
  List<MarkerColor> driedOf(OhuhuSet set) => <MarkerColor>[
    for (final MarkerColor c in colors)
      if (c.sets.contains(set.id) &&
          driedIds.contains(c.colorId) &&
          !isColourlessBlender(c) &&
          isOwnedColor(c, ownedSetIds: ownedSetIds, extraCodes: ownedCodes))
        c,
  ];

  /// The view of [line] (`null`: every line).
  ///
  /// Current sets are ranked; community data (older and regional editions) is
  /// kept apart. Sets with the same markers appear once, under a current set
  /// when there is one.
  SetAdvisorView view(MarkerLine? line) {
    final Set<OhuhuSet> told = <OhuhuSet>{};
    List<SetAdviceEntry> take(
      List<SetAdviceEntry> entries, {
      required bool community,
    }) {
      final List<SetAdviceEntry> result = <SetAdviceEntry>[];
      for (final SetAdviceEntry entry in entries) {
        if (entry.set.isCommunity != community) continue;
        if (line != null && entry.set.line != line) continue;
        if (!told.add(entry.set)) continue;
        told.addAll(entry.identicalSets);
        result.add(entry);
      }
      return result;
    }

    final List<SetAdviceEntry> ranked = take(advice.ranked, community: false);
    final List<SetAdviceEntry> noNew = take(
      advice.noNewColors,
      community: false,
    );
    return (
      ranked: ranked,
      noNew: noNew,
      olderRanked: take(advice.ranked, community: true),
      olderNoNew: take(advice.noNewColors, community: true),
    );
  }
}

/// What the "Add to wishlist" of each set put there, so that its "Remove"
/// takes back exactly that and nothing the user had on the list before. Lives
/// as long as the wishlist (the session of the app).
final Expando<Map<String, Set<String>>> _addedBySet =
    Expando<Map<String, Set<String>>>('setAdvisorAdded');

/// Keeps [data] in step with the collection, the dried-out markers, the
/// colours of the catalogue and the wishlist.
class SetAdvisorModel extends ChangeNotifier {
  SetAdvisorModel(this.scope) {
    _subscriptions = <StreamSubscription<Object?>>[
      scope.settings.changes.listen((_) => _reload()),
      scope.dried.changes.listen((_) => _reload()),
      scope.markers.catalogChanges.listen((_) => _reload()),
      scope.wishlist.changes.listen((_) => _notify()),
    ];
    _reload();
  }

  final AppScope scope;

  late final List<StreamSubscription<Object?>> _subscriptions;

  SetAdvisorData? _data;
  bool _failed = false;
  bool _disposed = false;
  bool _writing = false;
  String? _signature;
  int _generation = 0;

  /// `null` until the first read.
  SetAdvisorData? get data => _data;

  /// The catalogue could not be read.
  bool get failed => _failed;

  /// The wishlist ids that "Add" of [set] put on the list and are still there.
  Set<String> addedBy(OhuhuSet set) =>
      (_addedBySet[scope.wishlist]?[set.id] ?? const <String>{}).intersection(
        scope.wishlist.ids,
      );

  /// Puts [ids] on the wishlist and remembers which were new.
  Future<void> addToWishlist(OhuhuSet set, Iterable<String> ids) =>
      _write(() async {
        final Set<String> before = addedBy(set);
        final ({Set<String> added, Set<String> removed}) result = await scope
            .wishlist
            .update(add: ids);
        (_addedBySet[scope.wishlist] ??= <String, Set<String>>{})[set.id] =
            <String>{...before, ...result.added};
      });

  /// Takes back what "Add" of [set] put on the wishlist.
  Future<void> removeFromWishlist(OhuhuSet set) => _write(() async {
    final Set<String> added = addedBy(set);
    if (added.isEmpty) return;
    await scope.wishlist.update(remove: added);
    _addedBySet[scope.wishlist]?.remove(set.id);
  });

  /// One write at a time: a double tap acts once.
  Future<void> _write(Future<void> Function() action) async {
    if (_writing) return;
    _writing = true;
    try {
      await action();
    } finally {
      _writing = false;
      _notify();
    }
  }

  Future<void> _reload() async {
    final state = scope.settings.state;
    final AppSettings settings = state.settings;
    final List<String> sets = settings.ownedSetIds.toList()..sort();
    final List<String> extras = settings.extraMarkerIds.toList()..sort();
    final String signature =
        '${state.brand.id}|${state.nameDisplayMode.name}|${sets.join(',')}|'
        '${extras.join(',')}|${scope.dried.revision}|'
        '${scope.markers.colorRevision}';
    if (signature == _signature) return;
    _signature = signature;
    final int generation = ++_generation;
    if (!setAdvisorSupported(state.brand, settings)) {
      _data = SetAdvisorData(
        brand: state.brand,
        supported: false,
        nameDisplayMode: state.nameDisplayMode,
      );
      _failed = false;
      _notify();
      return;
    }
    try {
      const MarkerBrand ohuhu = MarkerBrand.ohuhuOahu;
      final List<MarkerColor> colors = await scope.markers.loadColors(ohuhu);
      if (_disposed || generation != _generation) return;
      final Set<String> dried = scope.dried.ids;
      final Set<String> codes = scopedCodesForBrand(
        settings.extraMarkerIds,
        ohuhu.id,
      );
      _data = SetAdvisorData(
        brand: state.brand,
        supported: true,
        nameDisplayMode: state.nameDisplayMode,
        advice: adviseSets(
          colors: colors,
          brand: ohuhu,
          ownedSetIds: settings.ownedSetIds,
          ownedMarkerCodes: settings.extraMarkerIds,
          driedColorIds: dried,
        ),
        colors: colors,
        ownedSetIds: settings.ownedSetIds,
        ownedCodes: codes,
        driedIds: dried,
        ownsNothing: !colors.any(
          (MarkerColor c) =>
              !isColourlessBlender(c) &&
              isOwnedColor(
                c,
                ownedSetIds: settings.ownedSetIds,
                extraCodes: codes,
              ),
        ),
      );
      _failed = false;
    } catch (_) {
      if (_disposed || generation != _generation) return;
      _data = null;
      _failed = true;
      _signature = null;
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final StreamSubscription<Object?> subscription in _subscriptions) {
      subscription.cancel();
    }
    super.dispose();
  }
}
