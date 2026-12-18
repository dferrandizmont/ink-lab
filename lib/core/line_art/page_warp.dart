import 'dart:math' as math;
import 'dart:typed_data';

/// Corners in clockwise order, starting at the top left. Pixel coordinates
/// refer to pixel centers, so the last column is at width - 1.
typedef PageQuad = List<math.Point<double>>;

typedef PagePixels = ({Uint8List rgba, int width, int height});

const pageTryMaxSide = 1600;

bool isConvexPageQuad(PageQuad corners) {
  if (corners.length != 4) return false;
  for (var i = 0; i < 4; i++) {
    final a = corners[i];
    final b = corners[(i + 1) % 4];
    final c = corners[(i + 2) % 4];
    final cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
    if (!cross.isFinite || cross <= 0) return false;
  }
  return true;
}

/// Source pixel of [point], normalised (0–1) to the photo shown turned by
/// [quarterTurns] clockwise quarter turns; the photo is [width] x [height]
/// before turning. The crop handles and taps on a turned photo go through
/// this to reach the decoded pixels.
math.Point<double> turnedToSource(
  math.Point<double> point,
  int quarterTurns,
  int width,
  int height,
) {
  final double w = (width - 1).toDouble();
  final double h = (height - 1).toDouble();
  return switch (quarterTurns % 4) {
    1 => math.Point<double>(point.y * w, (1 - point.x) * h),
    2 => math.Point<double>((1 - point.x) * w, (1 - point.y) * h),
    3 => math.Point<double>((1 - point.y) * w, point.x * h),
    _ => math.Point<double>(point.x * w, point.y * h),
  };
}

/// Inverse of [turnedToSource]: the source pixel [point] normalised to the
/// photo turned by [quarterTurns].
math.Point<double> sourceToTurned(
  math.Point<double> point,
  int quarterTurns,
  int width,
  int height,
) {
  final double x = point.x / math.max(1, width - 1);
  final double y = point.y / math.max(1, height - 1);
  return switch (quarterTurns % 4) {
    1 => math.Point<double>(1 - y, x),
    2 => math.Point<double>(1 - x, 1 - y),
    3 => math.Point<double>(y, 1 - x),
    _ => math.Point<double>(x, y),
  };
}

/// The crop's [corners] (TL, TR, BR, BL, normalised to the photo turned by
/// [quarterTurns]) in source pixels of the [width] x [height] photo. A turn
/// preserves the clockwise order, so a convex crop stays a convex quad.
PageQuad cropToSourceQuad(
  List<math.Point<double>> corners,
  int quarterTurns,
  int width,
  int height,
) => <math.Point<double>>[
  for (final math.Point<double> p in corners)
    turnedToSource(p, quarterTurns, width, height),
];

({int width, int height}) pageWarpSize(
  PageQuad corners, {
  int maxSide = pageTryMaxSide,
}) => _warpSize(_warpCorners(corners), maxSide);

({int width, int height}) _warpSize(PageQuad corners, int maxSide) {
  if (maxSide < 1) throw ArgumentError.value(maxSide, 'maxSide');
  final width =
      (corners[0].distanceTo(corners[1]) + corners[3].distanceTo(corners[2])) /
          2 +
      1;
  final height =
      (corners[0].distanceTo(corners[3]) + corners[1].distanceTo(corners[2])) /
          2 +
      1;
  final limit = math.min(maxSide, pageTryMaxSide);
  final scale = math.min(1.0, limit / math.max(width, height));
  return (
    width: (width * scale + 1e-9).floor().clamp(1, limit),
    height: (height * scale + 1e-9).floor().clamp(1, limit),
  );
}

PageQuad _warpCorners(PageQuad corners) {
  if (isConvexPageQuad(corners)) return corners;
  if (corners.length != 4 ||
      corners.any((point) => !point.x.isFinite || !point.y.isFinite)) {
    throw ArgumentError('Expected a convex or collinear quad.');
  }
  final origin = corners.first;
  final direction =
      corners.firstWhere((point) => point != origin, orElse: () => origin) -
      origin;
  var left = origin.x, right = origin.x, top = origin.y, bottom = origin.y;
  for (final point in corners.skip(1)) {
    final delta = point - origin;
    if ((direction.x * delta.y - direction.y * delta.x).abs() > 1e-8) {
      throw ArgumentError('Expected a convex or collinear quad.');
    }
    left = math.min(left, point.x);
    right = math.max(right, point.x);
    top = math.min(top, point.y);
    bottom = math.max(bottom, point.y);
  }
  final start = math.Point(left, top);
  final end = math.Point(right, bottom);
  if (left != right && top != bottom) {
    return [start, math.Point(right, top), end, math.Point(left, bottom)];
  }

  // A single row or column can map to either output axis after a quarter turn.
  final across = corners[1] + corners[2] - corners[0] - corners[3];
  final down = corners[2] + corners[3] - corners[0] - corners[1];
  final u = left == right ? across.y : across.x;
  final v = left == right ? down.y : down.x;
  final horizontal = u.abs() > v.abs();
  final forward = (horizontal ? u : v) >= 0;
  final a = forward ? start : end;
  final b = forward ? end : start;
  return horizontal ? [a, b, b, a] : [a, a, b, b];
}

/// Row-major 3×3 homography mapping [corners] to a unit rectangle.
/// With [inverse], it maps the unit rectangle back to the source for sampling.
Float64List pageHomography(PageQuad corners, {bool inverse = false}) {
  if (!isConvexPageQuad(corners)) {
    throw ArgumentError('Expected a convex quad.');
  }
  final [a, b, c, d] = corners;
  final dx1 = b.x - c.x;
  final dy1 = b.y - c.y;
  final dx2 = d.x - c.x;
  final dy2 = d.y - c.y;
  final sx = a.x - b.x + c.x - d.x;
  final sy = a.y - b.y + c.y - d.y;
  final denominator = dx1 * dy2 - dx2 * dy1;
  final g = (sx * dy2 - dx2 * sy) / denominator;
  final h = (dx1 * sy - sx * dy1) / denominator;
  final outputToSource = Float64List.fromList([
    b.x - a.x + g * b.x,
    d.x - a.x + h * d.x,
    a.x,
    b.y - a.y + g * b.y,
    d.y - a.y + h * d.y,
    a.y,
    g,
    h,
    1,
  ]);
  if (inverse) return outputToSource;
  final [p, q, r, s, t, u, v, w, _] = outputToSource;
  final adjugate = [
    t - u * w,
    r * w - q,
    q * u - r * t,
    u * v - s,
    p - r * v,
    r * s - p * u,
    s * w - t * v,
    q * v - p * w,
    p * t - q * s,
  ];
  final det = p * adjugate[0] + q * adjugate[3] + r * adjugate[6];
  return Float64List.fromList([for (final entry in adjugate) entry / det]);
}

/// Straightens a quadrilateral using bilinear RGBA sampling. Pixels whose
/// projected centers are outside the source are opaque white. Collinear
/// corners fall back to their axis-aligned bounds.
PagePixels warpPageQuad(
  Uint8List rgba,
  int width,
  int height,
  PageQuad corners, {
  int maxSide = pageTryMaxSide,
}) {
  if (width <= 0 || height <= 0 || rgba.length != width * height * 4) {
    throw ArgumentError('Invalid source RGBA dimensions.');
  }
  final crop = _warpCorners(corners);
  final out = _warpSize(crop, maxSide);
  final m = identical(crop, corners)
      ? pageHomography(crop, inverse: true)
      : _axisAlignedTransform(crop);
  final result = Uint8List(out.width * out.height * 4);
  for (var y = 0, i = 0; y < out.height; y++) {
    final v = out.height == 1 ? .5 : y / (out.height - 1);
    final rowX = m[1] * v + m[2];
    final rowY = m[4] * v + m[5];
    final rowW = m[7] * v + 1;
    for (var x = 0; x < out.width; x++, i += 4) {
      final u = out.width == 1 ? .5 : x / (out.width - 1);
      final w = m[6] * u + rowW;
      final sx = (m[0] * u + rowX) / w;
      final sy = (m[3] * u + rowY) / w;
      if (sx < -1e-8 ||
          sy < -1e-8 ||
          sx > width - 1 + 1e-8 ||
          sy > height - 1 + 1e-8) {
        result.fillRange(i, i + 4, 255);
        continue;
      }
      final px = sx.clamp(0.0, width - 1.0);
      final py = sy.clamp(0.0, height - 1.0);
      final left = px.floor();
      final top = py.floor();
      final right = math.min(left + 1, width - 1);
      final bottom = math.min(top + 1, height - 1);
      final fx = px - left;
      final fy = py - top;
      final tl = (top * width + left) * 4;
      final tr = (top * width + right) * 4;
      final bl = (bottom * width + left) * 4;
      final br = (bottom * width + right) * 4;
      for (var channel = 0; channel < 4; channel++) {
        final a = rgba[tl + channel] * (1 - fx) + rgba[tr + channel] * fx;
        final b = rgba[bl + channel] * (1 - fx) + rgba[br + channel] * fx;
        result[i + channel] = (a * (1 - fy) + b * fy).round();
      }
    }
  }
  return (rgba: result, width: out.width, height: out.height);
}

Float64List _axisAlignedTransform(PageQuad corners) {
  final start = corners[0];
  final across = corners[1] - start;
  final down = corners[3] - start;
  return Float64List.fromList([
    across.x,
    down.x,
    start.x,
    across.y,
    down.y,
    start.y,
    0,
    0,
    1,
  ]);
}
