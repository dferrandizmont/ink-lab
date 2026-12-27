import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/pages/match/match_result_tile.dart';
import 'package:ink_lab/ui/pages/match/photo_sample_loupe.dart';
import 'package:ink_lab/ui/pages/match/photo_sampling.dart';

import 'match_test_support.dart';

final _canvas = find.byKey(const ValueKey<String>('match-canvas'));

SampledImage _twoBands() => imageFromRgb(100, 100, <List<int>>[
  for (var y = 0; y < 100; y++)
    for (var x = 0; x < 100; x++) y < 50 ? <int>[255, 0, 0] : <int>[0, 0, 255],
]);

Future<(Uint8List, SampledImage)> _panoramicPhoto() async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawColor(const Color(0xffff0000), BlendMode.src)
    ..drawRect(
      const Rect.fromLTRB(3700, 880, 4000, 1003),
      Paint()..color = const Color(0xff0000ff),
    );
  final ui.Picture picture = recorder.endRecording();
  final ui.Image original = picture.toImageSync(4000, 1003);
  picture.dispose();
  final ByteData data;
  try {
    data = (await original.toByteData(format: ui.ImageByteFormat.png))!;
  } finally {
    original.dispose();
  }
  final Uint8List bytes = data.buffer.asUint8List(
    data.offsetInBytes,
    data.lengthInBytes,
  );
  return (bytes, await decodePhoto(bytes));
}

void main() {
  for (final size in <Size>[
    const Size(390, 844),
    // A short phone page after allowing for an 88 dp rail.
    const Size(756, 390),
    const Size(844, 390),
    const Size(1024, 1366),
    // Available page width on a landscape tablet with an 88 dp rail.
    const Size(1278, 1024),
  ]) {
    testWidgets('Match vertical sampling and loupe at $size', (tester) async {
      await pumpMatch(
        tester,
        picker: FakeImagePickerService(PhotoPicked(tinyPng)),
        image: _twoBands(),
        size: size,
      );
      final camera = find.byKey(const ValueKey<String>('match-camera'));
      await tester.ensureVisible(camera);
      await tester.pumpAndSettle();
      await tester.tap(camera);
      await tester.pumpAndSettle();
      await tester.ensureVisible(_canvas);
      await tester.pumpAndSettle();
      final box = tester.getRect(_canvas);
      final photo = containRect(box.size, 1).shift(box.topLeft);
      final start = photo.center + Offset(0, photo.height * 0.2);
      await tester.tapAt(start);
      await tester.pumpAndSettle();
      final scroll = tester
          .state<ScrollableState>(
            find.ancestor(of: _canvas, matching: find.byType(Scrollable)).first,
          )
          .position;
      final offset = scroll.pixels;
      final gesture = await tester.startGesture(start);
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(0, -photo.height * 0.04));
        await tester.pump();
      }
      final canvas = tester.widget<PhotoSampleCanvas>(
        find.byType(PhotoSampleCanvas),
      );
      expect(canvas.pick!.dy, closeTo(0.3, 0.01));
      expect(canvas.sampleColor, const Color(0xffff0000));
      expect(scroll.pixels, offset);
      expect(tester.getRect(_canvas), box);
      expect(find.byType(PhotoSampleLoupe), findsOneWidget);
      final loupeRect = tester.getRect(find.byType(PhotoSampleLoupe));
      final finger = start - Offset(0, photo.height * 0.4);
      expect(
        loupeRect.overlaps(Rect.fromCircle(center: finger, radius: 32)),
        isFalse,
      );
      expect(loupeRect.left, greaterThanOrEqualTo(8));
      expect(loupeRect.top, greaterThanOrEqualTo(8));
      expect(loupeRect.right, lessThanOrEqualTo(size.width - 8));
      expect(loupeRect.bottom, lessThanOrEqualTo(size.height - 8));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byType(PhotoSampleLoupe), findsNothing);
    });
  }

  for (final (size, panoramic) in const <(Size, bool)>[
    (Size(390, 844), false),
    (Size(1278, 1024), false),
    (Size(390, 844), true),
  ]) {
    final String shape = panoramic ? 'panoramic' : 'square';
    testWidgets('the sample ring stays inside the $shape photo at $size', (
      WidgetTester tester,
    ) async {
      final (bytes, image) = panoramic
          ? (await tester.runAsync(_panoramicPhoto))!
          : (tinyPng, _twoBands());
      await pumpMatch(
        tester,
        picker: FakeImagePickerService(PhotoPicked(bytes)),
        image: image,
        size: size,
      );
      final camera = find.byKey(const ValueKey<String>('match-camera'));
      await tester.ensureVisible(camera);
      await tester.pumpAndSettle();
      await tester.tap(camera);
      await tester.pumpAndSettle();
      await tester.ensureVisible(_canvas);
      await tester.pumpAndSettle();
      final BuildContext context = tester.element(_canvas);
      // The photo on screen is decoded to the size it is shown at.
      final ImageProvider shown = tester
          .widget<Image>(
            find.descendant(of: _canvas, matching: find.byType(Image)),
          )
          .image;
      await tester.runAsync(() => precacheImage(shown, context));
      await tester.pumpAndSettle();

      final Rect box = tester.getRect(_canvas);
      final Finder drawnImage = find.descendant(
        of: _canvas,
        matching: find.byType(RawImage),
      );
      final RawImage displayed = tester.widget<RawImage>(drawnImage);
      final Size source = Size(
        displayed.image!.width.toDouble(),
        displayed.image!.height.toDouble(),
      );
      if (panoramic) {
        expect(source.width, lessThan(4000));
        expect(source.width, greaterThanOrEqualTo(box.width.floor()));
        expect((image.width, image.height), (720, 181));
      }
      // The photo keeps its ratio in the box, and the bitmap fills its rect.
      final Rect photo = tester.getRect(drawnImage);
      expect(displayed.fit, BoxFit.fill);
      expect(photo.width / photo.height, closeTo(image.aspectRatio, 0.01));
      expect(photo.center.dx, closeTo(box.center.dx, 0.01));
      expect(photo.center.dy, closeTo(box.center.dy, 0.01));
      final TestGesture gesture = await tester.startGesture(photo.center);
      final Offset finger = photo.bottomRight + const Offset(0.0001, 0.0001);
      await gesture.moveTo(finger);
      await tester.pumpAndSettle();

      final Finder ringPaint = find.descendant(
        of: _canvas,
        matching: find.byWidgetPredicate(
          (widget) => widget is CustomPaint && widget.painter is ReticlePainter,
        ),
      );
      final ReticlePainter ring =
          tester.widget<CustomPaint>(ringPaint).painter! as ReticlePainter;
      final Rect drawn = Rect.fromCircle(
        center: tester.getTopLeft(ringPaint) + ring.centre,
        radius: ring.outerRadius,
      );
      expect(drawn.left, greaterThanOrEqualTo(photo.left));
      expect(drawn.top, greaterThanOrEqualTo(photo.top));
      expect(drawn.right, closeTo(photo.right, 0.01));
      expect(drawn.bottom, closeTo(photo.bottom, 0.01));
      expect(drawn.right, lessThanOrEqualTo(photo.right + 1e-8));
      expect(drawn.bottom, lessThanOrEqualTo(photo.bottom + 1e-8));
      final canvas = tester.widget<PhotoSampleCanvas>(
        find.byType(PhotoSampleCanvas),
      );
      expect(canvas.pick, const Offset(1, 1));
      expect(canvas.sampleColor, const Color(0xff0000ff));
      final Finder loupeFinder = find.byType(PhotoSampleLoupe);
      final PhotoSampleLoupe loupe = tester.widget(loupeFinder);
      expect(loupe.pixelCentre, Offset(image.width - 0.5, image.height - 0.5));
      final Rect expectedLoupe = photoLoupeRect(
        finger,
        (Offset.zero & size).deflate(8),
      );
      expect(
        (tester.getTopLeft(loupeFinder) - expectedLoupe.topLeft).distance,
        lessThan(0.01),
      );
      await gesture.up();
      await tester.pumpAndSettle();
    });
  }

  testWidgets(
    'the colour and best match update before the finger is released',
    (tester) async {
      await pumpMatch(
        tester,
        picker: FakeImagePickerService(PhotoPicked(tinyPng)),
        image: _twoBands(),
        size: const Size(600, 1600),
      );
      await tester.tap(find.byKey(const ValueKey<String>('match-camera')));
      await tester.pumpAndSettle();
      final rect = tester.getRect(_canvas);
      final start = rect.center + Offset(0, rect.height / 4);
      await tester.tapAt(start);
      await tester.pumpAndSettle();
      final blue = tester
          .widget<BestMatchTile>(find.byType(BestMatchTile))
          .match
          .color
          .newCode;
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(Offset(0, -rect.height / 2));
      await tester.pump();
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('match-sampled-hex')),
            )
            .data,
        '#FF0000',
      );
      expect(
        tester
            .widget<BestMatchTile>(find.byType(BestMatchTile))
            .match
            .color
            .newCode,
        isNot(blue),
      );
      await gesture.up();
      await tester.pumpAndSettle();
    },
  );
}
