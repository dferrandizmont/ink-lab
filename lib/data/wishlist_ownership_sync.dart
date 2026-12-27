import 'dart:async';

import '../core/collection_selection.dart';
import '../core/marker_repository.dart';
import '../core/models.dart';
import 'app_settings_repository.dart';
import 'color_id_set_repository.dart';

/// Takes a marker off the wishlist the moment the user gets it: when a marker
/// becomes part of the collection (a set was ticked, a loose marker added) it
/// is no longer something to buy.
///
/// Only the step from "not owned" to "owned" removes a marker. A marker that
/// is already owned can sit on the wishlist (a refill for one that dried
/// out) and stays there. The collection is read through
/// [ownedColors], the one rule behind every screen.
///
/// Create it once next to the repositories and call [start]; it lives as long
/// as the subscriptions do. The app holds the one instance on `AppScope`, so
/// an Undo or a backup restore can pause it with [runSuppressed].
final class WishlistOwnershipSync {
  WishlistOwnershipSync({
    required this.settings,
    required this.wishlist,
    required this.markers,
  });

  final AppSettingsRepository settings;
  final WishlistRepository wishlist;
  final MarkerRepository markers;

  StreamSubscription<Object?>? _settingsSub;
  StreamSubscription<Object?>? _wishlistSub;
  StreamSubscription<Object?>? _catalogSub;

  /// The owned ids of each brand the last time the wishlist had one of its
  /// markers.
  final Map<String, Set<String>> _owned = <String, Set<String>>{};

  bool _collectionChanged = false;
  bool _running = false;
  bool _again = false;

  /// How many [runSuppressed] calls are running. While it is above zero no
  /// pass removes a wish: passes only move the baseline.
  int _suppressed = 0;

  /// Starts listening. Safe to call once.
  void start() {
    _settingsSub ??= settings.settingsChanges.listen((_) {
      _collectionChanged = true;
      _kick();
    });
    _wishlistSub ??= wishlist.changes.listen((_) => _kick());
    // New colours (a custom marker coloured, deleted or restored) only move
    // the baseline: ownership itself changes through the settings.
    _catalogSub ??= markers.catalogChanges.listen((_) => _kick());
  }

  /// Stops listening.
  Future<void> dispose() async {
    await _settingsSub?.cancel();
    await _wishlistSub?.cancel();
    await _catalogSub?.cancel();
    _settingsSub = null;
    _wishlistSub = null;
    _catalogSub = null;
  }

  /// Resolves when the changes delivered so far have been dealt with. For
  /// tests.
  Future<void> get idle async {
    await Future<void>.delayed(Duration.zero);
    while (_running) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Runs [action] without taking anything off the wishlist because of it.
  ///
  /// Stops applying removals, waits for the pass in flight, runs [action],
  /// then runs a baseline-only pass (the collection as [action] left it
  /// becomes the "before" of the next change) and resumes. An Undo or a
  /// restore that brings back ownership and wishes together runs inside it,
  /// so the restored ownership never removes the restored wishes.
  Future<T> runSuppressed<T>(Future<T> Function() action) async {
    _suppressed++;
    try {
      while (_running) {
        await Future<void>.delayed(Duration.zero);
      }
      return await action();
    } finally {
      try {
        // Let the changes [action] made reach the listeners first: they are
        // read by the baseline pass, not applied.
        await Future<void>.delayed(Duration.zero);
        _kick();
        while (_running) {
          await Future<void>.delayed(Duration.zero);
        }
      } finally {
        _suppressed--;
      }
    }
  }

  /// Whether [runSuppressed] is running.
  bool get suppressed => _suppressed > 0;

  void _kick() {
    if (_settingsSub == null) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    unawaited(_loop());
  }

  Future<void> _loop() async {
    try {
      do {
        _again = false;
        // While suppressed, a change of the collection only moves the
        // baseline: it is never applied later either.
        final bool apply = _collectionChanged && _suppressed == 0;
        _collectionChanged = false;
        if (!await _pass(apply)) {
          // Read while the catalogue or the collection changed: nothing was
          // applied; read again, still applying what changed.
          if (apply) _collectionChanged = true;
          _again = true;
        }
      } while (_again);
    } catch (_) {
      // A catalogue that cannot load leaves the wishlist as it is.
    } finally {
      _running = false;
    }
  }

  /// One pass: reads the owned markers of every brand with wishes, then
  /// moves the baseline and (with [apply]) removes the wishes that became
  /// owned. Answers `false`, changing nothing, when the catalogue or the
  /// collection changed while the catalogues were read.
  Future<bool> _pass(bool apply) async {
    final int revision = markers.catalogRevision;
    final AppSettings collection = settings.settings;
    final Map<MarkerBrand, Set<String>> ownedNow = <MarkerBrand, Set<String>>{};
    for (final MarkerBrand brand in MarkerBrand.values) {
      if (wishlist.idsOf(brand).isEmpty) continue;
      final List<MarkerColor> catalogue = await markers.loadColors(brand);
      ownedNow[brand] = <String>{
        for (final MarkerColor c in ownedColors(
          colors: catalogue,
          brand: brand,
          ownedSetIds: collection.ownedSetIds,
          ownedMarkerCodes: collection.extraMarkerIds,
        ))
          c.colorId,
      };
    }
    if (markers.catalogRevision != revision ||
        !identical(settings.settings, collection)) {
      return false;
    }
    final Set<String> wished = wishlist.ids;
    for (final MarkerBrand brand in MarkerBrand.values) {
      final Set<String>? owned = ownedNow[brand];
      if (owned == null) {
        _owned.remove(brand.id);
        continue;
      }
      final Set<String>? before = _owned[brand.id];
      _owned[brand.id] = owned;
      if (!apply || before == null) continue;
      for (final String id in owned.difference(before)) {
        if (wished.contains(id)) await wishlist.remove(id);
      }
    }
    return true;
  }
}
