import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/data/page_try_draft.dart';

import '../support/editable_page.dart';
import '../support/photo_fixture.dart';
import '../fixtures/backup/legacy_17_device.dart';
import 'fixtures.dart';

// Backups and custom markers: docs/ideas/custom-markers.md §5.7 (phase 5b).

const String _code = 'ZQX9';
const String _id = 'custom:ZQX9';

/// An in-memory store whose next write to a key can be made to fail once.
final class _FlakyStore implements KeyValueStore {
  final InMemoryKeyValueStore _inner = InMemoryKeyValueStore();

  /// The next write to each of these keys throws (once).
  final Set<String> failNextWriteTo = <String>{};
  Future<void> Function(String key)? beforeWrite;

  Future<void> _write(String key, Future<void> Function() write) async {
    await beforeWrite?.call(key);
    if (failNextWriteTo.remove(key)) {
      return Future<void>.error(const FileSystemException('write failed'));
    }
    return write();
  }

  @override
  Future<String?> getString(String key) => _inner.getString(key);
  @override
  Future<void> setString(String key, String value) =>
      _write(key, () => _inner.setString(key, value));
  @override
  Future<bool?> getBool(String key) => _inner.getBool(key);
  @override
  Future<void> setBool(String key, bool value) =>
      _write(key, () => _inner.setBool(key, value));
  @override
  Future<int?> getInt(String key) => _inner.getInt(key);
  @override
  Future<void> setInt(String key, int value) =>
      _write(key, () => _inner.setInt(key, value));
  @override
  Future<double?> getDouble(String key) => _inner.getDouble(key);
  @override
  Future<void> setDouble(String key, double value) =>
      _write(key, () => _inner.setDouble(key, value));
  @override
  Future<List<String>?> getStringList(String key) => _inner.getStringList(key);
  @override
  Future<void> setStringList(String key, List<String> value) =>
      _write(key, () => _inner.setStringList(key, value));
  @override
  Future<bool> containsKey(String key) => _inner.containsKey(key);
  @override
  Future<void> remove(String key) => _write(key, () => _inner.remove(key));
  @override
  Future<Set<String>> keys() => _inner.keys();
}

/// Every repository the backup reads, wired as `main.dart` wires them, over
/// an in-memory store. [restart] builds them again over the same store and
/// files: what was persisted.
final class _App {
  final _FlakyStore store = _FlakyStore();
  final InMemoryArtworkPhotoStore photos = InMemoryArtworkPhotoStore();
  final InMemoryArtworkPhotoStore pages = InMemoryArtworkPhotoStore();
  final InMemoryArtworkDiaryStorage diaryStorage =
      InMemoryArtworkDiaryStorage();
  final InMemoryArtworkDiaryStorage recipeStorage =
      InMemoryArtworkDiaryStorage();

  late StoredAppSettingsRepository settings;
  late StoredSavedPaletteRepository palettes;
  late StoredColorMatchHistoryRepository history;
  late StoredAiSettingsRepository ai;
  late StoredOwnColorRepository ownColors;
  late StoredWishlistRepository wishlist;
  late StoredDriedMarkerRepository dried;
  late StoredMarkerExtrasRepository extras;
  late StoredArtworkDiaryRepository diary;
  late StoredIdeaFavoritesRepository ideas;
  late StoredBlendRecipeRepository recipes;
  late StoredCustomMarkerRepository custom;
  late MarkerRepository markers;
  late WishlistOwnershipSync sync;
  late CustomMarkerService service;

  /// With [held], the recovery of the journal and the sync wait, as
  /// `main.dart` does while it is not certain which data is good.
  Future<_App> start({bool held = false}) async {
    settings = StoredAppSettingsRepository(store);
    palettes = StoredSavedPaletteRepository(store);
    history = StoredColorMatchHistoryRepository(store);
    ai = StoredAiSettingsRepository(store);
    ownColors = StoredOwnColorRepository(store);
    wishlist = StoredWishlistRepository(store);
    dried = StoredDriedMarkerRepository(store);
    extras = StoredMarkerExtrasRepository(store, dried: dried, photos: photos);
    diary = StoredArtworkDiaryRepository(
      store,
      photos: photos,
      storage: diaryStorage,
      editablePages: pages,
    );
    ideas = StoredIdeaFavoritesRepository(store);
    recipes = StoredBlendRecipeRepository(
      storage: recipeStorage,
      photos: photos,
    );
    custom = StoredCustomMarkerRepository(store);
    await Future.wait(<Future<void>>[
      settings.load(),
      palettes.load(),
      history.load(),
      ai.load(),
      ownColors.load(),
      wishlist.load(),
      dried.load(),
      extras.load(),
      diary.load(),
      ideas.load(),
      recipes.load(),
      custom.load(),
    ]);
    markers = MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    )..customMarkers = custom;
    sync = WishlistOwnershipSync(
      settings: settings,
      wishlist: wishlist,
      markers: markers,
    );
    service = CustomMarkerService(
      repository: custom,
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
      journalPending:
          held && await store.containsKey(CustomMarkerService.journalKey),
    );
    if (held) return this;
    await service.recover();
    sync.start();
    await sync.idle;
    return this;
  }

  /// The backup of this app, wired as the Settings page wires it.
  BackupService backup() => BackupService(
    appSettings: settings,
    savedPalettes: palettes,
    history: history,
    aiSettings: ai,
    ownColors: ownColors,
    wishlist: wishlist,
    dried: dried,
    artworkDiary: diary,
    ideaFavorites: ideas,
    recipes: recipes,
    markerExtras: extras,
    customService: service,
    wishlistSync: sync,
    restoreState: RestoreState(store),
  );

  /// The backup without anything of custom markers, as 1.7 built it.
  BackupService plainBackup() => BackupService(
    appSettings: settings,
    savedPalettes: palettes,
    history: history,
    aiSettings: ai,
    ownColors: ownColors,
    wishlist: wishlist,
    dried: dried,
    artworkDiary: diary,
    ideaFavorites: ideas,
    recipes: recipes,
    markerExtras: extras,
  );

  BackupArchiveService archive() =>
      BackupArchiveService(backup: backup(), photos: photos);

  /// The exported document, decoded.
  Map<String, dynamic> exported() =>
      jsonDecode(backup().exportJson()) as Map<String, dynamic>;

  /// What the user would see of every store a restore writes.
  Map<String, Object?> state() => <String, Object?>{
    'catalog': custom.snapshot.toJson(),
    'settings': settings.state.toJson(),
    'palettes': <String, Object?>{
      for (final MapEntry<String, List<SavedPalette>> e
          in palettes.exportByBrand().entries)
        e.key: <Object?>[for (final SavedPalette p in e.value) p.toJson()],
    },
    'history': <Object?>[for (final ColorMatchPick p in history.entries) p.id],
    'own': Map<String, String>.of(ownColors.colors),
    'wishlist': _sorted(wishlist.ids),
    'dried': _sorted(dried.ids),
    'runningOut': _sorted(extras.storedRunningOutIds),
    'notes': Map<String, String>.of(extras.notes),
    'photos': Map<String, String>.of(extras.photoNames),
    'diary': <Object?>[for (final ArtworkEntry e in diary.entries) e.toJson()],
    'recipes': <Object?>[for (final BlendRecipe r in recipes.recipes) r.id],
    'files': _sorted(photos.names),
  };

  Future<void> dispose() => sync.dispose();

  /// The app started again over what this one persisted.
  Future<_App> restart({bool held = false}) async {
    await sync.dispose();
    return start(held: held);
  }

  static List<String> _sorted(Iterable<String> ids) => ids.toList()..sort();
}

/// A custom catalogue section: [_code] coloured, `K2` without colour, in one
/// set "Box".
Map<String, dynamic> _section({
  List<Map<String, dynamic>>? markers,
  List<String> codes = const <String>[_code, 'K2'],
}) => <String, dynamic>{
  'version': 1,
  'sets': <Object?>[
    <String, dynamic>{
      'id': 's12345678',
      'name': 'Box',
      'createdAt': 1765900000000,
      'codes': codes,
    },
  ],
  'markers':
      markers ??
      <Object?>[
        <String, dynamic>{
          'uid': 'k2m9x0a1b2c3d',
          'code': 'K2',
          'name': 'Grey',
          'ownPending': true,
          'updatedAt': 1765900000000,
        },
        <String, dynamic>{
          'uid': 'z9y8x7w6v5u4t',
          'code': _code,
          'name': 'Zzyzx Fixture',
          'hex': '0a1b2c',
          'source': 'typed',
          'updatedAt': 1765900000000,
        },
      ],
};

const Map<String, dynamic> _emptySection = <String, dynamic>{
  'version': 1,
  'sets': <Object?>[],
  'markers': <Object?>[],
};

String _doc(Map<String, dynamic> body, {int? version = 2}) =>
    jsonEncode(<String, dynamic>{'version': ?version, ...body});

ColorMatchPick _customPick(
  String id,
  int at, {
  String code = _code,
  String hex = 'aabbcc',
}) => pick(
  id: id,
  brandId: customBrandId,
  matchedCode: code,
  sampledHex: hex,
  createdAtEpochMs: at,
);

/// An editable diary page whose only custom reference is [id], deep in its
/// undo history (an automatic `~` prefix included).
Future<PageTryDraft> _pageReferring(String id) async {
  final PageTryDraft base = await editablePageFixture();
  return PageTryDraft(
    base.snapshot,
    markers: base.markerAssignments,
    // A marker-only step: the zone painted now was once [id], chosen by the
    // automatic matching.
    undoMarkers: <PageTryMarkerStep>[
      ...base.undoMarkers,
      (zone: base.markerAssignments.keys.single, marker: '~$id'),
    ],
    redoMarkers: base.redoMarkers,
  );
}

ArtworkEntry _entry({
  String id = 'e1',
  List<String> markers = const <String>[],
  List<String> photos = const <String>[],
  String? painted,
}) => ArtworkEntry(
  id: id,
  title: 'Painting $id',
  date: DateTime(2026, 12, 1),
  markerIds: markers,
  photos: photos,
  paintedPhoto: painted,
  createdAtEpochMs: 1,
);

Matcher _refused<T extends Object>() => throwsA(isA<T>());

void main() {
  late _App app;

  setUp(() async {
    MarkerBrand.debugOfferCustom = true;
    app = await _App().start();
  });

  tearDown(() async {
    await app.dispose();
    MarkerBrand.debugOfferCustom = null;
  });

  /// A set "Box" with [_code] coloured (so owned) and `K2` without colour.
  Future<String> seedSet(_App on) async {
    final String setId = await on.service.createSet('Box');
    await on.service.addMarker(
      setId,
      code: _code,
      name: 'Zzyzx Fixture',
      hex: '#0A1B2C',
      source: CustomColorSource.typed,
    );
    await on.service.addMarker(setId, code: 'K2', name: 'Grey');
    await on.sync.idle;
    return setId;
  }

  group('the version written (§5.7.2)', () {
    test('with custom markers off the document is the one of 1.7', () async {
      MarkerBrand.debugOfferCustom = false;
      await app.settings.setFavorites(<String>{'ohuhu_oahu:R1'});
      await app.palettes.save(palette(id: 'o1'));
      final String document = app.backup().exportJson();
      expect(document, app.plainBackup().exportJson());
      final Map<String, dynamic> decoded =
          jsonDecode(document) as Map<String, dynamic>;
      expect(decoded['version'], 1);
      expect(decoded.containsKey('customMarkers'), isFalse);
    });

    test('nothing custom: version 1 with an empty section', () async {
      await app.palettes.save(palette(id: 'o1'));
      await app.wishlist.add('ohuhu_oahu:R5');
      final Map<String, dynamic> document = app.exported();
      expect(document['version'], 1);
      expect(document['customMarkers'], _emptySection);
    });

    final Map<String, Future<void> Function(_App)> triggers =
        <String, Future<void> Function(_App)>{
          'a set': (_App a) async {
            final String set = await a.service.createSet('Box');
            await a.service.addMarker(set, code: 'K2', name: 'Grey');
          },
          'the active brand': (_App a) =>
              a.settings.setBrand(MarkerBrand.custom),
          'a palette saved under custom markers': (_App a) => a.palettes.save(
            palette(
              id: 'c1',
              brandId: customBrandId,
              baseCode: _code,
              colorCodes: <String>[_code],
            ),
          ),
          'a mixed palette marker': (_App a) => a.palettes.save(
            palette(id: 'm1', colorCodes: <String>['R1', _id]),
          ),
          'the base of a palette': (_App a) => a.palettes.save(
            palette(id: 'b1', baseCode: _id, colorCodes: <String>['R1']),
          ),
          'a Match pick': (_App a) => a.history.record(_customPick('h1', 5)),
          'the ownership': (_App a) =>
              a.settings.setExtraMarkerIds(<String>{_id}),
          'a favourite': (_App a) => a.settings.setFavorites(<String>{_id}),
          'the wishlist': (_App a) => a.wishlist.add(_id),
          'the dried-out markers': (_App a) => a.dried.add(_id),
          'the running-out markers': (_App a) =>
              a.extras.restore(runningOut: <String>[_id]),
          'a refill note': (_App a) => a.extras.setNote(_id, 'soon'),
          'a swatch photo': (_App a) async {
            expect(await a.extras.setPhoto(_id, sampleJpeg(4)), isTrue);
          },
          'a diary entry': (_App a) =>
              a.diary.save(_entry(markers: <String>[_id])),
          'a blending recipe': (_App a) => a.recipes.save(
            BlendRecipe(
              id: 'r1',
              title: 'Mix',
              markerIds: const <String>[_id],
              createdAtEpochMs: 1,
            ),
          ),
        };
    for (final MapEntry<String, Future<void> Function(_App)> trigger
        in triggers.entries) {
      test('version 2 for ${trigger.key} alone', () async {
        await trigger.value(app);
        await app.sync.idle;
        final Map<String, dynamic> document = app.exported();
        expect(document['version'], 2);
        // The trigger is the only thing custom: the catalogue is empty unless
        // the trigger is a set.
        if (trigger.key != 'a set') {
          expect(document['customMarkers'], _emptySection);
        }
        // And this build reads back what it wrote.
        expect(app.backup().validateJson(jsonEncode(document)).version, 2);
      });
    }

    test('version 2 for a ZIP whose only custom reference is in the undo '
        'history of an editable diary page', () async {
      app.photos.put('paint.jpg', sampleJpeg(1));
      await app.diary.save(
        _entry(photos: <String>['paint.jpg'], painted: 'paint.jpg'),
        editablePage: await _pageReferring(_id),
      );
      // The clipboard copy carries no pages: version 1.
      expect(app.exported()['version'], 1);

      final Uint8List zip = await app.archive().exportArchive();
      final Archive archive = ZipDecoder().decodeBytes(zip);
      final Map<String, dynamic> document = jsonDecode(
        utf8.decode(archive.find('backup.json')!.content),
      ) as Map<String, dynamic>;
      expect(document['version'], 2);
      expect(archive.find('pages/paint.jpg'), isNotNull);

      final _App target = await _App().start();
      addTearDown(target.dispose);
      final BackupSummary summary = (await target.archive().inspectArchive(zip))
          .summary;
      expect(summary.version, 2);
      await target.archive().importArchive(zip);
      expect(await target.diary.editablePage('e1'), isNotNull);
    });

    test('a document without a version is a version 1 document', () async {
      final BackupSummary summary = app.backup().validateJson(
        _doc(<String, dynamic>{
          'wishlist': <String>['R5'],
        }, version: null),
      );
      expect(summary.version, 1);
      expect(summary.legacy, isTrue);
    });
  });

  group('the validation table (§5.7.3)', () {
    test('version 1 without the section keeps the custom markers', () async {
      await seedSet(app);
      final Map<String, Object?> catalog = app.custom.snapshot.toJson();
      final BackupSummary summary = await app.backup().importJson(
        _doc(<String, dynamic>{
          'wishlist': <String>['ohuhu_oahu:R5'],
        }, version: 1),
      );
      expect(summary.legacy, isTrue);
      expect(app.custom.snapshot.toJson(), catalog);
      expect(app.settings.settings.extraMarkerIds, contains(_id));
    });

    test('version 1 with an empty section clears them', () async {
      await seedSet(app);
      final BackupSummary summary = await app.backup().importJson(
        _doc(<String, dynamic>{'customMarkers': _emptySection}, version: 1),
      );
      expect(summary.legacy, isFalse);
      expect(app.custom.snapshot.isEmpty, isTrue);
    });

    final Map<String, Map<String, dynamic>> inconsistent =
        <String, Map<String, dynamic>>{
          'a non-empty section': <String, dynamic>{'customMarkers': _section()},
          'a custom id without the section': <String, dynamic>{
            'wishlist': <String>[_id],
          },
          'a custom id with an empty section': <String, dynamic>{
            'customMarkers': _emptySection,
            'driedMarkers': <String>[_id],
          },
          'the custom brand active': <String, dynamic>{
            'appSettings': <String, dynamic>{'brand': 'custom'},
          },
          'a custom palette bucket': <String, dynamic>{
            'savedPalettes': <String, dynamic>{'custom': <Object?>[]},
          },
          'a custom Match pick': <String, dynamic>{
            'colorMatchHistory': <Object?>[_customPick('h1', 1).toJson()],
          },
          'a custom id in a diary entry': <String, dynamic>{
            'artworkDiary': <Object?>[
              _entry(markers: <String>[_id]).toJson(),
            ],
          },
        };
    for (final MapEntry<String, Map<String, dynamic>> row
        in inconsistent.entries) {
      test('version 1 with ${row.key} is inconsistent', () async {
        await seedSet(app);
        final Map<String, Object?> before = app.state();
        await expectLater(
          app.backup().importJson(_doc(row.value, version: 1)),
          _refused<BackupInconsistentException>(),
        );
        expect(app.state(), before);
      });
    }

    test('version 2 replaces the catalogue', () async {
      await seedSet(app);
      final Map<String, dynamic> section = _section(
        markers: <Map<String, dynamic>>[
          <String, dynamic>{
            'uid': 'a1b2c3d4e5f6g',
            'code': 'NEW1',
            'name': 'New',
            'hex': 'ff0000',
            'source': 'chart',
            'updatedAt': 1,
          },
        ],
        codes: <String>['NEW1'],
      );
      final BackupSummary summary = await app.backup().importJson(
        _doc(<String, dynamic>{'customMarkers': section}),
      );
      expect(summary.customSets, 1);
      expect(summary.customMarkers, 1);
      expect(app.custom.snapshot.markers.keys, <String>['NEW1']);
    });

    test('version 2 with an explicit empty section clears them', () async {
      await seedSet(app);
      await app.backup().importJson(
        _doc(<String, dynamic>{'customMarkers': _emptySection}),
      );
      expect(app.custom.snapshot.isEmpty, isTrue);
    });

    final Map<String, Map<String, dynamic>> invalid =
        <String, Map<String, dynamic>>{
          'without the section': <String, dynamic>{
            'wishlist': <String>['ohuhu_oahu:R5'],
          },
          'with a null section': <String, dynamic>{'customMarkers': null},
          'with a section that is not an object': <String, dynamic>{
            'customMarkers': <Object?>[],
          },
          'with a section of another version': <String, dynamic>{
            'customMarkers': <String, dynamic>{..._emptySection, 'version': 2},
          },
          'with a bad hex': <String, dynamic>{
            'customMarkers': _section(
              markers: <Map<String, dynamic>>[
                <String, dynamic>{
                  'uid': 'z9y8x7w6v5u4t',
                  'code': _code,
                  'name': 'x',
                  'hex': 'zzzzzz',
                  'source': 'typed',
                  'updatedAt': 1,
                },
              ],
              codes: <String>[_code],
            ),
          },
          'with a pending marker that has a colour': <String, dynamic>{
            'customMarkers': _section(
              markers: <Map<String, dynamic>>[
                <String, dynamic>{
                  'uid': 'z9y8x7w6v5u4t',
                  'code': _code,
                  'name': 'x',
                  'hex': '0a1b2c',
                  'source': 'typed',
                  'ownPending': true,
                  'updatedAt': 1,
                },
              ],
              codes: <String>[_code],
            ),
          },
          'with a set naming a missing code': <String, dynamic>{
            'customMarkers': _section(codes: <String>[_code, 'K2', 'GONE']),
          },
          'with a malformed custom id': <String, dynamic>{
            'customMarkers': _section(),
            'wishlist': <String>['custom:zqx9'],
          },
          'with a custom id of a long code': <String, dynamic>{
            'customMarkers': _section(),
            'driedMarkers': <String>['custom:ABCDEFGHIJKLM'],
          },
          'with a spaced custom id': <String, dynamic>{
            'customMarkers': _section(),
            'runningOutMarkers': <String>['custom:A B'],
          },
          'with an unknown brand prefix': <String, dynamic>{
            'customMarkers': _section(),
            'wishlist': <String>['nobrand:R1'],
          },
          'with an unknown brand in a mixed palette': <String, dynamic>{
            'customMarkers': _section(),
            'savedPalettes': <String, dynamic>{
              'ohuhu_oahu': <Object?>[
                palette(colorCodes: <String>['R1', 'nobrand:X']).toJson(),
              ],
            },
          },
          'with an unknown brand in a diary entry': <String, dynamic>{
            'customMarkers': _section(),
            'artworkDiary': <Object?>[
              _entry(markers: <String>['nobrand:X']).toJson(),
            ],
          },
          'with a malformed custom code in a palette': <String, dynamic>{
            'customMarkers': _section(),
            'savedPalettes': <String, dynamic>{
              'custom': <Object?>[
                palette(
                  brandId: customBrandId,
                  baseCode: 'bad code',
                  colorCodes: <String>[_code],
                ).toJson(),
              ],
            },
          },
          'with a malformed custom Match pick': <String, dynamic>{
            'customMarkers': _section(),
            'colorMatchHistory': <Object?>[
              _customPick('h1', 1, code: 'a/b').toJson(),
            ],
          },
          'with a palette under another brand': <String, dynamic>{
            'customMarkers': _section(),
            'savedPalettes': <String, dynamic>{
              'ohuhu_oahu': <Object?>[palette(brandId: 'decotime').toJson()],
            },
          },
          'with a custom palette under a bundled brand': <String, dynamic>{
            'customMarkers': _section(),
            'savedPalettes': <String, dynamic>{
              'ohuhu_oahu': <Object?>[
                palette(
                  brandId: customBrandId,
                  baseCode: _code,
                  colorCodes: <String>[_code],
                ).toJson(),
              ],
            },
          },
          'with an own colour for a custom marker': <String, dynamic>{
            'customMarkers': _section(),
            'ownColors': <String, String>{_id: '123456'},
          },
        };
    for (final MapEntry<String, Map<String, dynamic>> row in invalid.entries) {
      test('version 2 ${row.key} is refused without writing', () async {
        await seedSet(app);
        await app.palettes.save(palette(id: 'mine'));
        final Map<String, Object?> before = app.state();
        await expectLater(
          app.backup().importJson(_doc(row.value)),
          _refused<BackupFormatException>(),
        );
        expect(app.state(), before);
      });
    }

    test('an own colour for a custom marker is refused in version 1 too', () {
      expect(
        () => app.backup().validateJson(
          _doc(<String, dynamic>{
            'ownColors': <String, String>{_id: '123456'},
          }, version: 1),
        ),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('version 1 keeps reading an unknown prefix as before', () {
      expect(
        app
            .backup()
            .validateJson(
              _doc(<String, dynamic>{
                'wishlist': <String>['nobrand:R1'],
              }, version: 1),
            )
            .version,
        1,
      );
    });

    test('a newer version is refused', () {
      expect(
        () => app.backup().validateJson(_doc(<String, dynamic>{}, version: 3)),
        throwsA(
          isA<BackupFormatException>().having(
            (BackupFormatException e) => e.message,
            'message',
            contains('unsupported backup version 3'),
          ),
        ),
      );
    });
  });

  group('references to markers the backup lacks', () {
    test('live ones are left out and counted; history keeps them', () async {
      const String gone = 'custom:GONE';
      final String document = _doc(<String, dynamic>{
        'customMarkers': _section(),
        'appSettings': <String, dynamic>{
          'brand': 'custom',
          // K2 has no colour: it cannot be owned.
          'extraMarkerIds': <String>[_id, 'custom:K2', gone, 'ohuhu_oahu:R1'],
          'favorites': <String>['custom:K2', gone],
        },
        'wishlist': <String>[gone, 'ohuhu_oahu:R5'],
        'driedMarkers': <String>[gone],
        'runningOutMarkers': <String>['custom:K2', gone],
        'refillNotes': <String, String>{gone: 'x', _id: 'kept'},
        'colorMatchHistory': <Object?>[
          _customPick('h1', 1, code: 'GONE').toJson(),
        ],
        'artworkDiary': <Object?>[
          _entry(markers: <String>[gone, _id]).toJson(),
        ],
      });
      final BackupSummary checked = app.backup().validateJson(document);
      final BackupSummary restored = await app.backup().importJson(document);
      // custom:K2 + GONE (ownership), GONE (favourites, wishlist, dried,
      // running out, notes).
      expect(checked.droppedReferences, 7);
      expect(restored.droppedReferences, 7);
      expect(app.settings.state.brand, MarkerBrand.custom);
      expect(app.settings.settings.extraMarkerIds, <String>{
        _id,
        'ohuhu_oahu:R1',
      });
      expect(app.settings.favorites, <String>{'custom:K2'});
      expect(app.wishlist.ids, <String>{'ohuhu_oahu:R5'});
      expect(app.dried.ids, isEmpty);
      expect(app.extras.storedRunningOutIds, <String>{'custom:K2'});
      expect(app.extras.notes, <String, String>{_id: 'kept'});
      expect(app.history.entries.single.matchedCode, 'GONE');
      expect(app.diary.entries.single.markerIds, <String>[gone, _id]);
    });
  });

  test(
    'palettes of every brand, custom ones and mixed ones, round trip',
    () async {
      await seedSet(app);
      await app.palettes.save(palette(id: 'o1'));
      await app.palettes.save(
        palette(id: 'd1', brandId: 'decotime', baseCode: '01'),
      );
      await app.palettes.save(
        palette(
          id: 'c1',
          brandId: customBrandId,
          baseCode: _code,
          colorCodes: <String>[_code, 'K2'],
        ),
      );
      await app.palettes.save(
        palette(id: 'm1', colorCodes: <String>['ohuhu_oahu:R1', _id]),
      );
      final String document = app.backup().exportJson();
      expect((jsonDecode(document) as Map<String, dynamic>)['version'], 2);

      final _App target = await _App().start();
      addTearDown(target.dispose);
      await target.backup().importJson(document);
      expect(target.palettes.palettesOf(MarkerBrand.custom).single.id, 'c1');
      expect(
        target.palettes.palettesOf(MarkerBrand.ohuhuOahu).map((p) => p.id),
        unorderedEquals(<String>['o1', 'm1']),
      );
      expect(target.palettes.palettesOf(MarkerBrand.decoTime).single.id, 'd1');
      expect(target.backup().exportJson(), document);
    },
  );

  group('a backup made before custom markers (§5.7.4)', () {
    Future<void> seedDevice() async {
      await seedSet(app);
      await app.settings.setFavorites(<String>{_id, 'ohuhu_oahu:R9'});
      await app.wishlist.add('custom:K2');
      await app.wishlist.add('ohuhu_oahu:R9');
      await app.dried.add(_id);
      await app.extras.restore(runningOut: <String>['custom:K2']);
      await app.extras.setNote('custom:K2', 'mine');
      expect(await app.extras.setPhoto(_id, sampleJpeg(7)), isTrue);
      await app.palettes.save(
        palette(
          id: 'mine',
          brandId: customBrandId,
          baseCode: _code,
          colorCodes: <String>[_code],
        ),
      );
      await app.palettes.save(
        palette(id: 'mixed', colorCodes: <String>['R1', _id]),
      );
      await app.palettes.save(palette(id: 'old-ohuhu', name: 'Old'));
      for (int i = 0; i < 10; i++) {
        await app.history.record(
          _customPick(
            'c$i',
            100 + i,
            code: i.isEven ? _code : 'K2',
            hex: 'aa00${i.toString().padLeft(2, '0')}',
          ),
        );
      }
      await app.diary.save(_entry(id: 'mine', markers: <String>[_id]));
      await app.sync.idle;
    }

    test('keeps every custom marker and what refers to it', () async {
      await seedDevice();
      final String photo = app.extras.photoNames[_id]!;
      final String document = _doc(<String, dynamic>{
        'appSettings': <String, dynamic>{
          'brand': 'decotime',
          'extraMarkerIds': <String>['ohuhu_oahu:R1'],
          'favorites': <String>['ohuhu_oahu:R2'],
        },
        'savedPalettes': <String, dynamic>{
          'ohuhu_oahu': <Object?>[palette(id: 'theirs').toJson()],
        },
        'colorMatchHistory': <Object?>[
          for (int i = 0; i < 50; i++)
            pick(
              id: 'i${i.toString().padLeft(2, '0')}',
              matchedCode: 'R$i',
              createdAtEpochMs: 1000 + i,
            ).toJson(),
        ],
        'wishlist': <String>['ohuhu_oahu:R5'],
        'driedMarkers': <String>['ohuhu_oahu:R6'],
        'runningOutMarkers': <String>['ohuhu_oahu:R7'],
        'refillNotes': <String, String>{'ohuhu_oahu:R7': 'theirs'},
        'swatchPhotos': <String, String>{},
        'artworkDiary': <Object?>[_entry(id: 'theirs').toJson()],
      }, version: 1);

      final BackupSummary checked = app.backup().validateJson(document);
      expect(checked.legacy, isTrue);
      await app.backup().importJson(document);

      expect(
        app.custom.snapshot.markers.keys,
        unorderedEquals(<String>['K2', _code]),
      );
      expect(app.settings.state.brand, MarkerBrand.decoTime);
      expect(app.settings.settings.extraMarkerIds, <String>{
        'ohuhu_oahu:R1',
        _id,
      });
      expect(app.settings.favorites, <String>{'ohuhu_oahu:R2', _id});
      expect(app.wishlist.ids, <String>{'ohuhu_oahu:R5', 'custom:K2'});
      expect(app.dried.ids, <String>{'ohuhu_oahu:R6', _id});
      expect(app.extras.storedRunningOutIds, <String>{
        'ohuhu_oahu:R7',
        'custom:K2',
      });
      expect(app.extras.notes, <String, String>{
        'custom:K2': 'mine',
        'ohuhu_oahu:R7': 'theirs',
      });
      expect(app.extras.photoNames, <String, String>{_id: photo});
      expect(await app.photos.read(photo), isNotNull);
      // The custom bucket stays; the other buckets (the mixed palette with
      // them) are the document's.
      expect(app.palettes.palettesOf(MarkerBrand.custom).single.id, 'mine');
      expect(
        app.palettes.palettesOf(MarkerBrand.ohuhuOahu).single.id,
        'theirs',
      );
      // 10 custom picks keep their place, the 40 newest imported fill up.
      final List<ColorMatchPick> picks = app.history.entries;
      expect(picks, hasLength(50));
      expect(picks.where((p) => p.brandId == customBrandId), hasLength(10));
      expect(
        picks.where((p) => p.brandId != customBrandId).map((p) => p.id).toSet(),
        <String>{for (int i = 10; i < 50; i++) 'i$i'},
      );
      final List<int> dates = picks.map((p) => p.createdAtEpochMs).toList();
      expect(dates, List<int>.of(dates)..sort((a, b) => b - a));
      // The diary is the document's.
      expect(app.diary.entries.single.id, 'theirs');
    });

    test('a pick cap: 60 custom picks keep the newest 50 only', () async {
      for (int i = 0; i < 60; i++) {
        await app.history.record(_customPick('c$i', i, hex: 'ab${i + 1000}'));
      }
      await app.backup().importJson(
        _doc(<String, dynamic>{
          'colorMatchHistory': <Object?>[pick(id: 'theirs').toJson()],
        }, version: 1),
      );
      expect(app.history.entries, hasLength(50));
      expect(
        app.history.entries.every((p) => p.brandId == customBrandId),
        true,
      );
    });
  });

  group('round trip', () {
    Future<void> seedEverything(_App on) async {
      await seedSet(on);
      await on.settings.setBrand(MarkerBrand.custom);
      await on.settings.setFavorites(<String>{_id, 'ohuhu_oahu:R1'});
      await on.wishlist.add('custom:K2');
      await on.dried.add('ohuhu_oahu:R3');
      await on.extras.setNote(_id, 'soon');
      expect(await on.extras.setPhoto(_id, sampleJpeg(9)), isTrue);
      await on.palettes.save(
        palette(
          id: 'c1',
          brandId: customBrandId,
          baseCode: _code,
          colorCodes: <String>[_code],
        ),
      );
      await on.history.record(_customPick('h1', 3));
      on.photos.put('paint.jpg', sampleJpeg(2));
      await on.diary.save(
        _entry(
          markers: <String>[_id],
          photos: <String>['paint.jpg'],
          painted: 'paint.jpg',
        ),
        editablePage: await _pageReferring(_id),
      );
      await on.sync.idle;
    }

    test('export, import, export is identical (JSON)', () async {
      await seedEverything(app);
      final String document = app.backup().exportJson();
      final _App target = await _App().start();
      addTearDown(target.dispose);
      await target.backup().importJson(document);
      await target.sync.idle;
      expect(target.backup().exportJson(), document);
    });

    test('a ZIP brings the sets, their photos and the pages back', () async {
      await seedEverything(app);
      final String photo = app.extras.photoNames[_id]!;
      final Uint8List zip = await app.archive().exportArchive();
      final Archive archive = ZipDecoder().decodeBytes(zip);
      expect(archive.find('photos/$photo'), isNotNull);

      final _App target = await _App().start();
      addTearDown(target.dispose);
      final BackupSummary summary = (await target.archive().inspectArchive(zip))
          .summary;
      expect(summary.version, 2);
      expect(summary.customSets, 1);
      expect(summary.customMarkers, 2);
      expect(summary.droppedReferences, 0);
      final report = await target.archive().importArchiveWithReport(zip);
      expect(report.omittedPhotos, 0);
      await target.sync.idle;

      expect(target.custom.snapshot.toJson(), app.custom.snapshot.toJson());
      expect(target.extras.photoNames, <String, String>{_id: photo});
      expect(await target.photos.read(photo), isNotNull);
      expect(await target.diary.editablePage('e1'), isNotNull);
      expect(target.backup().exportJson(), app.backup().exportJson());
    });
  });

  group('ZIP', () {
    Uint8List zipWith(String document, Map<String, Uint8List> pages) {
      final Archive archive = Archive()
        ..addFile(
          ArchiveFile.string(
            'manifest.json',
            jsonEncode(<String, Object>{
              'format': BackupArchiveService.formatId,
              'version': BackupArchiveService.formatVersion,
              'appVersion': '1.8.0',
              'photos': 1,
              'pages': pages.length,
            }),
          ),
        )
        ..addFile(ArchiveFile.string('backup.json', document))
        ..addFile(ArchiveFile.bytes('photos/paint.jpg', sampleJpeg(3)));
      for (final MapEntry<String, Uint8List> page in pages.entries) {
        archive.addFile(ArchiveFile.bytes('pages/${page.key}', page.value));
      }
      return ZipEncoder().encodeBytes(archive);
    }

    Future<Map<String, dynamic>> diaryWithPage() async => <String, dynamic>{
      'artworkDiary': <Object?>[
        _entry(photos: <String>['paint.jpg'], painted: 'paint.jpg').toJson(),
      ],
    };

    test('a version 1 document with a custom page is inconsistent', () async {
      await seedSet(app);
      final Map<String, Object?> before = app.state();
      final Uint8List zip = zipWith(
        _doc(await diaryWithPage(), version: 1),
        <String, Uint8List>{
          'paint.jpg': await (await _pageReferring(_id)).encode(forDiary: true),
        },
      );
      for (final Future<Object?> Function() attempt
          in <Future<Object?> Function()>[
            () => app.archive().inspectArchive(zip),
            () => app.archive().importArchive(zip),
          ]) {
        await expectLater(
          attempt(),
          throwsA(
            isA<BackupArchiveException>().having(
              (BackupArchiveException e) => e.reason,
              'reason',
              BackupArchiveReason.inconsistent,
            ),
          ),
        );
      }
      expect(app.state(), before);
    });

    test('a version 2 page naming an unknown brand is refused', () async {
      final Map<String, Object?> before = app.state();
      final Uint8List zip = zipWith(
        _doc(<String, dynamic>{
          ...await diaryWithPage(),
          'customMarkers': _section(),
        }),
        <String, Uint8List>{
          'paint.jpg': await (await _pageReferring('nobrand:X'))
              .encode(forDiary: true),
        },
      );
      await expectLater(
        app.archive().importArchive(zip),
        throwsA(
          isA<BackupArchiveException>().having(
            (BackupArchiveException e) => e.reason,
            'reason',
            BackupArchiveReason.unsupportedFormat,
          ),
        ),
      );
      expect(app.state(), before);
    });
  });

  group('custom markers switched off', () {
    test('a version 2 backup is refused and changes nothing', () async {
      MarkerBrand.debugOfferCustom = false;
      await app.palettes.save(palette(id: 'mine'));
      final Map<String, Object?> before = app.state();
      final String document = _doc(<String, dynamic>{
        'customMarkers': _section(),
        'appSettings': <String, dynamic>{'brand': 'custom'},
        'wishlist': <String>[_id],
      });
      await expectLater(
        app.backup().importJson(document),
        throwsA(
          isA<BackupFormatException>().having(
            (BackupFormatException e) => e.message,
            'message',
            contains('unsupported backup version 2'),
          ),
        ),
      );
      expect(app.state(), before);
      expect(app.settings.state.brand, isNot(MarkerBrand.custom));
      expect(app.custom.snapshot.isEmpty, isTrue);
    });

    test(
      'a version 1 document is read as before, its section ignored',
      () async {
        MarkerBrand.debugOfferCustom = false;
        final BackupSummary summary = await app.backup().importJson(
          _doc(<String, dynamic>{
            'customMarkers': _section(),
            'wishlist': <String>['R5'],
          }, version: 1),
        );
        expect(summary.legacy, isFalse);
        expect(app.custom.snapshot.isEmpty, isTrue);
        expect(app.wishlist.ids, <String>{'ohuhu_oahu:R5'});
      },
    );
  });

  test('restored custom markers end the notice of the damaged ones', () async {
    await app.store.setString(StoredCustomMarkerRepository.key, '{not json');
    await app.restart();
    expect(app.custom.damagedNotice, isTrue);
    await app.backup().importJson(
      _doc(<String, dynamic>{
        'appSettings': <String, dynamic>{'brand': 'decotime'},
      }, version: 1),
    );
    expect(app.custom.damagedNotice, isTrue);
    await app.backup().importJson(
      _doc(<String, dynamic>{'customMarkers': _section()}),
    );
    await app.restart();
    expect(app.custom.damagedNotice, isFalse);
  });

  group('a restore over a journal left by a killed operation', () {
    const String journal = CustomMarkerService.journalKey;

    /// The app opened with everything on hold, its journal half done.
    Future<String> killedDelete() async {
      await seedSet(app);
      await app.wishlist.add(_id);
      await app.extras.setNote(_id, 'mine');
      bool dead = false;
      app.store.beforeWrite = (String key) async {
        if (key == StoredMarkerExtrasRepository.notesKey) dead = true;
        if (dead) throw const FileSystemException('killed');
      };
      await expectLater(
        app.service.deleteMarkers(<String>{_code}),
        throwsA(isA<FileSystemException>()),
      );
      app.store.beforeWrite = null;
      await app.restart(held: true);
      return (await app.store.getString(journal))!;
    }

    final String replacement = _doc(<String, dynamic>{
      'customMarkers': _section(
        codes: <String>['K2'],
        markers: <Map<String, dynamic>>[
          <String, dynamic>{
            'uid': 'k2m9x0a1b2c3d',
            'code': 'K2',
            'name': 'Restored',
            'ownPending': true,
            'updatedAt': 1765900000000,
          },
        ],
      ),
      'appSettings': <String, dynamic>{'brand': 'decotime'},
    });

    test('never replays it on the restored markers', () async {
      await killedDelete();
      await app.backup().importJson(replacement);
      expect(await app.store.containsKey(journal), isFalse);
      final Map<String, Object?> restored = app.state();
      await app.service.recover();
      await app.service.createSet('Next');
      await app.restart();
      expect(app.custom.snapshot.markers.keys, <String>['K2']);
      expect(app.custom.snapshot.markers['K2']!.name, 'Restored');
      expect(app.state()['settings'], restored['settings']);
    });

    test('works when the journal cannot be rolled back', () async {
      await killedDelete();
      // Every rollback fails at the notes.
      app.store.beforeWrite = (String key) async {
        if (key == StoredMarkerExtrasRepository.notesKey &&
            !await RestoreState(app.store).isPending()) {
          throw const FileSystemException('read-only');
        }
      };
      await app.backup().importJson(replacement);
      expect(app.custom.snapshot.markers.keys, <String>['K2']);
      expect(await app.store.containsKey(journal), isFalse);
    });

    test('keeps it as it was when the restore fails', () async {
      final String left = await killedDelete();
      final Map<String, Object?> before = app.state();
      final int? steps = await app.store.getInt(
        CustomMarkerService.journalStepsKey,
      );
      app.store.failNextWriteTo.add(StoredAppSettingsRepository.keyBrand);
      await expectLater(
        app.backup().importJson(replacement),
        throwsA(isA<FileSystemException>()),
      );
      expect(app.state(), before);
      expect(await app.store.getString(journal), left);
      expect(
        await app.store.getInt(CustomMarkerService.journalStepsKey),
        steps,
      );
      // And it can still be rolled back.
      await app.service.recover();
      expect(app.custom.snapshot.markers.keys, contains(_code));
      expect(app.extras.notes[_id], 'mine');
      expect(await app.store.containsKey(journal), isFalse);
    });

    test('a second restore that fails does not bring it back', () async {
      await killedDelete();
      bool dead = false;
      app.store.beforeWrite = (String key) async {
        if (key == StoredAppSettingsRepository.keyBrand) dead = true;
        if (dead) throw const FileSystemException('killed');
      };
      await expectLater(
        app.backup().importJson(replacement),
        throwsA(isA<FileSystemException>()),
      );
      app.store.beforeWrite = null;
      // The markers of the first backup are in; the second one fails whole.
      await app.restart(held: true);
      expect(app.custom.snapshot.markers['K2']!.name, 'Restored');
      app.store.failNextWriteTo.add(StoredAppSettingsRepository.keyBrand);
      await expectLater(
        app.backup().importJson(replacement),
        throwsA(isA<FileSystemException>()),
      );
      await app.restart(held: true);
      final Map<String, Object?> restored = app.state();
      await app.restart();
      expect(app.state(), restored);
      expect(app.custom.snapshot.markers['K2']!.name, 'Restored');
    });

    test('a restore that keeps the custom markers keeps it too', () async {
      final String left = await killedDelete();
      await app.backup().importJson(
        _doc(<String, dynamic>{
          'appSettings': <String, dynamic>{'brand': 'decotime'},
        }, version: 1),
      );
      expect(await app.store.getString(journal), left);
      await app.service.recover();
      expect(app.custom.snapshot.markers.keys, contains(_code));
    });

    for (final (String moment, String key) in <(String, String)>[
      ('in the middle', StoredAppSettingsRepository.keyBrand),
      ('before the mark is cleared', RestoreState.key),
      ('before the journal is cleared', journal),
    ]) {
      test('killed $moment, the next start does not replay it', () async {
        final String left = await killedDelete();
        bool dead = false;
        app.store.beforeWrite = (String written) async {
          if (written == key && app.custom.snapshot.markers.length == 1) {
            dead = true;
          }
          if (dead) throw const FileSystemException('killed');
        };
        try {
          await app.backup().importJson(replacement);
        } on FileSystemException {
          // Killed.
        }
        expect(dead, isTrue);
        app.store.beforeWrite = null;
        expect(await app.store.getString(journal), left);
        await app.restart(held: true);
        final Map<String, Object?> restored = app.state();
        // "Continue", or nothing on hold: the journal is looked at.
        await app.restart();
        expect(app.state(), restored);
        expect(app.custom.snapshot.markers.keys, <String>['K2']);
        expect(app.custom.snapshot.markers['K2']!.name, 'Restored');
        expect(await app.store.containsKey(journal), isFalse);
        // Kept aside, and the next operations are not blocked.
        expect(
          await app.store.getString(CustomMarkerService.damagedJournalKey),
          left,
        );
        await app.service.createSet('Next');
      });
    }
  });

  group('the restore runs alone (§5.6, §5.7.5)', () {
    test(
      'marks JSON restore before the first live write and clears it on success',
      () async {
        const marker = 'restore_in_progress';
        final marksAtWrites = <bool>[];
        app.store.beforeWrite = (key) async {
          if (key == StoredAppSettingsRepository.keyBrand) {
            marksAtWrites.add(await app.store.getBool(marker) == true);
          }
        };
        await app.backup().importJson(
          _doc({
            'appSettings': {'brand': 'decotime'},
          }, version: 1),
        );
        expect(marksAtWrites, [true]);
        expect(await app.store.containsKey(marker), isFalse);
      },
    );

    test('a failed rollback leaves the restore mark on disk', () async {
      final state = RestoreState(app.store);
      app.store.beforeWrite = (key) async {
        if (key == StoredColorMatchHistoryRepository.key) {
          expect(await state.isPending(), isTrue);
          throw const FileSystemException('cannot write match history');
        }
      };
      await expectLater(
        app.backup().importJson(
          _doc({
            'appSettings': {'brand': 'decotime'},
            'colorMatchHistory': [pick(id: 'theirs').toJson()],
          }, version: 1),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(await RestoreState(app.store).isPending(), isTrue);
      app.store.beforeWrite = null;
      await app.restart();
      expect(await RestoreState(app.store).isPending(), isTrue);
    });
    test('an operation asked during a restore waits for it', () async {
      final String document = _doc(<String, dynamic>{
        'customMarkers': _section(),
      });
      final Future<BackupSummary> restore = app.backup().importJson(document);
      final Future<String> later = app.service.createSet('Later');
      await restore;
      await later;
      expect(app.custom.snapshot.sets.map((s) => s.name), <String>[
        'Box',
        'Later',
      ]);
    });

    test('a restore asked during an operation waits for it', () async {
      final Completer<void> gate = Completer<void>();
      // An operation in the queue, held until the gate opens, and another
      // one behind it: the restore comes after both and replaces their work.
      final Future<void> running = app.service.exclusive(() => gate.future);
      final Future<String> earlier = app.service.createSet('Earlier');
      bool restored = false;
      final Future<void> restore = app
          .backup()
          .importJson(_doc(<String, dynamic>{'customMarkers': _section()}))
          .then((_) => restored = true);
      await pumpEventQueue();
      expect(restored, isFalse);
      gate.complete();
      await running;
      expect(await earlier, isNotEmpty);
      await restore;
      expect(app.custom.snapshot.sets.map((s) => s.name), <String>['Box']);
    });

    test('a ZIP restore runs alone too', () async {
      await seedSet(app);
      final Uint8List zip = await app.archive().exportArchive();
      final _App target = await _App().start();
      addTearDown(target.dispose);
      final BackupArchiveService archive = target.archive();
      final Future<void> restore = archive.importInspected(
        await archive.inspectArchive(zip),
      );
      final Future<String> later = target.service.createSet('Later');
      await restore;
      await later;
      expect(target.custom.snapshot.sets.map((s) => s.name), <String>[
        'Box',
        'Later',
      ]);
    });

    test('restored ownership never takes restored wishes away', () async {
      // A wish the sync already watches: owning it would take it away.
      await app.wishlist.add('ohuhu_oahu:R5');
      await app.sync.idle;
      await app.backup().importJson(
        _doc(<String, dynamic>{
          'customMarkers': _section(),
          'appSettings': <String, dynamic>{
            'extraMarkerIds': <String>['ohuhu_oahu:R5', _id],
          },
          'wishlist': <String>['ohuhu_oahu:R5', _id],
        }),
      );
      await app.sync.idle;
      expect(app.wishlist.ids, <String>{'ohuhu_oahu:R5', _id});
      expect(app.sync.suppressed, isFalse);
    });
  });

  group('review round 1', () {
    /// A device that restored a backup of an older build with what this
    /// build never writes: a palette in another brand's list, ids of an
    /// unknown brand in a mixed palette and in an editable page.
    Future<void> seedOddLegacy(_App on) async {
      await on.backup().importJson(
        _doc(<String, dynamic>{
          'savedPalettes': <String, dynamic>{
            'ohuhu_oahu': <Object?>[
              palette(
                id: 'deco-in-ohuhu',
                brandId: 'decotime',
                baseCode: '01',
                colorCodes: <String>['01', '02'],
                createdAtEpochMs: 5,
              ).toJson(),
              palette(
                id: 'mixed',
                colorCodes: <String>['R1', 'nobrand:X'],
                createdAtEpochMs: 4,
              ).toJson(),
            ],
            'decotime': <Object?>[
              palette(
                id: 'deco',
                brandId: 'decotime',
                baseCode: '03',
                colorCodes: <String>['03'],
                createdAtEpochMs: 6,
              ).toJson(),
            ],
          },
        }, version: 1),
      );
      on.photos.put('paint.jpg', sampleJpeg(5));
      final PageTryDraft base = await editablePageFixture();
      await on.diary.save(
        _entry(photos: <String>['paint.jpg'], painted: 'paint.jpg'),
        editablePage: PageTryDraft(
          base.snapshot,
          markers: <int, String>{
            base.markerAssignments.keys.single: '~nobrand:Q',
          },
          undoMarkers: base.undoMarkers,
          redoMarkers: base.redoMarkers,
        ),
      );
    }

    test('MUST-1 a device restored from an older build still makes a '
        'backup a fresh device restores (JSON and ZIP)', () async {
      await seedOddLegacy(app);
      await seedSet(app);

      final String document = app.backup().exportJson();
      expect((jsonDecode(document) as Map<String, dynamic>)['version'], 2);
      final _App json = await _App().start();
      addTearDown(json.dispose);
      await json.backup().importJson(document);
      expect(
        json.palettes.palettesOf(MarkerBrand.decoTime).map((p) => p.id),
        <String>['deco', 'deco-in-ohuhu'],
      );
      expect(
        json.palettes.palettesOf(MarkerBrand.ohuhuOahu).single.colorCodes,
        <String>['R1', 'ohuhu_oahu:X'],
      );
      expect(json.custom.snapshot.markers.keys, contains(_code));

      final Uint8List zip = await app.archive().exportArchive();
      final _App fresh = await _App().start();
      addTearDown(fresh.dispose);
      await fresh.archive().inspectArchive(zip);
      await fresh.archive().importArchive(zip);
      final PageTryDraft? page = await fresh.diary.editablePage('e1');
      expect(page!.markerAssignments.values.single, '~ohuhu_oahu:Q');
    });

    test('MUST-1 a palette that would be lost by moving it stops the '
        'export', () async {
      await app.backup().importJson(
        _doc(<String, dynamic>{
          'savedPalettes': <String, dynamic>{
            'ohuhu_oahu': <Object?>[
              palette(id: 'same', brandId: 'decotime', name: 'A').toJson(),
            ],
            'decotime': <Object?>[
              palette(id: 'same', brandId: 'decotime', name: 'B').toJson(),
            ],
          },
        }, version: 1),
      );
      await seedSet(app);
      expect(
        () => app.backup().exportJson(),
        throwsA(isA<BackupExportException>()),
      );
      await expectLater(
        app.archive().exportArchive(),
        throwsA(isA<BackupExportException>()),
      );
    });

    /// [seedSet] with every live reference to both markers and a photo.
    Future<String> seedLive(_App on) async {
      await seedSet(on);
      await on.settings.setFavorites(<String>{
        _id,
        'custom:K2',
        'ohuhu_oahu:R1',
      });
      await on.wishlist.add('custom:K2');
      await on.wishlist.add('ohuhu_oahu:R5');
      await on.dried.add(_id);
      await on.extras.restore(runningOut: <String>['custom:K2']);
      await on.extras.setNote('custom:K2', 'mine');
      await on.extras.setNote('ohuhu_oahu:R1', 'theirs');
      expect(await on.extras.setPhoto(_id, sampleJpeg(7)), isTrue);
      await on.sync.idle;
      return on.extras.photoNames[_id]!;
    }

    test('MUST-2 an explicit empty section clears every live reference '
        'too', () async {
      final String photo = await seedLive(app);
      final String document = _doc(<String, dynamic>{
        'customMarkers': _emptySection,
      }, version: 1);
      // ownership 1, favourites 2, wishlist 1, dried 1, running out 1,
      // notes 1, photos 1.
      expect(app.backup().validateJson(document).droppedReferences, 8);
      final BackupSummary summary = await app.backup().importJson(document);
      expect(summary.droppedReferences, 8);
      await app.sync.idle;
      expect(app.custom.snapshot.isEmpty, isTrue);
      expect(app.settings.settings.extraMarkerIds, isEmpty);
      expect(app.settings.favorites, <String>{'ohuhu_oahu:R1'});
      expect(app.wishlist.ids, <String>{'ohuhu_oahu:R5'});
      expect(app.dried.ids, isEmpty);
      expect(app.extras.storedRunningOutIds, isEmpty);
      expect(app.extras.notes, <String, String>{'ohuhu_oahu:R1': 'theirs'});
      expect(app.extras.photoNames, isEmpty);
      expect(await app.photos.read(photo), isNull);
    });

    test(
      'MUST-2 a version 2 replacement keeps what its catalogue holds',
      () async {
        await seedLive(app);
        final BackupSummary summary = await app.backup().importJson(
          _doc(<String, dynamic>{
            'customMarkers': _section(
              markers: <Map<String, dynamic>>[
                <String, dynamic>{
                  'uid': 'z9y8x7w6v5u4t',
                  'code': _code,
                  'name': 'Zzyzx Fixture',
                  'hex': '0a1b2c',
                  'source': 'typed',
                  'updatedAt': 1,
                },
              ],
              codes: <String>[_code],
            ),
            // The wishlist travels: it is the document's, not reconciled.
            'wishlist': <String>['ohuhu_oahu:R6'],
          }),
        );
        // K2: favourite, running out, note.
        expect(summary.droppedReferences, 3);
        expect(app.settings.settings.extraMarkerIds, <String>{_id});
        expect(app.settings.favorites, <String>{_id, 'ohuhu_oahu:R1'});
        expect(app.wishlist.ids, <String>{'ohuhu_oahu:R6'});
        expect(app.dried.ids, <String>{_id});
        expect(app.extras.storedRunningOutIds, isEmpty);
        expect(app.extras.photoNames.keys, <String>[_id]);
      },
    );

    final Map<String, Map<String, dynamic>> tilde =
        <String, Map<String, dynamic>>{
          'wishlist': <String, dynamic>{
            'wishlist': <String>['~$_id'],
          },
          'ownership': <String, dynamic>{
            'appSettings': <String, dynamic>{
              'extraMarkerIds': <String>['~$_id'],
            },
          },
          'own colours': <String, dynamic>{
            'ownColors': <String, String>{'~$_id': '123456'},
          },
          'a diary entry': <String, dynamic>{
            'artworkDiary': <Object?>[
              _entry(markers: <String>['~$_id']).toJson(),
            ],
          },
        };
    for (final MapEntry<String, Map<String, dynamic>> row in tilde.entries) {
      for (final int version in const <int>[1, 2]) {
        test('MUST-3 "~custom:" in ${row.key} (v$version) never becomes '
            'Ohuhu', () async {
          await seedSet(app);
          final Map<String, Object?> before = app.state();
          await expectLater(
            app.backup().importJson(
              _doc(<String, dynamic>{
                if (version == 2) 'customMarkers': _section(),
                ...row.value,
              }, version: version),
            ),
            throwsA(isA<BackupFormatException>()),
          );
          expect(app.state(), before);
        });
      }
    }

    test('MUST-3 a doubly prefixed page assignment is refused', () async {
      app.photos.put('paint.jpg', sampleJpeg(5));
      final PageTryDraft page = await _pageReferring('~$_id');
      final Archive archive = Archive()
        ..addFile(
          ArchiveFile.string(
            'manifest.json',
            jsonEncode(<String, Object>{
              'format': BackupArchiveService.formatId,
              'version': BackupArchiveService.formatVersion,
              'appVersion': '1.8.0',
              'photos': 1,
              'pages': 1,
            }),
          ),
        )
        ..addFile(
          ArchiveFile.string(
            'backup.json',
            _doc(<String, dynamic>{
              'customMarkers': _section(),
              'artworkDiary': <Object?>[
                _entry(
                  photos: <String>['paint.jpg'],
                  painted: 'paint.jpg',
                ).toJson(),
              ],
            }),
          ),
        )
        ..addFile(ArchiveFile.bytes('photos/paint.jpg', sampleJpeg(3)))
        ..addFile(
          ArchiveFile.bytes(
            'pages/paint.jpg',
            await page.encode(forDiary: true),
          ),
        );
      final Uint8List zip = ZipEncoder().encodeBytes(archive);
      await expectLater(
        app.archive().inspectArchive(zip),
        throwsA(isA<BackupArchiveException>()),
      );
    });

    final Map<String, String> failures = <String, String>{
      'the settings, right after the catalogue':
          StoredAppSettingsRepository.keyBrand,
      'a later store (Match history)': StoredColorMatchHistoryRepository.key,
      'the wishlist': StoredWishlistRepository.storageKey,
    };
    for (final MapEntry<String, String> failure in failures.entries) {
      test('MUST-4 a write failing at ${failure.key} puts every store '
          'back, the catalogue included, in memory and on disk', () async {
        await seedLive(app);
        await app.palettes.save(palette(id: 'mine'));
        await app.history.record(pick(id: 'mine'));
        final Map<String, Object?> before = app.state();
        app.store.failNextWriteTo.add(failure.value);
        await expectLater(
          app.backup().importJson(
            _doc(<String, dynamic>{
              'customMarkers': _section(
                markers: <Map<String, dynamic>>[
                  <String, dynamic>{
                    'uid': 'a1b2c3d4e5f6g',
                    'code': 'NEW1',
                    'name': 'New',
                    'hex': 'ff0000',
                    'source': 'chart',
                    'updatedAt': 1,
                  },
                ],
                codes: <String>['NEW1'],
              ),
              'appSettings': <String, dynamic>{
                'brand': 'decotime',
                'extraMarkerIds': <String>['custom:NEW1'],
              },
              'savedPalettes': <String, dynamic>{
                'ohuhu_oahu': <Object?>[palette(id: 'theirs').toJson()],
              },
              'colorMatchHistory': <Object?>[pick(id: 'theirs').toJson()],
              'wishlist': <String>['ohuhu_oahu:R9'],
            }),
          ),
          throwsA(anything),
        );
        expect(app.state(), before);
        expect(await RestoreState(app.store).isPending(), isFalse);
        await app.restart();
        expect(app.state(), before);
      });
    }

    group('MUST-5 an unreadable editable page is refused before the '
        'question', () {
      for (final bool on in const <bool>[true, false]) {
        test(on ? 'custom markers on' : 'custom markers off', () async {
          MarkerBrand.debugOfferCustom = on;
          final Uint8List valid = await (await editablePageFixture()).encode(
            forDiary: true,
          );
          for (final Uint8List damaged in <Uint8List>[
            Uint8List.fromList(<int>[1, 2, 3]),
            Uint8List.fromList(valid)..[3] = 0x34,
            Uint8List.fromList(valid)..[8] ^= 1,
            // Readable metadata, a cut snapshot.
            Uint8List.sublistView(valid, 0, valid.length - 16),
          ]) {
            final Archive archive = Archive()
              ..addFile(
                ArchiveFile.string(
                  'manifest.json',
                  jsonEncode(<String, Object>{
                    'format': BackupArchiveService.formatId,
                    'version': BackupArchiveService.formatVersion,
                    'appVersion': '1.8.0',
                    'photos': 1,
                    'pages': 1,
                  }),
                ),
              )
              ..addFile(
                ArchiveFile.string(
                  'backup.json',
                  _doc(<String, dynamic>{
                    'artworkDiary': <Object?>[
                      _entry(
                        photos: <String>['paint.jpg'],
                        painted: 'paint.jpg',
                      ).toJson(),
                    ],
                  }, version: 1),
                ),
              )
              ..addFile(ArchiveFile.bytes('photos/paint.jpg', sampleJpeg(3)))
              ..addFile(ArchiveFile.bytes('pages/paint.jpg', damaged));
            final Uint8List zip = ZipEncoder().encodeBytes(archive);
            for (final Future<Object?> Function() attempt
                in <Future<Object?> Function()>[
                  () => app.archive().inspectArchive(zip),
                  () => app.archive().importArchive(zip),
                ]) {
              await expectLater(
                attempt(),
                throwsA(
                  isA<BackupArchiveException>().having(
                    (BackupArchiveException e) => e.reason,
                    'reason',
                    BackupArchiveReason.unsupportedFormat,
                  ),
                ),
              );
            }
          }
          expect(app.diary.entries, isEmpty);
        });
      }
    });

    test('SHOULD-1 a restore of ownership alone never takes a watched wish '
        'away, and the sync resumes after it', () async {
      await app.wishlist.add('decotime:01');
      await app.wishlist.add('decotime:02');
      await app.sync.idle;
      await app.backup().importJson(
        _doc(<String, dynamic>{
          'customMarkers': _emptySection,
          'appSettings': <String, dynamic>{
            'extraMarkerIds': <String>['decotime:01'],
          },
        }),
      );
      await app.sync.idle;
      expect(app.wishlist.ids, contains('decotime:01'));
      // An ordinary change after it is applied again.
      await app.settings.setExtraMarkerIds(<String>{
        'decotime:01',
        'decotime:02',
      });
      await app.sync.idle;
      expect(app.wishlist.ids, <String>{'decotime:01'});
    });

    test('SHOULD-2 ids are checked before duplicate entries collapse and '
        'before a recipe is cut', () async {
      final Map<String, Object?> before = app.state();
      for (final Map<String, dynamic> body in <Map<String, dynamic>>[
        <String, dynamic>{
          'artworkDiary': <Object?>[
            _entry(markers: <String>['nobrand:X']).toJson(),
            _entry().toJson(),
          ],
        },
        <String, dynamic>{
          'blendRecipes': <Object?>[
            BlendRecipe(id: 'r1', title: 'Long', createdAtEpochMs: 1).toJson()
              ..['markers'] = <String>[
                for (int i = 0; i < 30; i++)
                  i == 28 ? 'nobrand:X' : 'ohuhu_oahu:R$i',
              ],
          ],
        },
      ]) {
        await expectLater(
          app.backup().importJson(
            _doc(<String, dynamic>{'customMarkers': _section(), ...body}),
          ),
          throwsA(isA<BackupFormatException>()),
        );
      }
      await expectLater(
        app.backup().importJson(
          _doc(<String, dynamic>{
            'artworkDiary': <Object?>[
              _entry(markers: <String>[_id]).toJson(),
              _entry().toJson(),
            ],
          }, version: 1),
        ),
        throwsA(isA<BackupInconsistentException>()),
      );
      expect(app.state(), before);
    });

    test('SHOULD-3 an incoming photo never overwrites a kept custom '
        'swatch photo', () async {
      await seedSet(app);
      final Uint8List mine = sampleJpeg(11);
      app.photos.put('sw-keep.jpg', mine);
      await app.extras.restore(photos: <String, String>{_id: 'sw-keep.jpg'});
      final Archive archive = Archive()
        ..addFile(
          ArchiveFile.string(
            'manifest.json',
            jsonEncode(<String, Object>{
              'format': BackupArchiveService.formatId,
              'version': 1,
              'appVersion': '1.7.5',
              'photos': 1,
            }),
          ),
        )
        ..addFile(
          ArchiveFile.string(
            'backup.json',
            _doc(<String, dynamic>{
              'artworkDiary': <Object?>[
                _entry(photos: <String>['sw-keep.jpg']).toJson(),
              ],
            }, version: 1),
          ),
        )
        ..addFile(ArchiveFile.bytes('photos/sw-keep.jpg', sampleJpeg(22)));
      await app.archive().importArchive(ZipEncoder().encodeBytes(archive));

      expect(app.extras.photoNames, <String, String>{_id: 'sw-keep.jpg'});
      expect(await app.photos.read('sw-keep.jpg'), mine);
      final String renamed = app.diary.entries.single.photos.single;
      expect(renamed, isNot('sw-keep.jpg'));
      expect(await app.photos.read(renamed), isNotNull);
      expect(await app.photos.read(renamed), isNot(mine));
    });

    test('a kept photo with a very long name is renamed too', () async {
      for (final String name in <String>[
        'a.${'b' * 124}',
        '${'c' * 123}.jpg',
      ]) {
        // While something is uncertain every file on the device is kept.
        ArtworkPhotoReferences.of(app.photos).cleanupSuspended = true;
        final Uint8List mine = sampleJpeg(11);
        app.photos.put(name, mine);
        final Archive archive = Archive()
          ..addFile(
            ArchiveFile.string(
              'manifest.json',
              jsonEncode(<String, Object>{
                'format': BackupArchiveService.formatId,
                'version': 1,
                'photos': 1,
              }),
            ),
          )
          ..addFile(
            ArchiveFile.string(
              'backup.json',
              _doc(<String, dynamic>{
                'artworkDiary': <Object?>[
                  _entry(photos: <String>[name]).toJson(),
                ],
              }, version: 1),
            ),
          )
          ..addFile(ArchiveFile.bytes('photos/$name', sampleJpeg(22)));
        await app.archive().importArchive(ZipEncoder().encodeBytes(archive));
        expect(await app.photos.read(name), mine);
        final String renamed = app.diary.entries.single.photos.single;
        expect(renamed, isNot(name));
        expect(await app.photos.read(renamed), isNotNull);
        await app.dispose();
        app = await _App().start();
      }
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('SHOULD-4 a version 1 section that is null is refused', () async {
      await seedSet(app);
      expect(
        () => app.backup().validateJson(
          _doc(<String, dynamic>{'customMarkers': null}, version: 1),
        ),
        throwsA(isA<BackupFormatException>()),
      );
    });

    group('SHOULD-6 the frozen 1.7.5 backup', () {
      final String frozen = File('test/fixtures/backup/backup_1_7_5.json')
          .readAsStringSync();

      test('custom markers off: this build writes it byte for byte', () async {
        MarkerBrand.debugOfferCustom = false;
        final Harness device = await legacyDevice();
        expect(device.backup().exportJson(pretty: true), frozen);
      });

      test('custom markers on, nothing custom: the same data, version 1 and '
          'an empty section', () async {
        final Harness device = await legacyDevice();
        final Map<String, dynamic> now =
            jsonDecode(device.backup().exportJson()) as Map<String, dynamic>;
        expect(now.remove('customMarkers'), _emptySection);
        expect(now, jsonDecode(frozen));
      });

      test('restored over custom sets, they stay', () async {
        await seedSet(app);
        final Map<String, Object?> catalog = app.custom.snapshot.toJson();
        final BackupSummary summary = await app.backup().importJson(frozen);
        expect(summary.legacy, isTrue);
        expect(app.custom.snapshot.toJson(), catalog);
        expect(app.settings.settings.extraMarkerIds, contains(_id));
        expect(app.settings.state.brand, MarkerBrand.decoTime);
        expect(app.diary.entries.single.title, 'Lighthouse');
      });
    });

    test('SHOULD-6 a ZIP round trip keeps page history and photo bytes, '
        'entry by entry', () async {
      await seedSet(app);
      expect(await app.extras.setPhoto(_id, sampleJpeg(9)), isTrue);
      app.photos.put('paint.jpg', sampleJpeg(2));
      final PageTryDraft page = await _pageReferring(_id);
      await app.diary.save(
        _entry(
          markers: <String>[_id],
          photos: <String>['paint.jpg'],
          painted: 'paint.jpg',
        ),
        editablePage: page,
      );
      final Uint8List zip = await app.archive().exportArchive();
      final Map<String, List<int>> entries = <String, List<int>>{
        for (final ArchiveFile f in ZipDecoder().decodeBytes(zip).files)
          f.name: f.content,
      };

      final _App target = await _App().start();
      addTearDown(target.dispose);
      await target.archive().importArchive(zip);
      final PageTryDraft restored = (await target.diary.editablePage('e1'))!;
      expect(restored.markerAssignments, page.markerAssignments);
      expect(restored.undoMarkers, page.undoMarkers);
      expect(restored.redoMarkers, page.redoMarkers);
      for (final String name in target.photos.names) {
        expect(
          await target.photos.read(name),
          entries['photos/$name'],
          reason: name,
        );
      }

      final Map<String, List<int>> again = <String, List<int>>{
        for (final ArchiveFile f
            in ZipDecoder()
                .decodeBytes(await target.archive().exportArchive())
                .files)
          f.name: f.content,
      };
      expect(again.keys.toSet(), entries.keys.toSet());
      for (final String name in entries.keys) {
        expect(again[name], entries[name], reason: name);
      }
    });
  });
}
