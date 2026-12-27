import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../core/chart_reading/chart_manifest.dart';
import 'key_value_store.dart';
import 'replay_stream.dart';
import 'user_data_recovery.dart';

/// The charts this phone printed (spec §7.2): one immutable manifest per
/// shared or saved chart, so a photographed page can be read back to the
/// markers it was printed for.
///
/// Not part of backups. At most [ChartManifestKeep.perSet] per set and
/// [ChartManifestKeep.total] in all; the oldest are dropped.
abstract interface class ChartPrintRepository {
  /// Newest first.
  List<ChartManifest> get manifests;

  /// Emits the current list immediately, then after every change.
  Stream<List<ChartManifest>> get changes;

  Future<void> load();

  /// A manifest id that no stored or pending print has.
  String newId();

  /// Stores [manifest] (a print never changes afterwards) and drops what no
  /// longer fits. [liveSetIds], when given, also drops the manifests of sets
  /// that are gone.
  Future<void> add(ChartManifest manifest, {Set<String>? liveSetIds});

  /// Drops the manifests whose set is not in [liveSetIds].
  Future<void> prune(Set<String> liveSetIds);
}

/// How many manifests are kept.
abstract final class ChartManifestKeep {
  static const int perSet = 3, total = 10;
}

/// [ChartPrintRepository] on a [KeyValueStore], under `custom_chart_prints`.
///
/// A stored value that cannot be read is ignored (a chart that cannot be
/// matched only needs "Choose page"); it never stops the app.
final class StoredChartPrintRepository implements ChartPrintRepository {
  StoredChartPrintRepository(this._store, {math.Random? random})
    : _random = random ?? math.Random.secure();

  static const String key = 'custom_chart_prints';
  static const int version = 1;

  final KeyValueStore _store;
  final math.Random _random;
  final StreamController<List<ChartManifest>> _controller =
      StreamController<List<ChartManifest>>.broadcast();
  List<ChartManifest> _manifests = const <ChartManifest>[];
  final List<String> _pendingIds = <String>[];
  Future<void> _writes = Future<void>.value();

  @override
  List<ChartManifest> get manifests => _manifests;

  @override
  Stream<List<ChartManifest>> get changes =>
      replayStream<List<ChartManifest>>(() => _manifests, _controller.stream);

  @override
  Future<void> load() => _serial(() async {
    final String? raw = await _store.getString(key);
    if (raw == null) {
      _manifests = const [];
      return;
    }
    final result = _decode(raw);
    if (result.damaged) await _store.preservePreference(key, raw);
    _manifests = result.manifests;
  });

  static ({List<ChartManifest> manifests, bool damaged}) _decode(String raw) {
    try {
      final Object? root = jsonDecode(raw);
      if (root is! Map<String, dynamic> || root['version'] != version) {
        return (manifests: const [], damaged: true);
      }
      final Object? list = root['prints'];
      if (list is! List<dynamic>) return (manifests: const [], damaged: true);
      final List<ChartManifest> manifests = <ChartManifest>[];
      var damaged = false;
      for (final Object? item in list) {
        // One damaged manifest does not take the others with it.
        try {
          if (item is Map<String, dynamic>) {
            manifests.add(ChartManifest.fromJson(item));
          } else {
            damaged = true;
          }
        } on FormatException {
          damaged = true;
        } on TypeError {
          damaged = true;
        }
      }
      // Stored oldest first; the list is newest first.
      return (
        manifests: keepChartManifests(
          manifests,
          perSet: ChartManifestKeep.perSet,
          total: ChartManifestKeep.total,
        ),
        damaged: damaged,
      );
    } on FormatException {
      return (manifests: const [], damaged: true);
    }
  }

  @override
  String newId() => newChartManifestId(_random, <String>[
    for (final ChartManifest m in _manifests) m.id,
    ..._pendingIds,
  ]);

  @override
  Future<void> add(ChartManifest manifest, {Set<String>? liveSetIds}) {
    final live = liveSetIds?.toSet();
    _pendingIds.add(manifest.id);
    return _serial(() async {
      try {
        await _write(<ChartManifest>[..._manifests.reversed, manifest], live);
      } finally {
        _pendingIds.remove(manifest.id);
      }
    });
  }

  @override
  Future<void> prune(Set<String> liveSetIds) {
    final live = liveSetIds.toSet();
    return _serial(() async {
      final List<ChartManifest> kept = keepChartManifests(
        _manifests.reversed,
        liveSetIds: live,
        perSet: ChartManifestKeep.perSet,
        total: ChartManifestKeep.total,
      );
      if (kept.length == _manifests.length) return;
      await _write(kept.reversed, live);
    });
  }

  Future<void> _serial(Future<void> Function() action) {
    final result = _writes.then((_) => action());
    _writes = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// [oldestFirst] is the order [keepChartManifests] breaks ties in: on
  /// equal dates the later manifest is the newer one.
  Future<void> _write(
    Iterable<ChartManifest> oldestFirst,
    Set<String>? liveSetIds,
  ) async {
    final List<ChartManifest> kept = keepChartManifests(
      oldestFirst,
      liveSetIds: liveSetIds,
      perSet: ChartManifestKeep.perSet,
      total: ChartManifestKeep.total,
    );
    await _store.setString(
      key,
      jsonEncode(<String, Object?>{
        'version': version,
        'prints': <Map<String, dynamic>>[
          for (final ChartManifest m in kept.reversed) m.toJson(),
        ],
      }),
    );
    _manifests = List<ChartManifest>.unmodifiable(kept);
    _controller.add(_manifests);
  }
}
