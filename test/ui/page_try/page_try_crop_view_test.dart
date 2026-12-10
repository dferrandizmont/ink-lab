import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/line_art/page_quad.dart'
    show PageQuadEvidence, PageQuadSuggestion;
import 'package:ink_lab/ui/pages/page_try/page_try_crop.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_crop_view.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

Future<ui.Image> _photo(WidgetTester tester, int width, int height) async {
  final Uint8List rgba = Uint8List(width * height * 4)
    ..fillRange(0, width * height * 4, 200);
  return (await tester.runAsync(() {
    final Completer<ui.Image> done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      width,
      height,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    return done.future;
  }))!;
}

/// The view alone, in a box of [size], with the crop it reports.
Future<ValueNotifier<PageTryCrop>> _pumpView(
  WidgetTester tester,
  ui.Image photo, {
  Size size = const Size(400, 500),
  PageTryCrop crop = const PageTryCrop(),
  bool dark = false,
}) async {
  final ValueNotifier<PageTryCrop> value = ValueNotifier<PageTryCrop>(crop);
  addTearDown(value.dispose);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: dark ? AppTheme.dark() : AppTheme.light(),
      home: Scaffold(
        body: Center(
          child: SizedBox.fromSize(
            size: size,
            child: ValueListenableBuilder<PageTryCrop>(
              valueListenable: value,
              builder: (BuildContext context, PageTryCrop crop, _) =>
                  PageTryCropView(
                    photo: photo,
                    crop: crop,
                    semanticLabel: 'crop',
                    onChanged: (PageTryCrop next) => value.value = next,
                  ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return value;
}

/// The corner [index] on screen, for a photo that fills [bounds] at [scale].
Offset _corner(WidgetTester tester, Size bounds, int index, PageTryCrop crop) {
  final Rect view = tester.getRect(key('page-try-crop'));
  final double scale = <double>[
    (view.width - 2 * pageTryCropMargin) / bounds.width,
    (view.height - 2 * pageTryCropMargin) / bounds.height,
  ].reduce((double a, double b) => a < b ? a : b);
  final Offset size = Offset(bounds.width, bounds.height) * scale;
  final Offset p = crop.corners[index];
  return view.center - size / 2 + Offset(p.dx * size.dx, p.dy * size.dy);
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  group('movePageTryCorner', () {
    const Size size = Size(300, 400);
    const List<Offset> square = PageTryCrop.fullPhoto;

    test('keeps the corner on the photo', () {
      final List<Offset> moved = movePageTryCorner(
        square,
        0,
        const Offset(-0.5, -2),
        size,
      );
      expect(moved[0], Offset.zero);
      expect(moved.sublist(1), square.sublist(1));
    });

    test('moves a corner anywhere that keeps the cut convex', () {
      final List<Offset> moved = movePageTryCorner(
        square,
        2,
        const Offset(0.6, 0.7),
        size,
      );
      expect(moved[2], const Offset(0.6, 0.7));
      expect(moved[0], square[0]);
    });

    test('never lets the cut fold over itself', () {
      // Bottom-right dragged over the top-left corner: past the point where
      // the cut would turn concave, the corner stops.
      final List<Offset> moved = movePageTryCorner(
        square,
        2,
        const Offset(-0.5, -0.5),
        size,
      );
      expect(moved[2].dx, greaterThan(0));
      expect(moved[2].dy, greaterThan(0));
      expect(_cornersConvex(moved, size), isTrue);
    });

    test('keeps every side at least as long as a handle needs', () {
      final List<Offset> moved = movePageTryCorner(
        square,
        1,
        const Offset(0.01, 0),
        size,
      );
      final double side = (moved[1] - moved[0]).dx.abs() * size.width;
      expect(side, greaterThanOrEqualTo(24 - 1e-6));
    });

    test('slides along a limit when the finger goes along it', () {
      // The top-right corner stops where the cut would fold; a finger that
      // keeps going down still takes it down to the limit, not nowhere.
      final List<Offset> start = movePageTryCorner(
        square,
        1,
        const Offset(0.01, 0),
        size,
      );
      final List<Offset> down = movePageTryCorner(
        start,
        1,
        Offset(start[1].dx, 0.3),
        size,
      );
      expect(down[1].dy, greaterThan(start[1].dy));
      expect(_cornersConvex(down, size), isTrue);
    });
  });

  testWidgets('dragging a handle moves that corner and keeps the others', (
    WidgetTester tester,
  ) async {
    final ui.Image photo = await _photo(tester, 400, 500);
    final ValueNotifier<PageTryCrop> crop = await _pumpView(tester, photo);
    const Size bounds = Size(400, 500);
    final Offset start = _corner(tester, bounds, 2, crop.value);
    // The finger lands 15 dp off the corner: the corner keeps that distance
    // instead of jumping under the finger.
    final TestGesture finger = await tester.startGesture(
      start + const Offset(15, 10),
    );
    await finger.moveBy(const Offset(-60, -80));
    await tester.pump();
    final Offset after = _corner(tester, bounds, 2, crop.value);
    expect((after - (start + const Offset(-60, -80))).distance, lessThan(0.5));
    expect(crop.value.corners[0], Offset.zero);
    expect(crop.value.corners[1], const Offset(1, 0));
    expect(crop.value.corners[3], const Offset(0, 1));
    await finger.up();
    await tester.pump();
  });

  testWidgets('a corner stops at the edge of the photo', (
    WidgetTester tester,
  ) async {
    final ui.Image photo = await _photo(tester, 400, 500);
    final ValueNotifier<PageTryCrop> crop = await _pumpView(tester, photo);
    final Offset start = _corner(tester, const Size(400, 500), 2, crop.value);
    await tester.dragFrom(start, const Offset(40, 40));
    await tester.pump();
    expect(crop.value.corners[2], const Offset(1, 1));
  });

  testWidgets('the loupe shows while a corner is held and not above the '
      'finger when there is no room', (WidgetTester tester) async {
    final ui.Image photo = await _photo(tester, 400, 500);
    final ValueNotifier<PageTryCrop> crop = await _pumpView(tester, photo);
    expect(key('page-try-crop-loupe'), findsNothing);
    const Size bounds = Size(400, 500);
    final Rect view = tester.getRect(key('page-try-crop'));

    // Top-left, near the top edge: the loupe goes below the finger.
    final Offset topLeft = _corner(tester, bounds, 0, crop.value);
    final TestGesture finger = await tester.startGesture(topLeft);
    await finger.moveBy(const Offset(30, 30));
    await tester.pump();
    expect(key('page-try-crop-loupe'), findsOneWidget);
    final Rect loupe = tester.getRect(key('page-try-crop-loupe'));
    final Offset where = topLeft + const Offset(30, 30);
    expect(loupe.contains(where), isFalse);
    expect(loupe.top, greaterThan(where.dy));
    expect(
      view.contains(loupe.topLeft) && view.contains(loupe.bottomRight),
      isTrue,
    );
    await finger.up();
    await tester.pump();
    expect(key('page-try-crop-loupe'), findsNothing);

    // Bottom-right, near the bottom edge: the loupe goes above it.
    final Offset bottomRight = _corner(tester, bounds, 2, crop.value);
    final TestGesture second = await tester.startGesture(bottomRight);
    await second.moveBy(const Offset(-30, -30));
    await tester.pump();
    final Rect above = tester.getRect(key('page-try-crop-loupe'));
    expect(above.bottom, lessThan((bottomRight + const Offset(-30, -30)).dy));
    await second.up();
    await tester.pump();
  });

  testWidgets('each handle has a name and moves with accessibility actions', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    final ui.Image photo = await _photo(tester, 400, 500);
    final ValueNotifier<PageTryCrop> crop = await _pumpView(tester, photo);
    for (final String label in <String>[
      'Top-left corner',
      'Top-right corner',
      'Bottom-right corner',
      'Bottom-left corner',
    ]) {
      expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
    }
    final SemanticsNode node = tester.getSemantics(
      find.bySemanticsLabel('Bottom-right corner'),
    );
    final Map<CustomSemanticsAction, VoidCallback> actions =
        <CustomSemanticsAction, VoidCallback>{};
    final SemanticsData data = node.getSemanticsData();
    for (final int id in data.customSemanticsActionIds ?? const <int>[]) {
      final CustomSemanticsAction action = CustomSemanticsAction.getAction(id)!;
      actions[action] = () => tester
          .renderObject(find.byType(PageTryCropView))
          .owner!
          .semanticsOwner!
          .performAction(node.id, SemanticsAction.customAction, id);
    }
    expect(
      actions.keys.map((CustomSemanticsAction a) => a.label),
      containsAll(<String>['Move left', 'Move right', 'Move up', 'Move down']),
    );
    actions.entries.firstWhere((e) => e.key.label == 'Move up').value();
    await tester.pump();
    expect(crop.value.corners[2].dy, lessThan(1));
    expect(crop.value.corners[2].dx, 1);
    semantics.dispose();
  });

  testWidgets('a turned photo keeps its corners where the picture is', (
    WidgetTester tester,
  ) async {
    final ui.Image photo = await _photo(tester, 400, 500);
    final PageTryCrop turned = const PageTryCrop(
      corners: <Offset>[
        Offset(0.1, 0.1),
        Offset(0.9, 0.1),
        Offset(0.9, 0.9),
        Offset(0.1, 0.9),
      ],
    ).turned(1);
    final ValueNotifier<PageTryCrop> crop = await _pumpView(
      tester,
      photo,
      crop: turned,
      dark: true,
    );
    final Offset corner = _corner(tester, const Size(500, 400), 0, crop.value);
    await tester.dragFrom(corner, const Offset(10, 10));
    await tester.pump();
    expect(crop.value.quarterTurns, 1);
    expect(crop.value.corners[0], isNot(turned.corners[0]));
  });

  group('the crop stage', () {
    Future<PageTrySession> open(
      WidgetTester tester, {
      bool detect = false,
      Size size = const Size(412, 892),
      double textScale = 1,
      Locale locale = const Locale('en'),
    }) async {
      final PageTrySession session = fakeSession(
        detectCorners: detect,
        page: detect ? syntheticPage(tableBorder: 12) : null,
      );
      await pumpPageTry(
        tester,
        session,
        size: size,
        textScale: textScale,
        locale: locale,
      );
      await tester.tap(key('page-try-camera'));
      await settle(
        tester,
        () => session.stage == PageTryStage.crop && !session.busy,
      );
      await tester.pumpAndSettle();
      addTearDown(() => tester.pumpWidget(const SizedBox()));
      return session;
    }

    Size photoSize(PageTrySession session) =>
        Size(session.photo!.width.toDouble(), session.photo!.height.toDouble());

    bool resetEnabled(WidgetTester tester) =>
        tester.widget<InkButton>(key('page-try-crop-reset')).onPressed != null;

    testWidgets('says what to do, and Reset waits for a change', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = await open(tester);
      expect(
        find.text('Drag the corners to the edges of the drawing.'),
        findsOneWidget,
      );
      expect(resetEnabled(tester), isFalse);

      final Size bounds = session.crop.boundsOf(photoSize(session));
      final Offset corner = _corner(tester, bounds, 2, session.crop);
      await tester.dragFrom(corner, const Offset(-50, -50));
      await tester.pump();
      expect(session.crop.corners[2], isNot(const Offset(1, 1)));
      expect(resetEnabled(tester), isTrue);

      await tester.tap(key('page-try-crop-reset'));
      await tester.pump();
      expect(session.crop.corners, PageTryCrop.fullPhoto);
      expect(resetEnabled(tester), isFalse);
    });

    testWidgets('a found page is ready: Next goes on, Reset returns to it', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = await open(tester, detect: true);
      expect(session.cornersDetected, isTrue);
      expect(
        find.text(
          'Check the corners and move them to the edge of the page if needed.',
        ),
        findsOneWidget,
      );
      expect(resetEnabled(tester), isFalse);
      final List<Offset> found = session.crop.corners;

      final Size bounds = session.crop.boundsOf(photoSize(session));
      await tester.dragFrom(
        _corner(tester, bounds, 0, session.crop),
        const Offset(30, 30),
      );
      await tester.pump();
      expect(session.crop.corners[0], isNot(found[0]));

      await tester.tap(key('page-try-turn-right'));
      await tester.pump();
      expect(session.crop.quarterTurns, 1);
      await tester.tap(key('page-try-crop-reset'));
      await tester.pump();
      // Back on the found corners, and not turned.
      expect(session.crop.quarterTurns, 0);
      expect(session.cropChanged, isFalse);
      for (var i = 0; i < 4; i++) {
        expect((session.crop.corners[i] - found[i]).distance, lessThan(1e-9));
      }
    });

    testWidgets('a turn alone is a change: Reset undoes it', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = await open(tester);
      expect(resetEnabled(tester), isFalse);
      await tester.tap(key('page-try-turn-right'));
      await tester.pump();
      expect(session.crop.quarterTurns, 1);
      expect(resetEnabled(tester), isTrue);
      await tester.tap(key('page-try-crop-reset'));
      await tester.pump();
      expect(session.crop.quarterTurns, 0);
      expect(session.crop.corners, PageTryCrop.fullPhoto);
      expect(resetEnabled(tester), isFalse);
    });

    testWidgets('Next cuts the page and shows the zones', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = await open(tester);
      final Size bounds = session.crop.boundsOf(photoSize(session));
      await tester.dragFrom(
        _corner(tester, bounds, 1, session.crop),
        const Offset(-20, 20),
      );
      await tester.pump();
      await tester.tap(key('page-try-continue'));
      await settle(tester, () => session.stage == PageTryStage.preview);
      expect(session.zoneCount, greaterThan(0));
    });

    for (final ({String name, Size size, double scale, Locale locale}) c in [
      (
        name: 'small phone, large text',
        size: const Size(320, 568),
        scale: 1.6,
        locale: const Locale('es'),
      ),
      (
        name: 'tablet',
        size: const Size(820, 1180),
        scale: 1,
        locale: const Locale('en'),
      ),
      (
        name: 'phone, Spanish',
        size: const Size(360, 640),
        scale: 1.3,
        locale: const Locale('es'),
      ),
    ]) {
      testWidgets('fits and keeps the buttons in view (${c.name})', (
        WidgetTester tester,
      ) async {
        final PageTrySession session = await open(
          tester,
          detect: true,
          size: c.size,
          textScale: c.scale,
          locale: c.locale,
        );
        expect(tester.takeException(), isNull);
        final Rect view = tester.getRect(key('page-try-crop'));
        expect(view.height, greaterThan(150));
        final Rect screen = Offset.zero & c.size;
        for (final String k in <String>[
          'page-try-continue',
          'page-try-crop-reset',
          'page-try-turn-right',
        ]) {
          final Rect r = tester.getRect(key(k));
          expect(screen.contains(r.topLeft), isTrue, reason: k);
          expect(screen.contains(r.bottomRight), isTrue, reason: k);
        }
        // Touching a corner of the photo works on every size.
        final Size bounds = session.crop.boundsOf(photoSize(session));
        await tester.dragFrom(
          _corner(tester, bounds, 2, session.crop),
          const Offset(-10, -10),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the hint does not move the photo between its two texts', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = fakeSession(
        detectCorners: true,
        page: syntheticPage(tableBorder: 12),
      );
      await pumpPageTry(tester, session, size: const Size(360, 640));
      await tester.tap(key('page-try-camera'));
      await settle(tester, () => session.stage == PageTryStage.crop);
      final Rect before = tester.getRect(key('page-try-crop'));
      await settle(tester, () => session.cornersDetected);
      await tester.pumpAndSettle();
      expect(tester.getRect(key('page-try-crop')), before);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a drag wins over in-flight corner detection', (tester) async {
      final detection = Completer<PageQuadSuggestion?>();
      final session = PageTrySession(
        picker: FakePicker(),
        decoder: (_) async => syntheticPage(),
        cornerDetector: (_) => detection.future,
      );
      addTearDown(session.dispose);
      await pumpPageTry(tester, session);
      await tester.tap(key('page-try-camera'));
      await settle(tester, () => session.stage == PageTryStage.crop);
      expect(session.busy, isTrue);

      final bounds = photoSize(session);
      await tester.dragFrom(
        _corner(tester, bounds, 2, session.crop),
        const Offset(-50, -50),
      );
      await tester.pump();
      final edited = session.crop.corners;
      expect(edited[2], isNot(const Offset(1, 1)));
      expect(resetEnabled(tester), isTrue);

      const quad = [
        math.Point(20.0, 20.0),
        math.Point(340.0, 20.0),
        math.Point(340.0, 460.0),
        math.Point(20.0, 460.0),
      ];
      detection.complete(const (
        quad: quad,
        appliedQuad: quad,
        evidence: PageQuadEvidence.paper,
      ));
      await settle(tester, () => !session.busy);
      expect(session.crop.corners, edited);
      expect(session.cornersDetected, isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  });
}

bool _cornersConvex(List<Offset> c, Size size) {
  for (var i = 0; i < 4; i++) {
    final Offset a = Offset(c[i].dx * size.width, c[i].dy * size.height);
    final Offset b = Offset(
      c[(i + 1) % 4].dx * size.width,
      c[(i + 1) % 4].dy * size.height,
    );
    final Offset d = Offset(
      c[(i + 2) % 4].dx * size.width,
      c[(i + 2) % 4].dy * size.height,
    );
    final double cross =
        (b.dx - a.dx) * (d.dy - b.dy) - (b.dy - a.dy) * (d.dx - b.dx);
    if (cross <= 0) return false;
  }
  return true;
}
