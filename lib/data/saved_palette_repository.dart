import 'dart:async';
import 'dart:convert';

import '../core/models.dart';
import 'data_exceptions.dart';
import 'key_value_store.dart';
import 'replay_stream.dart';
import 'user_data_recovery.dart';

/// Saved palettes, scoped by brand.
///
/// Each brand keeps its own list, newest first. A palette is de-duplicated by
/// id and by its content signature (name, base, mode, size and codes). A new
/// save at capacity is refused. Restore keeps the newest entries that fit.
///
/// A palette is stored once, under its `brandId` (the brand in use when it
/// was saved). One that mixes brands is still *listed* under every brand it
/// holds a marker of ([listedFor]), so it does not vanish when the user
/// changes brand; [delete] takes the brand it is stored under.
abstract class SavedPaletteRepository {
  static const int maxPerBrand = 500;

  List<SavedPalette> palettesOf(MarkerBrand brand);

  /// Emits the brand's current list, then every change to that brand.
  Stream<List<SavedPalette>> watch(MarkerBrand brand);

  /// The palettes a list of [brand] shows, newest first: the ones stored
  /// under it and the ones stored under another brand that hold one of its
  /// markers (a palette saved with "Mix my brands"). Each palette once.
  List<SavedPalette> listedFor(MarkerBrand brand);

  /// Emits [listedFor] now, then after every change to any brand.
  Stream<List<SavedPalette>> watchListed(MarkerBrand brand);

  /// Every stored palette, of every brand.
  Iterable<SavedPalette> get all;

  /// Emits after every change to the palettes of any brand.
  Stream<void> get changes;

  Future<void> load();

  /// Throws [SavedPaletteLimitException] if a new entry would exceed the cap.
  Future<void> save(SavedPalette palette);
  Future<void> delete(MarkerBrand brand, String id);
  Future<void> clearBrand(MarkerBrand brand);

  /// All brands that currently hold at least one palette, keyed by brand id.
  Map<String, List<SavedPalette>> exportByBrand();

  /// Replaces the stored palettes for every brand, as a backup restore does.
  Future<void> restore(Map<String, List<SavedPalette>> byBrandId);
}

final class SavedPaletteLimitException implements Exception {
  const SavedPaletteLimitException();
}

/// [SavedPaletteRepository] on top of a [KeyValueStore].
///
/// One key per brand: `saved_palettes:<brandId>`, holding the JSON array of
/// [SavedPalette] objects produced by `SavedPalette.toJson` (the Kotlin field
/// names).
final class StoredSavedPaletteRepository implements SavedPaletteRepository {
  StoredSavedPaletteRepository(this._store);

  static String keyFor(MarkerBrand brand) => 'saved_palettes:${brand.id}';

  final KeyValueStore _store;
  final StreamController<MarkerBrand> _brands =
      StreamController<MarkerBrand>.broadcast();
  final Map<MarkerBrand, List<SavedPalette>> _byBrand = {};
  Future<void> _pending = Future<void>.value();

  @override
  List<SavedPalette> palettesOf(MarkerBrand brand) =>
      _byBrand[brand] ?? const [];

  @override
  Stream<List<SavedPalette>> watch(MarkerBrand brand) =>
      replayStream<List<SavedPalette>>(
        () => palettesOf(brand),
        _brands.stream
            .where((changed) => changed == brand)
            .map((_) => palettesOf(brand)),
      );

  @override
  List<SavedPalette> listedFor(MarkerBrand brand) {
    final List<SavedPalette> own = palettesOf(brand);
    final List<SavedPalette> others = <SavedPalette>[
      for (final MarkerBrand other in MarkerBrand.values)
        if (other != brand)
          for (final SavedPalette palette in palettesOf(other))
            if (palette.brandIds.contains(brand.id)) palette,
    ];
    if (others.isEmpty) return own;
    final Set<String> ids = <String>{};
    final List<SavedPalette> listed = <SavedPalette>[
      for (final SavedPalette palette in <SavedPalette>[...own, ...others])
        if (palette.id.isEmpty || ids.add(palette.id)) palette,
    ];
    // Newest first, like each brand's own list; a stable sort keeps the
    // stored order of palettes saved at the same instant.
    final List<int> order = <int>[for (int i = 0; i < listed.length; i++) i]
      ..sort((int a, int b) {
        final int byDate = listed[b].createdAtEpochMs.compareTo(
          listed[a].createdAtEpochMs,
        );
        return byDate != 0 ? byDate : a.compareTo(b);
      });
    return List<SavedPalette>.unmodifiable(<SavedPalette>[
      for (final int i in order) listed[i],
    ]);
  }

  @override
  Stream<List<SavedPalette>> watchListed(MarkerBrand brand) =>
      replayStream<List<SavedPalette>>(
        () => listedFor(brand),
        _brands.stream.map((_) => listedFor(brand)),
      );

  @override
  Iterable<SavedPalette> get all sync* {
    for (final MarkerBrand brand in MarkerBrand.values) {
      yield* palettesOf(brand);
    }
  }

  @override
  Stream<void> get changes => _brands.stream.map<void>((_) {});

  @override
  Future<void> load() => _serial(() async {
    const brands = MarkerBrand.values;
    final keys = brands.map(keyFor).toList();
    final documents = await Future.wait(keys.map(_store.getString));
    final loaded = <MarkerBrand, List<SavedPalette>>{};
    for (var index = 0; index < brands.length; index++) {
      final key = keys[index];
      final raw = documents[index];
      try {
        loaded[brands[index]] = _decode(raw, key);
      } on DataStoreException {
        if (_store case RecoveringKeyValueStore(:final sections)
            when raw != null && sections.containsKey(key)) {
          await _store.preservePreference(key, raw);
          loaded[brands[index]] = const [];
        } else {
          rethrow;
        }
      }
    }
    _byBrand.addAll(loaded);
  });

  @override
  Future<void> save(SavedPalette palette) => _serial(() async {
    final brand = MarkerBrand.fromId(palette.brandId);
    final current = palettesOf(brand);
    if (current.length >= SavedPaletteRepository.maxPerBrand) {
      throw const SavedPaletteLimitException();
    }
    await _storePalettes(brand, _normalize([palette, ...current]));
  });

  @override
  Future<void> delete(MarkerBrand brand, String id) => _serial(() async {
    final current = palettesOf(brand);
    final next = current.where((p) => p.id != id).toList();
    if (next.length == current.length) return;
    await _storePalettes(brand, _normalize(next));
  });

  @override
  Future<void> clearBrand(MarkerBrand brand) =>
      _serial(() => _storePalettes(brand, const []));

  @override
  Map<String, List<SavedPalette>> exportByBrand() => {
    for (final brand in MarkerBrand.values)
      if (palettesOf(brand).isNotEmpty) brand.id: palettesOf(brand),
  };

  @override
  Future<void> restore(Map<String, List<SavedPalette>> byBrandId) => _serial(
    () async {
      // A brand this build does not offer (custom markers while they are off)
      // is not restored, as before it existed.
      if (_store case final RecoveringKeyValueStore store) {
        store.checkWritable(MarkerBrand.pickable.map(keyFor));
      }
      for (final brand in MarkerBrand.pickable) {
        final source = byBrandId[brand.id] ?? byBrandId[brand.id.toLowerCase()];
        final normalized = _normalize(source ?? const []);
        await _storePalettes(
          brand,
          normalized.take(SavedPaletteRepository.maxPerBrand),
        );
      }
    },
  );

  Future<void> _storePalettes(
    MarkerBrand brand,
    Iterable<SavedPalette> palettes,
  ) async {
    final next = List<SavedPalette>.unmodifiable(palettes);
    await _store.setString(
      keyFor(brand),
      jsonEncode(next.map((p) => p.toJson()).toList()),
    );
    _byBrand[brand] = next;
    _brands.add(brand);
  }

  Future<void> _serial(Future<void> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  List<SavedPalette> _normalize(List<SavedPalette> palettes) {
    final byId = <String>{};
    final bySignature = <String>{};
    final result = <SavedPalette>[];
    for (final palette in palettes) {
      if (palette.id.isNotEmpty && !byId.add(palette.id)) continue;
      if (!bySignature.add(_signature(palette))) continue;
      result.add(palette);
    }
    return result;
  }

  String _signature(SavedPalette palette) => [
    palette.brandId,
    palette.name,
    palette.baseCode,
    palette.mode.toJson(),
    palette.paletteSize,
    palette.colorCodes.join(','),
  ].join('|');

  List<SavedPalette> _decode(String? raw, String key) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        throw DataStoreException('expected a JSON array of palettes', key: key);
      }
      return List.unmodifiable(
        decoded.map(
          (item) =>
              SavedPalette.fromJson((item as Map).cast<String, dynamic>()),
        ),
      );
    } on DataStoreException {
      rethrow;
    } catch (error) {
      throw DataStoreException(
        'could not parse saved palettes: $error',
        key: key,
      );
    }
  }
}
