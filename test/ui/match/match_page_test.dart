import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/custom_marker_source.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/pages/match/match_page.dart';
import 'package:ink_lab/ui/pages/match/match_result_tile.dart';
import 'package:ink_lab/ui/pages/match/photo_box.dart';
import 'package:ink_lab/ui/theme/app_typography.dart';
import 'package:ink_lab/ui/theme/tokens.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';
import 'package:ink_lab/ui/widgets/page_header.dart';

import 'match_test_support.dart';
import '../../support/layout_stability.dart';
import '../../support/custom_markers.dart';
import '../../support/l10n.dart';

/// Opens the camera and taps the centre of the canvas, where the fake image is
/// a single, uniform colour.
Future<void> pickAndSample(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('match-camera')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey<String>('match-canvas')));
  await tester.pumpAndSettle();
}

/// A wide photo (the box keeps its height) with warm paper on the left half
/// and a dark stroke on the right one.
SampledImage widePaperAndInk() => imageFromRgb(96, 16, <List<int>>[
  for (int y = 0; y < 16; y++)
    for (int x = 0; x < 96; x++)
      x < 48 ? <int>[230, 210, 180] : <int>[30, 40, 120],
]);

MarkerRepository shortAndLongNameMarkers({required String longName}) =>
    MarkerRepository(
      loadAsset: (String path) {
        final String json = File(path).readAsStringSync();
        if (path != MarkerBrand.ohuhuOahu.assetPath) return json;
        final List<Map<String, dynamic>> markers =
            (jsonDecode(json) as List<dynamic>).cast<Map<String, dynamic>>();
        for (var i = 0; i < markers.length; i++) {
          final Map<String, dynamic> marker = markers[i];
          marker['hex'] = i == 0
              ? 'ff0000'
              : i == 1
              ? '0000ff'
              : 'ffffff';
        }
        final Map<String, dynamic> short = markers[0];
        short['newName'] = 'Red';
        short['oldName'] = 'Red';
        final Map<String, dynamic> long = markers[1];
        long['newName'] = longName;
        long['oldName'] = longName;
        return jsonEncode(markers);
      },
    );

void main() {
  testWidgets('picking a photo samples a colour and ranks six markers', (
    WidgetTester tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    await pumpMatch(
      tester,
      picker: picker,
      image: sampledImage(64, 64, <int>[255, 0, 0]),
    );

    expect(find.byKey(MatchPage.pageKey), findsOneWidget);
    // Photos never leave the device: the caption says so.
    expect(find.text(l10n.matchPrivacyCaption), findsOneWidget);

    await pickAndSample(tester);

    expect(picker.calls, <PhotoSource>[PhotoSource.camera]);
    expect(
      find.byKey(const ValueKey<String>('match-sampled-hex')),
      findsOneWidget,
    );
    expect(find.text('#FF0000'), findsOneWidget);
    // One best match and five alternates.
    expect(find.byType(BestMatchTile), findsOneWidget);
    expect(find.byType(MatchResultTile), findsNWidgets(5));
    expect(find.textContaining('ΔE'), findsWidgets);
  });

  for (final double scale in <double>[2.0, 3.0]) {
    testWidgets(
      'alternatives stay in place when the best name wraps at scale $scale',
      (WidgetTester tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final String longName = scale == 2.0 ? 'Bright Cerulean' : 'Blue Cyan';
        final SampledImage halves = imageFromRgb(96, 16, <List<int>>[
          for (int y = 0; y < 16; y++)
            for (int x = 0; x < 96; x++)
              x < 48 ? <int>[255, 0, 0] : <int>[0, 0, 255],
        ]);
        await pumpMatch(
          tester,
          picker: FakeImagePickerService(PhotoPicked(tinyPng)),
          image: halves,
          markers: shortAndLongNameMarkers(longName: longName),
          size: const Size(600, 3200),
        );
        await tester.tap(find.byKey(const ValueKey<String>('match-camera')));
        await tester.pumpAndSettle();
        final Rect canvas = tester.getRect(
          find.byKey(const ValueKey<String>('match-canvas')),
        );
        int lineCount(String name) {
          final RenderParagraph paragraph = tester
              .renderObject<RenderParagraph>(
                find.descendant(
                  of: find.byType(BestMatchTile),
                  matching: find.text(name),
                ),
              );
          return paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: name.length),
              )
              .map((TextBox box) => box.top.round())
              .toSet()
              .length;
        }

        await tester.tapAt(
          Offset(canvas.left + canvas.width / 4, canvas.center.dy),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<BestMatchTile>(find.byType(BestMatchTile))
              .match
              .color
              .newName,
          'Red',
        );
        expect(lineCount('Red'), 1);
        final double alternativesTop = tester
            .getTopLeft(find.byType(MatchResultTile).first)
            .dy;

        await tester.tapAt(
          Offset(canvas.left + canvas.width * 3 / 4, canvas.center.dy),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<BestMatchTile>(find.byType(BestMatchTile))
              .match
              .color
              .newName,
          longName,
        );
        expect(lineCount(longName), 2);
        expect(
          tester.getTopLeft(find.byType(MatchResultTile).first).dy,
          closeTo(alternativesTop, 0.01),
        );
      },
    );
  }

  testWidgets('the gallery is used when asked for', (
    WidgetTester tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    await pumpMatch(
      tester,
      picker: picker,
      image: sampledImage(32, 32, <int>[0, 128, 255]),
    );

    await tester.tap(find.byKey(const ValueKey<String>('match-gallery')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('match-canvas')));
    await tester.pumpAndSettle();

    expect(picker.calls, <PhotoSource>[PhotoSource.gallery]);
    expect(find.text('#0080FF'), findsOneWidget);
  });

  testWidgets('tapping a match records it and remove works', (
    WidgetTester tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    final AppScope scope = await pumpMatch(
      tester,
      picker: picker,
      image: sampledImage(64, 64, <int>[255, 0, 0]),
    );

    await pickAndSample(tester);
    await tester.tap(find.byType(BestMatchTile));
    await tester.pumpAndSettle();

    expect(scope.matchHistory.entries, hasLength(1));
    final ColorMatchPick pick = scope.matchHistory.entries.first;
    expect(pick.sampledHex, 'FF0000');
    expect(pick.brandId, MarkerBrand.ohuhuOahu.id);

    // A recent pick opens its details, where it can be removed.
    await tester.tap(find.byKey(ValueKey<String>('match-pick-${pick.id}')));
    await tester.pumpAndSettle();
    final Finder remove = find.byKey(
      ValueKey<String>('match-pick-remove-${pick.id}'),
    );
    expect(remove, findsOneWidget);
    await tester.tap(remove);
    await tester.pumpAndSettle();

    expect(scope.matchHistory.entries, isEmpty);
    expect(find.text(l10n.matchRecentEmpty), findsOneWidget);
  });

  testWidgets('an alternate match can be recorded too', (
    WidgetTester tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    final AppScope scope = await pumpMatch(
      tester,
      picker: picker,
      image: sampledImage(64, 64, <int>[255, 0, 0]),
    );

    await pickAndSample(tester);
    await tester.tap(find.byType(MatchResultTile).first);
    await tester.pumpAndSettle();

    expect(scope.matchHistory.entries, hasLength(1));
    expect(scope.matchHistory.entries.first.matchedCode, isNotEmpty);
  });

  testWidgets('clear removes every recent pick after confirmation', (
    WidgetTester tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    final AppScope scope = await pumpMatch(
      tester,
      picker: picker,
      image: sampledImage(64, 64, <int>[255, 0, 0]),
    );

    await pickAndSample(tester);
    await tester.tap(find.byType(BestMatchTile));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MatchResultTile).first);
    await tester.pumpAndSettle();
    expect(scope.matchHistory.entries, hasLength(2));

    await tester.tap(find.byKey(const ValueKey<String>('match-history-clear')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('match-history-clear-confirm')),
    );
    await tester.pumpAndSettle();

    expect(scope.matchHistory.entries, isEmpty);
    expect(find.text(l10n.matchRecentEmpty), findsOneWidget);
  });

  testWidgets('a denied camera shows a clear message', (
    WidgetTester tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      const PhotoPickDenied(PhotoSource.camera),
    );
    await pumpMatch(
      tester,
      picker: picker,
      image: sampledImage(16, 16, <int>[0, 0, 0]),
    );

    await tester.tap(find.byKey(const ValueKey<String>('match-camera')));
    await tester.pumpAndSettle();

    expect(find.text(l10n.matchCameraDenied), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('match-canvas')), findsNothing);
  });

  testWidgets('a denied gallery shows a clear message', (
    WidgetTester tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      const PhotoPickDenied(PhotoSource.gallery),
    );
    await pumpMatch(
      tester,
      picker: picker,
      image: sampledImage(16, 16, <int>[0, 0, 0]),
    );

    await tester.tap(find.byKey(const ValueKey<String>('match-gallery')));
    await tester.pumpAndSettle();

    expect(find.text(l10n.matchGalleryDenied), findsOneWidget);
  });

  testWidgets('cancelling the picker shows a soft notice', (
    WidgetTester tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      const PhotoPickCancelled(),
    );
    await pumpMatch(
      tester,
      picker: picker,
      image: sampledImage(16, 16, <int>[0, 0, 0]),
    );

    await tester.tap(find.byKey(const ValueKey<String>('match-camera')));
    await tester.pumpAndSettle();

    expect(find.text(l10n.matchCancelNotice), findsOneWidget);
  });

  testWidgets('an unreadable photo shows a clear message', (
    WidgetTester tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    await pumpMatch(
      tester,
      picker: picker,
      image: sampledImage(16, 16, <int>[0, 0, 0]),
      decoder: (Uint8List bytes) async =>
          throw const PhotoDecodeException('boom'),
    );

    await tester.tap(find.byKey(const ValueKey<String>('match-camera')));
    await tester.pumpAndSettle();

    expect(find.text(l10n.matchDecodeFailed), findsOneWidget);
  });

  for (final brand in [
    MarkerBrand.decoTime,
    MarkerBrand.copic,
    MarkerBrand.finecolour,
  ]) {
    testWidgets(
      '${brand.label}: a collection not set up matches the whole range',
      (WidgetTester tester) async {
        final FakeImagePickerService picker = FakeImagePickerService(
          PhotoPicked(tinyPng),
        );
        await pumpMatch(
          tester,
          picker: picker,
          image: sampledImage(32, 32, <int>[255, 0, 0]),
          brand: brand,
        );

        await pickAndSample(tester);

        // The page explains that the whole range is used, with a way to set the
        // collection up.
        expect(find.text(l10n.matchSubtitleEmpty), findsOneWidget);
        expect(
          find.text(l10n.matchWholeRangeBody(brand.label)),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('match-whole-range-setup')),
          findsOneWidget,
        );
        // The best match comes from the whole range and is not flagged as
        // missing: the whole range is what is being matched.
        expect(find.byType(BestMatchTile), findsWidgets);
        expect(
          tester
              .widget<BestMatchTile>(find.byType(BestMatchTile).first)
              .notOwned,
          isFalse,
        );
      },
    );

    testWidgets('${brand.label}: no close match offers the whole range', (
      WidgetTester tester,
    ) async {
      final FakeImagePickerService picker = FakeImagePickerService(
        PhotoPicked(tinyPng),
      );
      // A single wine red against a pure blue sample.
      final AppScope scope = await pumpMatch(
        tester,
        picker: picker,
        image: sampledImage(32, 32, <int>[0, 0, 255]),
        brand: brand,
        ownedMarkerCodes: <String>{
          brand == MarkerBrand.finecolour
              ? 'finecolour:R140'
              : brand == MarkerBrand.copic
              ? 'copic:R29'
              : 'decotime:01',
        },
      );

      await pickAndSample(tester);

      expect(
        find.byKey(const ValueKey<String>('match-no-close')),
        findsOneWidget,
      );
      // The closest owned marker stays visible with an honest label.
      expect(
        find.byKey(
          ValueKey<String>(
            brand == MarkerBrand.finecolour
                ? 'match-best-R140'
                : brand == MarkerBrand.copic
                ? 'match-best-R29'
                : 'match-best-01',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.text(AppTypography.caps(l10n.matchQualityApproximate)),
        findsWidgets,
      );
      // The best of the whole range is folded: the summary shows its code
      // and its distance, and opening it shows the marker itself.
      expect(find.text(l10n.matchBestOfRange(brand.label)), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('match-range')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('match-range')));
      await tester.pumpAndSettle();
      final Iterable<BestMatchTile> tiles = tester.widgetList<BestMatchTile>(
        find.byType(BestMatchTile),
      );
      expect(tiles.where((BestMatchTile t) => t.notOwned), hasLength(1));
      // Not a badge: a quiet line.
      expect(find.text(l10n.matchNotOwnedLine), findsOneWidget);

      // The suggestion can be turned off in Settings.
      await scope.settings.setMatchSuggestUnowned(false);
      await tester.pumpAndSettle();
      expect(find.text(l10n.matchBestOfRange(brand.label)), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('match-no-close')),
        findsOneWidget,
      );
    });
  }

  testWidgets('recent picks are kept per brand', (WidgetTester tester) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    final AppScope scope = await pumpMatch(
      tester,
      picker: picker,
      image: sampledImage(64, 64, <int>[255, 0, 0]),
    );
    await pickAndSample(tester);
    await tester.tap(find.byType(BestMatchTile).first);
    await tester.pumpAndSettle();
    final ColorMatchPick pick = scope.matchHistory.entries.single;
    final Finder tile = find.byKey(ValueKey<String>('match-pick-${pick.id}'));
    expect(tile, findsOneWidget);

    await scope.settings.setBrand(MarkerBrand.decoTime);
    await tester.pumpAndSettle();
    expect(tile, findsNothing);
    expect(find.text(l10n.matchRecentEmpty), findsOneWidget);
    // The Ohuhu pick is kept, not deleted.
    expect(scope.matchHistory.entries, hasLength(1));

    await scope.settings.setBrand(MarkerBrand.ohuhuOahu);
    await tester.pumpAndSettle();
    expect(tile, findsOneWidget);
  });

  testWidgets('a portrait photo fills the box and taps map to the photo', (
    WidgetTester tester,
  ) async {
    // 8x16: red on the left half, blue on the right half.
    final SampledImage portrait = imageFromRgb(8, 16, <List<int>>[
      for (var y = 0; y < 16; y++)
        for (var x = 0; x < 8; x++) x < 4 ? <int>[255, 0, 0] : <int>[0, 0, 255],
    ]);
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    await pumpMatch(tester, picker: picker, image: portrait);
    final Finder canvas = find.byKey(const ValueKey<String>('match-canvas'));

    await tester.tap(find.byKey(const ValueKey<String>('match-camera')));
    await tester.pumpAndSettle();

    // The box grew past the old 196 and the photo fills it, whole.
    final Rect box = tester.getRect(canvas);
    expect(box.height, greaterThan(196));
    // 600 wide x 3200 high: the 520 cap, less the 1 px border on each side.
    expect(box.height, closeTo(maxPhotoBoxHeight - 2, 1e-6));
    final Rect fitted = containRect(box.size, portrait.aspectRatio);
    expect(fitted.width, closeTo(box.height / 2, 1e-6));

    // A quarter of the way across the photo is red, three quarters is blue.
    await tester.tapAt(
      Offset(
        box.left + fitted.left + fitted.width / 4,
        box.top + fitted.height / 2,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('#FF0000'), findsOneWidget);
    await tester.tapAt(
      Offset(
        box.left + fitted.left + fitted.width * 3 / 4,
        box.top + fitted.height / 2,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('#0000FF'), findsOneWidget);
  });

  testWidgets('a panoramic photo keeps the box at its old height', (
    WidgetTester tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    await pumpMatch(
      tester,
      picker: picker,
      image: sampledImage(96, 16, <int>[255, 0, 0]),
    );
    await tester.tap(find.byKey(const ValueKey<String>('match-camera')));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('match-canvas'))).height,
      196 - 2,
    );
  });

  testWidgets('the camera and the gallery are in view with a result', (
    WidgetTester tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    await pumpMatch(
      tester,
      picker: picker,
      image: sampledImage(96, 16, <int>[255, 0, 0]),
      size: const Size(360, 740),
    );

    await pickAndSample(tester);

    // The result is there...
    expect(find.byType(BestMatchTile), findsOneWidget);
    // ...and the buttons to take another photo are above the fold: the page
    // did not have to be scrolled to reach them.
    final ScrollableState scroll = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    expect(scroll.position.pixels, 0);
    for (final String key in <String>['match-camera', 'match-gallery']) {
      final Rect button = tester.getRect(find.byKey(ValueKey<String>(key)));
      expect(button.top, greaterThanOrEqualTo(0), reason: key);
      expect(button.bottom, lessThanOrEqualTo(740), reason: key);
    }
  });

  testWidgets('before a photo the page shows two equal, full-width actions', (
    WidgetTester tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    await pumpMatch(
      tester,
      picker: picker,
      image: sampledImage(96, 16, <int>[255, 0, 0]),
      size: const Size(360, 740),
    );

    // One line says what Match does, and nothing else competes with the two
    // actions: no small row, no white balance, no canvas.
    expect(find.text(l10n.matchEmptyPhotoMessage), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('match-actions')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('white-balance-start')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey<String>('match-canvas')), findsNothing);

    final Finder camera = find.byKey(const ValueKey<String>('match-camera'));
    final Finder gallery = find.byKey(const ValueKey<String>('match-gallery'));
    final Rect cameraRect = tester.getRect(camera);
    final Rect galleryRect = tester.getRect(gallery);
    final Rect card = tester.getRect(
      find.byKey(const ValueKey<String>('match-empty')),
    );
    // Equal: same width, same height, same kind of button, one above the
    // other. Full width: they fill the empty state (standard button height).
    expect(cameraRect.width, galleryRect.width);
    expect(cameraRect.height, galleryRect.height);
    expect(cameraRect.height, greaterThanOrEqualTo(InkGeometry.buttonHeight));
    expect(cameraRect.left, galleryRect.left);
    expect(galleryRect.top, greaterThan(cameraRect.bottom));
    // The empty state is the standard one (max width 300, centred): the
    // buttons fill its column.
    expect(cameraRect.width, moreOrLessEquals(card.width.clamp(0, 300)));
    expect(cameraRect.center.dx, moreOrLessEquals(card.center.dx));
    for (final Finder button in <Finder>[camera, gallery]) {
      expect(
        tester.widget<InkButton>(button).variant,
        InkButtonVariant.secondary,
      );
      expect(tester.widget<InkButton>(button).onPressed, isNotNull);
    }
    expect(find.text(l10n.matchTakePhotoButton), findsOneWidget);
    expect(find.text(l10n.matchChooseGalleryButton), findsOneWidget);

    await tester.tap(gallery);
    await tester.pumpAndSettle();
    expect(picker.calls, <PhotoSource>[PhotoSource.gallery]);
  });

  testWidgets('a photo replaces the empty state; the row of actions appears', (
    WidgetTester tester,
  ) async {
    await pumpMatch(
      tester,
      picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      image: sampledImage(96, 16, <int>[255, 0, 0]),
      size: const Size(360, 740),
    );
    final Rect header = tester.getRect(find.byType(InkPageHeader));

    await tester.tap(find.byKey(const ValueKey<String>('match-camera')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('match-empty')), findsNothing);
    expect(find.byKey(const ValueKey<String>('match-canvas')), findsOneWidget);
    // The header above did not move, and the page still ends with its
    // privacy line.
    expect(tester.getRect(find.byType(InkPageHeader)), header);
    expect(find.text(l10n.matchPrivacyCaption), findsOneWidget);
    // The row of actions is small and secondary: the page has no loud button,
    // and the fix waits for a photo no more.
    final Finder start = find.byKey(
      const ValueKey<String>('white-balance-start'),
    );
    expect(tester.widget<InkButton>(start).onPressed, isNotNull);
    for (final String key in <String>['match-camera', 'match-gallery']) {
      expect(
        tester.widget<InkButton>(find.byKey(ValueKey<String>(key))).variant,
        InkButtonVariant.smallSecondary,
        reason: key,
      );
    }
  });

  testWidgets('the recent picks show six and the rest in a picker', (
    WidgetTester tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    final AppScope scope = await pumpMatch(
      tester,
      picker: picker,
      // Two colours: a pick is remembered with the colour it was made with.
      image: imageFromRgb(64, 64, <List<int>>[
        for (int y = 0; y < 64; y++)
          for (int x = 0; x < 64; x++)
            x < 32 ? <int>[255, 0, 0] : <int>[0, 0, 255],
      ]),
    );

    Future<void> sampleAt(double fraction) async {
      final Rect canvas = tester.getRect(
        find.byKey(const ValueKey<String>('match-canvas')),
      );
      await tester.tapAt(
        Offset(canvas.left + canvas.width * fraction, canvas.center.dy),
      );
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byKey(const ValueKey<String>('match-camera')));
    await tester.pumpAndSettle();
    await sampleAt(0.25);
    // The best match and its five alternates.
    await tester.tap(find.byType(BestMatchTile).first);
    await tester.pumpAndSettle();
    for (int i = 0; i < 5; i++) {
      await tester.tap(find.byType(MatchResultTile).at(i));
      await tester.pumpAndSettle();
    }
    // Another colour: two more picks.
    await sampleAt(0.75);
    await tester.tap(find.byType(BestMatchTile).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MatchResultTile).first);
    await tester.pumpAndSettle();

    expect(scope.matchHistory.entries, hasLength(8));

    // Six on the page, the rest behind "See all".
    expect(
      find.byWidgetPredicate(
        (Widget w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('match-pick-'),
      ),
      findsNWidgets(6),
    );
    expect(
      find.byKey(const ValueKey<String>('match-history-see-all')),
      findsOneWidget,
    );
    expect(find.text(l10n.matchSeeAll(8)), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('match-history-see-all')),
    );
    await tester.pumpAndSettle();

    // Every pick is in the sheet.
    expect(
      find.byWidgetPredicate(
        (Widget w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('match-history-row-'),
      ),
      findsNWidgets(8),
    );
  });

  stabilityTest('match: header and row of actions never move', (
    WidgetTester tester,
    StabilityEnv env,
  ) async {
    await pumpStability(
      tester,
      env,
      MatchPage(
        picker: FakeImagePickerService(PhotoPicked(tinyPng)),
        decoder: fixedDecoder(widePaperAndInk()),
      ),
    );

    // The empty state is its own slot: it holds the two big actions and is
    // replaced, in place, by the photo and its row. Only the row's own
    // buttons are anchors from the photo on.
    final Finder row = find.byKey(const ValueKey<String>('match-actions'));
    Finder inRow(String key) =>
        find.descendant(of: row, matching: find.byKey(ValueKey<String>(key)));

    Future<void> pickPhoto() async {
      await tester.tap(find.byKey(const ValueKey<String>('match-camera')));
      await tester.pumpAndSettle();
    }

    Future<void> fixWhites() async {
      await tester.tap(
        find.byKey(const ValueKey<String>('white-balance-start')),
      );
      await tester.pumpAndSettle();
      // The left half of the photo is the paper.
      final Rect canvas = tester.getRect(
        find.byKey(const ValueKey<String>('match-canvas')),
      );
      await tester.tapAt(
        Offset(canvas.left + canvas.width / 4, canvas.center.dy),
      );
      await tester.pumpAndSettle();
    }

    await expectStableAcrossSegments(
      tester,
      env: env,
      anchors: <String, Finder>{
        'header': find.byType(InkPageHeader),
        'actions': row,
        'camera': inRow('match-camera'),
        'gallery': inRow('match-gallery'),
        'white balance': inRow('white-balance-start'),
        'canvas': find.byKey(const ValueKey<String>('match-canvas')),
      },
      segments: <StabilitySegment>[
        (name: 'no photo', activate: () async {}),
        (name: 'with photo', activate: pickPhoto),
        (name: 'whites fixed', activate: fixWhites),
      ],
    );
  });

  stabilityTest('match: the empty state fits and is replaced in place', (
    WidgetTester tester,
    StabilityEnv env,
  ) async {
    await pumpStability(
      tester,
      env,
      MatchPage(
        picker: FakeImagePickerService(PhotoPicked(tinyPng)),
        decoder: fixedDecoder(widePaperAndInk()),
      ),
    );
    final Finder empty = find.byKey(const ValueKey<String>('match-empty'));
    final Rect card = tester.getRect(empty);
    final Rect header = tester.getRect(find.byType(InkPageHeader));
    // The card starts right under the header and holds both actions inside
    // its width, in every language.
    expect(card.top, greaterThanOrEqualTo(header.bottom), reason: env.tag);
    for (final String key in <String>['match-camera', 'match-gallery']) {
      final Rect button = tester.getRect(find.byKey(ValueKey<String>(key)));
      expect(button.left, greaterThanOrEqualTo(card.left), reason: env.tag);
      expect(button.right, lessThanOrEqualTo(card.right), reason: env.tag);
      expect(button.height, greaterThanOrEqualTo(InkGeometry.buttonHeight));
    }
    // Nothing overflows.
    expect(tester.takeException(), isNull, reason: env.tag);

    await tester.tap(find.byKey(const ValueKey<String>('match-camera')));
    await tester.pumpAndSettle();
    // Replaced in the same slot: the photo box starts where the card started.
    final Rect canvas = tester.getRect(
      find.byKey(const ValueKey<String>('match-canvas')),
    );
    expect(canvas.top, moreOrLessEquals(card.top + 1, epsilon: 1.01));
    expect(tester.getRect(find.byType(InkPageHeader)), header);
  });

  testWidgets('custom markers with none owned: no whole-range notice', (
    WidgetTester tester,
  ) async {
    final MarkerRepository markers = MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    )..customMarkers = InMemoryCustomMarkerSource(
        customCatalogOf(1, <String, String?>{'A1': 'ff0000', 'A2': '0000ff'}),
      );
    await pumpMatch(
      tester,
      picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      image: sampledImage(64, 64, <int>[255, 0, 0]),
      markers: markers,
      brand: MarkerBrand.custom,
    );
    expect(find.text(l10n.matchSubtitleEmpty), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('match-whole-range')), findsNothing);
  });
}
