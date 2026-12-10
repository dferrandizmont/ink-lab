import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_canvas.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

/// The page painted: a session at the paint stage and the page on screen.
Future<PageTrySession> _paintPage(WidgetTester tester) async {
  final PageTrySession session = fakeSession();
  await pumpPageTry(tester, session);
  await settle(tester, () => session.collection != null);
  await openPaintStage(tester, session);
  await tester.pumpAndSettle();
  return session;
}

PageTryCanvasState _canvas(WidgetTester tester) =>
    tester.state<PageTryCanvasState>(find.byType(PageTryCanvas));

/// Zooms the canvas by spreading two fingers around its centre.
Future<void> _spread(WidgetTester tester, {double ratio = 3}) async {
  final Offset centre = tester.getCenter(find.byType(PageTryCanvas));
  final TestGesture first = await tester.startGesture(
    centre + const Offset(-20, 0),
    pointer: 11,
  );
  final TestGesture second = await tester.startGesture(
    centre + const Offset(20, 0),
    pointer: 12,
  );
  await first.moveTo(centre + Offset(-20 * ratio, 0));
  await second.moveTo(centre + Offset(20 * ratio, 0));
  await first.up();
  await second.up();
  await tester.pump();
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  testWidgets('a clean tap paints, dragging the page does not', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _paintPage(tester);
    final Offset zone = canvasPoint(
      tester,
      session,
      leftZonePixel.x,
      leftZonePixel.y,
    );

    // The page fits the canvas: a drag cannot move it and does not paint.
    final PageTryCanvasState canvas = _canvas(tester);
    final double fit = canvas.zoom;
    await tester.dragFrom(zone, const Offset(60, 40));
    await tester.pump(const Duration(milliseconds: 200));
    expect(session.revision, 0);
    expect(canvas.zoom, fit);

    // Zoomed in, the page follows the finger and still nothing is painted.
    await _spread(tester);
    expect(canvas.zoom, closeTo(fit * 3, 1e-9));
    final Offset before = canvas.offset;
    await tester.dragFrom(
      tester.getCenter(find.byType(PageTryCanvas)),
      const Offset(-40, -30),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(canvas.offset, isNot(before));
    expect(session.revision, 0);
    expect(session.canUndo, isFalse);

    // A tap on the zone paints it.
    await tester.tapAt(tester.getCenter(find.byType(PageTryCanvas)));
    await settle(tester, () => session.revision > 0);
    expect(session.canUndo, isTrue);
  });

  testWidgets('the magnifier closes without painting or erasing', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _paintPage(tester);
    final Offset zone = canvasPoint(
      tester,
      session,
      leftZonePixel.x,
      leftZonePixel.y,
    );
    expect(key('page-try-loupe'), findsNothing);

    Future<void> inspect() async {
      final int revision = session.revision;
      final TestGesture press = await tester.startGesture(zone);
      await tester.pump(const Duration(milliseconds: 700));
      expect(key('page-try-loupe'), findsOneWidget);
      await press.moveBy(const Offset(4, 3));
      await tester.pump();
      expect(key('page-try-loupe'), findsOneWidget);
      await press.up();
      await tester.pump();
      expect(key('page-try-loupe'), findsNothing);
      // Wait for the engine queue, so an accidental edit cannot pass the test
      // by reaching the UI later than the lift.
      int? savedRevision;
      unawaited(
        session.capturePage().then((page) {
          savedRevision = page!.snapshot.paintState['revision']! as int;
        }),
      );
      await settle(tester, () => savedRevision != null);
      expect(savedRevision, revision);
      expect(session.revision, revision);
    }

    await inspect();
    expect(session.canUndo, isFalse);
    await tester.tapAt(zone);
    await settle(tester, () => session.revision > 0);
    session.setTool(PageTryTool.erase);
    await inspect();
    expect(session.hasPaint, isTrue);
  });

  testWidgets('a second finger cancels the tap and the long press', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _paintPage(tester);
    final Offset zone = canvasPoint(
      tester,
      session,
      leftZonePixel.x,
      leftZonePixel.y,
    );
    final TestGesture first = await tester.startGesture(zone, pointer: 21);
    final TestGesture second = await tester.startGesture(
      zone + const Offset(30, 0),
      pointer: 22,
    );
    await tester.pump(const Duration(milliseconds: 700));
    expect(key('page-try-loupe'), findsNothing);
    await second.up();
    await first.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(session.revision, 0);
  });

  testWidgets('the zoom stays between the whole page and ten times', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _paintPage(tester);
    final PageTryCanvasState canvas = _canvas(tester);
    final double fit = canvas.zoom;
    await _spread(tester, ratio: 40);
    expect(canvas.zoom, pageTryMaxZoom);
    await _spread(tester, ratio: 0.2);
    await _spread(tester, ratio: 0.2);
    expect(canvas.zoom, greaterThanOrEqualTo(fit));
    // "Fit to screen" from the menu goes back to the whole page.
    await _spread(tester, ratio: 3);
    await tester.tap(key('page-try-overflow'));
    await tester.pumpAndSettle();
    await tester.tap(key('page-try-fit'));
    await tester.pumpAndSettle();
    expect(canvas.zoom, fit);
    expect(session.revision, 0);
  });

  testWidgets('a tap on a thin stroke finds a zone, a tap outside does not', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _paintPage(tester);
    // A frame stroke of the drawing (x 20-25) and the white beyond the page.
    await tester.tapAt(canvasPoint(tester, session, 22, 240));
    await settle(tester, () => session.revision > 0);
    final int revision = session.revision;
    final Rect box = tester.getRect(find.byType(PageTryCanvas));
    await tester.tapAt(Offset(box.left + 1, box.top + 1));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    expect(session.revision, revision);
    expect(tester.takeException(), isNull);
  });
}
