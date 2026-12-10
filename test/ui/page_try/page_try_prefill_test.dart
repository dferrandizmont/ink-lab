import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/line_art/line_art_engine.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

/// The synthetic page with its two zones already coloured, as a photo of a
/// half-painted page would be.
SampledImage _colouredPage() {
  final SampledImage page = syntheticPage();
  for (var y = 26; y < page.height - 26; y++) {
    for (var x = 26; x < page.width - 26; x++) {
      final int i = (y * page.width + x) * 4;
      if (page.rgba[i] != 250) continue;
      page.rgba.setAll(
        i,
        x < page.width ~/ 2 ? <int>[119, 27, 73] : <int>[24, 59, 97],
      );
    }
  }
  return page;
}

Future<PageTryZoneMarker?> _zone(WidgetTester tester, PageTrySession session) =>
    tester
        .runAsync<PageTryZoneMarker?>(
          () => session.markerAt(leftZonePixel.x, leftZonePixel.y),
        )
        .then((PageTryZoneMarker? zone) => zone);

bool _shown(String name) => key(name).evaluate().isNotEmpty;

/// The page of [session] on screen and taken to the paint stage, with the
/// widget listening: the question comes up by itself.
Future<void> _open(
  WidgetTester tester,
  PageTrySession session, {
  Locale locale = const Locale('en'),
  bool dark = false,
  double textScale = 1,
  Size size = const Size(412, 892),
  MarkerRepository? markers,
}) async {
  await pumpPageTry(
    tester,
    session,
    locale: locale,
    dark: dark,
    textScale: textScale,
    size: size,
    markers: markers,
  );
  await settle(tester, () => session.collection != null);
  await tester.runAsync(() => session.loadPhoto(Uint8List(4)));
  await settle(tester, () => session.stage == PageTryStage.crop);
  await tester.runAsync(session.processCrop);
  await settle(tester, () => session.stage == PageTryStage.preview);
  await tester.runAsync(session.startPainting);
  await settle(
    tester,
    () => session.stage == PageTryStage.paint && !session.loadingTiles,
  );
  await tester.pumpAndSettle();
}

Future<void> _wait(WidgetTester tester, [int ms = 300]) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await tester.pump();
}

/// Lifts a long press on the pixel; [slide] first moves the finger that far.
Future<void> _longPress(
  WidgetTester tester,
  PageTrySession session,
  ({int x, int y}) pixel, {
  Offset slide = Offset.zero,
}) async {
  final Offset at = canvasPoint(tester, session, pixel.x, pixel.y);
  final TestGesture press = await tester.startGesture(at);
  await tester.pump(const Duration(milliseconds: 700));
  expect(key('page-try-loupe'), findsOneWidget);
  if (slide != Offset.zero) {
    await press.moveBy(slide ~/ 2);
    await press.moveBy(slide - slide ~/ 2);
    await tester.pump();
    expect(key('page-try-loupe'), findsOneWidget);
  }
  await press.up();
  await tester.pump();
  expect(key('page-try-loupe'), findsNothing);
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  group('the question about the colours of the page', () {
    testWidgets('is asked for a page with coloured zones', (tester) async {
      final PageTrySession session = fakeSession(page: _colouredPage());
      addTearDown(session.dispose);
      await _open(tester, session);
      expect(session.hasPrefilledZones, isTrue);
      expect(key('page-try-prefill'), findsOneWidget);
      expect(find.text(l10n.pageTryPrefillTitle), findsOneWidget);
      expect(find.text(l10n.pageTryPrefillBody(2)), findsOneWidget);
      expect(find.text(l10n.pageTryPrefillKeep), findsOneWidget);
      expect(find.text(l10n.pageTryPrefillBlank), findsOneWidget);
      expect(find.text(l10n.pageTryPrefillKeepNote), findsOneWidget);
      expect(find.text(l10n.pageTryPrefillBlankNote), findsOneWidget);
      expect(session.prefillDecisionPending, isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('is not asked for a page without colours', (tester) async {
      final PageTrySession session = fakeSession();
      addTearDown(session.dispose);
      await _open(tester, session);
      expect(session.hasPrefilledZones, isFalse);
      expect(key('page-try-prefill'), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('cannot be dismissed without an answer', (tester) async {
      final PageTrySession session = fakeSession(page: _colouredPage());
      addTearDown(session.dispose);
      await _open(tester, session);
      // The barrier, the back button and the system back gesture.
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(key('page-try-prefill'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(key('page-try-prefill'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key('page-try-prefill'), findsOneWidget);
      expect(session.prefillDecisionPending, isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('«keep» matches the colours in one undo step', (tester) async {
      final PageTrySession session = fakeSession(page: _colouredPage());
      addTearDown(session.dispose);
      await _open(tester, session);
      await tester.tap(key('page-try-prefill-keep'));
      await settle(tester, () => session.revision > 0);
      await tester.pumpAndSettle();
      expect(key('page-try-prefill'), findsNothing);
      expect(session.prefillDecisionPending, isFalse);
      expect(session.hasPaint, isTrue);
      final PageTryZoneMarker? left = await _zone(tester, session);
      expect(left?.automaticallyMatched, isTrue);
      await tester.tap(key('page-try-undo'));
      await settle(tester, () => !session.hasPaint);
      expect(session.canUndo, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('«start from scratch» leaves the page blank', (tester) async {
      final PageTrySession session = fakeSession(page: _colouredPage());
      addTearDown(session.dispose);
      await _open(tester, session);
      await tester.tap(key('page-try-prefill-blank'));
      await settle(tester, () => !session.prefillDecisionPending);
      await tester.pumpAndSettle();
      expect(key('page-try-prefill'), findsNothing);
      expect(session.hasPaint, isFalse);
      expect(session.canUndo, isFalse);
      final PageTryZoneMarker? left = await _zone(tester, session);
      expect(left, isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('is not asked again when the page is opened again', (
      tester,
    ) async {
      final PageTrySession session = fakeSession(page: _colouredPage());
      addTearDown(session.dispose);
      await _open(tester, session);
      await tester.tap(key('page-try-prefill-keep'));
      await settle(
        tester,
        () => !session.prefillDecisionPending && session.revision > 0,
      );
      await tester.pumpAndSettle();
      // Leave the page and come back to it: «Seguir pintando».
      await tester.pumpWidget(const SizedBox());
      await settle(tester, () => session.suspended);
      await pumpPageTry(tester, session);
      await settle(
        tester,
        () => session.stage == PageTryStage.paint && !session.colorEditsBusy,
      );
      await tester.pumpAndSettle();
      expect(session.prefillDecisionPending, isFalse);
      expect(key('page-try-prefill'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('says so when there are no markers to match with', (
      tester,
    ) async {
      final PageTrySession session = fakeSession(page: _colouredPage());
      addTearDown(session.dispose);
      await _open(
        tester,
        session,
        markers: MarkerRepository(loadAsset: (String path) async => '[]'),
      );
      expect(key('page-try-prefill'), findsOneWidget);
      await tester.tap(key('page-try-prefill-keep'));
      await _wait(tester);
      await tester.pumpAndSettle();
      // Still asking, with the reason in the place of the note.
      expect(key('page-try-prefill'), findsOneWidget);
      expect(key('page-try-prefill-no-match'), findsOneWidget);
      expect(session.prefillDecisionPending, isTrue);
      // And the other way out still works.
      await tester.tap(key('page-try-prefill-blank'));
      await settle(tester, () => !session.prefillDecisionPending);
      await tester.pumpAndSettle();
      expect(key('page-try-prefill'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    for (final bool dark in <bool>[false, true]) {
      testWidgets('fits a small screen in Spanish at 1.3× (dark: $dark)', (
        tester,
      ) async {
        final PageTrySession session = fakeSession(page: _colouredPage());
        addTearDown(session.dispose);
        await _open(
          tester,
          session,
          locale: const Locale('es'),
          dark: dark,
          textScale: 1.3,
          size: const Size(360, 640),
        );
        expect(key('page-try-prefill'), findsOneWidget);
        expect(find.text(l10nEs.pageTryPrefillKeep), findsOneWidget);
        expect(find.text(l10nEs.pageTryPrefillBlank), findsOneWidget);
        expect(tester.takeException(), isNull);
        // Both buttons are whole and on the screen, or the dialog scrolls.
        final Rect screen = tester.getRect(find.byType(Scaffold).first);
        for (final String name in <String>[
          'page-try-prefill-keep',
          'page-try-prefill-blank',
        ]) {
          final Rect box = tester.getRect(key(name));
          expect(box.height, greaterThanOrEqualTo(44), reason: name);
          expect(screen.contains(box.topLeft), isTrue, reason: name);
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  testWidgets('Keep and Start blank are disabled until restoration finishes', (
    tester,
  ) async {
    final restoring = Completer<void>();
    final session = PageTrySession(
      picker: FakePicker(),
      decoder: (_) async => _colouredPage(),
      detectCorners: false,
      restoreEngine: (snapshot) async {
        await restoring.future;
        return LineArtEngine.restore(snapshot);
      },
    );
    addTearDown(session.dispose);
    await _open(tester, session);
    final keep = key('page-try-prefill-keep');
    final blank = key('page-try-prefill-blank');
    await tester.runAsync(session.suspend);
    await tester.pump();
    Future<void>? resume;
    await tester.runAsync(() async {
      resume = session.resume();
    });
    await settle(tester, () => session.busy);
    expect(tester.widget<InkButton>(keep).onPressed, isNull);
    expect(tester.widget<InkButton>(blank).onPressed, isNull);
    expect(await session.keepColors(), PageTryColorResult.busy);
    expect(key('page-try-prefill-no-match'), findsNothing);
    await tester.runAsync(() async {
      restoring.complete();
      await resume;
    });
    await settle(tester, () => !session.colorEditsBusy);
    await tester.pump();
    expect(tester.widget<InkButton>(keep).onPressed, isNotNull);
    expect(tester.widget<InkButton>(blank).onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a failed Keep shows its error instead of the no-markers note', (
    tester,
  ) async {
    late LineArtEngine engine;
    final session = PageTrySession(
      picker: FakePicker(),
      decoder: (_) async => _colouredPage(),
      detectCorners: false,
      startEngine: () async => engine = await LineArtEngine.start(),
    );
    addTearDown(session.dispose);
    await _open(tester, session);
    await tester.runAsync(engine.dispose);
    await tester.tap(key('page-try-prefill-keep'));
    await settle(tester, () => _shown('page-try-prefill-failed'));
    expect(key('page-try-prefill-no-match'), findsNothing);
    expect(session.prefillDecisionPending, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  group('the marker of a zone', () {
    Future<PageTrySession> keptPage(WidgetTester tester) async {
      final PageTrySession session = fakeSession(page: _colouredPage());
      addTearDown(session.dispose);
      await _open(tester, session);
      await tester.tap(key('page-try-prefill-keep'));
      await settle(tester, () => session.revision > 0);
      await tester.pumpAndSettle();
      return session;
    }

    testWidgets('shows on a long press, and changing it repaints', (
      tester,
    ) async {
      final PageTrySession session = await keptPage(tester);
      final PageTryZoneMarker before = (await _zone(tester, session))!;
      expect(before.automaticallyMatched, isTrue);
      final int revision = session.revision;

      await _longPress(tester, session, leftZonePixel);
      await settle(tester, () => _shown('page-try-zone-marker'));
      await tester.pumpAndSettle();
      // Nothing was painted by asking.
      expect(session.revision, revision);
      expect(key('page-try-zone-marker-swatch'), findsOneWidget);
      expect(key('page-try-zone-marker-code'), findsOneWidget);
      expect(find.text(l10n.pageTryZoneMarkerTitle), findsOneWidget);
      expect(key('page-try-zone-marker-auto'), findsOneWidget);
      expect(
        find.text(l10n.pageTryZoneMarkerAuto.toUpperCase()),
        findsOneWidget,
      );

      await tester.tap(key('page-try-zone-marker-change'));
      await tester.pumpAndSettle();
      expect(key('page-try-zone-marker'), findsNothing);
      expect(find.text(l10n.pageTryChangeMarker), findsOneWidget);
      // The first marker of the grid that is not the one the zone has.
      final Finder cells = find.byWidgetPredicate(
        (Widget w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('page-try-marker-') &&
            (w.key! as ValueKey<String>).value !=
                'page-try-marker-${before.markerId}',
      );
      final String id =
          (cells.first.evaluate().single.widget.key! as ValueKey<String>).value
              .substring('page-try-marker-'.length);
      final MarkerColor chosen = session.sourceColors.firstWhere(
        (MarkerColor c) => c.colorId == id,
      );
      final MarkerColor? painting = session.selected;
      await tester.tap(cells.first);
      await settle(tester, () => session.revision > revision);
      await tester.pumpAndSettle();

      final PageTryZoneMarker after = (await _zone(tester, session))!;
      expect(after.markerId, chosen.colorId);
      expect(after.automaticallyMatched, isFalse);
      final RgbColor want = hexToRgb(chosen.hex);
      expect(
        await tilePixel(tester, session, leftZonePixel.x, leftZonePixel.y),
        <int>[want.r, want.g, want.b],
      );
      // The marker chosen to paint with is the one it was.
      expect(session.selected?.colorId, painting?.colorId);
      // One step, and the other zone is as it was.
      final int replaced = session.revision;
      await tester.tap(key('page-try-undo'));
      await settle(tester, () => session.revision > replaced);
      final PageTryZoneMarker undone = (await _zone(tester, session))!;
      expect(undone.markerId, before.markerId);
      await tester.pumpWidget(const SizedBox());
    });

    Future<void> openReplacement(
      WidgetTester tester,
      PageTrySession session,
    ) async {
      await _longPress(tester, session, leftZonePixel);
      await settle(tester, () => _shown('page-try-zone-marker'));
      await tester.pumpAndSettle();
      await tester.tap(key('page-try-zone-marker-change'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.pageTryChangeMarker), findsOneWidget);
    }

    testWidgets('an open replacement cannot repaint a newly opened page', (
      tester,
    ) async {
      final session = await keptPage(tester);
      final before = (await _zone(tester, session))!;
      final page = (await tester.runAsync(session.capturePage))!;
      await openReplacement(tester, session);
      await tester.runAsync(() => session.restoreDraft(page));
      await settle(tester, () => !session.colorEditsBusy);
      final revision = session.revision;
      final pick = session.sourceColors.firstWhere(
        (marker) => marker.colorId != before.markerId,
      );
      await tester.tap(key('page-try-marker-${pick.colorId}'));
      await settle(
        tester,
        () => session.notice == PageTryNotice.markerReplacementStale,
      );
      expect(session.revision, revision);
      expect((await _zone(tester, session))?.markerId, before.markerId);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a replacement chosen during suspension is visibly declined', (
      tester,
    ) async {
      final session = await keptPage(tester);
      final before = (await _zone(tester, session))!;
      await openReplacement(tester, session);
      unawaited(session.suspend());
      await settle(tester, () => session.suspended);
      final pick = session.sourceColors.firstWhere(
        (marker) => marker.colorId != before.markerId,
      );
      await tester.tap(key('page-try-marker-${pick.colorId}'));
      await settle(
        tester,
        () => session.notice == PageTryNotice.markerReplacementUnavailable,
      );
      unawaited(session.resume());
      await settle(tester, () => !session.colorEditsBusy);
      expect(find.text(l10n.pageTryReplacementUnavailable), findsOneWidget);
      expect((await _zone(tester, session))?.markerId, before.markerId);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'cancel after switching palettes preserves the next brush tap',
      (tester) async {
        final session = await keptPage(tester);
        final active = session.selected!;
        final scope = tester.widget<AppScope>(find.byType(AppScope));
        await scope.savedPalettes.save(
          SavedPalette(
            id: 'alternate',
            brandId: 'copic',
            name: 'Alternate palette',
            baseCode: 'R20',
            baseName: 'Blush',
            mode: PaletteMode.analogous,
            paletteSize: 3,
            createdAtEpochMs: 1,
            colorCodes: const ['R20', 'E00', 'B00'],
          ),
        );
        final source = session.source;
        final palette = session.palette;
        await openReplacement(tester, session);
        await tester.tap(find.text(l10n.pageTrySourcePalette));
        await tester.pumpAndSettle();
        await tester.tap(key('page-try-palette-field'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Alternate palette'));
        await tester.pumpAndSettle();
        expect(find.text('Alternate palette'), findsOneWidget);
        expect(key('page-try-marker-copic:R20'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text(l10n.pageTryChangeMarker), findsNothing);
        expect(session.source, source);
        expect(session.palette, palette);
        expect(session.selected, active);

        final revision = session.revision;
        await tester.tapAt(canvasPoint(tester, session, 260, 240));
        await settle(tester, () => session.revision > revision);
        final brushed = await tester.runAsync(() => session.markerAt(260, 240));
        expect(brushed?.markerId, active.colorId);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('works on a zone painted by hand too', (tester) async {
      final PageTrySession session = fakeSession();
      addTearDown(session.dispose);
      await _open(tester, session);
      final int revision = session.revision;
      await tester.tapAt(canvasPoint(tester, session, 260, 240));
      await settle(tester, () => session.revision > revision);
      await _longPress(tester, session, (x: 260, y: 240));
      await settle(tester, () => _shown('page-try-zone-marker'));
      await tester.pumpAndSettle();
      expect(key('page-try-zone-marker-code'), findsOneWidget);
      // Painted by the user: nothing says it was matched.
      expect(key('page-try-zone-marker-auto'), findsNothing);
      expect(key('page-try-zone-marker-change'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('says nothing on a zone with no paint', (tester) async {
      final PageTrySession session = fakeSession();
      addTearDown(session.dispose);
      await _open(tester, session);
      await _longPress(tester, session, leftZonePixel);
      await _wait(tester);
      await tester.pumpAndSettle();
      expect(key('page-try-zone-marker'), findsNothing);
      expect(session.revision, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a long press that slid is the magnifier, not the question', (
      tester,
    ) async {
      final PageTrySession session = await keptPage(tester);
      final int revision = session.revision;
      await _longPress(
        tester,
        session,
        leftZonePixel,
        slide: const Offset(30, 20),
      );
      await _wait(tester);
      await tester.pumpAndSettle();
      expect(key('page-try-zone-marker'), findsNothing);
      expect(session.revision, revision);
      await tester.pumpWidget(const SizedBox());
    });

    for (final bool dark in <bool>[false, true]) {
      testWidgets('fits in Spanish at 1.3× (dark: $dark)', (tester) async {
        final PageTrySession session = fakeSession(page: _colouredPage());
        addTearDown(session.dispose);
        await _open(
          tester,
          session,
          locale: const Locale('es'),
          dark: dark,
          textScale: 1.3,
          size: const Size(360, 640),
        );
        await tester.tap(key('page-try-prefill-keep'));
        await settle(tester, () => session.revision > 0);
        await tester.pumpAndSettle();
        await _longPress(tester, session, leftZonePixel);
        await settle(tester, () => _shown('page-try-zone-marker'));
        await tester.pumpAndSettle();
        expect(find.text(l10nEs.pageTryZoneMarkerTitle), findsOneWidget);
        expect(find.text(l10nEs.pageTryChangeMarker), findsOneWidget);
        expect(
          find.text(l10nEs.pageTryZoneMarkerAuto.toUpperCase()),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  });
}
