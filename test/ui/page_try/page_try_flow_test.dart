import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/line_art/line_art.dart'
    show PageQuadEvidence, warpPageQuad;
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  for (final paperEdges in [false, true]) {
    testWidgets('quad with paperEdges=$paperEdges shows the right hint', (
      tester,
    ) async {
      final session = PageTrySession(
        picker: FakePicker(PhotoPicked(Uint8List(2))),
        decoder: (_) async => syntheticPage(),
        cornerDetector: (photo) async {
          final w = photo.width - 1.0;
          final h = photo.height - 1.0;
          List<math.Point<double>> frame(double margin) => [
            math.Point(w * margin, h * margin),
            math.Point(w * (1 - margin), h * margin),
            math.Point(w * (1 - margin), h * (1 - margin)),
            math.Point(w * margin, h * (1 - margin)),
          ];
          return (
            quad: frame(.1),
            appliedQuad: frame(paperEdges ? .108 : .1),
            evidence: paperEdges
                ? PageQuadEvidence.paper
                : PageQuadEvidence.ink,
          );
        },
      );
      addTearDown(session.dispose);
      await pumpPageTry(tester, session);
      await tester.tap(key('page-try-camera'));
      await settle(
        tester,
        () => session.stage == PageTryStage.crop && !session.busy,
      );
      await tester.pumpAndSettle();
      expect(session.cornersDetected, paperEdges);
      expect(session.crop.corners.first.dx, closeTo(.1, 0.00001));
      expect(
        find.text(
          paperEdges ? l10n.pageTryCropHintFound : l10n.pageTryCropHint,
        ),
        findsOneWidget,
      );
      for (var turn = 0; turn < 4; turn++) {
        await tester.tap(key('page-try-turn-right'));
        await tester.pump();
      }
      await tester.tap(key('page-try-continue'));
      await settle(tester, () => session.stage == PageTryStage.preview);
      expect(session.previewImage!.width, paperEdges ? 282 : 288);
    });
  }

  testWidgets('one turn samples an asymmetric quad with a one-sided inset', (
    tester,
  ) async {
    final photo = syntheticPage();
    const suggested = [
      math.Point(17.0, 49.0),
      math.Point(327.0, 34.0),
      math.Point(343.0, 442.0),
      math.Point(31.0, 426.0),
    ];
    final applied = [
      const math.Point(20.0, 49.0),
      suggested[1],
      suggested[2],
      const math.Point(34.0, 426.3),
    ];
    final session = PageTrySession(
      picker: FakePicker(PhotoPicked(Uint8List(2))),
      decoder: (_) async => photo,
      cornerDetector: (_) async => (
        quad: suggested,
        appliedQuad: applied,
        evidence: PageQuadEvidence.paper,
      ),
    );
    addTearDown(session.dispose);
    await pumpPageTry(tester, session);
    await tester.tap(key('page-try-camera'));
    await settle(
      tester,
      () => session.stage == PageTryStage.crop && !session.busy,
    );
    await tester.tap(key('page-try-turn-right'));
    await tester.pump();
    expect(session.crop.quarterTurns, 1);
    final expected = warpPageQuad(photo.rgba, photo.width, photo.height, [
      applied[3],
      applied[0],
      applied[1],
      applied[2],
    ]);
    ByteData? rendered;
    int? width, height;
    Future<void>? reading;
    session.addListener(() {
      if (session.revealPhoto case final cut? when reading == null) {
        width = cut.width;
        height = cut.height;
        reading = cut.toByteData(format: ui.ImageByteFormat.rawRgba).then((
          data,
        ) {
          rendered = data;
        });
      }
    });
    await tester.tap(key('page-try-continue'));
    await settle(tester, () => session.stage == PageTryStage.preview);
    await tester.runAsync(() async => reading);
    expect((width, height), (expected.width, expected.height));
    final actual = rendered!.buffer.asUint8List();
    for (var i = 0; i < actual.length; i += 1024) {
      expect(actual[i], closeTo(expected.rgba[i], 1), reason: 'byte $i');
    }
  });

  testWidgets('photo, crop, zones, paint, undo, redo, erase and background', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    await pumpPageTry(tester, session);
    await settle(tester, () => session.collection != null);

    // 1. Capture: the camera hands over a photo.
    expect(key('page-try-camera'), findsOneWidget);
    expect(key('page-try-gallery'), findsOneWidget);
    await tester.tap(key('page-try-camera'));
    await settle(tester, () => session.stage == PageTryStage.crop);
    await tester.pumpAndSettle();
    expect(key('page-try-crop'), findsOneWidget);

    // 2. Crop: a turn goes and comes back, the cut is the whole photo.
    await tester.tap(key('page-try-turn-right'));
    await tester.pump();
    expect(session.crop.quarterTurns, 1);
    await tester.tap(key('page-try-turn-left'));
    await tester.pump();
    expect(session.crop.quarterTurns, 0);
    await tester.tap(key('page-try-continue'));
    await settle(tester, () => session.stage == PageTryStage.preview);
    await tester.pumpAndSettle();

    // 3. Preview: the left zone, the right zone and the background.
    expect(session.zoneCount, 3);
    expect(find.text(l10n.pageTryZones(3)), findsOneWidget);
    expect(key('page-try-closing-fixed'), findsOneWidget);
    final Finder closing = find.descendant(
      of: key('page-try-closing'),
      matching: find.byType(Slider),
    );
    await tester.drag(closing, const Offset(400, 0));
    await settle(tester, () => session.closing == 3 && !session.previewBusy);

    // 4. Paint.
    await tester.tap(key('page-try-start'));
    await settle(
      tester,
      () => session.stage == PageTryStage.paint && !session.loadingTiles,
    );
    await tester.pumpAndSettle();
    expect(key('page-try-canvas'), findsOneWidget);
    expect(session.canUndo, isFalse);
    final MarkerColor marker = session.selected!;
    final RgbColor want = hexToRgb(marker.hex);
    final List<int> wantRgb = <int>[want.r, want.g, want.b];

    int seen = session.revision;
    Future<void> edited() async {
      await settle(tester, () => session.revision > seen);
      seen = session.revision;
      await tester.pump();
    }

    await tester.tapAt(canvasPoint(tester, session, 100, 240));
    await edited();
    expect(session.canUndo, isTrue);
    expect(await tilePixel(tester, session, 100, 240), wantRgb);
    // The other zone is as it was.
    expect(await tilePixel(tester, session, 260, 240), <int>[255, 255, 255]);
    expect(session.recents.single.colorId, marker.colorId);
    expect(key('page-try-recent-0'), findsOneWidget);

    // Undo and redo, from their buttons.
    await tester.tap(key('page-try-undo'));
    await edited();
    expect(session.canUndo, isFalse);
    expect(await tilePixel(tester, session, 100, 240), <int>[255, 255, 255]);
    expect(session.canRedo, isTrue);
    await tester.tap(key('page-try-redo'));
    await edited();
    expect(await tilePixel(tester, session, 100, 240), wantRgb);

    // The eraser clears the zone it taps.
    await tester.tap(find.text(l10n.pageTryToolErase));
    await tester.pump();
    await tester.tapAt(canvasPoint(tester, session, 100, 240));
    await edited();
    expect(await tilePixel(tester, session, 100, 240), <int>[255, 255, 255]);

    await tester.pumpWidget(const SizedBox());
    await settle(
      tester,
      () => session.suspended || session.stage != PageTryStage.paint,
    );
  });

  testWidgets('a detected ink frame keeps its outside margin paintable', (
    WidgetTester tester,
  ) async {
    final session = fakeSession(detectCorners: true);
    await pumpPageTry(tester, session);
    await tester.tap(key('page-try-camera'));
    await settle(
      tester,
      () => session.stage == PageTryStage.crop && !session.busy,
    );
    expect(session.cornersDetected, isFalse);
    await tester.tap(key('page-try-continue'));
    await settle(tester, () => session.stage == PageTryStage.preview);
    await tester.tap(key('page-try-start'));
    await settle(tester, () => session.hasPage && !session.loadingTiles);
    await tester.pumpAndSettle();
    expect(session.hasBackground, isTrue);
    await tester.tap(key('page-try-overflow'));
    await tester.pumpAndSettle();
    expect(key('page-try-fit'), findsOneWidget);
    expect(key('page-try-fill-background'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a photo that cannot be read says so and stays on the capture', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = PageTrySession(
      picker: FakePicker(PhotoPicked(Uint8List(2))),
      decoder: (Uint8List _) async => throw const PhotoDecodeException('bad'),
    );
    await pumpPageTry(tester, session);
    await tester.tap(key('page-try-gallery'));
    await settle(tester, () => session.notice != null);
    await tester.pumpAndSettle();
    expect(session.stage, PageTryStage.capture);
    expect(find.text(l10n.matchDecodeFailed), findsOneWidget);
  });

  testWidgets('a denied camera explains it', (WidgetTester tester) async {
    final FakePicker picker = FakePicker(
      const PhotoPickDenied(PhotoSource.camera),
    );
    final PageTrySession session = fakeSession(picker: picker);
    await pumpPageTry(tester, session);
    await tester.tap(key('page-try-camera'));
    await settle(tester, () => session.notice != null);
    await tester.pumpAndSettle();
    expect(find.text(l10n.matchCameraDenied), findsOneWidget);
    expect(picker.calls, <PhotoSource>[PhotoSource.camera]);
  });
}
