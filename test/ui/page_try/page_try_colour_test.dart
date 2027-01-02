import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_canvas.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_colors.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

/// A marker with an arbitrary colour, none of the catalogue's.
final MarkerColor _marker = MarkerColor(
  newCode: 'T1',
  newName: 'Test blue',
  oldCode: 'T1',
  oldName: 'Test blue',
  hex: '3fa7d6',
  sets: const <String>[],
);

List<int> _rgbAt(ByteData data, int width, int x, int y) {
  final int at = (y * width + x) * 4;
  return <int>[data.getUint8(at), data.getUint8(at + 1), data.getUint8(at + 2)];
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  for (final bool dark in <bool>[false, true]) {
    testWidgets(
      'the colour on the canvas is the marker colour at 100 % and 300 % '
      '(${dark ? 'dark' : 'light'} theme)',
      (WidgetTester tester) async {
        // The page of the session, without the page of the app around it.
        tester.view.physicalSize = const Size(412, 892);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final PageTrySession session = fakeSession();
        await openPaintStage(tester, session);
        session.selectColor(_marker);
        await tester.runAsync(
          () => session.tapAt(leftZonePixel.x, leftZonePixel.y),
        );
        await settle(tester, () => session.revision > 0);

        // The canvas alone, exactly as big as the page: zoom 100 %.
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            theme: ThemeData(
              brightness: dark ? Brightness.dark : Brightness.light,
            ),
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: pagePixelsWide.toDouble(),
                  height: pagePixelsHigh.toDouble(),
                  child: PageTryCanvas(session: session),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final Finder canvas = find.byType(PageTryCanvas);
        final PageTryCanvasState state = tester.state(canvas);
        expect(state.zoom, 1);

        // Nothing between the tiles and the screen can change a colour.
        for (final Type type in <Type>[
          ColorFiltered,
          Opacity,
          BackdropFilter,
          ShaderMask,
          ImageFiltered,
        ]) {
          expect(
            find.descendant(of: canvas, matching: find.byType(type)),
            findsNothing,
            reason: '$type',
          );
        }
        final RgbColor want = hexToRgb(_marker.hex);
        final Finder boundary = key('page-try-canvas');

        void expectMarkerAt(
          ByteData data,
          int width,
          int x,
          int y, {
          required bool exact,
        }) {
          final List<int> rgb = _rgbAt(data, width, x, y);
          final double delta = deltaE76(
            hexToLab(_marker.hex),
            rgbToLab(RgbColor(rgb[0], rgb[1], rgb[2])),
          );
          expect(delta, lessThan(1), reason: 'ΔE76 at ($x, $y): $rgb');
          if (exact) expect(rgb, <int>[want.r, want.g, want.b]);
        }

        ByteData data = await canvasPixels(tester, boundary: boundary);
        expectMarkerAt(
          data,
          pagePixelsWide,
          leftZonePixel.x,
          leftZonePixel.y,
          exact: true,
        );
        // The unpainted paper is white in both themes.
        expect(_rgbAt(data, pagePixelsWide, 260, 240), <int>[255, 255, 255]);
        expect(_rgbAt(data, pagePixelsWide, 5, 5), <int>[255, 255, 255]);

        // Zoom 300 %: two fingers spread to three times the distance.
        final Offset centre = tester.getCenter(canvas);
        final TestGesture first = await tester.startGesture(
          centre + const Offset(-20, 0),
          pointer: 1,
        );
        final TestGesture second = await tester.startGesture(
          centre + const Offset(20, 0),
          pointer: 2,
        );
        await first.moveTo(centre + const Offset(-40, 0));
        await second.moveTo(centre + const Offset(40, 0));
        await first.moveTo(centre + const Offset(-60, 0));
        await second.moveTo(centre + const Offset(60, 0));
        await first.up();
        await second.up();
        await tester.pump();
        expect(state.zoom, closeTo(3, 1e-9));

        data = await canvasPixels(tester, boundary: boundary);
        final Offset at =
            state.offset + const Offset(150.5, 240.5) * state.zoom;
        expectMarkerAt(
          data,
          pagePixelsWide,
          at.dx.floor(),
          at.dy.floor(),
          exact: true,
        );
        // And the edge of a zoomed page does not tint the zone either: a
        // pixel a few steps away is the same colour.
        expectMarkerAt(
          data,
          pagePixelsWide,
          at.dx.floor() - 9,
          at.dy.floor() + 6,
          exact: true,
        );
      },
    );
  }

  test('the colour handed to the engine is the hex of the marker as it is', () {
    expect(pageTryColorInt(_marker), 0xff3fa7d6);
    final MarkerColor own = _marker.withOwnHex('112233');
    expect(pageTryColorInt(own), 0xff112233);
    expect(pageTryColorInt(_marker.copyWith(hex: '#ABCDEF')), 0xffabcdef);
  });
}
