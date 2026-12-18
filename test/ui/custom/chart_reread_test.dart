import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/chart_manifest.dart';
import 'package:ink_lab/core/chart_reading/chart_reader.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/layout_rect.dart';
import 'package:ink_lab/core/line_art/page_warp.dart';
import 'package:ink_lab/ui/pages/custom/chart_read/chart_read_engine.dart';
import 'package:ink_lab/ui/pages/custom/chart_read/chart_reread_page.dart';
import 'package:ink_lab/ui/pages/custom/chart_read/chart_review.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';

import '../../core/chart_reading/chart_fixtures.dart';
import '../../support/l10n.dart';
import 'chart_read_support.dart';
import 'custom_ui_support.dart';

// Reading one box again with the loupe (spec §4.7 step 5, §7.7): the photo is
// shown turned, the finger lands in turned coordinates, and the colour comes
// from the right pixels of the photo as decoded.

Future<({ChartReview review, Uint8List bytes, DecodedPhoto photo})> _review(
  WidgetTester tester,
) async {
  final ChartPhotos photos = await ChartPhotos.of(tester);
  final DecodedPhoto photo = (await tester.runAsync(
    () => decodePhotoForCrop(photos.main, maxDimension: 1600),
  ))!;
  final PagePixels pixels = (
    rgba: photo.pixels.rgba,
    width: photo.pixels.width,
    height: photo.pixels.height,
  );
  const DirectChartReadEngine engine = DirectChartReadEngine();
  final ChartStart start = await engine.findStart(pixels);
  expect(start.snapped, isTrue);
  final ChartPageOutcome outcome = await engine.read(
    ChartReadRequest(
      photo: pixels,
      corners: start.quad,
      setId: fixtureSetId,
      catalog: fixtureCatalog(),
      manifests: <ChartManifest>[fixtureManifest],
    ),
  );
  return (
    review: ChartReview(outcome as ChartPageRead, pixels),
    bytes: photos.main,
    photo: photo,
  );
}

/// Where box [index] is on the screen when the photo is shown turned by
/// [turns] in the canvas at [bounds].
Offset _boxOnScreen(
  ChartReview review,
  int index,
  int turns,
  Rect bounds,
  SampledImage image,
) {
  final LayoutRect box = ReadableChart.slots[index].box;
  final math.Point<double> source = review.page.mapping.chartToPhoto(
    box.left + box.width / 2,
    box.top + box.height / 2,
  );
  final math.Point<double> turned = sourceToTurned(
    source,
    turns,
    image.width,
    image.height,
  );
  final Rect fitted = containRect(
    bounds.size,
    turns.isOdd ? 1 / image.aspectRatio : image.aspectRatio,
  );
  return bounds.topLeft +
      fitted.topLeft +
      Offset(turned.x * fitted.width, turned.y * fitted.height);
}

void main() {
  tearDown(tearDownCustom);

  for (final int turns in <int>[0, 1, 2, 3]) {
    testWidgets('a tap inside the box reads it again, photo turned $turns', (
      tester,
    ) async {
      final made = await _review(tester);
      final ChartReview review = made.review;
      bool? changed;
      await CustomHarness.pump(
        tester,
        Launcher(
          onOpen: (BuildContext c) async {
            changed = await ChartRereadPage.open(
              c,
              review: review,
              index: 12,
              bytes: made.bytes,
              image: made.photo.pixels,
              quarterTurns: turns,
            );
          },
        ),
      );
      await tester.tap(byKey('launch'));
      await tester.pumpAndSettle();
      // The photo is decoded and uploaded by the engine, outside fake time.
      await settle(tester, () => find.byType(Image).evaluate().isNotEmpty);
      final Rect bounds = tester.getRect(find.byKey(ChartRereadPage.photoKey));

      // Outside the box (the box next to it): nothing changes.
      final ChartReviewRow row = review.rows[12];
      final String? before = row.hex;
      await tester.tapAt(
        _boxOnScreen(review, 13, turns, bounds, made.photo.pixels),
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.chartReadTapBox(row.code)), findsOneWidget);
      expect(row.hex, before);
      expect(changed, isNull);

      // Inside it: the colour is read from the box and the row is ready.
      await tester.tapAt(
        _boxOnScreen(review, 12, turns, bounds, made.photo.pixels),
      );
      await tester.pumpAndSettle();
      expect(changed, isTrue);
      expect(row.status, ChartBoxStatus.ready);
      expect(row.reread, isTrue);
      expect(row.ticked, isTrue);
      expect(deltaEHex(row.hex!, ChartPhotos.veryLight), lessThan(8));
    });
  }
}
