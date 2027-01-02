import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';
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

/// A page with a frame cut in [columns] by [rows] cells by thick lines: the
/// cells and the background outside the frame are its zones.
SampledImage _gridPage(int columns, int rows) {
  const int width = pagePixelsWide, height = pagePixelsHigh;
  final Uint8List rgba = Uint8List(width * height * 4);
  bool line(int v, int size, int cells) {
    for (var i = 0; i <= cells; i++) {
      final int at = 20 + (size - 46) * i ~/ cells;
      if (v >= at && v < at + 6) return true;
    }
    return false;
  }

  for (var y = 0, i = 0; y < height; y++) {
    for (var x = 0; x < width; x++, i += 4) {
      final bool ink =
          x >= 20 &&
          x < width - 20 &&
          y >= 20 &&
          y < height - 20 &&
          (line(x, width, columns) || line(y, height, rows));
      final int v = ink ? 30 : 250;
      rgba[i] = v;
      rgba[i + 1] = v;
      rgba[i + 2] = v;
      rgba[i + 3] = 255;
    }
  }
  return SampledImage(width: width, height: height, rgba: rgba);
}

final FinderBase<SemanticsNode> _canvasNode = find.semantics.byLabel(
  RegExp('^Page to paint'),
);

SemanticsData _spoken() => _canvasNode.evaluate().single.getSemanticsData();

/// The labels of the custom actions of the canvas.
List<String?> _customActions() => <String?>[
  for (final int id in _spoken().customSemanticsActionIds ?? const <int>[])
    CustomSemanticsAction.getAction(id)!.label,
];

void _custom(WidgetTester tester, String label) {
  final int id = _spoken().customSemanticsActionIds!.firstWhere(
    (int id) => CustomSemanticsAction.getAction(id)!.label == label,
  );
  tester.semantics.performAction(
    _canvasNode,
    SemanticsAction.customAction,
    args: id,
  );
}

/// The page painted and its zones ready to be walked by a screen reader.
Future<(PageTrySession, String)> _readPage(
  WidgetTester tester, {
  SampledImage? page,
}) async {
  final PageTrySession session = fakeSession(page: page);
  final AppScope scope = await pumpPageTry(tester, session);
  await settle(tester, () => session.collection != null);
  await openPaintStage(tester, session);
  await tester.pumpAndSettle();
  await settle(tester, () => _spoken().value.isNotEmpty);
  final NameDisplayMode names = scope.settings.nameDisplayMode;
  // A marker that shows on the white of the page.
  final MarkerColor marker = session.sourceColors.firstWhere(
    (MarkerColor c) => c.hex != session.selected!.hex,
  );
  session.selectColor(marker);
  await tester.pump();
  return (
    session,
    '${marker.displayCode(names)}, ${marker.displayName(names)}',
  );
}

Future<void> _step(WidgetTester tester, {bool back = false}) async {
  back
      ? tester.semantics.decrease(_canvasNode)
      : tester.semantics.increase(_canvasNode);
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

  testWidgets('a screen reader walks the zones and paints only one', (
    WidgetTester tester,
  ) async {
    final (PageTrySession session, String marker) = await _readPage(tester);
    expect(_spoken().label, contains('3 zones'));
    expect(_spoken().value, 'Zone 1 of 3, centre left, unpainted');
    expect(_spoken().increasedValue, 'Zone 2 of 3, centre left, unpainted');
    expect(
      _spoken().hint,
      'Swipe up or down to change zone. Double tap to paint or erase it.',
    );
    expect(_customActions(), isEmpty);

    await _step(tester);
    await _step(tester);
    expect(_spoken().value, 'Zone 3 of 3, centre right, unpainted');
    expect(_spoken().decreasedValue, 'Zone 2 of 3, centre left, unpainted');

    tester.semantics.tap(_canvasNode);
    await settle(tester, () => session.revision > 0);
    await tester.pumpAndSettle();
    expect(_spoken().value, 'Zone 3 of 3, centre right, $marker');
    expect(await tilePixel(tester, session, 260, 240), isNot([255, 255, 255]));
    expect(await tilePixel(tester, session, leftZonePixel.x, leftZonePixel.y), [
      255,
      255,
      255,
    ]);
    expect(await tilePixel(tester, session, 5, 240), [255, 255, 255]);

    // Undone from the button, the screen reader stays on the zone.
    unawaited(session.undo());
    await settle(tester, () => session.revision > 1);
    await tester.pumpAndSettle();
    expect(_spoken().value, 'Zone 3 of 3, centre right, unpainted');
  });

  testWidgets('zones are read top to bottom and the ends hold', (
    WidgetTester tester,
  ) async {
    await _readPage(tester, page: _gridPage(2, 2));
    const List<String> places = <String>[
      'top left',
      'top right',
      'centre left',
      'bottom left',
      'bottom right',
    ];
    bool offers(SemanticsAction action) => _spoken().hasAction(action);
    expect(_spoken().value, 'Zone 1 of 5, top left, unpainted');
    // Nothing before the first zone: the screen reader says so itself.
    expect(offers(SemanticsAction.decrease), isFalse);
    expect(offers(SemanticsAction.increase), isTrue);
    for (var i = 1; i < places.length; i++) {
      await _step(tester);
      expect(_spoken().value, 'Zone ${i + 1} of 5, ${places[i]}, unpainted');
    }
    expect(offers(SemanticsAction.increase), isFalse);
    expect(offers(SemanticsAction.decrease), isTrue);
    await _step(tester, back: true);
    expect(_spoken().value, 'Zone 4 of 5, bottom left, unpainted');
    // Five zones: no jumps of ten.
    expect(_customActions(), isEmpty);
  });

  testWidgets('the screen reader erases a zone and asks about its marker', (
    WidgetTester tester,
  ) async {
    final (PageTrySession session, String marker) = await _readPage(tester);
    await _step(tester);
    tester.semantics.tap(_canvasNode);
    await settle(tester, () => session.hasPaint);
    await tester.pumpAndSettle();
    expect(_spoken().value, 'Zone 2 of 3, centre left, $marker');

    expect(_customActions(), <String>['Marker of this zone']);
    _custom(tester, 'Marker of this zone');
    await settle(
      tester,
      () => find.text('Change marker').evaluate().isNotEmpty,
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Change marker'), findsNothing);

    session.setTool(PageTryTool.erase);
    await tester.pump();
    tester.semantics.tap(_canvasNode);
    await settle(tester, () => !session.hasPaint);
    await tester.pumpAndSettle();
    expect(_spoken().value, 'Zone 2 of 3, centre left, unpainted');
    expect(_customActions(), isEmpty);
  });

  testWidgets('a busy page can be walked ten zones at a time', (
    WidgetTester tester,
  ) async {
    await _readPage(tester, page: _gridPage(4, 4));
    const String on = 'Forward 10 zones', back = 'Back 10 zones';
    expect(_customActions(), <String>[on]);
    _custom(tester, on);
    await tester.pump();
    expect(_spoken().value, startsWith('Zone 11 of 17,'));
    expect(_customActions(), <String>[on, back]);
    _custom(tester, on);
    await tester.pump();
    expect(_spoken().value, startsWith('Zone 17 of 17,'));
    expect(_customActions(), <String>[back]);
    _custom(tester, back);
    await tester.pump();
    expect(_spoken().value, startsWith('Zone 7 of 17,'));
    _custom(tester, back);
    await tester.pump();
    expect(_spoken().value, startsWith('Zone 1 of 17,'));
  });

  testWidgets('the zone being read comes into view and is outlined', (
    WidgetTester tester,
  ) async {
    final (PageTrySession session, _) = await _readPage(
      tester,
      page: _gridPage(2, 2),
    );
    expect(key('page-try-zone-outline'), findsNothing);
    await _spread(tester, ratio: 6);
    final PageTryCanvasState canvas = _canvas(tester);
    final Size size = tester.getSize(find.byType(PageTryCanvas));
    // A point well inside the top left cell.
    bool inView() => (Offset.zero & size).contains(
      canvas.offset + const Offset(101, 130) * canvas.zoom,
    );
    expect(inView(), isFalse);
    await _step(tester);
    await _step(tester, back: true);
    expect(inView(), isTrue);
    expect(key('page-try-zone-outline'), findsOneWidget);

    // Leaving the app and coming back keeps the zone.
    await _step(tester);
    await tester.runAsync(session.suspend);
    await tester.pump();
    await tester.runAsync(session.resume);
    await settle(tester, () => !session.suspended && !session.loadingTiles);
    await tester.pumpAndSettle();
    expect(_spoken().value, 'Zone 2 of 5, top right, unpainted');

    // Another page starts from its first zone.
    await tester.runAsync(session.discard);
    await openPaintStage(tester, session);
    await tester.pumpAndSettle();
    await settle(tester, () => _spoken().value.isNotEmpty);
    expect(_spoken().value, 'Zone 1 of 5, top left, unpainted');
    expect(key('page-try-zone-outline'), findsNothing);
  });

  testWidgets('with no marker chosen a tap says what is missing', (
    WidgetTester tester,
  ) async {
    // The canvas alone: no collection is read, so no marker is chosen.
    final PageTrySession session = fakeSession();
    await openPaintStage(tester, session);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        home: ListenableBuilder(
          listenable: session,
          builder: (BuildContext context, _) =>
              PageTryCanvas(session: session, semanticLabel: 'Page to paint'),
        ),
      ),
    );
    await settle(tester, () => _spoken().value.isNotEmpty);
    expect(session.selected, isNull);
    tester.takeAnnouncements();
    tester.semantics.tap(_canvasNode);
    await tester.pump();
    expect(tester.takeAnnouncements().map((a) => a.message), <String>[
      'Pick a colour to start',
    ]);
    expect(session.hasPaint, isFalse);
    await tester.runAsync(session.discard);
  });

  testWidgets('with no screen reader the zones are never worked out', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _paintPage(tester);
    await tester.tapAt(
      canvasPoint(tester, session, leftZonePixel.x, leftZonePixel.y),
    );
    await settle(tester, () => session.revision > 0);
    expect(session.zones, isNull);
    expect(key('page-try-zone-outline'), findsNothing);
  }, semanticsEnabled: false);
}
