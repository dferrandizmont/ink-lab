import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/pages/tools/blend_recipe_page.dart';
import 'package:ink_lab/ui/pages/tools/blend_recipes_page.dart';
import 'package:ink_lab/ui/widgets/empty_state.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/l10n.dart';
import '../../support/temporary_photo_read.dart';
import '../match/match_test_support.dart' show FakeImagePickerService, tinyPng;
import 'tools_test_support.dart';

/// An in-memory diary whose photo store the test can look into.
({StoredArtworkDiaryRepository diary, InMemoryArtworkPhotoStore photos})
newDiary() {
  final InMemoryArtworkPhotoStore photos = InMemoryArtworkPhotoStore();
  return (
    diary: StoredArtworkDiaryRepository(
      InMemoryKeyValueStore(),
      photos: photos,
      storage: InMemoryArtworkDiaryStorage(),
    ),
    photos: photos,
  );
}

Future<void> choose(WidgetTester tester, List<String> codes) async {
  await tester.ensureVisible(key('recipe-markers-choose'));
  await tester.pumpAndSettle();
  await tester.tap(key('recipe-markers-choose'));
  await tester.pumpAndSettle();
  expect(key('diary-marker-picker'), findsOneWidget);
  for (final String code in codes) {
    await tester.tap(key('diary-marker-$code'));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byTooltip(l10n.commonClose));
  await tester.pumpAndSettle();
}

BlendRecipe recipe({
  String id = 'r1',
  String title = 'Sunset',
  List<String> markers = const <String>['copic:B00', 'copic:E00'],
  String note = '',
  String? photo,
  int updated = 1000,
}) => BlendRecipe(
  id: id,
  title: title,
  markerIds: markers,
  note: note,
  photo: photo,
  createdAtEpochMs: 1000,
  updatedAtEpochMs: updated,
);

void main() {
  setUpAll(loadAppFonts);

  group('BlendRecipesPage (the list)', () {
    testWidgets('builds recipe rows on demand in list order', (tester) async {
      await pumpTools(
        tester,
        const BlendRecipesPage(),
        setup: (scope) => scope.blendRecipes.restore([
          for (var index = 0; index < 30; index++)
            recipe(id: '$index', markers: const [], updated: 5000 - index),
        ]),
      );
      final list = tester.widget<ListView>(
        find.byKey(BlendRecipesPage.pageKey),
      );
      expect(list.childrenDelegate, isA<SliverChildBuilderDelegate>());
      expect(key('recipe-card-0'), findsOneWidget);
      expect(key('recipe-card-29'), findsNothing);
      await tester.scrollUntilVisible(key('recipe-card-29'), 300);
      expect(key('recipe-card-29'), findsOneWidget);
      expect(key('recipe-card-0'), findsNothing);
    });

    testWidgets('with no recipe it says so and offers a new one', (
      WidgetTester tester,
    ) async {
      await pumpTools(tester, const BlendRecipesPage());
      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.text(l10n.toolsBlendsEmptyTitle), findsOneWidget);
      expect(key('recipes-add'), findsOneWidget);
    });

    testWidgets(
      'shows each recipe with its markers and count, newest edit first',
      (WidgetTester tester) async {
        final AppScope scope = await pumpTools(
          tester,
          const BlendRecipesPage(),
          settingsState: copicOnlySettings(),
          setup: (AppScope s) async {
            await s.blendRecipes.save(recipe(id: 'a', title: 'Old one'));
            await s.blendRecipes.save(
              recipe(id: 'b', title: 'Fresh one', updated: 5000),
            );
          },
        );
        expect(scope.blendRecipes.recipes.length, 2);
        expect(find.byType(EmptyState), findsNothing);
        expect(find.text('Old one'), findsOneWidget);
        expect(find.text('Fresh one'), findsOneWidget);
        expect(find.text(l10n.collectionMarkers(2)), findsNWidgets(2));
        expect(
          tester.getTopLeft(key('recipe-card-b')).dy,
          lessThan(tester.getTopLeft(key('recipe-card-a')).dy),
        );
      },
    );

    testWidgets('a recipe saved elsewhere appears without reopening the page', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpTools(tester, const BlendRecipesPage());
      expect(find.byType(EmptyState), findsOneWidget);
      await scope.blendRecipes.save(recipe(title: 'Arrived'));
      await tester.pumpAndSettle();
      expect(find.text('Arrived'), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);
    });
  });

  group('BlendRecipePage (the form)', () {
    testWidgets(
      'a failed recipe photo read keeps the reference and blocks saving until retry',
      (tester) async {
        final photos = TemporaryPhotoRead()
          ..photos.put('original.jpg', tinyPng);
        final recipes = StoredBlendRecipeRepository(
          storage: InMemoryArtworkDiaryStorage(),
          photos: photos,
        );
        final original = recipe(photo: 'original.jpg');
        await recipes.save(original);
        await pumpTools(
          tester,
          const BlendRecipesPage(),
          blendRecipes: recipes,
        );
        await tester.tap(key('recipe-card-r1'));
        await tester.pumpAndSettle();
        expect(tester.widget<InkButton>(key('recipe-save')).onPressed, isNull);
        expect(recipes.recipes.single.photo, 'original.jpg');
        await tester.ensureVisible(find.text(l10n.commonTryAgain));
        await tester.tap(find.text(l10n.commonTryAgain));
        await tester.pumpAndSettle();
        expect(key('recipe-photo'), findsOneWidget);
        await _tapControl(tester, 'recipe-save');
        expect(recipes.recipes.single.photo, 'original.jpg');
        expect(await photos.read('original.jpg'), tinyPng);
      },
    );
    testWidgets('a failed live save removes its new photo and allows retry', (
      WidgetTester tester,
    ) async {
      final diaryParts = newDiary();
      final storage = _RecipeStorage();
      final recipes = StoredBlendRecipeRepository(
        storage: storage,
        photos: diaryParts.photos,
      );
      await pumpTools(
        tester,
        BlendRecipesPage(picker: FakeImagePickerService(PhotoPicked(tinyPng))),
        artworkDiary: diaryParts.diary,
        blendRecipes: recipes,
      );
      await tester.tap(key('recipes-add'));
      await tester.pumpAndSettle();
      await tester.enterText(key('recipe-title'), 'Dusk sky');
      await _tapControl(tester, 'recipe-photo-gallery');
      storage.failLive = true;
      await _tapControl(tester, 'recipe-save');
      expect(tester.takeException(), isNull);
      expect(find.text(l10n.blendChartSaveFailed), findsOneWidget);
      expect(recipes.recipes, isEmpty);
      expect(diaryParts.photos.names, isEmpty);
      expect(key('recipe-photo'), findsOneWidget);
      expect(tester.widget<InkButton>(key('recipe-save')).onPressed, isNotNull);

      storage.failLive = false;
      await _tapControl(tester, 'recipe-save');
      expect(key('blend-recipe-page'), findsNothing);
      expect(recipes.recipes.single.title, 'Dusk sky');
      expect(diaryParts.photos.names, {recipes.recipes.single.photo});
    });

    testWidgets('a save with only a recovery-copy failure closes the editor', (
      WidgetTester tester,
    ) async {
      final storage = _RecipeStorage()..failBackup = true;
      final photos = InMemoryArtworkPhotoStore();
      final recipes = StoredBlendRecipeRepository(
        storage: storage,
        photos: photos,
      );
      await pumpTools(
        tester,
        BlendRecipesPage(picker: FakeImagePickerService(PhotoPicked(tinyPng))),
        blendRecipes: recipes,
      );
      await tester.tap(key('recipes-add'));
      await tester.pumpAndSettle();
      await tester.enterText(key('recipe-title'), 'Committed');
      await _tapControl(tester, 'recipe-photo-gallery');
      await _tapControl(tester, 'recipe-save');
      expect(tester.takeException(), isNull);
      expect(key('blend-recipe-page'), findsNothing);
      final reopened = StoredBlendRecipeRepository(
        storage: storage,
        photos: photos,
      );
      await reopened.load();
      expect(reopened.recipes.single.title, 'Committed');
      expect(photos.names, {reopened.recipes.single.photo});
    });

    testWidgets('a slow save keeps another route open after Back', (
      WidgetTester tester,
    ) async {
      final storage = _RecipeStorage();
      final recipes = StoredBlendRecipeRepository(
        storage: storage,
        photos: InMemoryArtworkPhotoStore(),
      );
      await pumpTools(tester, const BlendRecipesPage(), blendRecipes: recipes);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      await tester.tap(key('recipes-add'));
      await tester.pumpAndSettle();
      await tester.enterText(key('recipe-title'), 'Captured name');
      final gate = storage.liveGate = Completer<void>();
      await tester.ensureVisible(key('recipe-save'));
      await tester.pumpAndSettle();
      await tester.tap(key('recipe-save'));
      await tester.pump();
      expect(storage.liveWrites, 1);
      await tester.binding.handlePopRoute();
      unawaited(
        navigator.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Another route')),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Another route'), findsOneWidget);
      expect(recipes.recipes.single.title, 'Captured name');
      navigator.pop();
      await tester.pumpAndSettle();
      expect(key('blend-recipe-page'), findsNothing);
    });

    testWidgets('cannot be saved without a name', (WidgetTester tester) async {
      await pumpTools(
        tester,
        const BlendRecipePage(),
        settingsState: copicOnlySettings(),
      );
      expect(tester.widget<InkButton>(key('recipe-save')).onPressed, isNull);
      await tester.enterText(key('recipe-title'), '   ');
      await tester.pump();
      expect(tester.widget<InkButton>(key('recipe-save')).onPressed, isNull);
      await tester.enterText(key('recipe-title'), 'Sky');
      await tester.pump();
      expect(tester.widget<InkButton>(key('recipe-save')).onPressed, isNotNull);
    });

    testWidgets(
      'creates a recipe: name, markers in the order picked, note and photo',
      (WidgetTester tester) async {
        final diaryParts = newDiary();
        final FakeImagePickerService picker = FakeImagePickerService(
          PhotoPicked(tinyPng),
        );
        final AppScope scope = await pumpTools(
          tester,
          BlendRecipesPage(picker: picker),
          settingsState: copicOnlySettings(),
          artworkDiary: diaryParts.diary,
        );
        await tester.tap(key('recipes-add'));
        await tester.pumpAndSettle();
        expect(key('blend-recipe-page'), findsOneWidget);
        expect(find.text(l10n.toolsBlendsNew), findsWidgets);

        await tester.enterText(key('recipe-title'), '  Dusk sky  ');
        await choose(tester, <String>['R20', 'B00', 'E00']);
        await tester.enterText(
          key('recipe-note'),
          'R20 first, B00 on top, E00 on the edges',
        );
        await tester.ensureVisible(key('recipe-photo-gallery'));
        await tester.pumpAndSettle();
        await tester.tap(key('recipe-photo-gallery'));
        await tester.pumpAndSettle();
        expect(picker.calls, <PhotoSource>[PhotoSource.gallery]);
        expect(key('recipe-photo'), findsOneWidget);

        await tester.ensureVisible(key('recipe-save'));
        await tester.pumpAndSettle();
        await tester.tap(key('recipe-save'));
        await tester.pumpAndSettle();

        final BlendRecipe saved = scope.blendRecipes.recipes.single;
        expect(saved.title, 'Dusk sky');
        expect(saved.markerIds, <String>[
          'copic:R20',
          'copic:B00',
          'copic:E00',
        ]);
        expect(saved.note, 'R20 first, B00 on top, E00 on the edges');
        expect(saved.photo, isNotNull);
        expect(diaryParts.photos.names, <String>{saved.photo!});
        expect(await scope.blendRecipes.photoBytes(saved.photo!), tinyPng);
        // Back on the list, which now shows it.
        expect(find.text('Dusk sky'), findsOneWidget);
        expect(find.byType(EmptyState), findsNothing);
      },
    );

    testWidgets('markers can be dragged into another order', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpTools(
        tester,
        BlendRecipePage(
          recipe: recipe(
            markers: <String>['copic:B00', 'copic:E00', 'copic:R20'],
          ),
        ),
        settingsState: copicOnlySettings(),
      );
      final Finder handle = find.descendant(
        of: key('recipe-marker-copic:B00'),
        matching: find.byType(ReorderableDragStartListener),
      );
      await tester.ensureVisible(handle);
      await tester.pumpAndSettle();
      await tester.drag(handle, const Offset(0, 170));
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('recipe-save'));
      await tester.tap(key('recipe-save'));
      await tester.pumpAndSettle();
      expect(scope.blendRecipes.recipes.single.markerIds, <String>[
        'copic:E00',
        'copic:R20',
        'copic:B00',
      ]);
    });

    testWidgets('a marker can be taken out, and the order numbers follow', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpTools(
        tester,
        BlendRecipePage(
          recipe: recipe(
            markers: <String>['copic:B00', 'copic:E00', 'copic:R20'],
          ),
        ),
        settingsState: copicOnlySettings(),
      );
      await tester.tap(
        find.descendant(
          of: key('recipe-marker-copic:E00'),
          matching: find.byTooltip(l10n.toolsBlendsRemoveMarker('E00')),
        ),
      );
      await tester.pumpAndSettle();
      expect(key('recipe-marker-copic:E00'), findsNothing);
      expect(
        find.descendant(
          of: key('recipe-marker-copic:R20'),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(key('recipe-save'));
      await tester.tap(key('recipe-save'));
      await tester.pumpAndSettle();
      expect(scope.blendRecipes.recipes.single.markerIds, <String>[
        'copic:B00',
        'copic:R20',
      ]);
    });

    testWidgets('a marker no longer owned still shows in an old recipe', (
      WidgetTester tester,
    ) async {
      await pumpTools(
        tester,
        BlendRecipePage(
          recipe: recipe(markers: <String>['copic:B01', 'ohuhu_oahu:BV04']),
        ),
        settingsState: emptySettings(),
      );
      expect(key('recipe-marker-copic:B01'), findsOneWidget);
      expect(key('recipe-marker-ohuhu_oahu:BV04'), findsOneWidget);
      expect(
        find.descendant(
          of: key('recipe-marker-ohuhu_oahu:BV04'),
          matching: find.text('BV04'),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'with nothing owned the picker offers the brand\'s whole range',
      (WidgetTester tester) async {
        final AppScope scope = await pumpTools(
          tester,
          const BlendRecipePage(),
          settingsState: emptySettings(),
        );
        await tester.enterText(key('recipe-title'), 'From the range');
        await choose(tester, <String>['BV04']);
        await tester.ensureVisible(key('recipe-save'));
        await tester.tap(key('recipe-save'));
        await tester.pumpAndSettle();
        expect(scope.blendRecipes.recipes.single.markerIds, <String>[
          'ohuhu_oahu:BV04',
        ]);
      },
    );

    testWidgets(
      'editing keeps the id and the creation date, and moves it to the top',
      (WidgetTester tester) async {
        final BlendRecipe original = recipe(title: 'Before', note: 'n');
        final AppScope scope = await pumpTools(
          tester,
          const BlendRecipesPage(),
          settingsState: copicOnlySettings(),
          setup: (AppScope s) => s.blendRecipes.save(original),
        );
        await scope.blendRecipes.save(
          recipe(id: 'other', title: 'Other', updated: 2000),
        );
        await tester.pumpAndSettle();
        await tester.tap(key('recipe-card-r1'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(key('recipe-title')).controller!.text,
          'Before',
        );
        expect(
          tester.widget<TextField>(key('recipe-note')).controller!.text,
          'n',
        );
        await tester.enterText(key('recipe-title'), 'After');
        await tester.ensureVisible(key('recipe-save'));
        await tester.tap(key('recipe-save'));
        await tester.pumpAndSettle();
        final BlendRecipe edited = scope.blendRecipes.byId('r1')!;
        expect(edited.title, 'After');
        expect(edited.createdAtEpochMs, original.createdAtEpochMs);
        expect(edited.updatedAtEpochMs, greaterThan(2000));
        expect(scope.blendRecipes.recipes.first.id, 'r1');
        expect(scope.blendRecipes.recipes.length, 2);
      },
    );

    testWidgets('removing the photo deletes the file; keeping it does not', (
      WidgetTester tester,
    ) async {
      final diaryParts = newDiary();
      final String name = await diaryParts.photos.save(tinyPng);
      final AppScope scope = await pumpTools(
        tester,
        BlendRecipePage(recipe: recipe(photo: name)),
        settingsState: copicOnlySettings(),
        artworkDiary: diaryParts.diary,
        setup: (AppScope s) => s.blendRecipes.save(recipe(photo: name)),
      );
      expect(key('recipe-photo'), findsOneWidget);
      await tester.ensureVisible(key('recipe-photo-remove'));
      await tester.pumpAndSettle();
      await tester.tap(key('recipe-photo-remove'));
      await tester.pumpAndSettle();
      expect(key('recipe-photo'), findsNothing);
      await tester.ensureVisible(key('recipe-save'));
      await tester.tap(key('recipe-save'));
      await tester.pumpAndSettle();
      expect(scope.blendRecipes.recipes.single.photo, isNull);
      expect(diaryParts.photos.names, isEmpty);
    });

    testWidgets('saving again without touching the photo keeps the file', (
      WidgetTester tester,
    ) async {
      final diaryParts = newDiary();
      final String name = await diaryParts.photos.save(tinyPng);
      final AppScope scope = await pumpTools(
        tester,
        BlendRecipePage(recipe: recipe(photo: name)),
        settingsState: copicOnlySettings(),
        artworkDiary: diaryParts.diary,
        setup: (AppScope s) => s.blendRecipes.save(recipe(photo: name)),
      );
      await tester.ensureVisible(key('recipe-save'));
      await tester.tap(key('recipe-save'));
      await tester.pumpAndSettle();
      expect(scope.blendRecipes.recipes.single.photo, name);
      expect(diaryParts.photos.names, <String>{name});
    });

    testWidgets(
      'a photo that is not allowed explains, a cancelled one does nothing',
      (WidgetTester tester) async {
        final FakeImagePickerService picker = FakeImagePickerService(
          const PhotoPickDenied(PhotoSource.camera),
        );
        await pumpTools(
          tester,
          BlendRecipePage(picker: picker),
          settingsState: copicOnlySettings(),
        );
        await tester.ensureVisible(key('recipe-photo-camera'));
        await tester.pumpAndSettle();
        await tester.tap(key('recipe-photo-camera'));
        await tester.pumpAndSettle();
        expect(find.text(l10n.matchCameraDenied), findsOneWidget);
        picker.result = const PhotoPickCancelled();
        await tester.tap(key('recipe-photo-camera'));
        await tester.pumpAndSettle();
        expect(find.text(l10n.matchCameraDenied), findsNothing);
        expect(key('recipe-photo'), findsNothing);
        picker.result = const PhotoPickFailed('boom');
        await tester.tap(key('recipe-photo-gallery'));
        await tester.pumpAndSettle();
        expect(find.text(l10n.matchPickFailed), findsOneWidget);
      },
    );

    testWidgets(
      'a photo whose file is gone shows none and saving drops the name',
      (WidgetTester tester) async {
        final AppScope scope = await pumpTools(
          tester,
          BlendRecipePage(recipe: recipe(photo: 'gone.jpg')),
          settingsState: copicOnlySettings(),
        );
        expect(key('recipe-photo'), findsNothing);
        await tester.ensureVisible(key('recipe-save'));
        await tester.tap(key('recipe-save'));
        await tester.pumpAndSettle();
        expect(scope.blendRecipes.recipes.single.photo, isNull);
      },
    );

    testWidgets('delete asks first, then removes the recipe and its photo', (
      WidgetTester tester,
    ) async {
      final diaryParts = newDiary();
      final String name = await diaryParts.photos.save(tinyPng);
      final AppScope scope = await pumpTools(
        tester,
        const BlendRecipesPage(),
        settingsState: copicOnlySettings(),
        artworkDiary: diaryParts.diary,
        setup: (AppScope s) => s.blendRecipes.save(recipe(photo: name)),
      );
      await tester.tap(key('recipe-card-r1'));
      await tester.pumpAndSettle();
      await tester.tap(key('recipe-overflow'));
      await tester.pumpAndSettle();
      await tester.tap(key('recipe-delete'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.toolsBlendsDeleteTitle), findsOneWidget);
      // Refusing changes nothing.
      await tester.tap(find.text(l10n.settingsCancel));
      await tester.pumpAndSettle();
      expect(scope.blendRecipes.recipes, isNotEmpty);

      await tester.tap(key('recipe-overflow'));
      await tester.pumpAndSettle();
      await tester.tap(key('recipe-delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.diaryDeleteConfirm));
      await tester.pumpAndSettle();
      expect(scope.blendRecipes.recipes, isEmpty);
      expect(diaryParts.photos.names, isEmpty);
      expect(find.byType(EmptyState), findsOneWidget);
    });

    testWidgets('a new recipe has no delete entry', (
      WidgetTester tester,
    ) async {
      await pumpTools(
        tester,
        const BlendRecipePage(),
        settingsState: copicOnlySettings(),
      );
      expect(key('recipe-overflow'), findsNothing);
    });

    testWidgets(
      'the diary and the recipes share a photo folder without stepping on each other',
      (WidgetTester tester) async {
        final diaryParts = newDiary();
        final String diaryPhoto = await diaryParts.diary.addPhoto(
          Uint8List.fromList(tinyPng),
        );
        await diaryParts.diary.save(
          ArtworkEntry(
            id: 'e',
            title: 'Art',
            date: DateTime(2026, 11, 1),
            photos: <String>[diaryPhoto],
            createdAtEpochMs: 1,
          ),
        );
        final String recipePhoto = await diaryParts.photos.save(tinyPng);
        final AppScope scope = await pumpTools(
          tester,
          const BlendRecipesPage(),
          settingsState: copicOnlySettings(),
          artworkDiary: diaryParts.diary,
          setup: (AppScope s) =>
              s.blendRecipes.save(recipe(photo: recipePhoto)),
        );
        await scope.blendRecipes.delete('r1');
        await tester.pumpAndSettle();
        expect(diaryParts.photos.names, <String>{diaryPhoto});
        expect(scope.artworkDiary.entries.single.photos, <String>[diaryPhoto]);
      },
    );
  });
}

Future<void> _tapControl(WidgetTester tester, String control) async {
  await tester.ensureVisible(key(control));
  await tester.pumpAndSettle();
  await tester.tap(key(control));
  await tester.pumpAndSettle();
}

class _RecipeStorage implements ArtworkDiaryStorage {
  final _inner = InMemoryArtworkDiaryStorage();
  bool failLive = false;
  bool failBackup = false;
  int liveWrites = 0;
  Completer<void>? liveGate;

  @override
  Future<String?> read({bool backup = false}) => _inner.read(backup: backup);

  @override
  Future<void> write(String json, {bool backup = false}) async {
    if (!backup) {
      liveWrites++;
      await liveGate?.future;
    }
    if (backup ? failBackup : failLive) {
      throw const FileSystemException('disk full');
    }
    await _inner.write(json, backup: backup);
  }
}
