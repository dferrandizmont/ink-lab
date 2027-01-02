import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/gradient_preview.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/purchase_advisor.dart';
import 'package:ink_lab/core/shadow_light.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/color_swatch_tile.dart';
import 'package:ink_lab/ui/widgets/ink_sheet.dart';

import '../../support/l10n.dart';
import '../match/match_test_support.dart'
    show FakeImagePickerService, diskMarkerRepository, tinyPng;

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Finder _keyStarting(String prefix) => find.byWidgetPredicate(
  (Widget w) =>
      w.key is ValueKey<String> &&
      (w.key! as ValueKey<String>).value.startsWith(prefix),
);

/// The scrollable of the detail sheet (the first sheet on screen).
Finder _sheetScroll() => find
    .descendant(of: find.byType(InkSheet), matching: find.byType(Scrollable))
    .first;

/// Pumps the swatches page over an in-memory scope: the whole range in view,
/// the preview collection (Oahu 160) owned.
Future<AppScope> _pump(
  WidgetTester tester, {
  ImagePickerService? picker,
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: diskMarkerRepository(),
    child: SwatchesPage(picker: picker),
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      home: Scaffold(body: scope),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(l10n.swatchesAllFilter));
  await tester.pumpAndSettle();
  return scope;
}

/// Opens the detail sheet of [code], found with the search field.
Future<void> _open(WidgetTester tester, String code) async {
  await tester.enterText(find.byType(TextField), code);
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(
      of: find.byType(ColorSwatchTile),
      matching: find.text(code),
    ),
  );
  await tester.pumpAndSettle();
}

/// Takes the sheet to full height, where its content scrolls.
Future<void> _expand(WidgetTester tester) async {
  if (tester.getTopLeft(find.byType(InkSheet).first).dy <= 2) return;
  await tester.drag(_sheetScroll(), const Offset(0, -600));
  await tester.pumpAndSettle();
}

/// Scrolls the sheet (taken to full height first) until [finder] is on
/// screen.
Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await _expand(tester);
  await tester.scrollUntilVisible(finder, 200, scrollable: _sheetScroll());
  await tester.pumpAndSettle();
}

Future<void> _scrollToTop(WidgetTester tester) async {
  tester.state<ScrollableState>(_sheetScroll()).position.jumpTo(0);
  await tester.pumpAndSettle();
}

/// The code the header of the sheet shows.
String _headerCode(WidgetTester tester) {
  final Finder codes = find.descendant(
    of: _key('swatch-header'),
    matching: find.byWidgetPredicate(
      (Widget w) => w is Text && w.style?.fontFamily != null,
    ),
  );
  return (codes.first.evaluate().single.widget as Text).data!;
}

List<MarkerColor> _oahu() => parseColors(
  File(MarkerBrand.ohuhuOahu.assetPath).readAsStringSync(),
  brand: MarkerBrand.ohuhuOahu,
);

/// The markers the preview collection owns.
List<MarkerColor> _owned(List<MarkerColor> oahu) => ownedColors(
  colors: oahu,
  brand: MarkerBrand.ohuhuOahu,
  ownedSetIds: const <String>{'classic_160'},
);

void main() {
  setUpAll(loadAppFonts);

  group('ink level', () {
    testWidgets('an owned marker has three chips, full by default', (
      WidgetTester tester,
    ) async {
      await _pump(tester);
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-ink-level'));

      for (final String level in <String>['full', 'runningOut', 'dried']) {
        expect(_key('swatch-ink-$level'), findsOneWidget, reason: level);
      }
      expect(find.text(l10n.inkLevelFull), findsOneWidget);
      expect(find.text(l10n.commonRunningOut), findsOneWidget);
      expect(find.text(l10n.commonDried), findsWidgets);
      // The note says what the level means.
      expect(find.text(l10n.inkLevelFullNote), findsOneWidget);
      expect(_key('swatch-dried-note'), findsNothing);
    });

    testWidgets('a full colourless blender does not say it is suggested', (
      WidgetTester tester,
    ) async {
      await _pump(tester);
      await _open(tester, '0');
      await _scrollTo(tester, _key('swatch-ink-level'));
      expect(find.text(l10n.inkLevelFullBlenderNote), findsOneWidget);
      expect(find.text(l10n.inkLevelFullNote), findsNothing);
    });

    testWidgets('running out is stored apart and the marker stays usable', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pump(tester);
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-ink-level'));

      await tester.tap(_key('swatch-ink-runningOut'));
      await tester.pumpAndSettle();

      expect(scope.markerExtras.levelOf('B08'), InkLevel.runningOut);
      expect(scope.dried.ids, isEmpty, reason: 'Match, Palette, Ideas keep it');
      expect(find.text(l10n.inkLevelRunningOutNote), findsOneWidget);
      // No offer to buy: it is a reminder, not a loss.
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('dried out keeps its old behaviour and offers the list', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pump(tester);
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-ink-level'));
      await tester.tap(_key('swatch-ink-runningOut'));
      await tester.pumpAndSettle();

      await tester.tap(_key('swatch-ink-dried'));
      await tester.pumpAndSettle();

      expect(scope.dried.contains('B08'), isTrue);
      expect(scope.markerExtras.runningOutIds, isEmpty);
      expect(find.text(l10n.wishlistOfferTitle), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(l10n.settingsCancel),
        ),
      );
      await tester.pumpAndSettle();
      expect(_key('swatch-dried-note'), findsOneWidget);

      await tester.tap(_key('swatch-ink-full'));
      await tester.pumpAndSettle();
      expect(scope.dried.contains('B08'), isFalse);
      expect(scope.markerExtras.levelOf('B08'), InkLevel.full);
      expect(_key('swatch-dried-note'), findsNothing);
    });

    testWidgets('the menu entry and the chips agree', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pump(tester);
      await scope.markerExtras.setLevel('B08', InkLevel.runningOut);
      await _open(tester, 'B08');
      await tester.tap(find.byTooltip(l10n.commonMoreActions));
      await tester.pumpAndSettle();
      await tester.tap(_key('swatch-menu-dried'));
      await tester.pumpAndSettle();
      // From "running out" straight to dried out: one level at a time.
      expect(scope.markerExtras.levelOf('B08'), InkLevel.dried);
      expect(scope.markerExtras.runningOutIds, isEmpty);
    });

    testWidgets('choosing a level moves nothing', (WidgetTester tester) async {
      await _pump(tester);
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-ink-level'));
      Rect rectOf(String key) => tester.getRect(_key(key));
      final Map<String, Rect> before = <String, Rect>{
        for (final String k in <String>[
          'swatch-ink-level',
          'swatch-refill-note-row',
          'swatch-ink-full',
        ])
          k: rectOf(k),
      };
      for (final String level in <String>['runningOut', 'dried', 'full']) {
        await tester.tap(_key('swatch-ink-$level'));
        await tester.pumpAndSettle();
        // The dried offer dialog.
        if (find.byType(AlertDialog).evaluate().isNotEmpty) {
          await tester.tap(find.text(l10n.settingsCancel));
          await tester.pumpAndSettle();
        }
        for (final MapEntry<String, Rect> e in before.entries) {
          expect(rectOf(e.key), e.value, reason: '${e.key} after $level');
        }
      }
    });

    testWidgets('a marker the user does not own has no ink level', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pump(tester);
      await scope.settings.setOwnedSetIds(const <String>{});
      await tester.pumpAndSettle();
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-photo-row'));
      expect(_key('swatch-ink-level'), findsNothing);
    });

    testWidgets('the refill note is written, shown, limited and removed', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pump(tester);
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-refill-note-row'));
      expect(find.text(l10n.refillNoteEmpty), findsOneWidget);

      await tester.tap(_key('swatch-refill-note-row'));
      await tester.pumpAndSettle();
      expect(_key('swatch-refill-note-dialog'), findsOneWidget);
      // No "remove" while there is no note.
      expect(_key('swatch-refill-note-remove'), findsNothing);
      await tester.enterText(_key('swatch-refill-note-field'), 'x' * 120);
      await tester.pump();
      expect(
        tester
            .widget<TextField>(_key('swatch-refill-note-field'))
            .controller!
            .text
            .length,
        MarkerExtrasRepository.maxNoteLength,
      );
      await tester.enterText(
        _key('swatch-refill-note-field'),
        'Refilled 3 Nov',
      );
      await tester.tap(_key('swatch-refill-note-save'));
      await tester.pumpAndSettle();

      expect(scope.markerExtras.noteOf('B08'), 'Refilled 3 Nov');
      expect(find.text('Refilled 3 Nov'), findsOneWidget);
      expect(find.text(l10n.refillNoteEmpty), findsNothing);

      await tester.tap(_key('swatch-refill-note-row'));
      await tester.pumpAndSettle();
      await tester.tap(_key('swatch-refill-note-remove'));
      await tester.pumpAndSettle();
      expect(scope.markerExtras.noteOf('B08'), isNull);
      expect(find.text(l10n.refillNoteEmpty), findsOneWidget);
    });

    testWidgets('cancelling the note keeps what there was', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pump(tester);
      await scope.markerExtras.setNote('B08', 'keep');
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-refill-note-row'));
      await tester.tap(_key('swatch-refill-note-row'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('swatch-refill-note-field'), 'other');
      await tester.tap(find.text(l10n.settingsCancel));
      await tester.pumpAndSettle();
      expect(scope.markerExtras.noteOf('B08'), 'keep');
    });
  });

  group('real swatch photo', () {
    testWidgets('starts with a placeholder in a slot of a fixed size', (
      WidgetTester tester,
    ) async {
      await _pump(tester);
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-photo-row'));
      expect(find.text(l10n.swatchPhotoTitle), findsOneWidget);
      expect(find.text(l10n.swatchPhotoEmpty), findsOneWidget);
      expect(_key('swatch-photo-image'), findsNothing);
      expect(tester.getSize(_key('swatch-photo-slot')), const Size(44, 44));
    });

    testWidgets('a photo from the gallery is kept, shown and removable', (
      WidgetTester tester,
    ) async {
      final FakeImagePickerService picker = FakeImagePickerService(
        PhotoPicked(tinyPng),
      );
      final AppScope scope = await _pump(tester, picker: picker);
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-photo-row'));
      final Rect row = tester.getRect(_key('swatch-photo-row'));

      await tester.tap(_key('swatch-photo-row'));
      await tester.pumpAndSettle();
      expect(_key('swatch-photo-actions'), findsOneWidget);
      // Nothing to view or remove yet.
      expect(_key('swatch-photo-view'), findsNothing);
      expect(_key('swatch-photo-remove'), findsNothing);
      await tester.tap(_key('swatch-photo-choose'));
      await tester.pumpAndSettle();

      expect(picker.calls, <PhotoSource>[PhotoSource.gallery]);
      final String? name = scope.markerExtras.photoNameOf('B08');
      expect(name, isNotNull);
      expect(isSwatchPhotoName(name!), isTrue);
      expect(find.text(l10n.swatchPhotoSaved), findsOneWidget);
      expect(_key('swatch-photo-image'), findsOneWidget);
      expect(find.text(l10n.swatchPhotoHas), findsOneWidget);
      // The slot did not change and nothing moved.
      expect(tester.getSize(_key('swatch-photo-slot')), const Size(44, 44));
      expect(tester.getRect(_key('swatch-photo-row')), row);

      // It stays with the marker: another marker has none.
      expect(scope.markerExtras.photoNameOf('B09'), isNull);

      await tester.tap(_key('swatch-photo-row'));
      await tester.pumpAndSettle();
      expect(_key('swatch-photo-view'), findsOneWidget);
      await tester.tap(_key('swatch-photo-remove'));
      await tester.pumpAndSettle();
      expect(scope.markerExtras.photoNameOf('B08'), isNull);
      expect(scope.markerExtras.photoStore, isA<InMemoryArtworkPhotoStore>());
      expect(
        (scope.markerExtras.photoStore as InMemoryArtworkPhotoStore).names,
        isEmpty,
      );
      expect(_key('swatch-photo-image'), findsNothing);
      expect(find.text(l10n.swatchPhotoRemoved), findsOneWidget);
    });

    testWidgets('the camera is asked for when "Take a photo" is chosen', (
      WidgetTester tester,
    ) async {
      final FakeImagePickerService picker = FakeImagePickerService(
        PhotoPicked(tinyPng),
      );
      await _pump(tester, picker: picker);
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-photo-row'));
      await tester.tap(_key('swatch-photo-row'));
      await tester.pumpAndSettle();
      await tester.tap(_key('swatch-photo-take'));
      await tester.pumpAndSettle();
      expect(picker.calls, <PhotoSource>[PhotoSource.camera]);
    });

    testWidgets('a refused camera, a cancel and a failure say or do nothing', (
      WidgetTester tester,
    ) async {
      final FakeImagePickerService picker = FakeImagePickerService(
        const PhotoPickDenied(PhotoSource.camera),
      );
      final AppScope scope = await _pump(tester, picker: picker);
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-photo-row'));

      Future<void> pick(PhotoPickResult result) async {
        picker.result = result;
        await tester.tap(_key('swatch-photo-row'));
        await tester.pumpAndSettle();
        await tester.tap(_key('swatch-photo-take'));
        await tester.pumpAndSettle();
      }

      await pick(const PhotoPickDenied(PhotoSource.camera));
      expect(find.text(l10n.matchCameraDenied), findsOneWidget);
      await pick(const PhotoPickCancelled());
      await pick(const PhotoPickFailed('boom'));
      expect(find.text(l10n.matchPickFailed), findsOneWidget);
      // Bytes that are not a photo are refused, and nothing is kept.
      await pick(PhotoPicked(Uint8List.fromList(<int>[1, 2, 3, 4, 5])));
      expect(find.text(l10n.swatchPhotoSaveFailed), findsOneWidget);
      expect(scope.markerExtras.photoNames, isEmpty);
    });
  });

  group('shadow and light', () {
    testWidgets('shows the closest darker and lighter marker the user owns', (
      WidgetTester tester,
    ) async {
      final List<MarkerColor> oahu = _oahu();
      final List<MarkerColor> owned = _owned(oahu);
      // A marker in the middle of its colour family has both neighbours.
      final MarkerColor b08 = owned.firstWhere((MarkerColor c) {
        final ShadowLight r = findShadowAndLight(c, owned);
        return r.shadow != null && r.light != null;
      });
      final ShadowLight expected = findShadowAndLight(b08, owned);

      await _pump(tester);
      await _open(tester, b08.newCode);
      await _scrollTo(tester, _key('swatch-shadow-light'));

      expect(find.text(l10n.swatchShadowLightTitle), findsOneWidget);
      expect(
        find.descendant(
          of: _key('swatch-shadow'),
          matching: find.text(expected.shadow!.color.newCode),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('swatch-light'),
          matching: find.text(expected.light!.color.newCode),
        ),
        findsOneWidget,
      );
      // The darker one is darker.
      expect(
        hexToOklab(expected.shadow!.color.hex).l,
        lessThan(hexToOklab(b08.hex).l),
      );

      // Tapping one opens that marker.
      await tester.tap(_key('swatch-shadow'));
      await tester.pumpAndSettle();
      await _scrollToTop(tester);
      expect(_headerCode(tester), expected.shadow!.color.newCode);
    });

    testWidgets('a marker with no neighbour says so in a slot as high as '
        'the other', (WidgetTester tester) async {
      final List<MarkerColor> oahu = _oahu();
      final List<MarkerColor> owned = _owned(oahu);
      // A marker that has a lighter neighbour but no darker one.
      final MarkerColor darkest = owned.firstWhere((MarkerColor c) {
        final ShadowLight r = findShadowAndLight(c, owned);
        return r.shadow == null && r.light != null;
      });
      await _pump(tester);
      await _open(tester, darkest.newCode);
      await _scrollTo(tester, _key('swatch-shadow-light'));

      expect(
        find.descendant(
          of: _key('swatch-shadow'),
          matching: find.text(l10n.swatchShadowLightNone),
        ),
        findsOneWidget,
      );
      expect(
        tester.getSize(_key('swatch-shadow')).height,
        tester.getSize(_key('swatch-light')).height,
      );
      expect(
        tester.getTopLeft(_key('swatch-shadow')).dy,
        tester.getTopLeft(_key('swatch-light')).dy,
      );
    });

    testWidgets('dried markers are not offered', (WidgetTester tester) async {
      final List<MarkerColor> oahu = _oahu();
      final List<MarkerColor> owned = _owned(oahu);
      final MarkerColor b08 = owned.firstWhere(
        (MarkerColor c) => c.newCode == 'B08',
      );
      final ShadowLight before = findShadowAndLight(b08, owned);
      final AppScope scope = await _pump(tester);
      await scope.dried.add(before.shadow!.color.colorId);
      await tester.pumpAndSettle();
      final ShadowLight after = findShadowAndLight(
        b08,
        owned.where(
          (MarkerColor c) => c.colorId != before.shadow!.color.colorId,
        ),
      );
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-shadow-light'));
      expect(
        find.descendant(
          of: _key('swatch-shadow'),
          matching: find.text(before.shadow!.color.newCode),
        ),
        findsNothing,
      );
      if (after.shadow != null) {
        expect(
          find.descendant(
            of: _key('swatch-shadow'),
            matching: find.text(after.shadow!.color.newCode),
          ),
          findsOneWidget,
        );
      }
    });
  });

  group('blend with…', () {
    testWidgets('picks one of the user\'s markers and shows the gradient', (
      WidgetTester tester,
    ) async {
      final List<MarkerColor> oahu = _oahu();
      final List<MarkerColor> owned = _owned(oahu);
      final MarkerColor b08 = owned.firstWhere(
        (MarkerColor c) => c.newCode == 'B08',
      );
      // The darkest marker of its colour family.
      final MarkerColor dark =
          (owned.where((MarkerColor c) => c.colorId != b08.colorId).toList()
                ..sort(
                  (MarkerColor a, MarkerColor b) =>
                      (hexToOklab(a.hex).l - hexToOklab(b.hex).l).sign.toInt(),
                ))
              .firstWhere(
                (MarkerColor c) =>
                    findShadowAndLight(b08, <MarkerColor>[c]).shadow != null,
              );
      final GradientPreview expected = buildGradientPreview(
        b08,
        dark,
        owned: owned,
        catalogue: swatchCandidateColors(
          colors: oahu,
          brand: MarkerBrand.ohuhuOahu,
        ),
      );

      await _pump(tester);
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-blend-button'));
      expect(find.text(l10n.swatchBlendWith), findsOneWidget);
      expect(_key('swatch-blend-result'), findsNothing);

      await tester.tap(_key('swatch-blend-button'));
      await tester.pumpAndSettle();
      expect(_key('swatch-blend-picker'), findsOneWidget);
      // The user's markers, never the one the sheet is about.
      expect(_key('swatch-blend-choice-${b08.colorId}'), findsNothing);
      await tester.enterText(
        find.descendant(
          of: _key('swatch-blend-picker'),
          matching: find.byType(TextField),
        ),
        'zzzz-nothing',
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.swatchBlendNoResults), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: _key('swatch-blend-picker'),
          matching: find.byType(TextField),
        ),
        dark.newCode,
      );
      await tester.pumpAndSettle();
      await tester.tap(_key('swatch-blend-choice-${dark.colorId}'));
      await tester.pumpAndSettle();

      expect(_key('swatch-blend-picker'), findsNothing);
      expect(_key('swatch-blend-strip'), findsOneWidget);
      expect(
        _keyStarting('swatch-blend-step-'),
        findsNWidgets(expected.picks.length),
      );
      expect(
        _keyStarting('swatch-blend-buy-'),
        expected.missing == null ? findsNothing : findsOneWidget,
      );
      // The gradient goes from the marker to the one picked.
      final Container strip = tester.widget<Container>(
        _key('swatch-blend-strip'),
      );
      final LinearGradient gradient =
          (strip.decoration! as BoxDecoration).gradient! as LinearGradient;
      expect(gradient.colors, hasLength(GradientRules.samples));

      // A step opens that marker, and the result is forgotten.
      if (expected.picks.isNotEmpty) {
        final MarkerColor step = expected.picks.first.color;
        await tester.ensureVisible(_key('swatch-blend-step-${step.colorId}'));
        await tester.pumpAndSettle();
        await tester.tap(_key('swatch-blend-step-${step.colorId}'));
        await tester.pumpAndSettle();
        await _scrollToTop(tester);
        expect(_headerCode(tester), step.newCode);
        await _scrollTo(tester, _key('swatch-blend-button'));
        expect(_key('swatch-blend-result'), findsNothing);
      }
    });

    testWidgets('says so when the user has no other marker', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pump(tester);
      await scope.settings.setOwnedSetIds(const <String>{});
      await scope.settings.setOwnedMarkerCodes(const <String>{'B08'});
      await tester.pumpAndSettle();
      await _open(tester, 'B08');
      await _scrollTo(tester, _key('swatch-blend-button'));
      await tester.tap(_key('swatch-blend-button'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.swatchBlendNoMarkers), findsOneWidget);
    });
  });

  group('duplicates before buying', () {
    /// A pair of Oahu markers that are almost the same colour, and a marker
    /// that is not close to the first one.
    (MarkerColor, MarkerColor, MarkerColor) pair() {
      final List<MarkerColor> oahu = _oahu();
      for (final MarkerColor a in oahu) {
        for (final MarkerColor b in oahu) {
          if (a.colorId == b.colorId) continue;
          if (findNearDuplicates(a, <MarkerColor>[b]).isEmpty) continue;
          final MarkerColor far = oahu.firstWhere(
            (MarkerColor c) =>
                deltaEOklab(hexToOklab(c.hex), hexToOklab(a.hex)) > 0.2,
          );
          return (a, b, far);
        }
      }
      throw StateError('no near pair in the Oahu catalogue');
    }

    testWidgets('a marker the user does not own lists the ones that are '
        'very close', (WidgetTester tester) async {
      final (MarkerColor owned, MarkerColor wanted, _) = pair();
      final AppScope scope = await _pump(tester);
      await scope.settings.setOwnedSetIds(const <String>{});
      await scope.settings.setOwnedMarkerCodes(<String>{owned.newCode});
      await tester.pumpAndSettle();
      await _open(tester, wanted.newCode);
      await _scrollTo(tester, _key('swatch-duplicates'));

      final int n = findNearDuplicates(wanted, <MarkerColor>[owned]).length;
      expect(find.text(l10n.swatchDuplicatesTitle(n)), findsOneWidget);
      expect(find.text(l10n.swatchDuplicatesHint), findsOneWidget);
      expect(_key('swatch-duplicate-${owned.colorId}'), findsOneWidget);
      // It is a marker the user lacks: no ink level.
      expect(_key('swatch-ink-level'), findsNothing);

      await tester.tap(_key('swatch-duplicate-${owned.colorId}'));
      await tester.pumpAndSettle();
      await _scrollToTop(tester);
      expect(_headerCode(tester), owned.newCode);
    });

    testWidgets('no near-duplicate says the colour would be new', (
      WidgetTester tester,
    ) async {
      final (MarkerColor owned, _, MarkerColor far) = pair();
      final AppScope scope = await _pump(tester);
      await scope.settings.setOwnedSetIds(const <String>{});
      await scope.settings.setOwnedMarkerCodes(<String>{owned.newCode});
      await tester.pumpAndSettle();
      await _open(tester, far.newCode);
      await _scrollTo(tester, _key('swatch-duplicates-none'));
      expect(find.text(l10n.swatchDuplicatesNone), findsOneWidget);
      expect(_key('swatch-duplicates'), findsNothing);
    });

    testWidgets('nothing is said while the user owns nothing', (
      WidgetTester tester,
    ) async {
      final (_, MarkerColor wanted, _) = pair();
      final AppScope scope = await _pump(tester);
      await scope.settings.setOwnedSetIds(const <String>{});
      await scope.settings.setOwnedMarkerCodes(const <String>{});
      await tester.pumpAndSettle();
      await _open(tester, wanted.newCode);
      await _scrollTo(tester, _key('swatch-photo-row'));
      expect(_key('swatch-duplicates'), findsNothing);
      expect(_key('swatch-duplicates-none'), findsNothing);
    });

    testWidgets('a dried-out marker does not make a new one redundant', (
      WidgetTester tester,
    ) async {
      final (MarkerColor owned, MarkerColor wanted, MarkerColor far) = pair();
      final AppScope scope = await _pump(tester);
      await scope.settings.setOwnedSetIds(const <String>{});
      await scope.settings.setOwnedMarkerCodes(<String>{
        owned.newCode,
        far.newCode,
      });
      await scope.dried.add(owned.colorId);
      await tester.pumpAndSettle();
      await _open(tester, wanted.newCode);
      // The close marker ran dry: only the far one is left, and it is not
      // close, so the colour would be new.
      await _scrollTo(tester, _key('swatch-duplicates-none'));
      expect(_key('swatch-duplicate-${owned.colorId}'), findsNothing);
      expect(_key('swatch-duplicates'), findsNothing);
    });
  });

  group('the sheet after another marker is chosen', () {
    testWidgets('goes back to the top at half height and drags normally', (
      WidgetTester tester,
    ) async {
      await _pump(tester);
      await _open(tester, 'B08');
      await _expand(tester);
      // Deep into the sheet: the list of all brands.
      final Finder section = _key('swatch-equivalents-disclosure');
      await tester.scrollUntilVisible(section, 200, scrollable: _sheetScroll());
      await tester.pumpAndSettle();
      await tester.tap(section);
      await tester.pumpAndSettle();
      final Finder all = _key('swatch-equivalents-all');
      await tester.scrollUntilVisible(all, 200, scrollable: _sheetScroll());
      await tester.pumpAndSettle();
      await tester.tap(all);
      await tester.pumpAndSettle();
      final Finder row = _key('swatch-equivalents-row-copic');
      await tester.scrollUntilVisible(row, 200, scrollable: _sheetScroll());
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();

      // The content is at its top and the sheet at half height: a drag no
      // longer scrolls leftovers off the content before it moves the sheet.
      final ScrollableState state = tester.state(_sheetScroll());
      expect(state.position.pixels, 0);
      final double top = tester.getTopLeft(find.byType(InkSheet).first).dy;
      expect(top, closeTo(844 * 0.5, 1));
      final TestGesture drag = await tester.startGesture(
        tester.getCenter(_sheetScroll()),
      );
      // The first move only gets the drag recognised.
      for (int i = 0; i < 3; i++) {
        await drag.moveBy(const Offset(0, 30));
        await tester.pump();
      }
      expect(find.byType(InkSheet), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(InkSheet).first).dy,
        greaterThan(top),
        reason: 'the first pixels of the drag resize the sheet',
      );
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.byType(InkSheet), findsOneWidget);
    });
  });
}
