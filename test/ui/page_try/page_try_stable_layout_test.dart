import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/theme/app_typography.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_colors.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/l10n.dart';
import '../tools/tools_test_support.dart' show mixOnSettings;
import 'page_try_test_support.dart';

/// The marker of the catalogue with the longest words, to make the dock take
/// its worst case: the room of the dock is made for it, so it moves nothing.
MarkerColor _longest(PageTrySession session) {
  int size(MarkerColor c) => c.newName.length + c.oldName.length;
  return <MarkerColor>[
    for (final List<MarkerColor> colors
        in session.collection!.catalogues.values)
      ...colors,
  ].reduce((MarkerColor a, MarkerColor b) => size(b) > size(a) ? b : a);
}

/// Every marker of the catalogue.
List<MarkerColor> _all(PageTrySession session) => <MarkerColor>[
  for (final List<MarkerColor> colors in session.collection!.catalogues.values)
    ...colors,
];

/// The marker with the widest word in its labels (by the width of the text,
/// not by its length), in [mode].
MarkerColor _widest(
  PageTrySession session,
  NameDisplayMode mode,
  double Function(String word) width,
) {
  double widest(MarkerColor c) => [
    for (final String w
        in '${c.displayCode(mode)} ${c.displayName(mode)}'.split(' '))
      width(w),
  ].reduce((double a, double b) => a > b ? a : b);
  return _all(session)
      .reduce((MarkerColor a, MarkerColor b) => widest(b) > widest(a) ? b : a);
}

/// The width of a word in the style of the labels of the dock.
double Function(String word) widthOf(WidgetTester tester) => (String word) {
  final TextPainter p = TextPainter(
    text: TextSpan(text: word, style: AppTypography.secondary),
    textDirection: TextDirection.ltr,
  )..layout();
  final double w = p.width;
  p.dispose();
  return w;
};

Rect _info(WidgetTester tester) =>
    tester.getRect(find.byKey(const ValueKey<String>('page-try-current-info')));

Rect _canvas(WidgetTester tester) =>
    tester.getRect(find.byKey(const ValueKey<String>('page-try-canvas')));

Rect _dock(WidgetTester tester) =>
    tester.getRect(find.byKey(const ValueKey<String>('page-try-tool')));

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  for (final ({String name, Size size, double scale}) env
      in <({String name, Size size, double scale})>[
        (name: 'phone', size: const Size(412, 892), scale: 1),
        (name: 'small phone, x1.6', size: const Size(360, 640), scale: 1.6),
        (name: 'landscape', size: const Size(844, 390), scale: 1),
      ]) {
    testWidgets(
      'the canvas keeps its size with the first colour and with a notice '
      '(${env.name})',
      (WidgetTester tester) async {
        int failuresLeft = 0;
        Uint8List? rejectedTile;
        final PageTrySession session = PageTrySession(
          decoder: (_) async => syntheticPage(),
          uploadTile: (Uint8List rgba, int width, int height) async {
            if (failuresLeft > 0 && identical(rejectedTile ??= rgba, rgba)) {
              failuresLeft--;
              throw StateError('simulated codec failure');
            }
            final Completer<ui.Image> image = Completer<ui.Image>();
            ui.decodeImageFromPixels(
              rgba,
              width,
              height,
              ui.PixelFormat.rgba8888,
              image.complete,
            );
            return image.future;
          },
        );
        addTearDown(session.dispose);
        await pumpPageTry(
          tester,
          session,
          size: env.size,
          textScale: env.scale,
          settingsState: mixOnSettings(),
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

        // The colour of the dock is the one of the source, then a long name,
        // then none of the markers offered.
        final Rect canvas = _canvas(tester);
        final Rect tools = _dock(tester);

        session.selectColor(_longest(session));
        await tester.pumpAndSettle();
        expect(
          _canvas(tester),
          canvas,
          reason: 'a colour with a long name moved the canvas',
        );
        expect(_dock(tester), tools, reason: 'the dock moved');

        // The marker with the widest word in the catalogue, in both modes.
        session.selectColor(
          _widest(session, NameDisplayMode.newOnly, widthOf(tester)),
        );
        await tester.pumpAndSettle();
        expect(_canvas(tester), canvas, reason: 'a wide word moved the canvas');
        expect(_dock(tester), tools, reason: 'a wide word moved the dock');

        // A notice in the strip over the canvas.
        failuresLeft = 2;
        await tester.runAsync(() => session.tapAt(100, 240));
        await tester.pumpAndSettle();
        expect(session.notice, PageTryNotice.paintFailed);
        expect(
          find.byKey(const ValueKey<String>('page-try-notice')),
          findsOneWidget,
        );
        expect(_canvas(tester), canvas, reason: 'a notice moved the canvas');
        expect(_dock(tester), tools, reason: 'the notice moved the dock');
        await tester.runAsync(session.suspend);
      },
    );
  }

  testWidgets('the canvas keeps its size with no colour chosen', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    await pumpPageTry(tester, session, settingsState: mixOnSettings());
    await settle(tester, () => session.collection != null);
    await openPaintStage(tester, session);
    await tester.pumpAndSettle();
    final Rect canvas = _canvas(tester);
    // The "no colour" state: a palette is the source and none was chosen.
    session.setSource(PageTrySource.palette);
    await tester.pumpAndSettle();
    if (session.selected == null) {
      expect(_canvas(tester), canvas, reason: 'no colour moved the canvas');
    }
    session.selectColor(_longest(session));
    await tester.pumpAndSettle();
    expect(_canvas(tester), canvas, reason: 'the first colour moved it');
    await tester.runAsync(session.suspend);
  });

  // At the usual text size the dock is what it was: its room is the code on
  // one line and the name on two, exactly, whichever marker is chosen, in
  // either way of showing the names, and so the page keeps its size.
  for (final ({String name, Size size}) env in <({String name, Size size})>[
    (name: 'phone', size: const Size(412, 892)),
    (name: 'column of 340 beside the page', size: const Size(844, 390)),
    (name: 'small phone', size: const Size(360, 640)),
  ]) {
    for (final NameDisplayMode mode in <NameDisplayMode>[
      NameDisplayMode.newOnly,
      NameDisplayMode.both,
    ]) {
      testWidgets(
        'normal text: the dock keeps its exact room (${env.name}, ${mode.name})',
        (WidgetTester tester) async {
          final PageTrySession session = fakeSession();
          addTearDown(session.dispose);
          await pumpPageTry(
            tester,
            session,
            size: env.size,
            settingsState: mixOnSettings().copyWith(nameDisplayMode: mode),
          );
          await settle(tester, () => session.collection != null);
          await openPaintStage(tester, session);
          await tester.pumpAndSettle();

          // The room made for the code on one line and the name on two: 22
          // and 2 x 20 dp, nothing else, not what any label needs.
          const double room = 22 + 2 * 20;
          final Rect canvas = _canvas(tester);
          final Rect dock = _dock(tester);
          final Rect info = _info(tester);
          expect(info.height, room, reason: 'the room of the label');

          int words(MarkerColor c) =>
              '${c.displayCode(mode)} ${c.displayName(mode)}'.length;
          final List<MarkerColor> all = _all(session);
          final List<MarkerColor> picks = <MarkerColor>[
            all.reduce((a, b) => words(b) > words(a) ? b : a),
            _widest(session, mode, widthOf(tester)),
            for (final String name in <String>[
              'Deep Sunset Orange',
              'Mediterranean',
            ])
              ...all.where((MarkerColor c) => c.newName.contains(name)).take(1),
            // The shortest one, to go back.
            all.reduce((a, b) => words(b) < words(a) ? b : a),
          ];
          for (final MarkerColor c in picks) {
            session.selectColor(c);
            await tester.pumpAndSettle();
            final String why = '${c.displayCode(mode)} ${c.displayName(mode)}';
            expect(_canvas(tester), canvas, reason: 'canvas, $why');
            expect(_dock(tester), dock, reason: 'tools, $why');
            expect(_info(tester), info, reason: 'room of the label, $why');
          }
          await tester.runAsync(session.suspend);
        },
      );
    }
  }
}
