// Photographs of a rendered readable chart, in pure Dart: the page comes from
// the real renderer (`renderReadableChartPage`), boxes are painted over it,
// and a camera places it in a photo (perspective, rotation, colour cast,
// vignetting, a soft shadow, noise) that can be saved as PNG or JPEG.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/layout_rect.dart';
import 'package:ink_lab/core/line_art/page_warp.dart';

import '../core/chart_reading/synthetic_chart.dart' show placePage;

/// Decodes a PNG made by the renderer into RGBA pixels. Needs real async
/// (`tester.runAsync`) in a widget test.
Future<PagePixels> decodeToPixels(Uint8List png) async {
  final ui.Codec codec = await ui.instantiateImageCodec(png);
  final ui.FrameInfo frame = await codec.getNextFrame();
  final ByteData? data = await frame.image.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  );
  final PagePixels pixels = (
    rgba: Uint8List.fromList(data!.buffer.asUint8List()),
    width: frame.image.width,
    height: frame.image.height,
  );
  frame.image.dispose();
  codec.dispose();
  return pixels;
}

/// [page] with the boxes of [hexByIndex] painted edge to edge (the outline of
/// the box is left), like a person with a marker.
PagePixels paintChartBoxes(
  PagePixels page,
  Map<int, String> hexByIndex, {
  Map<int, double> coverage = const <int, double>{},
}) {
  final Uint8List rgba = Uint8List.fromList(page.rgba);
  for (final MapEntry<int, String> e in hexByIndex.entries) {
    final LayoutRect box = ReadableChart.slots[e.key].box;
    final RgbColor c = hexToRgb(e.value);
    final double part = coverage[e.key] ?? 1;
    final int left = (box.left + 5).round();
    final int right = (box.left + 5 + (box.width - 10) * part).round();
    final int top = (box.top + 5).round();
    final int bottom = (box.bottom - 5).round();
    for (int y = top; y < bottom; y++) {
      for (int x = left; x < right; x++) {
        final int i = (y * page.width + x) * 4;
        rgba[i] = c.r;
        rgba[i + 1] = c.g;
        rgba[i + 2] = c.b;
      }
    }
  }
  return (rgba: rgba, width: page.width, height: page.height);
}

final Float64List _toLinear = Float64List.fromList(<double>[
  for (int i = 0; i < 256; i++) linearizeSrgbChannel(i / 255),
]);
final Uint8List _toSrgb = Uint8List.fromList(<int>[
  for (int i = 0; i <= 4095; i++)
    (encodeSrgbChannel(i / 4095) * 255).round().clamp(0, 255),
]);

/// What [photographChart] made: the photo and where the page's four mark
/// centres are in it, clockwise from the page's top left.
typedef ChartPhoto = ({PagePixels photo, List<math.Point<double>> marks});

/// Photographs [page] (2480 x 3508) into a [width] x [height] photo.
ChartPhoto photographChart(
  PagePixels page, {
  int width = 1200,
  int height = 1600,
  double degrees = 0,
  double fill = 0.9,
  double tilt = 0,
  double offsetX = 0,
  double offsetY = 0,
  List<double> cast = const <double>[1, 1, 1],
  double level = 0.85,
  double vignetting = 0,
  double shadow = 0,
  double noise = 0,
  int seed = 7,
}) {
  final List<math.Point<double>> quad = placePage(
    width: width,
    height: height,
    degrees: degrees,
    fill: fill,
    tilt: tilt,
    offsetX: offsetX,
    offsetY: offsetY,
  );
  final Float64List toPage = pageHomography(quad);
  final Uint8List rgba = Uint8List(width * height * 4);
  final math.Random random = math.Random(seed);
  final double cx = (width - 1) / 2, cy = (height - 1) / 2;
  final double corner = cx * cx + cy * cy;
  const List<double> offsets = <double>[-0.25, 0.25];
  const double gx = ReadableChart.pageWidth, gy = ReadableChart.pageHeight;
  for (int py = 0, o = 0; py < height; py++) {
    for (int px = 0; px < width; px++, o += 4) {
      double r = 0, g = 0, b = 0;
      int hits = 0;
      double lightX = 0, lightY = 0;
      for (final double dy in offsets) {
        for (final double dx in offsets) {
          final double x = px + dx, y = py + dy;
          final double w = toPage[6] * x + toPage[7] * y + toPage[8];
          final double u = (toPage[0] * x + toPage[1] * y + toPage[2]) / w;
          final double v = (toPage[3] * x + toPage[4] * y + toPage[5]) / w;
          if (u < 0 || u > 1 || v < 0 || v > 1) continue;
          final double sx = u * (gx - 1), sy = v * (gy - 1);
          final int x0 = sx.floor().clamp(0, page.width - 2);
          final int y0 = sy.floor().clamp(0, page.height - 2);
          final double fx = sx - x0, fy = sy - y0;
          for (int k = 0; k < 3; k++) {
            double at(int xx, int yy) =>
                _toLinear[page.rgba[(yy * page.width + xx) * 4 + k]];
            final double value =
                (1 - fx) * (1 - fy) * at(x0, y0) +
                fx * (1 - fy) * at(x0 + 1, y0) +
                (1 - fx) * fy * at(x0, y0 + 1) +
                fx * fy * at(x0 + 1, y0 + 1);
            if (k == 0) r += value;
            if (k == 1) g += value;
            if (k == 2) b += value;
          }
          lightX += u;
          lightY += v;
          hits++;
        }
      }
      if (hits == 0) {
        r = g = b = 0.04 * 4;
        hits = 4;
        lightX = 0.5;
        lightY = 0.5;
      }
      r /= hits;
      g /= hits;
      b /= hits;
      double gain = level;
      if (vignetting != 0) {
        final double d =
            ((px - cx) * (px - cx) + (py - cy) * (py - cy)) / corner;
        gain *= 1 - vignetting * d;
      }
      if (shadow != 0) {
        // A soft shadow across the lower left of the page.
        final double u = lightX / hits, v = lightY / hits;
        final double edge = (0.55 - (u * 0.8 + (1 - v) * 0.6)) * 4;
        final double s = 1 / (1 + math.exp(-edge));
        gain *= 1 - shadow * s;
      }
      double noiseOf() {
        if (noise <= 0) return 0;
        final double u1 = 1 - random.nextDouble(), u2 = random.nextDouble();
        return noise *
            math.sqrt(-2 * math.log(u1)) *
            math.cos(2 * math.pi * u2);
      }

      int byte(double linear, double c) {
        final int v = _toSrgb[(linear * gain * c).clamp(0.0, 1.0) * 4095 ~/ 1];
        return (v + noiseOf()).round().clamp(0, 255);
      }

      rgba[o] = byte(r, cast[0]);
      rgba[o + 1] = byte(g, cast[1]);
      rgba[o + 2] = byte(b, cast[2]);
      rgba[o + 3] = 255;
    }
  }
  final List<math.Point<double>> marks = <math.Point<double>>[
    for (final ChartPoint c in ReadableChart.markCentres)
      () {
        final Float64List m = pageHomography(quad, inverse: true);
        final double u = c.x / ReadableChart.pageWidth;
        final double v = c.y / ReadableChart.pageHeight;
        final double w = m[6] * u + m[7] * v + m[8];
        return math.Point<double>(
          (m[0] * u + m[1] * v + m[2]) / w,
          (m[3] * u + m[4] * v + m[5]) / w,
        );
      }(),
  ];
  return (photo: (rgba: rgba, width: width, height: height), marks: marks);
}

/// [pixels] as a PNG.
Uint8List encodePng(PagePixels pixels) => img.encodePng(_image(pixels));

/// [pixels] as a JPEG of [quality].
Uint8List encodeJpeg(PagePixels pixels, {int quality = 85}) =>
    img.encodeJpg(_image(pixels), quality: quality);

img.Image _image(PagePixels pixels) => img.Image.fromBytes(
  width: pixels.width,
  height: pixels.height,
  bytes: pixels.rgba.buffer,
  numChannels: 4,
);
