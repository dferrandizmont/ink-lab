// Synthetic photos of a painted readable chart, in pure Dart, for the chart
// reading tests: the page is drawn analytically in chart pixels, placed in
// the photo by a homography (rotation, perspective, any orientation), lit
// (cast, vignetting, local shadows), then noised, blurred and quantised.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ink_lab/core/chart_reading/chart_page_code.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/layout_rect.dart';
import 'package:ink_lab/core/line_art/page_warp.dart';

/// How a box was painted.
sealed class BoxPaint {
  const BoxPaint();
}

/// Evenly, edge to edge.
final class SolidPaint extends BoxPaint {
  const SolidPaint(this.hex);

  final String hex;
}

/// Only the left half of the box.
final class HalfPaint extends BoxPaint {
  const HalfPaint(this.hex);

  final String hex;
}

/// An empty box with a grey smudge over the first two sample columns.
final class SmudgePaint extends BoxPaint {
  const SmudgePaint();
}

/// A painted page of the readable chart.
final class SyntheticPage {
  SyntheticPage({
    PageCode? code,
    this.boxes = const <int, BoxPaint>{},
    this.boxCount = 36,
    this.paper = 0.92,
    PageCode? upsideDownCode,
  }) : bits = code == null ? null : encodePageCode(code),
       upsideDownBits = upsideDownCode == null
           ? null
           : encodePageCode(upsideDownCode);

  /// The strip, or `null` for a page without one.
  final List<bool>? bits;

  /// A second strip printed upside down in the header (adversarial).
  final List<bool>? upsideDownBits;
  final Map<int, BoxPaint> boxes;
  final int boxCount;

  /// Linear reflectance of the paper; ink multiplies it.
  final double paper;

  static const double ink = 0.03;

  /// Linear reflectance at chart pixel ([x], [y]) into [out].
  void reflectance(double x, double y, Float64List out) {
    out[0] = out[1] = out[2] = paper;
    if (x < 0 || y < 0 || x > ReadableChart.pageWidth) return;
    for (final LayoutRect mark in ReadableChart.marks) {
      if (_inside(mark, x, y)) {
        out[0] = out[1] = out[2] = ink;
        return;
      }
    }
    if (_stripBit(bits, x, y)) {
      out[0] = out[1] = out[2] = ink;
      return;
    }
    if (upsideDownBits != null) {
      final double ux = ReadableChart.pageWidth - x;
      final double uy = ReadableChart.pageHeight - y;
      if (_inside(ReadableChart.strip, ux, uy)) {
        if (_stripBit(upsideDownBits, ux, uy)) out[0] = out[1] = out[2] = ink;
        return;
      }
    }
    if (_inside(ReadableChart.header, x, y)) {
      // Set name, "Swatch chart" and the page number.
      final LayoutRect h = ReadableChart.header;
      if ((y > h.top + 30 && y < h.top + 90 && x < h.left + 900) ||
          (y > h.top + 120 && y < h.top + 160 && x < h.left + 500) ||
          (y > h.top + 120 && y < h.top + 160 && x > h.right - 400)) {
        _shade(out, 0.08);
      }
      return;
    }
    if (_inside(ReadableChart.footerText, x, y)) {
      final LayoutRect f = ReadableChart.footerText;
      if (y > f.top + 20 && y < f.top + 40 && x < f.left + 700) {
        _shade(out, 0.3);
      }
      return;
    }
    const grid = ReadableChart.grid;
    final double pitchX = grid.cellWidth + grid.columnGap;
    final double pitchY = grid.rowHeight + grid.rowGap;
    final double gx = x - grid.margin, gy = y - grid.gridTop;
    if (gx < 0 || gy < 0) return;
    final int column = (gx / pitchX).floor(), row = (gy / pitchY).floor();
    if (column >= grid.columns || row >= grid.rows) return;
    if (gx - column * pitchX >= grid.cellWidth) return;
    if (gy - row * pitchY >= grid.rowHeight) return;
    final int i = row * grid.columns + column;
    if (i >= boxCount) return;
    final slot = ReadableChart.slots[i];
    if (_inside(slot.label, x, y)) {
      final LayoutRect l = slot.label;
      if ((y > l.top + 20 && y < l.top + 52 && x < l.left + 160) ||
          (y > l.top + 62 && y < l.top + 86 && x < l.left + 330)) {
        _shade(out, 0.08);
      }
    } else if (_inside(slot.box, x, y)) {
      _paintBox(i, slot.box, x, y, out);
    }
  }

  void _paintBox(
    int index,
    LayoutRect box,
    double x,
    double y,
    Float64List out,
  ) {
    switch (boxes[index]) {
      case SolidPaint(:final String hex):
        _ink(out, hex);
      case HalfPaint(:final String hex):
        if (x < box.left + box.width / 2) _ink(out, hex);
      case SmudgePaint():
        final LayoutRect zone = ReadableChart.sampleZone(box);
        if (x < zone.left + 2 * zone.width / 16) _shade(out, 0.62);
      case null:
        break;
    }
    const double outline = 3;
    if (x < box.left + outline ||
        x > box.right - outline ||
        y < box.top + outline ||
        y > box.bottom - outline) {
      _shade(out, 0.35);
    }
  }

  static void _ink(Float64List out, String hex) {
    final RgbColor rgb = hexToRgb(hex);
    out[0] *= linearizeSrgbChannel(rgb.r / 255);
    out[1] *= linearizeSrgbChannel(rgb.g / 255);
    out[2] *= linearizeSrgbChannel(rgb.b / 255);
  }

  static void _shade(Float64List out, double factor) {
    out[0] *= factor;
    out[1] *= factor;
    out[2] *= factor;
  }

  static bool _stripBit(List<bool>? bits, double x, double y) {
    if (bits == null || !_inside(ReadableChart.strip, x, y)) return false;
    const double pitch = ReadableChart.stripCell + ReadableChart.stripGap;
    final double lx = x - ReadableChart.strip.left;
    final double ly = y - ReadableChart.strip.top;
    final int column = (lx / pitch).floor();
    final int row = (ly / pitch).floor();
    if (lx - column * pitch >= ReadableChart.stripCell ||
        ly - row * pitch >= ReadableChart.stripCell ||
        column >= ReadableChart.stripColumns ||
        row > 1) {
      return false;
    }
    return bits[row * ReadableChart.stripColumns + column];
  }

  static bool _inside(LayoutRect r, double x, double y) =>
      x >= r.left && x < r.right && y >= r.top && y < r.bottom;
}

/// Light falling on the chart point ([x], [y]), per channel, into [out].
typedef ChartLight = void Function(double x, double y, Float64List out);

/// Where the page sits in a photo of [width] x [height]: the photo
/// positions of the page corners (chart (0, 0), (2480, 0), (2480, 3508),
/// (0, 3508)), in the page's own clockwise order.
///
/// The page is turned by [degrees] around the photo centre and scaled so it
/// fills [fill] of the photo; [tilt] narrows its top edge (perspective).
PageQuad placePage({
  required int width,
  required int height,
  double degrees = 0,
  double fill = 0.9,
  double tilt = 0,
  double offsetX = 0,
  double offsetY = 0,
}) {
  const double w = ReadableChart.pageWidth, h = ReadableChart.pageHeight;
  final List<math.Point<double>> local = <math.Point<double>>[
    math.Point<double>(-w / 2 * (1 - tilt), -h / 2),
    math.Point<double>(w / 2 * (1 - tilt), -h / 2),
    const math.Point<double>(w / 2, h / 2),
    const math.Point<double>(-w / 2, h / 2),
  ];
  final double a = degrees * math.pi / 180;
  final double c = math.cos(a), s = math.sin(a);
  final List<math.Point<double>> turned = <math.Point<double>>[
    for (final p in local)
      math.Point<double>(p.x * c - p.y * s, p.x * s + p.y * c),
  ];
  double minX = double.infinity, maxX = -double.infinity;
  double minY = double.infinity, maxY = -double.infinity;
  for (final p in turned) {
    minX = math.min(minX, p.x);
    maxX = math.max(maxX, p.x);
    minY = math.min(minY, p.y);
    maxY = math.max(maxY, p.y);
  }
  final double scale =
      fill *
      math.min((width - 1) / (maxX - minX), (height - 1) / (maxY - minY));
  return <math.Point<double>>[
    for (final p in turned)
      math.Point<double>(
        (width - 1) / 2 + offsetX + p.x * scale,
        (height - 1) / 2 + offsetY + p.y * scale,
      ),
  ];
}

/// Photo position of the chart point ([x], [y]) on a page placed at
/// [pageCorners].
math.Point<double> chartPointInPhoto(PageQuad pageCorners, double x, double y) {
  final Float64List m = pageHomography(pageCorners, inverse: true);
  final double u = x / ReadableChart.pageWidth;
  final double v = y / ReadableChart.pageHeight;
  final double w = m[6] * u + m[7] * v + m[8];
  return math.Point<double>(
    (m[0] * u + m[1] * v + m[2]) / w,
    (m[3] * u + m[4] * v + m[5]) / w,
  );
}

/// The mark centres in the photo, in the page's order (top left first).
PageQuad marksInPhoto(PageQuad pageCorners) => <math.Point<double>>[
  for (final ChartPoint c in ReadableChart.markCentres)
    chartPointInPhoto(pageCorners, c.x, c.y),
];

/// [quad] reordered as a person sees it: clockwise from the corner nearest
/// the top left of the screen.
PageQuad screenOrder(PageQuad quad) {
  double cx = 0, cy = 0;
  for (final p in quad) {
    cx += p.x / 4;
    cy += p.y / 4;
  }
  final List<math.Point<double>> sorted = List<math.Point<double>>.of(quad)
    ..sort(
      (a, b) => math
          .atan2(a.y - cy, a.x - cx)
          .compareTo(math.atan2(b.y - cy, b.x - cx)),
    );
  int first = 0;
  for (int i = 1; i < 4; i++) {
    if (sorted[i].x + sorted[i].y < sorted[first].x + sorted[first].y) {
      first = i;
    }
  }
  return <math.Point<double>>[
    for (int i = 0; i < 4; i++) sorted[(first + i) % 4],
  ];
}

/// Takes photos of a [SyntheticPage].
final class SyntheticCamera {
  SyntheticCamera({
    required this.width,
    required this.height,
    required this.pageCorners,
    this.light,
    this.level = 0.8,
    this.cast = const <double>[1, 1, 1],
    this.vignetting = 0,
    this.noise = 0,
    this.blurRadius = 0,
    this.seed = 7,
    this.background = const <double>[0.04, 0.035, 0.03],
    this.checker = 0,
  });

  final int width, height;
  final PageQuad pageCorners;

  /// Extra light in chart space (shadows); multiplies [level] and [cast].
  final ChartLight? light;
  final double level;
  final List<double> cast;

  /// Light lost at the photo's corners (0 = none).
  final double vignetting;

  /// Standard deviation of the sensor noise, in sRGB steps.
  final double noise;
  final int blurRadius;
  final int seed;
  final List<double> background;

  /// Side of a dark and light checkerboard behind the page (0: plain).
  final int checker;

  static final Uint8List _encode = Uint8List.fromList(<int>[
    for (int i = 0; i <= 4095; i++)
      (encodeSrgbChannel(i / 4095) * 255).round().clamp(0, 255),
  ]);

  int _byte(double linear, math.Random random) {
    final int value = _encode[(linear.clamp(0.0, 1.0) * 4095).round()];
    if (noise <= 0) return value;
    final double u1 = 1 - random.nextDouble(), u2 = random.nextDouble();
    final double g = math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
    return (value + noise * g).round().clamp(0, 255);
  }

  PagePixels shoot(SyntheticPage page) {
    final Float64List toPage = pageHomography(pageCorners);
    final Uint8List rgba = Uint8List(width * height * 4);
    final Float64List reflect = Float64List(3);
    final Float64List extra = Float64List(3);
    final math.Random random = math.Random(seed);
    final double cx = (width - 1) / 2, cy = (height - 1) / 2;
    final double corner = cx * cx + cy * cy;
    for (int py = 0, i = 0; py < height; py++) {
      for (int px = 0; px < width; px++, i += 4) {
        final double w = toPage[6] * px + toPage[7] * py + toPage[8];
        final double u = (toPage[0] * px + toPage[1] * py + toPage[2]) / w;
        final double v = (toPage[3] * px + toPage[4] * py + toPage[5]) / w;
        double lr, lg, lb;
        if (u >= 0 && u <= 1 && v >= 0 && v <= 1) {
          final double x = u * ReadableChart.pageWidth;
          final double y = v * ReadableChart.pageHeight;
          page.reflectance(x, y, reflect);
          lr = reflect[0];
          lg = reflect[1];
          lb = reflect[2];
          if (light != null) {
            light!(x, y, extra);
            lr *= extra[0];
            lg *= extra[1];
            lb *= extra[2];
          }
        } else {
          lr = background[0];
          lg = background[1];
          lb = background[2];
          if (checker > 0 && (px ~/ checker + py ~/ checker).isOdd) {
            lr = lg = lb = 0.5;
          }
        }
        double gain = level;
        if (vignetting != 0) {
          final double d =
              ((px - cx) * (px - cx) + (py - cy) * (py - cy)) / corner;
          gain *= 1 - vignetting * d;
        }
        rgba[i] = _byte(lr * gain * cast[0], random);
        rgba[i + 1] = _byte(lg * gain * cast[1], random);
        rgba[i + 2] = _byte(lb * gain * cast[2], random);
        rgba[i + 3] = 255;
      }
    }
    if (blurRadius > 0) _boxBlur(rgba, width, height, blurRadius);
    return (rgba: rgba, width: width, height: height);
  }
}

void _boxBlur(Uint8List rgba, int width, int height, int radius) {
  final Uint8List copy = Uint8List.fromList(rgba);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      for (int k = 0; k < 3; k++) {
        int sum = 0, n = 0;
        for (int d = -radius; d <= radius; d++) {
          final int xx = (x + d).clamp(0, width - 1);
          sum += copy[(y * width + xx) * 4 + k];
          n++;
        }
        rgba[(y * width + x) * 4 + k] = (sum / n).round();
      }
    }
  }
  copy.setAll(0, rgba);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      for (int k = 0; k < 3; k++) {
        int sum = 0, n = 0;
        for (int d = -radius; d <= radius; d++) {
          final int yy = (y + d).clamp(0, height - 1);
          sum += copy[(yy * width + x) * 4 + k];
          n++;
        }
        rgba[(y * width + x) * 4 + k] = (sum / n).round();
      }
    }
  }
}
