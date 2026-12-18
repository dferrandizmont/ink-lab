import 'dart:math' as math;
import 'dart:typed_data';

import '../color_utils.dart';
import '../line_art/page_warp.dart';
import 'readable_chart_layout.dart';

/// A decoded photo (RGBA, sRGB) read as linear RGB.
///
/// Pixel coordinates refer to pixel centres, as in `page_warp.dart`: the
/// last column is at `width - 1`. The photo is never warped; only the points
/// the reader needs are sampled, bilinearly, in linear light.
final class LinearPhoto {
  LinearPhoto(PagePixels pixels)
    : rgba = pixels.rgba,
      width = pixels.width,
      height = pixels.height {
    if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
      throw ArgumentError('Invalid source RGBA dimensions.');
    }
  }

  final Uint8List rgba;
  final int width, height;

  /// The longer side, in pixels.
  int get longSide => math.max(width, height);

  static final Float64List _linear = Float64List.fromList(<double>[
    for (int i = 0; i < 256; i++) linearizeSrgbChannel(i / 255),
  ]);

  /// Linear value of the sRGB byte [value].
  static double linearOf(int value) => _linear[value];

  /// Whether ([x], [y]) can be sampled.
  bool contains(double x, double y) =>
      x >= 0 && y >= 0 && x <= width - 1 && y <= height - 1;

  /// Writes the linear red, green and blue at ([x], [y]) into [out] from
  /// [offset]. The point must be [contains]ed.
  void sampleInto(double x, double y, List<double> out, [int offset = 0]) {
    final int x0 = math.min(x.floor(), width - 1);
    final int y0 = math.min(y.floor(), height - 1);
    final int x1 = math.min(x0 + 1, width - 1);
    final int y1 = math.min(y0 + 1, height - 1);
    final double fx = x - x0, fy = y - y0;
    final double w00 = (1 - fx) * (1 - fy), w10 = fx * (1 - fy);
    final double w01 = (1 - fx) * fy, w11 = fx * fy;
    final int a = (y0 * width + x0) * 4, b = (y0 * width + x1) * 4;
    final int c = (y1 * width + x0) * 4, d = (y1 * width + x1) * 4;
    for (int k = 0; k < 3; k++) {
      out[offset + k] =
          w00 * _linear[rgba[a + k]] +
          w10 * _linear[rgba[b + k]] +
          w01 * _linear[rgba[c + k]] +
          w11 * _linear[rgba[d + k]];
    }
  }

  /// Linear luminance Y at ([x], [y]), which must be [contains]ed.
  double luminanceAt(double x, double y) {
    sampleInto(x, y, _scratch);
    return linearLuminance(_scratch[0], _scratch[1], _scratch[2]);
  }

  final Float64List _scratch = Float64List(3);
}

/// Relative luminance of linear sRGB.
double linearLuminance(double r, double g, double b) =>
    0.2126 * r + 0.7152 * g + 0.0722 * b;

/// [quad] read from corner [quarterTurns] on: the same corners, so the same
/// convex quad, with another corner taken as the page's top left.
PageQuad turnQuad(PageQuad quad, int quarterTurns) => <math.Point<double>>[
  for (int i = 0; i < 4; i++) quad[(i + quarterTurns) % 4],
];

/// Maps chart pixels to photo pixels and back (spec §7.3).
///
/// [corners] are the four mark centres in source pixels of the decoded photo,
/// clockwise from the page's top left: the corners of the reference
/// rectangle R. Chart (x, y) → u = (x − 132) / 2216, v = (y − 132) / 3244 →
/// `pageHomography(corners, inverse: true)` → photo.
final class ChartMapping {
  ChartMapping(PageQuad corners)
    : corners = List<math.Point<double>>.unmodifiable(corners),
      _toPhoto = pageHomography(corners, inverse: true),
      _toUnit = pageHomography(corners);

  final PageQuad corners;
  final Float64List _toPhoto, _toUnit;

  /// The same corners with another one as the page's top left.
  ChartMapping turned(int quarterTurns) =>
      ChartMapping(turnQuad(corners, quarterTurns));

  /// Photo pixel of the chart point ([x], [y]).
  math.Point<double> chartToPhoto(double x, double y) {
    final double u = (x - ReadableChart.refLeft) / ReadableChart.refWidth;
    final double v = (y - ReadableChart.refTop) / ReadableChart.refHeight;
    final Float64List m = _toPhoto;
    final double w = m[6] * u + m[7] * v + m[8];
    return math.Point<double>(
      (m[0] * u + m[1] * v + m[2]) / w,
      (m[3] * u + m[4] * v + m[5]) / w,
    );
  }

  /// Chart point of the photo pixel ([x], [y]).
  math.Point<double> photoToChart(double x, double y) {
    final Float64List m = _toUnit;
    final double w = m[6] * x + m[7] * y + m[8];
    final double u = (m[0] * x + m[1] * y + m[2]) / w;
    final double v = (m[3] * x + m[4] * y + m[5]) / w;
    return math.Point<double>(
      ReadableChart.refLeft + u * ReadableChart.refWidth,
      ReadableChart.refTop + v * ReadableChart.refHeight,
    );
  }

  /// Area in photo pixels of the chart rectangle with these corners.
  double photoArea(double left, double top, double right, double bottom) {
    final List<math.Point<double>> p = <math.Point<double>>[
      chartToPhoto(left, top),
      chartToPhoto(right, top),
      chartToPhoto(right, bottom),
      chartToPhoto(left, bottom),
    ];
    double twice = 0;
    for (int i = 0; i < 4; i++) {
      final math.Point<double> a = p[i], b = p[(i + 1) % 4];
      twice += a.x * b.y - b.x * a.y;
    }
    return twice.abs() / 2;
  }

  /// Mean linear RGB of 3 x 3 points around the chart point ([x], [y]),
  /// [step] chart pixels apart, written into [out]. False, leaving [out]
  /// undefined, when a point falls outside [photo].
  bool average3x3(
    LinearPhoto photo,
    double x,
    double y,
    double step,
    List<double> out,
  ) {
    double r = 0, g = 0, b = 0;
    for (int j = -1; j <= 1; j++) {
      for (int i = -1; i <= 1; i++) {
        final math.Point<double> p = chartToPhoto(x + i * step, y + j * step);
        if (!photo.contains(p.x, p.y)) return false;
        photo.sampleInto(p.x, p.y, _scratch);
        r += _scratch[0];
        g += _scratch[1];
        b += _scratch[2];
      }
    }
    out[0] = r / 9;
    out[1] = g / 9;
    out[2] = b / 9;
    return true;
  }

  final Float64List _scratch = Float64List(3);
}
