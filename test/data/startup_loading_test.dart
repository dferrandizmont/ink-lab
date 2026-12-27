import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/custom_marker_source.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/scene_catalog.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/main.dart'
    show loadStartupScenes, recoverStartupCustomMarkers;

const _scenes = '{"categories":[],"scenes":[]}';
const _colors = '[{"code":"R20","name":"Red","hex":"ff0000"}]';

void main() {
  test(
    'startup warms the active brand while waiting for scene installation',
    () async {
      final reads = <String>[];
      final colors = Completer<String>();
      final scenes = Completer<String>();
      const brand = MarkerBrand.copic;
      final markers = MarkerRepository(
        loadAsset: (path) {
          reads.add(path);
          return path == SceneCatalog.assetPath ? scenes.future : colors.future;
        },
      );

      var started = false;
      final loading = loadStartupScenes(
        markers,
        brand,
      ).then((_) => started = true);
      await Future<void>.delayed(Duration.zero);
      final concurrentReads = reads.toSet();
      final waitedForScenes = !started;
      scenes.complete(_scenes);
      await Future<void>.delayed(Duration.zero);
      final finishedWithoutColors = started;
      colors.complete(_colors);
      await loading;

      expect(concurrentReads, {SceneCatalog.assetPath, brand.assetPath});
      expect(waitedForScenes, isTrue);
      expect(finishedWithoutColors, isTrue);
      expect(SceneCatalog.isInstalled, isTrue);
      expect((await markers.loadColors(brand)).single.newCode, 'R20');
      expect(reads.where((path) => path == brand.assetPath), hasLength(1));
    },
  );

  test(
    'a failed warm-up is handled before scenes finish and can retry',
    () async {
      var colorReads = 0;
      final scenes = Completer<String>();
      const brand = MarkerBrand.copic;
      final markers = MarkerRepository(
        loadAsset: (path) {
          if (path == SceneCatalog.assetPath) return scenes.future;
          if (++colorReads == 1) throw StateError('unreadable catalogue');
          return _colors;
        },
      );

      final loading = loadStartupScenes(markers, brand);
      await Future<void>.delayed(Duration.zero);
      final readsBeforeScenes = colorReads;
      scenes.complete(_scenes);
      await loading;

      expect(readsBeforeScenes, 1);
      expect((await markers.loadColors(brand)).single.newCode, 'R20');
      expect(colorReads, 2);
    },
  );

  test('custom warm-up reads the catalogue after recovery', () async {
    final custom = _ObservedCustomSource(_catalog('Before', 1));
    final settings = StoredAppSettingsRepository(
      InMemoryKeyValueStore(),
      initial: AppSettingsState(brand: MarkerBrand.custom),
    );
    final markers = MarkerRepository(loadAsset: (_) => _scenes)
      ..customMarkers = custom;
    custom.revisionsRead.clear();
    final recovery = Completer<void>();

    await loadStartupScenes(markers, settings.brand);
    final recovering = recoverStartupCustomMarkers(markers, settings, () async {
      await recovery.future;
      custom.catalog = _catalog('After', 2);
    });
    await Future<void>.delayed(Duration.zero);
    final beforeRecovery = custom.revisionsRead.toList();
    recovery.complete();
    await recovering;

    expect(beforeRecovery, isEmpty);
    expect(custom.revisionsRead, [2]);
    expect((await markers.loadColors(settings.brand)).single.newName, 'After');
  });
}

class _ObservedCustomSource implements CustomMarkerSource {
  _ObservedCustomSource(this.catalog);

  CustomCatalog catalog;
  final revisionsRead = <int>[];

  @override
  CustomCatalog get snapshot {
    revisionsRead.add(catalog.revision);
    return catalog;
  }

  @override
  Stream<void> get changes => const Stream.empty();
}

CustomCatalog _catalog(String name, int revision) => CustomCatalog(
  revision: revision,
  sets: [
    CustomMarkerSet(
      id: 'sabcdefgh',
      name: 'Test set',
      codes: ['R20'],
      createdAtEpochMs: 1,
    ),
  ],
  markers: {
    'R20': CustomMarker(
      uid: 'abcdefghijkl0',
      code: 'R20',
      name: name,
      hex: 'ff0000',
      source: CustomColorSource.typed,
      ownPending: false,
      updatedAtEpochMs: 1,
    ),
  },
);
