import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/chart_manifest.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/ui/pages/custom/chart_read/chart_read_page.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';

import '../../core/chart_reading/chart_fixtures.dart';
import '../../support/l10n.dart';
import 'chart_read_support.dart';
import 'custom_ui_support.dart';

// Reading a printed chart from a photo, end to end (spec §4.7, §11): the real
// renderer's page, photographed with perspective, a cast, vignetting and
// noise; the corners found on the marks; the review; saving through the
// service. The reader runs in the test's own isolate (`DirectChartReadEngine`).

void main() {
  tearDown(tearDownCustom);

  testWidgets('photo → corners on the marks → review → save → Undo', (
    tester,
  ) async {
    final ChartPhotos photos = await ChartPhotos.of(tester);
    final CustomHarness h = await pumpChartRead(
      tester,
      picker: pickerOf(photos.main),
      manifests: <ChartManifest>[fixtureManifest],
    );
    expect(find.text(l10n.chartReadPage), findsWidgets);
    await choosePhoto(tester);
    // The handles went onto the black squares by themselves.
    expect(find.text(l10n.chartReadCornersFound), findsOneWidget);

    await readPage(tester);
    expect(find.text(l10n.chartReadFound(1, 2)), findsOneWidget);
    expect(byKey('chart-review-list'), findsOneWidget);
    // Box 5 was left empty, box 9 half painted, box 12 very pale.
    Finder row(int i) => byKey('chart-review-row-$i');
    Future<void> show(int i) => tester.scrollUntilVisible(
      row(i),
      120,
      scrollable: find.descendant(
        of: byKey('chart-review-list'),
        matching: find.byType(Scrollable),
      ),
    );
    await show(5);
    expect(
      find.descendant(
        of: row(5),
        matching: find.text(l10n.chartReadStatusEmpty),
      ),
      findsOneWidget,
    );
    await show(9);
    expect(
      find.descendant(
        of: row(9),
        matching: find.text(l10n.chartReadStatusUneven),
      ),
      findsOneWidget,
    );
    await tester.drag(byKey('chart-review-list'), const Offset(0, 4000));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: row(0),
        matching: find.text(l10n.chartReadStatusReady),
      ),
      findsOneWidget,
    );
    // Only the ready boxes are ticked: 36 − empty − uneven − very light (a
    // marker without colour gets ticked when very light, so 12 is ticked).
    const int ticked = 34;
    expect(find.text(l10n.chartReadSave(ticked)), findsOneWidget);

    await tester.tap(byKey('chart-review-save'));
    await tester.pump();
    await settle(
      tester,
      () =>
          h.catalog.markers.values
              .where((CustomMarker m) => m.hasColor)
              .length >=
          ticked,
    );
    await tester.pumpAndSettle();
    // The colours came from paper, and are within a few ΔE of what was painted.
    for (int i = 0; i < 36; i++) {
      final CustomMarker m = h.catalog.markers['C${i + 1}']!;
      if (i == 5 || i == 9) {
        expect(m.hasColor, isFalse, reason: 'C${i + 1}');
        continue;
      }
      expect(m.source, CustomColorSource.chart);
      final String painted = i == 12
          ? ChartPhotos.veryLight
          : fixturePalette[i];
      expect(deltaEHex(m.hex!, painted), lessThan(8), reason: 'C${i + 1}');
    }
    expect(find.text(l10n.chartReadSaved(ticked)), findsOneWidget);
    // One page of two saved: the next one is offered.
    expect(byKey('chart-review-next'), findsOneWidget);
    expect(
      tester.getBottomLeft(find.byType(SnackBar)).dy,
      lessThanOrEqualTo(tester.getTopLeft(byKey('chart-review-next')).dy),
    );

    await tester.tap(find.text(l10n.paletteUndoButton));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pumpAndSettle();
    expect(
      h.catalog.markers.values.where((CustomMarker m) => m.hasColor),
      isEmpty,
    );
    // The same reading offers Save again, instead of the next page.
    expect(byKey('chart-review-next'), findsNothing);
    expect(byKey('chart-review-save'), findsOneWidget);
    expect(find.text(l10n.chartReadSave(ticked)), findsOneWidget);
  });

  testWidgets('colours that would replace others ask first; Keep mine keeps '
      'them', (tester) async {
    final ChartPhotos photos = await ChartPhotos.of(tester);
    final CustomHarness h = await pumpChartRead(
      tester,
      picker: pickerOf(photos.main),
      manifests: <ChartManifest>[fixtureManifest],
      coloured: <int>{0, 1, 2},
    );
    await choosePhoto(tester);
    await readPage(tester);
    // The old colour sits next to the new one.
    expect(byKey('chart-read-swatch-split'), findsWidgets);
    // Both halves have their colour: the swatch is not collapsed.
    final Finder halves = find.descendant(
      of: byKey('chart-read-swatch-split').first,
      matching: find.byType(ColoredBox),
    );
    expect(halves, findsNWidgets(2));
    for (final Element half in halves.evaluate()) {
      expect((half.renderObject! as RenderBox).size.height, greaterThan(40));
    }
    await tester.tap(byKey('chart-review-save'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.chartReadReplaceTitle(3)), findsOneWidget);
    await tester.tap(byKey('chart-replace-keep'));
    await tester.pump();
    await settle(tester, () => h.catalog.markers['C4']!.hasColor);
    await tester.pumpAndSettle();
    expect(h.catalog.markers['C1']!.hex, '336699');
    expect(h.catalog.markers['C2']!.hex, '336699');
    expect(h.catalog.markers['C4']!.hasColor, isTrue);
  });

  testWidgets('Replace writes over the colours the markers have', (
    tester,
  ) async {
    final ChartPhotos photos = await ChartPhotos.of(tester);
    final CustomHarness h = await pumpChartRead(
      tester,
      picker: pickerOf(photos.main),
      manifests: <ChartManifest>[fixtureManifest],
      coloured: <int>{0},
    );
    await choosePhoto(tester);
    await readPage(tester);
    await tester.tap(byKey('chart-review-save'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.chartReadReplaceTitle(1)), findsOneWidget);
    await tester.tap(byKey('chart-replace-confirm'));
    await tester.pump();
    await settle(tester, () => h.catalog.markers['C1']!.hex != '336699');
    await tester.pumpAndSettle();
    expect(
      deltaEHex(h.catalog.markers['C1']!.hex!, fixturePalette[0]),
      lessThan(8),
    );
  });

  testWidgets('a page of another set offers to read it there', (tester) async {
    final ChartPhotos photos = await ChartPhotos.of(tester);
    await pumpChartRead(
      tester,
      picker: pickerOf(photos.other),
      manifests: <ChartManifest>[fixtureManifest, otherSetManifest],
    );
    await choosePhoto(tester);
    await readPage(tester);
    expect(find.text(l10n.chartReadOtherSet('Studio 48')), findsOneWidget);
    expect(byKey('chart-review-list'), findsNothing);
    await tester.tap(byKey('chart-read-notice-action'));
    await tester.pump();
    await settle(
      tester,
      () => byKey('chart-review-list').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.chartReadFound(1, 1)), findsOneWidget);
    expect(find.text('C41'), findsOneWidget);
    expect(find.text('C42'), findsOneWidget);
  });

  testWidgets('a chart this phone did not print: Choose page reads it by the '
      'codes', (tester) async {
    final ChartPhotos photos = await ChartPhotos.of(tester);
    await pumpChartRead(
      tester,
      picker: pickerOf(photos.unknown),
      manifests: <ChartManifest>[fixtureManifest],
    );
    await choosePhoto(tester);
    await readPage(tester);
    expect(find.text(l10n.chartReadUnknown), findsOneWidget);
    await tester.tap(byKey('chart-read-choose'));
    await tester.pumpAndSettle();
    // This set's prints, with their pages.
    expect(byKey('chart-choose-${fixtureManifest.id}-0'), findsOneWidget);
    expect(byKey('chart-choose-${fixtureManifest.id}-1'), findsOneWidget);
    await tester.tap(byKey('chart-choose-${fixtureManifest.id}-0'));
    await tester.pumpAndSettle();
    // The full code list, in print order, four to a row.
    expect(find.text(l10n.chartReadConfirmCodes), findsOneWidget);
    expect(find.text('C1'), findsOneWidget);
    expect(find.text('C36'), findsOneWidget);
    await tester.tap(byKey('chart-choose-confirm'));
    await tester.pump();
    await settle(
      tester,
      () => byKey('chart-review-list').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.chartReadChosenByHand), findsOneWidget);
    expect(find.text(l10n.chartReadFound(1, 2)), findsOneWidget);
  });

  testWidgets('Choose page with no print saved says so', (tester) async {
    final ChartPhotos photos = await ChartPhotos.of(tester);
    await pumpChartRead(tester, picker: pickerOf(photos.unknown));
    await choosePhoto(tester);
    await readPage(tester);
    expect(find.text(l10n.chartReadUnknown), findsOneWidget);
    await tester.tap(byKey('chart-read-choose'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.chartReadNoPrints), findsOneWidget);
  });

  testWidgets('a photo that is too dark is refused with the reason', (
    tester,
  ) async {
    final ChartPhotos photos = await ChartPhotos.of(tester);
    await pumpChartRead(
      tester,
      picker: pickerOf(photos.dark),
      manifests: <ChartManifest>[fixtureManifest],
    );
    await choosePhoto(tester);
    await readPage(tester);
    expect(find.text(l10n.chartReadTooDark), findsOneWidget);
    // The page stays where it is: the corners can still be moved.
    expect(byKey('chart-read-go'), findsOneWidget);
    expect(byKey('chart-review-list'), findsNothing);
  });

  testWidgets('leaving with colours not saved asks first', (tester) async {
    final ChartPhotos photos = await ChartPhotos.of(tester);
    await pumpChartRead(
      tester,
      picker: pickerOf(photos.main),
      manifests: <ChartManifest>[fixtureManifest],
    );
    await choosePhoto(tester);
    await readPage(tester);
    final NavigatorState navigator = tester.state(find.byType(Navigator).first);
    await navigator.maybePop();
    await tester.pumpAndSettle();
    expect(find.text(l10n.chartReadDiscardTitle), findsOneWidget);
    await tester.tap(byKey('chart-discard-stay'));
    await tester.pumpAndSettle();
    expect(byKey('chart-review-list'), findsOneWidget);
    await navigator.maybePop();
    await tester.pumpAndSettle();
    await tester.tap(byKey('chart-discard-confirm'));
    await tester.pumpAndSettle();
    expect(find.byType(ChartReadPage), findsNothing);
  });

  testWidgets('the photo cannot be opened: the note says why, the buttons '
      'stay', (tester) async {
    await ChartPhotos.of(tester);
    await pumpChartRead(
      tester,
      picker: FakePicker(const PhotoPickDenied(PhotoSource.camera)),
    );
    await tester.tap(byKey('chart-read-camera'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.matchCameraDenied), findsOneWidget);
    expect(byKey('chart-read-gallery'), findsOneWidget);
  });
}
