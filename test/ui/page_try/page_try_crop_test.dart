import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_crop.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

/// A photo of [width] x [height] whose pixel (x, y) is (x, y, 7): every pixel
/// tells where it came from.
Future<ui.Image> _coordinates(
  WidgetTester tester,
  int width,
  int height,
) async {
  final Uint8List rgba = Uint8List(width * height * 4);
  for (var y = 0, i = 0; y < height; y++) {
    for (var x = 0; x < width; x++, i += 4) {
      rgba[i] = x;
      rgba[i + 1] = y;
      rgba[i + 2] = 7;
      rgba[i + 3] = 255;
    }
  }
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

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  test('the turned photo fits in a box of its own', () {
    const Size photo = Size(300, 200);
    expect(const PageTryCrop().boundsOf(photo), photo);
    final Size turned = const PageTryCrop(quarterTurns: 1).boundsOf(photo);
    expect(turned.width, closeTo(200, 1e-9));
    expect(turned.height, closeTo(300, 1e-9));
    expect(const PageTryCrop().turned(-1).quarterTurns, 3);
    expect(const PageTryCrop().turned(5).quarterTurns, 1);
    expect(const PageTryCrop().turned(1).corners, PageTryCrop.fullPhoto);
  });

  testWidgets('a quarter turn moves every pixel without changing it', (
    WidgetTester tester,
  ) async {
    final ui.Image photo = await _coordinates(tester, 40, 30);
    final ({Uint8List rgba, int width, int height}) turned = (await tester
        .runAsync(
          () => renderPageTryCrop(photo, const PageTryCrop(quarterTurns: 1)),
        ))!;
    expect((turned.width, turned.height), (30, 40));
    // Turned clockwise, the left column of the photo is the top row.
    List<int> at(int x, int y) {
      final int i = (y * turned.width + x) * 4;
      return <int>[turned.rgba[i], turned.rgba[i + 1], turned.rgba[i + 2]];
    }

    // The top-left of the photo (0, 0) is the top-right of the turned page.
    expect(at(29, 0), <int>[0, 0, 7]);
    // The top-right of the photo (39, 0) is the bottom-right.
    expect(at(29, 39), <int>[39, 0, 7]);
    // The bottom-left of the photo (0, 29) is the top-left.
    expect(at(0, 0), <int>[0, 29, 7]);
  });

  testWidgets('a cut keeps only the part chosen', (WidgetTester tester) async {
    final ui.Image photo = await _coordinates(tester, 100, 80);
    const crop = PageTryCrop(
      corners: [
        Offset(25 / 99, 40 / 79),
        Offset(74 / 99, 40 / 79),
        Offset(74 / 99, 1),
        Offset(25 / 99, 1),
      ],
    );
    final ({Uint8List rgba, int width, int height}) page = (await tester
        .runAsync(() => renderPageTryCrop(photo, crop)))!;
    expect((page.width, page.height), (50, 40));
    expect(page.rgba.sublist(0, 3), <int>[25, 40, 7]);
    final int last = (page.height * page.width - 1) * 4;
    expect(page.rgba.sublist(last, last + 3), <int>[74, 79, 7]);
  });

  testWidgets('a 1 by 200 photo keeps a cropped column after rotation', (
    WidgetTester tester,
  ) async {
    final photo = await _coordinates(tester, 1, 200);
    addTearDown(photo.dispose);
    const crop = PageTryCrop(
      corners: [
        Offset(0, 40 / 199),
        Offset(1, 50 / 199),
        Offset(1, 140 / 199),
        Offset(0, 139 / 199),
      ],
    );
    final page = (await tester.runAsync(() => renderPageTryCrop(photo, crop)))!;
    expect((page.width, page.height), (1, 101));
    expect(page.rgba.sublist(0, 4), [0, 40, 7, 255]);
    expect(page.rgba.sublist(page.rgba.length - 4), [0, 140, 7, 255]);

    final turned = (await tester.runAsync(
      () => renderPageTryCrop(photo, crop.turned(1)),
    ))!;
    expect((turned.width, turned.height), (101, 1));
    expect(turned.rgba.sublist(0, 4), [0, 140, 7, 255]);
    expect(turned.rgba.sublist(turned.rgba.length - 4), [0, 40, 7, 255]);
  });

  testWidgets('the crop stage moves one corner and keeps it on rotation', (
    WidgetTester tester,
  ) async {
    final session = fakeSession();
    await pumpPageTry(tester, session);
    await tester.tap(key('page-try-camera'));
    await settle(
      tester,
      () => session.stage == PageTryStage.crop && !session.busy,
    );
    await tester.pumpAndSettle();

    await tester.tap(key('page-try-turn-right'));
    await tester.pump();
    expect(session.crop.quarterTurns, 1);
    expect(session.crop.corners, PageTryCrop.fullPhoto);

    final view = tester.getRect(key('page-try-crop'));
    final bounds = session.crop.boundsOf(
      Size(session.photo!.width.toDouble(), session.photo!.height.toDouble()),
    );
    final scale = <double>[
      (view.width - 44) / bounds.width,
      (view.height - 44) / bounds.height,
    ].reduce((a, b) => a < b ? a : b);
    final corner =
        view.center + Offset(bounds.width, bounds.height) * scale / 2;
    await tester.dragFrom(corner + const Offset(19, 0), const Offset(-40, -40));
    await tester.pump();
    final selected = session.crop.corners;
    expect(selected[0], const Offset(0, 0));
    expect(selected[1], const Offset(1, 0));
    expect(selected[2].dx, lessThan(1));
    expect(selected[2].dy, lessThan(1));
    expect(selected[3], const Offset(0, 1));

    await tester.tap(key('page-try-turn-left'));
    await tester.pump();
    expect(session.crop.quarterTurns, 0);
    expect(session.crop.corners[1], Offset(selected[2].dy, 1 - selected[2].dx));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a 32 by 200 photo can be cropped along its longer axis', (
    WidgetTester tester,
  ) async {
    final session = fakeSession(page: syntheticPage(width: 32, height: 200));
    await pumpPageTry(tester, session);
    await tester.tap(key('page-try-camera'));
    await settle(tester, () => session.stage == PageTryStage.crop);
    await tester.pumpAndSettle();

    final Rect view = tester.getRect(key('page-try-crop'));
    final double scale = (view.height - 44) / 200;
    final Offset bottomRight = view.center + const Offset(16, 100) * scale;
    await tester.dragFrom(bottomRight, const Offset(0, -50));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(session.crop.corners[2].dx, 1);
    expect(session.crop.corners[2].dy, lessThan(1));
    await tester.pumpWidget(const SizedBox());
  });
}
