import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show SizedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/custom_import_preview.dart';
import 'package:ink_lab/core/custom_marker_codes.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/data/page_try_draft.dart';

import '../support/custom_markers.dart';
import '../support/editable_page.dart';
import '../support/photo_fixture.dart';

/// A key-value store over a map that outlives it (the "disk" a restarted
/// app reads again), whose writes can be made to fail.
final class _Disk implements KeyValueStore {
  _Disk(this.values);

  final Map<String, Object> values;

  /// The next write to this key throws (once).
  String? failNextWriteTo;

  /// After the next successful write to this key, every write throws: the
  /// app was killed there.
  String? killAfterWriteTo;
  bool dead = false;

  /// The next removal of this key throws (once).
  String? failNextRemoveOf;

  /// The next read of this key throws (once).
  String? failNextReadOf;

  /// Called after every successful write, with the key and the value.
  void Function(String key, Object value)? onWrite;

  void _before(String key) {
    if (dead) throw const FileSystemException('the app was killed');
    if (failNextWriteTo == key) {
      failNextWriteTo = null;
      throw const FileSystemException('write failed');
    }
  }

  void _after(String key) {
    if (killAfterWriteTo == key) {
      killAfterWriteTo = null;
      dead = true;
    }
  }

  Future<void> _write(String key, Object value) async {
    _before(key);
    values[key] = value;
    _after(key);
    onWrite?.call(key, value);
  }

  Object? _read(String key) {
    if (failNextReadOf == key) {
      failNextReadOf = null;
      throw const FileSystemException('read failed');
    }
    return values[key];
  }

  @override
  Future<String?> getString(String key) async => _read(key) as String?;
  @override
  Future<void> setString(String key, String value) => _write(key, value);
  @override
  Future<bool?> getBool(String key) async => values[key] as bool?;
  @override
  Future<void> setBool(String key, bool value) => _write(key, value);
  @override
  Future<int?> getInt(String key) async => _read(key) as int?;
  @override
  Future<void> setInt(String key, int value) => _write(key, value);
  @override
  Future<double?> getDouble(String key) async => values[key] as double?;
  @override
  Future<void> setDouble(String key, double value) => _write(key, value);
  @override
  Future<List<String>?> getStringList(String key) async {
    final Object? value = values[key];
    return value == null ? null : List<String>.from(value as List<Object?>);
  }

  @override
  Future<void> setStringList(String key, List<String> value) =>
      _write(key, List<String>.of(value));
  @override
  Future<bool> containsKey(String key) async => values.containsKey(key);
  @override
  Future<void> remove(String key) async {
    if (failNextRemoveOf == key) {
      failNextRemoveOf = null;
      throw const FileSystemException('remove failed');
    }
    _before(key);
    values.remove(key);
    _after(key);
  }

  @override
  Future<Set<String>> keys() async => values.keys.toSet();
}

/// A photo folder whose reads and deletes can be made to fail.
final class _Photos implements ArtworkPhotoStore, StrictPhotoReader {
  final InMemoryArtworkPhotoStore _files = InMemoryArtworkPhotoStore();
  bool failDeletes = false;
  bool failReads = false;

  Set<String> get names => _files.names;

  @override
  Future<String> save(Uint8List bytes) => _files.save(bytes);

  @override
  Future<Uint8List?> read(String name) async =>
      failReads ? null : _files.read(name);

  @override
  Future<Uint8List?> readOrThrow(String name) async {
    if (failReads) throw const FileSystemException('read failed');
    return _files.read(name);
  }

  @override
  Future<void> delete(String name) async {
    if (failDeletes) throw const FileSystemException('delete failed');
    await _files.delete(name);
  }

  @override
  Future<void> restore(String name, Uint8List bytes) =>
      _files.restore(name, bytes);
}

/// Every repository of the app over one [_Disk], as `main.dart` wires them.
/// [restart] builds them again over the same disk and files.
final class _App {
  _App();

  final Map<String, Object> disk = <String, Object>{};
  final _Photos photos = _Photos();
  final _Photos pages = _Photos();
  final InMemoryArtworkDiaryStorage diaryStorage =
      InMemoryArtworkDiaryStorage();
  final InMemoryArtworkDiaryStorage recipeStorage =
      InMemoryArtworkDiaryStorage();
  Set<String> draftIds = <String>{};
  bool draftUnreadable = false;

  late _Disk store;
  late StoredAppSettingsRepository settings;
  late StoredWishlistRepository wishlist;
  late StoredDriedMarkerRepository dried;
  late StoredMarkerExtrasRepository extras;
  late StoredSavedPaletteRepository palettes;
  late StoredArtworkDiaryRepository diary;
  late StoredBlendRecipeRepository recipes;
  late StoredColorMatchHistoryRepository history;
  late StoredCustomMarkerRepository repository;
  late MarkerRepository markers;
  late WishlistOwnershipSync sync;
  late CustomMarkerService service;

  Future<void> start({void Function(_Disk)? arm}) async {
    store = _Disk(disk);
    arm?.call(store);
    settings = StoredAppSettingsRepository(store);
    wishlist = StoredWishlistRepository(store);
    dried = StoredDriedMarkerRepository(store);
    extras = StoredMarkerExtrasRepository(store, dried: dried, photos: photos);
    palettes = StoredSavedPaletteRepository(store);
    diary = StoredArtworkDiaryRepository(
      store,
      photos: photos,
      storage: diaryStorage,
      editablePages: pages,
    );
    recipes = StoredBlendRecipeRepository(
      storage: recipeStorage,
      photos: photos,
    );
    history = StoredColorMatchHistoryRepository(store);
    repository = StoredCustomMarkerRepository(store, ids: CustomIdSource());
    await Future.wait(<Future<void>>[
      settings.load(),
      wishlist.load(),
      dried.load(),
      extras.load(),
      palettes.load(),
      diary.load(),
      recipes.load(),
      history.load(),
      repository.load(),
    ]);
    markers = MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    )..customMarkers = repository;
    sync = WishlistOwnershipSync(
      settings: settings,
      wishlist: wishlist,
      markers: markers,
    );
    service = CustomMarkerService(
      repository: repository,
      settings: settings,
      wishlist: wishlist,
      dried: dried,
      extras: extras,
      savedPalettes: palettes,
      artworkDiary: diary,
      blendRecipes: recipes,
      matchHistory: history,
      wishlistSync: sync,
      store: store,
      draftMarkerIds: () async {
        if (draftUnreadable) throw const FileSystemException('draft');
        return draftIds;
      },
    );
    await service.recover();
    sync.start();
    await sync.idle;
  }

  /// [arm] sets faults on the disk the restarted app reads.
  Future<void> restart({void Function(_Disk)? arm}) async {
    await sync.dispose();
    await start(arm: arm);
  }

  /// What the user would see of every store a custom operation touches.
  Map<String, Object?> state() => <String, Object?>{
    'catalog': repository.snapshot.toJson(),
    'owned': _sorted(settings.settings.extraMarkerIds),
    'favorites': _sorted(settings.favorites),
    'wishlist': _sorted(wishlist.ids),
    'dried': _sorted(dried.ids),
    'runningOut': _sorted(extras.storedRunningOutIds),
    'notes': Map<String, String>.of(extras.notes),
    'photos': Map<String, String>.of(extras.photoNames),
    'pending': _sorted(extras.pendingPhotoDeletes),
    'files': _sorted(photos.names),
  };

  static List<String> _sorted(Iterable<String> ids) => ids.toList()..sort();
}

const String _code = 'ZQX9';
const String _id = 'custom:ZQX9';

void main() {
  late _App app;

  setUp(() async {
    MarkerBrand.debugOfferCustom = true;
    app = _App();
    await app.start();
  });

  tearDown(() async {
    await app.sync.dispose();
    MarkerBrand.debugOfferCustom = null;
  });

  /// A set "Box" with [_code] coloured and owned, and `K2` without colour.
  Future<String> seedSet() async {
    final String setId = await app.service.createSet('Box');
    await app.service.addMarker(
      setId,
      code: 'zqx9',
      name: 'Zzyzx Fixture',
      hex: '#0A1B2C',
      source: CustomColorSource.typed,
    );
    await app.service.addMarker(setId, code: 'K2', name: 'Grey');
    return setId;
  }

  /// [seedSet], plus every live reference [_code] can have.
  Future<String> seedReferenced() async {
    final String setId = await seedSet();
    await app.settings.setFavorites(<String>{_id, 'ohuhu_oahu:R1'});
    await app.wishlist.add(_id);
    await app.dried.add(_id);
    await app.extras.restore(runningOut: <String>{_id, 'ohuhu_oahu:R1'});
    await app.extras.setNote(_id, 'refill soon');
    expect(await app.extras.setPhoto(_id, sampleJpeg(3)), isTrue);
    await app.sync.idle;
    return setId;
  }

  group('ownership intent (Q1)', () {
    test('a new marker counts as owned once it has a colour', () async {
      await seedSet();
      final CustomCatalog catalog = app.repository.snapshot;
      expect(catalog.markers[_code]!.hex, '0a1b2c');
      expect(catalog.markers[_code]!.ownPending, isFalse);
      expect(catalog.markers['K2']!.ownPending, isTrue);
      expect(app.settings.settings.extraMarkerIds, <String>{_id});

      await app.service.setColor('K2', '808080', CustomColorSource.photo);
      expect(app.repository.snapshot.markers['K2']!.ownPending, isFalse);
      expect(app.settings.settings.extraMarkerIds, <String>{_id, 'custom:K2'});
    });

    test('an untick is kept: new colours never tick it again', () async {
      await seedSet();
      await app.service.setOwned(_code, false);
      expect(app.settings.settings.extraMarkerIds, isEmpty);
      await app.service.setColor(_code, '112233', CustomColorSource.typed);
      expect(app.settings.settings.extraMarkerIds, isEmpty);
    });

    test('taking a colour away turns ownership back into an intent', () async {
      await seedSet();
      await app.service.clearColor(_code);
      final CustomMarker marker = app.repository.snapshot.markers[_code]!;
      expect(marker.hex, isNull);
      expect(marker.ownPending, isTrue);
      expect(app.settings.settings.extraMarkerIds, isEmpty);
      await app.service.setColor(_code, '445566', CustomColorSource.chart);
      expect(app.settings.settings.extraMarkerIds, <String>{_id});
    });

    test('a marker added as not owned stays unowned with a colour', () async {
      final String setId = await app.service.createSet('Box');
      await app.service.addMarker(setId, code: 'N1', owned: false);
      await app.service.setColor('N1', '010203', CustomColorSource.typed);
      expect(app.settings.settings.extraMarkerIds, isEmpty);
    });

    test('a blender is white and owned at once', () async {
      final String setId = await app.service.createSet('Box');
      final CustomMarker blender = await app.service.addMarker(
        setId,
        code: '0',
        name: 'Colorless Blender',
      );
      expect(blender.blender, isTrue);
      expect(blender.hex, 'ffffff');
      expect(app.settings.settings.extraMarkerIds, <String>{'custom:0'});
    });
  });

  group('codes', () {
    test(
      'a code that exists or is too close is refused with its clash',
      () async {
        final String setId = await seedSet();
        await expectLater(
          app.service.addMarker(setId, code: 'zqx9'),
          throwsA(
            isA<CustomMarkerOperationException>()
                .having(
                  (e) => e.failure,
                  'failure',
                  CustomMarkerFailure.codeTaken,
                )
                .having((e) => e.clashWith, 'clash', _code),
          ),
        );
        await app.service.addMarker(setId, code: 'A1');
        await expectLater(
          app.service.addMarker(setId, code: 'A-1'),
          throwsA(
            isA<CustomMarkerOperationException>().having(
              (e) => e.clashWith,
              'clash',
              'A1',
            ),
          ),
        );
        await expectLater(
          app.service.addMarker(setId, code: 'A/1'),
          throwsA(
            isA<CustomMarkerOperationException>().having(
              (e) => e.failure,
              'failure',
              CustomMarkerFailure.invalidCode,
            ),
          ),
        );
      },
    );

    test('rename keeps the uid and rewrites sets and ownership', () async {
      final String setId = await seedSet();
      final String uid = app.repository.snapshot.markers[_code]!.uid;
      final CustomMarker renamed = await app.service.renameCode(_code, 'zq-10');
      expect(renamed.code, 'ZQ-10');
      expect(renamed.uid, uid);
      final CustomCatalog catalog = app.repository.snapshot;
      expect(catalog.markers.containsKey(_code), isFalse);
      expect(catalog.setById(setId)!.codes, <String>['ZQ-10', 'K2']);
      expect(app.settings.settings.extraMarkerIds, <String>{'custom:ZQ-10'});
    });

    test('rename is refused while the code is used anywhere that locks '
        'it, and when the new code clashes', () async {
      await seedSet();
      await app.wishlist.add(_id);
      await expectLater(
        app.service.renameCode(_code, 'NEW1'),
        throwsA(
          isA<CustomMarkerOperationException>().having(
            (e) => e.failure,
            'failure',
            CustomMarkerFailure.codeLocked,
          ),
        ),
      );
      await expectLater(
        app.service.renameCode('K2', 'zqx9'),
        throwsA(
          isA<CustomMarkerOperationException>().having(
            (e) => e.failure,
            'failure',
            CustomMarkerFailure.codeTaken,
          ),
        ),
      );
      expect(
        app.repository.snapshot.markers.keys,
        containsAll(<String>[_code, 'K2']),
      );
    });
  });

  group('the reference inventory', () {
    test('counts uses from every store, editable pages and the draft '
        'included', () async {
      final String setId = await seedReferenced();
      for (final String code in <String>[
        'B1',
        'M1',
        'R7',
        'P1',
        'D1',
        'E1',
        'MX',
      ]) {
        await app.service.addMarker(setId, code: code, hex: '123456');
      }
      // An older palette keeps its base only in `baseCode`.
      await app.palettes.save(
        SavedPalette(
          id: 'p1',
          brandId: 'custom',
          name: 'Old',
          baseCode: 'B1',
          baseName: 'Base',
          mode: PaletteMode.triad,
          paletteSize: 2,
          createdAtEpochMs: 1,
          colorCodes: const <String>['K2', 'E1'],
        ),
      );
      // A palette that mixes brands, saved under Ohuhu.
      await app.palettes.save(
        SavedPalette(
          id: 'p2',
          name: 'Mixed',
          baseCode: 'R1',
          baseName: 'Red',
          mode: PaletteMode.triad,
          paletteSize: 2,
          createdAtEpochMs: 2,
          colorCodes: const <String>['R1', 'custom:MX'],
        ),
      );
      await app.history.record(
        const ColorMatchPick(
          id: 'c1',
          brandId: 'custom',
          sampledHex: '123456',
          matchedCode: 'M1',
          matchedName: 'M',
          matchedHex: '123456',
          deltaE: 1,
          createdAtEpochMs: 1,
        ),
      );
      await app.recipes.save(
        BlendRecipe(
          id: 'r1',
          title: 'Mix',
          markerIds: const <String>['custom:R7', 'ohuhu_oahu:R1'],
          createdAtEpochMs: 1,
          updatedAtEpochMs: 1,
        ),
      );
      await app.diary.save(
        ArtworkEntry(
          id: 'e1',
          title: 'Plain',
          date: DateTime(2026, 12, 1),
          markerIds: const <String>['custom:E1'],
          createdAtEpochMs: 1,
        ),
      );
      // An editable page whose only custom reference is in its undo history.
      final PageTryDraft fixture = await editablePageFixture();
      final PageTryDraft page = PageTryDraft(
        fixture.snapshot,
        markers: fixture.markers,
        undoMarkers: const <PageTryMarkerStep>[
          (zone: null, marker: '~custom:P1'),
        ],
        redoMarkers: fixture.redoMarkers,
      );
      final String painted = await app.photos.save(sampleJpeg(5));
      await app.diary.save(
        ArtworkEntry(
          id: 'e2',
          title: 'Painted',
          date: DateTime(2026, 12, 2),
          markerIds: const <String>['ohuhu_oahu:T2'],
          photos: <String>[painted],
          paintedPhoto: painted,
          createdAtEpochMs: 2,
        ),
        editablePage: page,
      );
      app.draftIds = <String>{'~custom:D1', 'ohuhu_oahu:R1'};

      Future<CustomUsage> of(String code) =>
          app.service.usageOf(<String>[code]);

      final CustomUsage live = await of(_code);
      expect(live.favorites, 1);
      expect(live.wishlist, 1);
      expect(live.dried, 1);
      expect(live.runningOut, 1);
      expect(live.notes, 1);
      expect(live.photos, 1);
      expect(live.inHistory, isFalse);
      expect(live.locksCode, isTrue);

      expect((await of('B1')).palettes, 1);
      expect((await of('K2')).palettes, 1);
      expect((await of('MX')).palettes, 1);
      expect((await of('M1')).matchPicks, 1);
      expect((await of('R7')).recipes, 1);
      expect((await of('E1')).diaryEntries, 1);
      expect((await of('E1')).palettes, 1);
      expect((await of('P1')).diaryEntries, 1);
      expect((await of('P1')).locksCode, isTrue);
      expect((await of('D1')).inDraft, isTrue);
      for (final String code in <String>['B1', 'M1', 'R7', 'P1', 'D1']) {
        expect((await of(code)).inHistory, isTrue, reason: code);
      }

      // One container counts once for several codes.
      final CustomUsage both = await app.service.usageOf(<String>['K2', 'E1']);
      expect(both.palettes, 1);
      expect(both.diaryEntries, 1);
    });

    test('ownership and set memberships never lock a code', () async {
      await seedSet();
      expect(await app.service.canRenameCode(_code), isTrue);
    });

    test('the draft store reads marker ids from the stored draft', () async {
      final Directory temp = await Directory.systemTemp.createTemp('draft');
      addTearDown(() => temp.delete(recursive: true));
      final PageTryDraftStore store = PageTryDraftStore(
        directory: () async => temp,
      );
      expect(await store.markerIdsInUse(), isEmpty);
      final PageTryDraft fixture = await editablePageFixture();
      await store.write(
        PageTryDraft(
          fixture.snapshot,
          markers: fixture.markers,
          undoMarkers: fixture.undoMarkers,
          redoMarkers: const <PageTryMarkerStep>[
            (zone: null, marker: 'custom:D1'),
          ],
        ),
      );
      expect(await store.markerIdsInUse(), <String>{
        'ohuhu_oahu:T2',
        'custom:D1',
      });
    });
  });

  group('delete and Undo', () {
    test('deleting detaches every live reference and Undo brings all of '
        'it back', () async {
      await seedReferenced();
      final Map<String, Object?> before = app.state();
      final String photo = app.extras.photoNameOf(_id)!;

      final CustomDeleteResult result = await app.service.deleteMarkers(
        <String>{_code},
      );
      expect(result.deletedCodes, <String>[_code]);
      final Map<String, Object?> after = app.state();
      expect(app.repository.snapshot.markers.containsKey(_code), isFalse);
      expect(after['owned'], isEmpty);
      expect(after['favorites'], <String>['ohuhu_oahu:R1']);
      expect(after['wishlist'], isEmpty);
      expect(after['dried'], isEmpty);
      expect(after['runningOut'], <String>['ohuhu_oahu:R1']);
      expect(after['notes'], isEmpty);
      expect(after['photos'], isEmpty);
      // The photo file stays until the Undo is gone.
      expect(after['pending'], <String>[photo]);
      expect(app.photos.names, contains(photo));

      expect(app.service.isUndoable(result.undo), isTrue);
      expect(await app.service.undo(result.undo), isTrue);
      await app.sync.idle;
      final Map<String, Object?> restored = app.state();
      expect(restored, before);
      expect(app.service.isUndoable(result.undo), isFalse);
    });

    test('a set is deleted with the markers no other set holds', () async {
      final String box = await seedSet();
      final String other = await app.service.createSet('Studio');
      await app.service.addToSet(other, 'K2');
      final CustomDeleteResult result = await app.service.deleteSet(box);
      expect(result.deletedCodes, <String>[_code]);
      expect(app.repository.snapshot.sets.map((s) => s.id), <String>[other]);
      expect(app.repository.snapshot.markers.keys, <String>['K2']);
      expect(await app.service.undo(result.undo), isTrue);
      expect(app.repository.snapshot.sets.map((s) => s.id), <String>[
        box,
        other,
      ]);
    });

    test('removing from one set keeps a marker another set holds', () async {
      final String box = await seedSet();
      final String other = await app.service.createSet('Studio');
      await app.service.addToSet(other, _code);
      final CustomDeleteResult result = await app.service.removeFromSet(
        box,
        <String>{_code},
      );
      expect(result.deletedCodes, isEmpty);
      expect(app.repository.snapshot.markers.containsKey(_code), isTrue);
      expect(app.settings.settings.extraMarkerIds, contains(_id));
    });

    test('discarding the Undo deletes the photo file', () async {
      await seedReferenced();
      final String photo = app.extras.photoNameOf(_id)!;
      final CustomDeleteResult result = await app.service.deleteMarkers(
        <String>{_code},
      );
      await app.service.discard(result.undo);
      expect(app.photos.names, isNot(contains(photo)));
      expect(app.extras.pendingPhotoDeletes, isEmpty);
      expect(await app.service.undo(result.undo), isFalse);
    });

    test('a photo kept for Undo is swept at the next start, unless '
        'something else references it', () async {
      await seedReferenced();
      final String photo = app.extras.photoNameOf(_id)!;
      await app.service.deleteMarkers(<String>{_code});
      // The app is killed with the snackbar still open.
      await app.restart();
      expect(app.photos.names, isNot(contains(photo)));
      expect(app.extras.pendingPhotoDeletes, isEmpty);

      // Again, with a recipe that uses the same file.
      final String setId = app.repository.snapshot.sets.single.id;
      await app.service.addMarker(setId, code: 'S1', hex: '010101');
      await app.extras.setPhoto('custom:S1', sampleJpeg(9));
      final String shared = app.extras.photoNameOf('custom:S1')!;
      await app.recipes.save(
        BlendRecipe(
          id: 'r9',
          title: 'Uses the swatch photo',
          photo: shared,
          createdAtEpochMs: 1,
          updatedAtEpochMs: 1,
        ),
      );
      await app.service.deleteMarkers(<String>{'S1'});
      await app.restart();
      expect(app.photos.names, contains(shared));
      expect(app.extras.pendingPhotoDeletes, isEmpty);
    });

    test('Undo is refused after a later edit of the catalogue', () async {
      await seedReferenced();
      final CustomDeleteResult result = await app.service.deleteMarkers(
        <String>{_code},
      );
      final List<void> expired = <void>[];
      final sub = app.service.watchExpiry(result.undo).listen(expired.add);
      await pumpEventQueue();
      expect(expired, isEmpty);
      await app.service.createSet('Another');
      await pumpEventQueue();
      expect(expired, hasLength(1));
      final Map<String, Object?> state = app.state();
      expect(await app.service.undo(result.undo), isFalse);
      expect(app.state(), state);
      await sub.cancel();
    });

    test('Undo is refused after ownership changed elsewhere', () async {
      await seedReferenced();
      final CustomDeleteResult result = await app.service.deleteMarkers(
        <String>{_code},
      );
      await app.settings.addExtraMarkerIds(<String>{'ohuhu_oahu:R1'});
      expect(app.service.isUndoable(result.undo), isFalse);
      expect(await app.service.undo(result.undo), isFalse);
    });

    test(
      'Undo is refused after a change to another store it touched',
      () async {
        await seedReferenced();
        final CustomDeleteResult result = await app.service.deleteMarkers(
          <String>{_code},
        );
        await app.wishlist.add('ohuhu_oahu:R1');
        expect(await app.service.undo(result.undo), isFalse);
      },
    );

    test('a store the operation did not touch does not expire it', () async {
      await seedSet();
      final CustomDeleteResult result = await app.service.deleteMarkers(
        <String>{'K2'},
      );
      await app.wishlist.add('ohuhu_oahu:R1');
      expect(app.service.isUndoable(result.undo), isTrue);
    });
  });

  group('failures', () {
    test(
      'an editor write rolls back the rename, ownership and refill note',
      () async {
        final first = await app.service.createSet('First');
        final second = await app.service.createSet('Second');
        final marker = await app.service.addMarker(
          first,
          code: _code,
          hex: '123456',
        );
        final before = app.state();
        app.store.failNextWriteTo = StoredCustomMarkerRepository.key;

        Future<CustomMarker> save() => app.service.saveMarkerEdit(
          oldCode: _code,
          code: 'NEW7',
          name: 'New name',
          hex: '654321',
          source: CustomColorSource.typed,
          blender: false,
          setIds: {second},
          refillNote: '  Refill from bottle 2  ',
        );

        await expectLater(save(), throwsA(isA<FileSystemException>()));
        await app.sync.idle;
        expect(app.state(), before);
        expect(app.disk, isNot(contains(CustomMarkerService.journalKey)));
        await app.restart();
        expect(app.state(), before);

        final edited = await save();
        expect(edited.uid, marker.uid);
        expect(edited.name, 'New name');
        expect(edited.hex, '654321');
        expect(app.repository.snapshot.setById(first)!.codes, isEmpty);
        expect(app.repository.snapshot.setById(second)!.codes, ['NEW7']);
        expect(app.settings.settings.extraMarkerIds, {'custom:NEW7'});
        expect(app.extras.notes, {'custom:NEW7': 'Refill from bottle 2'});
        expect(app.disk, isNot(contains(CustomMarkerService.journalKey)));
      },
    );

    // The keys every step of a delete writes, in order.
    const List<String> deleteKeys = <String>[
      StoredMarkerExtrasRepository.pendingPhotoDeletesKey,
      StoredMarkerExtrasRepository.photosKey,
      StoredAppSettingsRepository.keyExtraMarkerIds,
      StoredAppSettingsRepository.keyFavorites,
      StoredWishlistRepository.storageKey,
      StoredDriedMarkerRepository.storageKey,
      StoredMarkerExtrasRepository.runningOutKey,
      StoredMarkerExtrasRepository.notesKey,
      StoredCustomMarkerRepository.key,
    ];

    for (final String key in deleteKeys) {
      test('a write failing at $key rolls the delete back', () async {
        await seedReferenced();
        final Map<String, Object?> before = app.state();
        app.store.failNextWriteTo = key;
        await expectLater(
          app.service.deleteMarkers(<String>{_code}),
          throwsA(isA<FileSystemException>()),
        );
        await app.sync.idle;
        expect(app.state(), before);
        expect(app.disk.containsKey(CustomMarkerService.journalKey), isFalse);
        // And the next operation runs normally.
        await app.service.deleteMarkers(<String>{_code});
        expect(app.repository.snapshot.markers.containsKey(_code), isFalse);
      });

      test('an app killed after writing $key is rolled back at the next '
          'start', () async {
        await seedReferenced();
        final Map<String, Object?> before = app.state();
        app.store.killAfterWriteTo = key;
        await expectLater(
          app.service.deleteMarkers(<String>{_code}),
          throwsA(isA<FileSystemException>()),
        );
        expect(app.disk.containsKey(CustomMarkerService.journalKey), isTrue);
        await app.restart();
        expect(app.state(), before);
        expect(app.disk.containsKey(CustomMarkerService.journalKey), isFalse);
      });
    }

    test(
      'an Undo killed half way is rolled back to the deleted state',
      () async {
        await seedReferenced();
        final CustomDeleteResult result = await app.service.deleteMarkers(
          <String>{_code},
        );
        final Map<String, Object?> deleted = app.state();
        // Undo writes the catalogue first; the app dies right after.
        app.store.killAfterWriteTo = StoredCustomMarkerRepository.key;
        await expectLater(
          app.service.undo(result.undo),
          throwsA(isA<FileSystemException>()),
        );
        await app.restart();
        final Map<String, Object?> recovered = app.state();
        // The photo kept for that Undo is let go at the start.
        final String photo = (deleted['pending']! as List<String>).single;
        expect(recovered['files'], isNot(contains(photo)));
        expect(
          <String, Object?>{...recovered}
            ..remove('files')
            ..remove('pending'),
          <String, Object?>{...deleted}
            ..remove('files')
            ..remove('pending'),
        );
      },
    );

    test('a journal whose rollback keeps failing blocks the next operation '
        'until it succeeds', () async {
      await seedReferenced();
      final Map<String, Object?> before = app.state();
      app.store.killAfterWriteTo = StoredWishlistRepository.storageKey;
      await expectLater(
        app.service.deleteMarkers(<String>{_code}),
        throwsA(isA<FileSystemException>()),
      );
      // The disk works again without a restart: the journal is rolled back
      // before the next operation.
      app.store.dead = false;
      await app.service.createSet('Next');
      final Map<String, Object?> now = app.state();
      expect(now['owned'], before['owned']);
      expect(now['wishlist'], before['wishlist']);
      expect(now['photos'], before['photos']);
      expect(app.repository.snapshot.sets.map((s) => s.name), <String>[
        'Box',
        'Next',
      ]);
    });
  });

  group('wishlist sync', () {
    test(
      'without suppression, ownership coming back takes the wish off',
      () async {
        await seedSet();
        await app.service.setOwned(_code, false);
        await app.wishlist.add(_id);
        await app.sync.idle;
        await app.settings.addExtraMarkerIds(<String>{_id});
        await app.sync.idle;
        expect(app.wishlist.ids, isNot(contains(_id)));
      },
    );

    test('wishes survive an Undo that brings ownership back', () async {
      await seedReferenced();
      final CustomDeleteResult result = await app.service.deleteMarkers(
        <String>{_code},
      );
      await app.sync.idle;
      expect(await app.service.undo(result.undo), isTrue);
      await app.sync.idle;
      expect(app.settings.settings.extraMarkerIds, contains(_id));
      expect(app.wishlist.ids, contains(_id));
      // The sync resumed: a new ownership change is applied again.
      await app.service.setOwned(_code, false);
      await app.sync.idle;
      await app.service.setOwned(_code, true);
      await app.sync.idle;
      expect(app.wishlist.ids, isNot(contains(_id)));
    });

    test('runSuppressed waits for a pass in flight and only moves the '
        'baseline', () async {
      await seedSet();
      await app.service.setOwned(_code, false);
      await app.wishlist.add(_id);
      await app.sync.idle;
      // A change that starts a pass, and the restore right behind it.
      unawaited(app.wishlist.add('custom:K2'));
      await app.sync.runSuppressed(() async {
        expect(app.sync.suppressed, isTrue);
        await app.settings.addExtraMarkerIds(<String>{_id});
      });
      await app.sync.idle;
      expect(app.sync.suppressed, isFalse);
      expect(app.wishlist.ids, contains(_id));
    });
  });

  group('colours and import', () {
    test('setColors skips markers that are gone and its Undo restores the '
        'colours and the ownership it made', () async {
      await seedSet();
      final CustomCatalog before = app.repository.snapshot;
      final Map<String, Object?> state = app.state();
      final CustomColorsResult result = await app.service.setColors(
        <String, CustomColorAssignment>{
          before.markers[_code]!.uid: const CustomColorAssignment(
            '999999',
            CustomColorSource.chart,
          ),
          before.markers['K2']!.uid: const CustomColorAssignment(
            '777777',
            CustomColorSource.chart,
          ),
          'zzzzzzzzzzzzz': const CustomColorAssignment(
            '111111',
            CustomColorSource.chart,
          ),
        },
      );
      expect(result.saved, 2);
      expect(result.skipped, 1);
      expect(app.settings.settings.extraMarkerIds, contains('custom:K2'));
      expect(await app.service.undo(result.undo!), isTrue);
      expect(app.state(), state);
    });

    test('an import is written in one step and undone in one', () async {
      final String setId = await seedSet();
      final Map<String, Object?> state = app.state();
      final ParsedMarkerText parsed = parseMarkerText(
        'K2 Grey #333333\nN5 New one #444444\nN6 No colour',
      );
      final CustomImportPreview preview = previewCustomImport(
        app.repository.snapshot,
        CustomImportTarget.existing(setId),
        parsed.lines,
      );
      final CustomImportApplied applied = await app.service.applyImport(
        preview,
        useSharedColors: false,
      );
      expect(applied.result.addedCodes, <String>['N5', 'N6']);
      final CustomCatalog catalog = app.repository.snapshot;
      expect(catalog.markers['K2']!.hex, '333333');
      expect(catalog.markers['N6']!.ownPending, isTrue);
      expect(app.settings.settings.extraMarkerIds, <String>{
        _id,
        'custom:K2',
        'custom:N5',
      });

      expect(await app.service.undo(applied.undo), isTrue);
      expect(app.state(), state);
    });

    test('an import computed on an older catalogue is refused', () async {
      final String setId = await seedSet();
      final CustomImportPreview preview = previewCustomImport(
        app.repository.snapshot,
        CustomImportTarget.existing(setId),
        parseMarkerText('N5 #444444').lines,
      );
      await app.service.renameSet(setId, 'Box 2');
      await expectLater(
        app.service.applyImport(preview, useSharedColors: false),
        throwsA(
          isA<CustomMarkerOperationException>().having(
            (e) => e.failure,
            'failure',
            CustomMarkerFailure.catalogChanged,
          ),
        ),
      );
    });
  });

  group('review round 1', () {
    test('M1: ownership written half way (third key fails) is repaired on '
        'disk by the rollback', () async {
      await seedReferenced();
      final Map<String, Object?> before = app.state();
      app.store.failNextWriteTo =
          StoredAppSettingsRepository.keyChosenSeriesIds;
      await expectLater(
        app.service.deleteMarkers(<String>{_code}),
        throwsA(isA<FileSystemException>()),
      );
      await app.sync.idle;
      expect(app.state(), before);
      await app.restart();
      expect(app.state(), before);
    });

    test('M2: a journal that cannot be cleared after the last step is a '
        'committed operation, never rolled back', () async {
      await seedReferenced();
      app.store.failNextRemoveOf = CustomMarkerService.journalKey;
      await app.service.deleteMarkers(<String>{_code});
      final Map<String, Object?> deleted = app.state();
      // The next operation clears it first, and runs.
      await app.service.createSet('Next');
      expect(app.disk.containsKey(CustomMarkerService.journalKey), isFalse);
      expect(app.state()['owned'], deleted['owned']);
      expect(app.state()['wishlist'], deleted['wishlist']);

      // Killed with the journal still there: the start keeps the delete.
      await app.service.addMarker(
        app.repository.snapshot.sets.first.id,
        code: 'W1',
        hex: '101010',
      );
      final Map<String, Object?> committed = app.state();
      app.store.failNextRemoveOf = CustomMarkerService.journalKey;
      await app.service.deleteMarkers(<String>{'W1'});
      Map<String, Object?> kept(Map<String, Object?> state) =>
          <String, Object?>{...state}
            ..remove('pending')
            ..remove('files');
      final Map<String, Object?> afterDelete = app.state();
      expect(afterDelete, isNot(committed));
      await app.restart();
      // Not rolled back (only the photo kept for its Undo is let go).
      expect(kept(app.state()), kept(afterDelete));
    });

    test('M3: a journal that cannot be read at the start keeps the photos and '
        'blocks operations until it can', () async {
      await seedReferenced();
      final Map<String, Object?> before = app.state();
      final String photo = app.extras.photoNameOf(_id)!;
      app.store.killAfterWriteTo = StoredWishlistRepository.storageKey;
      await expectLater(
        app.service.deleteMarkers(<String>{_code}),
        throwsA(isA<FileSystemException>()),
      );
      app.store.dead = false;
      await app.restart(
        arm: (_Disk disk) =>
            disk.failNextReadOf = CustomMarkerService.journalKey,
      );
      // Not rolled back yet, and nothing swept.
      expect(app.disk.containsKey(CustomMarkerService.journalKey), isTrue);
      expect(app.photos.names, contains(photo));
      // The next operation rolls it back first.
      await app.service.createSet('Next');
      final Map<String, Object?> now = app.state();
      expect(now['owned'], before['owned']);
      expect(now['photos'], before['photos']);
      expect(now['wishlist'], before['wishlist']);
    });

    test('M3: a journal that cannot be parsed is set aside with its photos '
        'kept', () async {
      await seedReferenced();
      final String photo = app.extras.photoNameOf(_id)!;
      await app.service.deleteMarkers(<String>{_code});
      app.disk[CustomMarkerService.journalKey] = '{not json';
      await app.restart();
      expect(app.disk.containsKey(CustomMarkerService.journalKey), isFalse);
      expect(app.disk[CustomMarkerService.damagedJournalKey], '{not json');
      expect(app.photos.names, contains(photo));
      expect(app.extras.pendingPhotoDeletes, contains(photo));
      await app.service.createSet('Still works');
    });

    test('M4: a cleanup killed half way leaves the photo pending, never '
        'orphaned', () async {
      await seedReferenced();
      final String photo = app.extras.photoNameOf(_id)!;
      final CustomDeleteResult result = await app.service.deleteMarkers(
        <String>{_code},
      );
      // The file cannot go, and the app dies right after.
      app.photos.failDeletes = true;
      app.store.killAfterWriteTo =
          StoredMarkerExtrasRepository.pendingPhotoDeletesKey;
      try {
        await app.service.discard(result.undo);
      } on FileSystemException {
        // The kill.
      }
      app.store.dead = false;
      app.photos.failDeletes = false;
      expect(
        app.disk[StoredMarkerExtrasRepository.pendingPhotoDeletesKey],
        contains(photo),
      );
      await app.restart();
      expect(app.photos.names, isNot(contains(photo)));
      expect(app.extras.pendingPhotoDeletes, isEmpty);
    });

    test('M5: Undo of a colour is refused once the marker was ticked '
        'elsewhere', () async {
      final String setId = await app.service.createSet('Box');
      await app.service.addMarker(setId, code: 'N1', owned: false);
      final CustomUndo undo = (await app.service.setColor(
        'N1',
        '010203',
        CustomColorSource.typed,
      ))!;
      await app.service.setOwned('N1', true);
      expect(await app.service.undo(undo), isFalse);
      expect(app.repository.snapshot.markers['N1']!.hex, '010203');
      expect(app.settings.settings.extraMarkerIds, contains('custom:N1'));
    });

    test('M5: Undo of an import is refused once a new marker got a live '
        'reference', () async {
      final String setId = await seedSet();
      final CustomImportApplied applied = await app.service.applyImport(
        previewCustomImport(
          app.repository.snapshot,
          CustomImportTarget.existing(setId),
          parseMarkerText('N5 New one #444444').lines,
          ownNew: false,
        ),
        useSharedColors: false,
      );
      await app.settings.toggleFavorite('custom:N5');
      expect(await app.service.undo(applied.undo), isFalse);
      expect(app.repository.snapshot.markers.containsKey('N5'), isTrue);
    });

    test('M6: a wish taken off by a new colour is in the receipt: Undo gives '
        'it back', () async {
      final String setId = await app.service.createSet('Box');
      await app.service.addMarker(setId, code: 'N1');
      await app.wishlist.add('custom:N1');
      await app.sync.idle;
      final CustomUndo undo = (await app.service.setColor(
        'N1',
        '010203',
        CustomColorSource.typed,
      ))!;
      // Taken off by the operation itself, not later by the sync.
      expect(app.wishlist.ids, isNot(contains('custom:N1')));
      expect(app.settings.settings.extraMarkerIds, contains('custom:N1'));
      await app.sync.idle;
      expect(await app.service.undo(undo), isTrue);
      await app.sync.idle;
      expect(app.wishlist.ids, contains('custom:N1'));
      expect(app.settings.settings.extraMarkerIds, isEmpty);
      expect(app.repository.snapshot.markers['N1']!.ownPending, isTrue);
    });

    test('M6: a failing colour write gives the wish back', () async {
      final String setId = await app.service.createSet('Box');
      await app.service.addMarker(setId, code: 'N1');
      await app.wishlist.add('custom:N1');
      await app.sync.idle;
      final Map<String, Object?> before = app.state();
      app.store.failNextWriteTo = StoredWishlistRepository.storageKey;
      await expectLater(
        app.service.setColor('N1', '010203', CustomColorSource.typed),
        throwsA(isA<FileSystemException>()),
      );
      await app.sync.idle;
      expect(app.state(), before);
    });

    test('M7: a refill note saved while a delete runs is kept', () async {
      await seedReferenced();
      app.store.onWrite = (String key, Object value) {
        // Right before the notes step: another screen saves a note.
        if (key == CustomMarkerService.journalStepsKey && value == 6) {
          app.store.onWrite = null;
          unawaited(app.extras.setNote('ohuhu_oahu:R1', 'buy two'));
        }
      };
      await app.service.deleteMarkers(<String>{_code});
      await pumpEventQueue();
      expect(app.extras.notes, <String, String>{'ohuhu_oahu:R1': 'buy two'});
    });

    test('M7: a favourite changed while a delete runs is kept', () async {
      await seedReferenced();
      app.store.onWrite = (String key, Object value) {
        // Right before the favourites step: the user unstars R1.
        if (key == CustomMarkerService.journalStepsKey && value == 2) {
          app.store.onWrite = null;
          unawaited(app.settings.toggleFavorite('ohuhu_oahu:R1'));
        }
      };
      await app.service.deleteMarkers(<String>{_code});
      await pumpEventQueue();
      expect(app.settings.favorites, isEmpty);
    });

    test(
      'M8: setColor right after addMarker, without waiting, finds it',
      () async {
        final String setId = await app.service.createSet('Box');
        final Future<CustomMarker> added = app.service.addMarker(
          setId,
          code: 'Q1',
        );
        final Future<CustomUndo?> coloured = app.service.setColor(
          'Q1',
          'abcdef',
          CustomColorSource.typed,
        );
        await added;
        await coloured;
        expect(app.repository.snapshot.markers['Q1']!.hex, 'abcdef');
      },
    );

    test('M9: a page or a draft that cannot be read locks the code', () async {
      final String setId = await seedSet();
      final PageTryDraft fixture = await editablePageFixture();
      final String painted = await app.photos.save(sampleJpeg(5));
      await app.diary.save(
        ArtworkEntry(
          id: 'e2',
          title: 'Painted',
          date: DateTime(2026, 12, 2),
          photos: <String>[painted],
          paintedPhoto: painted,
          createdAtEpochMs: 2,
        ),
        editablePage: fixture,
      );
      expect(await app.service.canRenameCode('K2'), isTrue);
      app.pages.failReads = true;
      expect((await app.service.usageOf(<String>['K2'])).complete, isFalse);
      expect(await app.service.canRenameCode('K2'), isFalse);
      await expectLater(
        app.service.renameCode('K2', 'K3'),
        throwsA(
          isA<CustomMarkerOperationException>().having(
            (e) => e.failure,
            'failure',
            CustomMarkerFailure.codeLocked,
          ),
        ),
      );
      app.pages.failReads = false;
      app.draftUnreadable = true;
      expect(await app.service.canRenameCode('K2'), isFalse);
      app.draftUnreadable = false;
      expect(app.repository.snapshot.setById(setId)!.codes, contains('K2'));
    });

    test(
      'M9: the draft store fails closed on a draft it cannot read',
      () async {
        final Directory temp = await Directory.systemTemp.createTemp('draft');
        addTearDown(() => temp.delete(recursive: true));
        final Directory folder = Directory(
          '${temp.path}/${PageTryDraftStore.folderName}',
        )..createSync();
        File('${folder.path}/${PageTryDraftStore.fileName}')
            .writeAsBytesSync(<int>[1, 2, 3]);
        final PageTryDraftStore store = PageTryDraftStore(
          directory: () async => temp,
        );
        await expectLater(store.markerIdsInUse(), throwsA(anything));
      },
    );

    test('M10: removing a marker from its last set is refused, also when two '
        'removals race', () async {
      final String box = await seedSet();
      final String other = await app.service.createSet('Studio');
      await app.service.addToSet(other, _code);
      await expectLater(
        app.service.removeFromSet(box, <String>{'K2'}),
        throwsA(
          isA<CustomMarkerOperationException>().having(
            (e) => e.failure,
            'failure',
            CustomMarkerFailure.lastSet,
          ),
        ),
      );
      final Future<CustomDeleteResult> first = app.service.removeFromSet(
        box,
        <String>{_code},
      );
      final Future<CustomDeleteResult> second = app.service.removeFromSet(
        other,
        <String>{_code},
      );
      expect((await first).deletedCodes, isEmpty);
      await expectLater(second, throwsA(isA<CustomMarkerOperationException>()));
      expect(app.repository.snapshot.markers.containsKey(_code), isTrue);
      expect(app.settings.settings.extraMarkerIds, contains(_id));
    });

    test('a failing journal write changes nothing', () async {
      await seedReferenced();
      final Map<String, Object?> before = app.state();
      app.store.failNextWriteTo = CustomMarkerService.journalKey;
      await expectLater(
        app.service.deleteMarkers(<String>{_code}),
        throwsA(isA<FileSystemException>()),
      );
      expect(app.state(), before);
    });

    test('a rename that fails half way is rolled back, also after a '
        'restart', () async {
      await seedSet();
      final Map<String, Object?> before = app.state();
      app.store.failNextWriteTo = StoredAppSettingsRepository.keyExtraMarkerIds;
      await expectLater(
        app.service.renameCode(_code, 'NEW1'),
        throwsA(isA<FileSystemException>()),
      );
      expect(app.state(), before);
      await app.restart();
      expect(app.state(), before);
    });

    test(
      'an import killed half way is rolled back at the next start',
      () async {
        final String setId = await seedSet();
        final Map<String, Object?> before = app.state();
        app.store.killAfterWriteTo = StoredCustomMarkerRepository.key;
        await expectLater(
          app.service.applyImport(
            previewCustomImport(
              app.repository.snapshot,
              CustomImportTarget.existing(setId),
              parseMarkerText('N5 New one #444444\nK2 Grey #333333').lines,
            ),
            useSharedColors: false,
          ),
          throwsA(isA<FileSystemException>()),
        );
        app.store.dead = false;
        await app.restart();
        expect(app.state(), before);
      },
    );

    test('the journal of the largest delete: size and time', () async {
      await app.repository.save(largestCustomCatalog());
      final List<String> codes = app.repository.snapshot.markers.keys
          .take(customMaxMarkersPerSet)
          .toList();
      // Owned, so the delete has several steps and is journaled.
      await app.settings.addExtraMarkerIds(<String>{
        for (final String code in codes) customColorId(code),
      });
      int largest = 0;
      app.store.onWrite = (String key, Object value) {
        if (key == CustomMarkerService.journalKey && value is String) {
          if (value.length > largest) largest = value.length;
        }
      };
      final Stopwatch watch = Stopwatch()..start();
      await app.service.deleteMarkers(codes.toSet());
      watch.stop();
      // Recorded for spec §5.3 (desktop, in-memory store).
      // ignore: avoid_print
      print(
        'delete of ${codes.length} markers from the largest catalogue: '
        'journal $largest characters, ${watch.elapsedMilliseconds} ms',
      );
      expect(largest, greaterThan(0));
      expect(app.repository.snapshot.markers.length, customMaxMarkers - 500);
    });

    test('recovery waits while custom markers are off', () async {
      await seedReferenced();
      app.store.killAfterWriteTo = StoredWishlistRepository.storageKey;
      await expectLater(
        app.service.deleteMarkers(<String>{_code}),
        throwsA(isA<FileSystemException>()),
      );
      app.store.dead = false;
      MarkerBrand.debugOfferCustom = false;
      final Map<String, Object> disk = Map<String, Object>.of(app.disk);
      await app.restart();
      expect(
        app.disk[CustomMarkerService.journalKey],
        disk[CustomMarkerService.journalKey],
      );
      MarkerBrand.debugOfferCustom = true;
      await app.restart();
      expect(app.disk.containsKey(CustomMarkerService.journalKey), isFalse);
    });
  });

  test('the scope holds the repository, the service and the one wishlist '
      'sync, and passes them on', () async {
    final StoredCustomMarkerRepository repository =
        StoredCustomMarkerRepository(InMemoryKeyValueStore());
    final AppScope scope = AppScope.inMemory(
      markers: MarkerRepository(
        loadAsset: (String path) => File(path).readAsStringSync(),
      ),
      customMarkers: repository,
      child: const SizedBox(),
    );
    expect(scope.markers.customMarkers, same(repository));
    expect(scope.customMarkerRepository, same(repository));
    expect(scope.customMarkerService!.repository, same(repository));
    expect(scope.customMarkerService!.wishlistSync, same(scope.wishlistSync));
    final AppScope wrapped = scope.wrap(const SizedBox());
    expect(wrapped.customMarkerService, same(scope.customMarkerService));
    expect(wrapped.wishlistSync, same(scope.wishlistSync));
    await scope.wishlistSync!.dispose();

    // Without a stored repository there is no service, as before.
    final AppScope plain = AppScope.inMemory(
      markers: MarkerRepository(
        loadAsset: (String path) => File(path).readAsStringSync(),
      ),
      child: const SizedBox(),
    );
    expect(plain.customMarkerService, isNull);
    expect(plain.wishlistSync, isNotNull);
    await plain.wishlistSync!.dispose();
  });

  test('while custom markers are off, nothing writes them', () async {
    MarkerBrand.debugOfferCustom = false;
    final Map<String, Object> before = Map<String, Object>.of(app.disk);
    await expectLater(app.service.createSet('Box'), throwsA(isA<StateError>()));
    expect(app.disk, before);
    // Start-up recovery still runs (and finds nothing to do).
    await app.service.recover();
    expect(app.disk, before);
  });

  test('photos: detach keeps the file, attach puts it back', () async {
    await app.extras.setPhoto('ohuhu_oahu:R1', sampleJpeg(4));
    final String name = app.extras.photoNameOf('ohuhu_oahu:R1')!;
    expect(await app.extras.detachPhoto('ohuhu_oahu:R1'), name);
    expect(app.extras.photoNameOf('ohuhu_oahu:R1'), isNull);
    expect(app.photos.names, contains(name));
    // Another cleanup does not reap it while it is pending.
    await ArtworkPhotoReferences.of(app.photos).deleteUnused(<String>[name]);
    expect(app.photos.names, contains(name));
    // The pending list survives a restart.
    await app.restart();
    // recover() swept it: nothing referenced it.
    expect(app.photos.names, isNot(contains(name)));

    await app.extras.setPhoto('ohuhu_oahu:R1', sampleJpeg(6));
    final String second = app.extras.photoNameOf('ohuhu_oahu:R1')!;
    await app.extras.detachPhoto('ohuhu_oahu:R1');
    expect(app.extras.pendingPhotoDeletes, <String>{second});
    expect(
      await app.extras.attachExistingPhoto('ohuhu_oahu:R1', second),
      isTrue,
    );
    expect(app.extras.photoNameOf('ohuhu_oahu:R1'), second);
    expect(app.extras.pendingPhotoDeletes, isEmpty);
    // A marker that has another photo now is left alone.
    expect(
      await app.extras.attachExistingPhoto('ohuhu_oahu:R1', 'sw-other.jpg'),
      isFalse,
    );
  });
}
