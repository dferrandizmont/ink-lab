import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/color_vision.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_reveal.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
import 'package:ink_lab/ui/widgets/ink_segmented.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

/// The type the colour-blindness control marks, or `null` when none.
ColorVisionType? marked(WidgetTester tester) => tester
    .widget<InkSegmented<ColorVisionType>>(key('page-try-view-type'))
    .selected;

/// Lets a sheet slide in and the fades end, without waiting for what never
/// stops (the busy page).
Future<void> frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

/// Photo loaded and cut: the preview stage, the reveal just started.
Future<void> openPreview(WidgetTester tester, PageTrySession session) async {
  await tester.runAsync(() => session.loadPhoto(Uint8List(4)));
  await settle(tester, () => session.stage == PageTryStage.crop);
  await tester.pump();
  await tester.tap(key('page-try-continue'));
  await settle(tester, () => session.stage == PageTryStage.preview);
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  testWidgets('colour-blindness labels stay whole at 1.3 text scale', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    await pumpPageTry(
      tester,
      session,
      size: const Size(320, 844),
      textScale: 1.3,
    );
    await openPaintStage(tester, session);
    await frames(tester);
    await tester.tap(key('page-try-view-open'));
    await frames(tester);

    for (final String label in <String>[
      l10n.paletteVisionProtanopia,
      l10n.paletteVisionDeuteranopia,
      l10n.paletteVisionTritanopia,
    ]) {
      final RenderParagraph text = tester.renderObject<RenderParagraph>(
        find.text(label),
      );
      final boxes = text.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: label.length),
      );
      expect(boxes.map((box) => box.top).toSet(), hasLength(1), reason: label);
    }
  });

  testWidgets('the colour-blindness types switch the simulation on', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    await pumpPageTry(tester, session);
    await settle(tester, () => session.collection != null);
    await openPaintStage(tester, session);
    await frames(tester);

    await tester.tap(key('page-try-view-open'));
    await frames(tester);

    // Off: nothing is marked, but every type answers a touch.
    expect(session.view.vision, isNull);
    expect(marked(tester), isNull);
    final Rect before = tester.getRect(key('page-try-view-type'));

    await tester.tap(find.text(l10n.paletteVisionTritanopia));
    await settle(
      tester,
      () => session.view.vision == ColorVisionType.tritanopia,
    );
    await frames(tester);
    expect(marked(tester), ColorVisionType.tritanopia);
    expect(session.view.vision, isNotNull, reason: 'the switch went on');
    // Turning it on moved nothing.
    expect(tester.getRect(key('page-try-view-type')), before);

    // The switch off clears the marks, and on again brings the last type.
    await tester.tap(key('page-try-view-vision'));
    await settle(tester, () => session.view.vision == null);
    await frames(tester);
    expect(marked(tester), isNull);
    expect(tester.getRect(key('page-try-view-type')), before);
    await tester.tap(key('page-try-view-vision'));
    await settle(
      tester,
      () => session.view.vision == ColorVisionType.tritanopia,
    );

    // Another type replaces it, and the greys view is off throughout.
    await tester.tap(find.text(l10n.paletteVisionProtanopia));
    await settle(
      tester,
      () => session.view.vision == ColorVisionType.protanopia,
    );
    expect(session.view.values, isFalse);
  });

  testWidgets('with no type chosen yet, the switch uses deuteranopia', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    expect(session.lastVision, ColorVisionType.deuteranopia);
    await pumpPageTry(tester, session);
    await settle(tester, () => session.collection != null);
    await openPaintStage(tester, session);
    await frames(tester);
    await tester.tap(key('page-try-view-open'));
    await frames(tester);
    await tester.tap(key('page-try-view-vision'));
    await settle(
      tester,
      () => session.view.vision == ColorVisionType.deuteranopia,
    );
    await frames(tester);
    expect(marked(tester), ColorVisionType.deuteranopia);
  });

  group('the lines draw themselves', () {
    testWidgets('once per processing, and not again for the sliders', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = fakeSession();
      await pumpPageTry(tester, session);
      await settle(tester, () => session.collection != null);
      await openPreview(tester, session);

      expect(session.revealPhoto, isNotNull);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PageTryReveal), findsOneWidget);
      final Rect mid = tester.getRect(find.byType(PageTryReveal));

      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(PageTryReveal), findsOneWidget);

      // Over by its duration, and it ends where the plain preview sits.
      await tester.pump(pageTryRevealDuration);
      await tester.pump();
      expect(find.byType(PageTryReveal), findsNothing);
      expect(session.revealPhoto, isNull);
      expect(key('page-try-preview'), findsOneWidget);
      expect(mid.isEmpty, isFalse);

      // Changing the sliders does not play it again.
      await tester.runAsync(() => session.setPreview(closing: 2));
      await tester.pump();
      expect(find.byType(PageTryReveal), findsNothing);
      expect(session.revealPhoto, isNull);
    });

    testWidgets('a touch finishes it at once', (WidgetTester tester) async {
      final PageTrySession session = fakeSession();
      await pumpPageTry(tester, session);
      await settle(tester, () => session.collection != null);
      await openPreview(tester, session);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(PageTryReveal), findsOneWidget);

      await tester.tapAt(const Offset(200, 300));
      await tester.pump();
      expect(find.byType(PageTryReveal), findsNothing);
      expect(session.revealPhoto, isNull);
      expect(key('page-try-preview'), findsOneWidget);
    });

    testWidgets('without motion the page just sits framed', (
      WidgetTester tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final PageTrySession session = fakeSession();
      await pumpPageTry(tester, session);
      await settle(tester, () => session.collection != null);
      await openPreview(tester, session);
      await tester.pump();

      expect(find.byType(PageTryReveal), findsNothing);
      expect(session.revealPhoto, isNull);
      expect(key('page-try-preview'), findsOneWidget);
    });

    testWidgets('processing again plays it again', (WidgetTester tester) async {
      final PageTrySession session = fakeSession();
      await pumpPageTry(tester, session);
      await settle(tester, () => session.collection != null);
      await openPreview(tester, session);
      await tester.pumpAndSettle();
      expect(find.byType(PageTryReveal), findsNothing);

      session.backToCrop();
      await tester.pumpAndSettle();
      await tester.tap(key('page-try-continue'));
      await settle(tester, () => session.stage == PageTryStage.preview);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PageTryReveal), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.byType(PageTryReveal), findsNothing);
    });

    testWidgets('leaving untouched with no motion asked is clean', (
      WidgetTester tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final PageTrySession session = fakeSession();
      await pumpPageTry(tester, session);
      await settle(tester, () => session.collection != null);
      await openPreview(tester, session);
      await tester.pump();

      // Back out of the page before touching it: nothing may throw.
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('motion turned off while it plays ends it at once', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = fakeSession();
      await pumpPageTry(tester, session);
      await settle(tester, () => session.collection != null);
      await openPreview(tester, session);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PageTryReveal), findsOneWidget);

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(PageTryReveal), findsNothing);
      expect(session.revealPhoto, isNull);
      expect(key('page-try-preview'), findsOneWidget);
    });

    testWidgets('a touch on the app bar ends it too', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = fakeSession();
      await pumpPageTry(tester, session);
      await settle(tester, () => session.collection != null);
      await openPreview(tester, session);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(PageTryReveal), findsOneWidget);

      await tester.tap(find.text(l10n.pageTryTitle));
      await tester.pump();
      expect(find.byType(PageTryReveal), findsNothing);
      expect(session.revealPhoto, isNull);
      expect(key('page-try-preview'), findsOneWidget);
    });
  });
}
