import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ink_lab/core/white_balance.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/match/photo_sample_loupe.dart';
import 'package:ink_lab/ui/pages/match/photo_sampling.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import 'match_test_support.dart';

const _canvasKey = ValueKey<String>('test-photo');
final _loupe = find.byType(PhotoSampleLoupe);

Future<void> _pump(
  WidgetTester tester, {
  required List<Offset> points,
  ScrollController? scroll,
  bool tapOnly = false,
  bool reduceMotion = false,
  bool dark = false,
  WhiteBalance? balance,
  SampledImage? image,
  EdgeInsets safePadding = EdgeInsets.zero,
  EdgeInsets viewInsets = EdgeInsets.zero,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.dark() : AppTheme.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: reduceMotion,
          padding: safePadding,
          viewPadding: safePadding,
          viewInsets: viewInsets,
        ),
        child: child!,
      ),
      home: Scaffold(
        body: SafeArea(
          child: ListView(
            controller: scroll,
            children: <Widget>[
              const SizedBox(height: 40),
              SizedBox(
                height: 300,
                child: PhotoSampleCanvas(
                  gestureKey: _canvasKey,
                  bytes: tinyPng,
                  image: image ?? sampledImage(100, 100, <int>[255, 0, 0]),
                  onPoint: points.add,
                  tapOnly: tapOnly,
                  balance: balance,
                ),
              ),
              const SizedBox(height: 1000),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the sample ring waits for the photo frame', (tester) async {
    PaintingBinding.instance.imageCache.clear();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 300,
            child: PhotoSampleCanvas(
              bytes: tinyPng,
              image: sampledImage(8, 8, <int>[255, 0, 0]),
              pick: const Offset(0.5, 0.5),
              sampleColor: Colors.red,
              onPoint: (_) {},
            ),
          ),
        ),
      ),
    );
    final ring = find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.painter is ReticlePainter,
    );
    expect(ring, findsNothing);
    final ImageFrameBuilder frameBuilder = tester
        .widget<Image>(find.byType(Image))
        .frameBuilder!;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) =>
              frameBuilder(context, const SizedBox.expand(), 0, false),
        ),
      ),
    );
    expect(ring, findsOneWidget);
  });

  testWidgets('loupe shrinks in a narrow window with the keyboard open', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(290, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(
      tester,
      points: <Offset>[],
      viewInsets: const EdgeInsets.only(bottom: 410),
    );
    final gesture = await tester.startGesture(const Offset(145, 125));
    const finger = Offset(145, 95);
    await gesture.moveTo(finger);
    await tester.pump();
    final rect = tester.getRect(_loupe);
    expect(rect.width, inExclusiveRange(0, 120));
    expect(rect.height, rect.width);
    expect(rect.left, greaterThanOrEqualTo(8));
    expect(rect.top, greaterThanOrEqualTo(8));
    expect(rect.right, lessThanOrEqualTo(282));
    expect(rect.bottom, lessThanOrEqualTo(182));
    expect(rect.overlaps(Rect.fromCircle(center: finger, radius: 32)), isFalse);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a second finger cannot move or dismiss the active loupe', (
    tester,
  ) async {
    final points = <Offset>[];
    await _pump(tester, points: points);
    final start = tester.getCenter(find.byKey(_canvasKey));
    final first = await tester.startGesture(start, pointer: 1);
    await first.moveBy(const Offset(30, 0));
    await tester.pump();
    final rect = tester.getRect(_loupe);
    final second = await tester.startGesture(
      start - const Offset(60, 0),
      pointer: 2,
    );
    await second.moveBy(const Offset(0, -60));
    await second.up();
    await tester.pumpAndSettle();
    expect(points, <Offset>[const Offset(0.6, 0.5)]);
    expect(tester.getRect(_loupe), rect);
    await first.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(points.last, const Offset(0.7, 0.5));
    await first.up();
    await tester.pumpAndSettle();
    expect(_loupe, findsNothing);
  });

  testWidgets('root screen insets survive a SafeArea around the canvas', (
    tester,
  ) async {
    await _pump(
      tester,
      points: <Offset>[],
      safePadding: const EdgeInsets.only(top: 59, bottom: 34),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(_canvasKey)),
    );
    await gesture.moveBy(const Offset(0, -70));
    await tester.pump();
    final rect = tester.getRect(_loupe);
    expect(rect.top, greaterThanOrEqualTo(67));
    expect(rect.bottom, lessThanOrEqualTo(600 - 34 - 8));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a vertical photo drag wins over its ListView', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final points = <Offset>[];
    await _pump(tester, points: points, scroll: scroll);
    final originalRect = tester.getRect(find.byKey(_canvasKey));
    expect(_loupe, findsNothing);
    final start = tester.getCenter(find.byKey(_canvasKey));
    final gesture = await tester.startGesture(start);
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, -10));
      await tester.pump();
    }
    expect(scroll.offset, 0);
    expect(points.last.dy, closeTo(1 / 6, 0.01));
    expect(_loupe, findsOneWidget);
    expect(tester.getRect(find.byKey(_canvasKey)), originalRect);
    final loupeRect = tester.getRect(_loupe);
    // The finger is near the top: the loupe flips below it, beyond the box.
    expect(loupeRect.top, greaterThan(start.dy - 100 + 32));
    expect(loupeRect.size, const Size(120, 120));
    await gesture.up();
    await tester.pump();
    expect(_loupe, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 60));
    final fade = tester.widget<FadeTransition>(
      find.ancestor(of: _loupe, matching: find.byType(FadeTransition)).first,
    );
    expect(fade.opacity.value, inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(_loupe, findsNothing);
  });

  for (final bool letterbox in <bool>[false, true]) {
    testWidgets(
      'a drag starting ${letterbox ? 'in the letterbox' : 'outside the canvas'} scrolls',
      (tester) async {
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        final points = <Offset>[];
        await _pump(tester, points: points, scroll: scroll);
        await tester.dragFrom(
          letterbox ? const Offset(24, 220) : const Offset(400, 480),
          const Offset(0, -100),
        );
        await tester.pumpAndSettle();
        expect(scroll.offset, greaterThan(50));
        expect(points, isEmpty);
        expect(_loupe, findsNothing);
      },
    );
  }

  testWidgets(
    'coalesces pointer events, including the final release position',
    (tester) async {
      final points = <Offset>[];
      await _pump(tester, points: points);
      final start = tester.getCenter(find.byKey(_canvasKey));
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(const Offset(30, 0));
      await gesture.moveBy(const Offset(30, 0));
      await gesture.moveBy(const Offset(30, 0));
      expect(points, isEmpty);
      await tester.pump();
      expect(points, <Offset>[const Offset(0.8, 0.5)]);
      await gesture.moveBy(const Offset(0, -30));
      await gesture.moveBy(const Offset(0, -30));
      await gesture.up();
      expect(points, hasLength(1));
      await tester.pump();
      expect(points, <Offset>[const Offset(0.8, 0.5), const Offset(0.8, 0.3)]);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('drag can leave the photo, clamp at its edge and return', (
    tester,
  ) async {
    final points = <Offset>[];
    await _pump(tester, points: points);
    final start = tester.getCenter(find.byKey(_canvasKey));
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start + const Offset(250, -200));
    await tester.pump();
    expect(points.last, const Offset(1, 0));
    await gesture.moveTo(start);
    await tester.pump();
    expect(points.last, const Offset(0.5, 0.5));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('tapOnly ignores even a held drag and accepts a completed tap', (
    tester,
  ) async {
    final points = <Offset>[];
    await _pump(tester, points: points, tapOnly: true);
    final start = tester.getCenter(find.byKey(_canvasKey));
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 200));
    expect(points, isEmpty);
    await gesture.moveBy(const Offset(90, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(points, isEmpty);
    expect(_loupe, findsNothing);
    await tester.tapAt(start);
    await tester.pump();
    expect(points, <Offset>[const Offset(0.5, 0.5)]);
  });

  testWidgets('reduced motion removes the loupe immediately on release', (
    tester,
  ) async {
    await _pump(tester, points: <Offset>[], reduceMotion: true);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(_canvasKey)),
    );
    await gesture.moveBy(const Offset(0, -30));
    await tester.pump();
    expect(_loupe, findsOneWidget);
    await gesture.up();
    await tester.pump();
    expect(_loupe, findsNothing);
  });

  testWidgets('changing to tapOnly during a drag removes its overlay safely', (
    tester,
  ) async {
    final points = <Offset>[];
    final image = sampledImage(100, 100, <int>[255, 0, 0]);
    await _pump(tester, points: points, image: image);
    final start = tester.getCenter(find.byKey(_canvasKey));
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(_loupe, findsOneWidget);
    final count = points.length;
    await _pump(tester, points: points, image: image, tapOnly: true);
    expect(_loupe, findsNothing);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(points, hasLength(count));
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel and unmount clean up the overlay and queued samples', (
    tester,
  ) async {
    final points = <Offset>[];
    await _pump(tester, points: points);
    var gesture = await tester.startGesture(
      tester.getCenter(find.byKey(_canvasKey)),
    );
    await gesture.moveBy(const Offset(0, -30));
    await tester.pump();
    expect(_loupe, findsOneWidget);
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(_loupe, findsNothing);
    gesture = await tester.startGesture(
      tester.getCenter(find.byKey(_canvasKey)),
    );
    await gesture.moveBy(const Offset(0, -30));
    await tester.pumpWidget(const SizedBox());
    final count = points.length;
    await gesture.up();
    await tester.pumpAndSettle();
    expect(points, hasLength(count));
    expect(tester.takeException(), isNull);
  });

  for (final dark in <bool>[false, true]) {
    testWidgets(
      'loupe uses native pixels and previews white balance (dark: $dark)',
      (tester) async {
        final balance = (WhiteBalanceFit.fromReference(
          0xffe6d2b4,
        ) as WhiteBalanceApplied).balance;
        final image = sampledImage(720, 720, <int>[230, 210, 180]);
        await _pump(
          tester,
          points: <Offset>[],
          image: image,
          dark: dark,
          balance: balance,
        );
        final start = tester.getCenter(find.byKey(_canvasKey));
        final gesture = await tester.startGesture(start);
        await gesture.moveBy(const Offset(30, 0));
        await tester.pumpAndSettle();
        // Raw pixel uploads use the engine rather than the test's fake clock.
        await tester.runAsync(() async {
          for (var i = 0; i < 100; i++) {
            if (tester.widget<PhotoSampleLoupe>(_loupe).pixels != null) break;
            await Future<void>.delayed(const Duration(milliseconds: 10));
            await tester.pump();
          }
        });
        final loupe = tester.widget<PhotoSampleLoupe>(_loupe);
        expect(loupe.pixels, isNotNull);
        expect(loupe.pixels!.width, 720);
        expect(loupe.pixelScale, closeTo(4 * 300 / 720, 0.001));
        expect(loupe.sampleBounds, const Rect.fromLTRB(418, 346, 447, 375));
        expect(loupe.balance, balance);
        final filters = tester
            .widgetList<ColorFiltered>(
              find.descendant(of: _loupe, matching: find.byType(ColorFiltered)),
            )
            .map((filter) => filter.colorFilter);
        final canvasFilters = tester
            .widgetList<ColorFiltered>(
              find.descendant(
                of: find.byKey(_canvasKey),
                matching: find.byType(ColorFiltered),
              ),
            )
            .map((filter) => filter.colorFilter);
        expect(filters, isNotEmpty);
        expect(filters, orderedEquals(canvasFilters));
        // The source is the supplied raw buffer, not the unrelated encoded PNG.
        final data = await tester.runAsync(
          () => loupe.pixels!.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        expect(data!.getUint8(0), 230);
        expect(data.getUint8(1), 210);
        expect(data.getUint8(2), 180);
        await gesture.up();
        await tester.pumpAndSettle();
      },
    );
  }

  test(
    'loupe placement stays safe and clear of the finger at screen edges',
    () {
      for (final viewport in <Rect>[
        const Rect.fromLTRB(8, 67, 382, 802),
        const Rect.fromLTRB(67, 8, 802, 369),
        const Rect.fromLTRB(8, 32, 1358, 992),
        const Rect.fromLTRB(8, 8, 282, 182),
      ]) {
        for (final finger in <Offset>[
          viewport.topLeft,
          viewport.topRight,
          viewport.bottomLeft,
          viewport.bottomRight,
          viewport.topCenter,
          viewport.center,
        ]) {
          final rect = photoLoupeRect(finger, viewport);
          expect(viewport.contains(rect.topLeft), isTrue);
          expect(rect.right, lessThanOrEqualTo(viewport.right));
          expect(rect.bottom, lessThanOrEqualTo(viewport.bottom));
          expect(
            rect.overlaps(Rect.fromCircle(center: finger, radius: 32)),
            isFalse,
          );
        }
      }
    },
  );

  test('sample outline follows the actual clipped averaging region', () {
    final image = sampledImage(100, 200, <int>[230, 210, 180]);
    expect(
      samplingRegionOf(image, Offset.zero),
      const Rect.fromLTRB(0, 0, 3, 3),
    );
    expect(
      samplingRegionOf(image, const Offset(1, 1)),
      const Rect.fromLTRB(97, 197, 100, 200),
    );
  });

  testWidgets(
    'display image is bounded to physical canvas size without upscaling while sampling reads original pixels',
    (WidgetTester tester) async {
      Future<ui.Image> resolveImage(ImageProvider provider) async {
        final Completer<ui.Image> completer = Completer<ui.Image>();
        final ImageStream stream = provider.resolve(ImageConfiguration.empty);
        late final ImageStreamListener listener;
        listener = ImageStreamListener((ImageInfo info, bool _) {
          stream.removeListener(listener);
          completer.complete(info.image.clone());
          info.dispose();
        });
        stream.addListener(listener);
        return completer.future;
      }

      // A 75 dp box at 2x fits the 600x400 photo into 150x100 pixels.
      // Make the sampling buffer blue on the right while the display fixture
      // is all red so we can tell which pixels actually supply the sample.
      final img.Image large = img.Image(width: 600, height: 400);
      img.fill(large, color: img.ColorRgb8(255, 0, 0));
      final Uint8List largePng = Uint8List.fromList(img.encodePng(large));
      final SampledImage sampled = imageFromRgb(600, 400, <List<int>>[
        for (int y = 0; y < 400; y++)
          for (int x = 0; x < 600; x++)
            x < 300 ? const <int>[255, 0, 0] : const <int>[0, 0, 255],
      ]);
      final List<Offset> points = <Offset>[];
      tester.view.physicalSize = const Size(400, 400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 75,
                height: 75,
                child: PhotoSampleCanvas(
                  gestureKey: _canvasKey,
                  manageDisplayDecode: true,
                  bytes: largePng,
                  image: sampled,
                  onPoint: points.add,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final ImageProvider largeProvider = tester
          .widget<Image>(find.byType(Image))
          .image;
      final ui.Image decodedLarge = (await tester.runAsync(
        () => resolveImage(largeProvider),
      ))!;
      addTearDown(decodedLarge.dispose);
      expect(decodedLarge.width, 150);
      expect(decodedLarge.height, 100);

      // Sampling reads the original 600x400 pixels.
      final Rect box = tester.getRect(find.byKey(_canvasKey));
      await tester.tapAt(Offset(box.left + 15, box.center.dy));
      await tester.pump();
      expect(averageColorOfRegion(sampled, points.last), 0xffff0000);
      await tester.tapAt(Offset(box.right - 15, box.center.dy));
      await tester.pump();
      expect(averageColorOfRegion(sampled, points.last), 0xff0000ff);

      // A tiny 8x8 source keeps its decoded dimensions in the larger box.
      tester.view.physicalSize = const Size(800, 800);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 300,
                child: PhotoSampleCanvas(
                  gestureKey: _canvasKey,
                  manageDisplayDecode: true,
                  bytes: tinyPng,
                  image: sampledImage(8, 8, <int>[255, 0, 0]),
                  onPoint: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final ImageProvider tinyProvider = tester
          .widget<Image>(find.byType(Image))
          .image;
      final ui.Image decodedTiny = (await tester.runAsync(
        () => resolveImage(tinyProvider),
      ))!;
      addTearDown(decodedTiny.dispose);
      expect(decodedTiny.width, 8);
      expect(decodedTiny.height, 8);
    },
  );
}
