import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../app_scope.dart';
import '../../../core/blending_chain.dart' show isColourlessBlender;
import '../../../core/collection_selection.dart';
import '../../../core/models.dart';
import '../../../core/set_advisor.dart';
import '../../../data/app_settings_state.dart';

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
typedef _WishlistBatch = ({int revision, Set<String> ids});

final _addedBySet = Expando<Map<String, _WishlistBatch>>('setAdvisorAdded');

typedef SetWishlist = ({
  Set<String> fresh,
  Set<String> wished,
  Set<String> pending,
  Set<String> added,
});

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
  Future<void> _loading = Future<void>.value();
  String? _signature;
  int _generation = 0;

  /// `null` until the first read.
  SetAdvisorData? get data => _data;

  /// The catalogue could not be read.
  bool get failed => _failed;

  bool get writing => _writing;

  SetWishlist wishesFor(SetAdviceEntry entry) {
    final fresh = {for (final color in entry.freshMarkers) color.colorId};
    final wished = fresh.intersection(scope.wishlist.ids);
    return (
      fresh: fresh,
      wished: wished,
      pending: fresh.difference(wished),
      added: _addedBy(entry.set).intersection(wished),
    );
  }

  Set<String> _addedBy(OhuhuSet set) {
    final batch = _addedBySet[scope.wishlist]?[set.id];
    return batch?.revision == scope.wishlist.revision
        ? batch!.ids
        : const <String>{};
  }

  /// Puts [ids] on the wishlist and remembers which were new.
  Future<void> addToWishlist(OhuhuSet set, Set<String> ids) => _write(() async {
    final latest = await _latestWishes(set);
    if (latest == null) return;
    await _updateWishlist(set, add: ids.intersection(latest.pending));
  });

  Future<void> removeFromWishlist(
    OhuhuSet set,
    Future<bool> Function(int count) confirm,
  ) => _write(() async {
    final entry = _data?.entryOf(set);
    if (entry == null) return;
    final wishes = wishesFor(entry);
    final exact = wishes.added.isNotEmpty;
    final chosen = exact ? wishes.added : wishes.wished;
    if (chosen.isEmpty) return;
    final int revision = scope.wishlist.revision;
    if (!exact && !await confirm(chosen.length)) return;
    final latest = await _latestWishes(set);
    if (latest == null || (exact && revision != scope.wishlist.revision)) {
      return;
    }
    await _updateWishlist(set, remove: chosen.intersection(latest.wished));
  });

  Future<SetWishlist?> _latestWishes(OhuhuSet set) async {
    // Drain any catalogue or ownership change that happened during the dialog.
    _reload();
    Future<void> loading;
    do {
      loading = _loading;
      await loading;
    } while (!_disposed && !identical(loading, _loading));
    final entry = _disposed ? null : _data?.entryOf(set);
    return entry == null ? null : wishesFor(entry);
  }

  Future<void> _updateWishlist(
    OhuhuSet set, {
    Set<String> add = const {},
    Set<String> remove = const {},
  }) async {
    if (add.isEmpty && remove.isEmpty) return;
    final wishlist = scope.wishlist;
    final int revision = wishlist.revision;
    final result = await wishlist.update(
      add: add,
      remove: remove,
      expectedRevision: revision,
    );
    if (wishlist.revision != revision + 1 ||
        (result.added.isEmpty && result.removed.isEmpty)) {
      return;
    }

    // Only advance batches across writes whose exact changes we know.
    final batches = _addedBySet[wishlist] ??= {};
    batches.removeWhere((_, batch) => batch.revision != revision);
    batches.updateAll(
      (_, batch) => (
        revision: wishlist.revision,
        ids: batch.ids.difference(result.removed),
      ),
    );
    if (result.added.isNotEmpty) {
      batches[set.id] = (
        revision: wishlist.revision,
        ids: {...?batches[set.id]?.ids, ...result.added},
      );
    }
    batches.removeWhere((_, batch) => batch.ids.isEmpty);
  }

  /// One write at a time: a double tap acts once.
  Future<void> _write(Future<void> Function() action) async {
    if (_writing || _disposed) return;
    _writing = true;
    _notify();
    try {
      await action();
    } finally {
      _writing = false;
      _notify();
    }
  }

  void _reload() {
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
    _loading = _load(state, settings, ++_generation);
  }

  Future<void> _load(
    AppSettingsState state,
    AppSettings settings,
    int generation,
  ) async {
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
