import 'dart:math' as math;
import 'dart:typed_data';

import '../line_art/page_quad.dart';
import '../line_art/page_warp.dart';
import '../line_art/paper_color.dart' show rgbLuma;
import 'chart_photo.dart';
import 'readable_chart_layout.dart';

/// Search radius around each handle, as a fraction of the photo's long side.
const double markWindowFraction = 0.05;

/// A mark's pixels must fill at least this much of its minimum-area
/// rectangle (a filled square ≈ 1, a disc 0.785).
const double markMinFill = 0.85;

/// Shorter over longer side of the rectangle (0.8–1.25 as an aspect).
const double markMinAspect = 0.8;

/// Every hull vertex lies within `max(markCornerFitMin px,
/// markCornerFitFraction × side)` of the rectangle's boundary.
const double markCornerFitMin = 1.5, markCornerFitFraction = 0.06;

/// Area of a candidate against the mark area expected from the handles.
const double markMinAreaRatio = 0.4, markMaxAreaRatio = 2.5;

/// Smallest mark side, in photo pixels; smaller is "Too far away".
const double markMinSide = 24;

/// The snapped marks' areas may differ by this factor at most…
const double markMaxAreaSpread = 2.5;

/// …and opposite sides of their quad by this one.
const double markMaxOppositeSideRatio = 2;

/// Inset of the start handles inside a quad that follows the paper.
const double markPaperInset = 0.05;

/// Inset inside a quad that fits the ink (the marks are the outermost ink).
const double markInkInset = 0.01;

/// Inset inside the photo when no page was found.
const double markNoPageInset = 0.10;

/// Where the four corner handles start (spec §7.4): inside the suggested
/// paper quad by 5 % (paper evidence) or 1 % (ink), or 10 % inside the photo
/// when there is no suggestion. Clockwise from the top left.
PageQuad chartStartQuad(PageQuadSuggestion? suggestion, int width, int height) {
  final PageQuad? quad = suggestion?.quad;
  if (suggestion == null || quad == null || !isConvexPageQuad(quad)) {
    final double l = markNoPageInset * (width - 1);
    final double t = markNoPageInset * (height - 1);
    final double r = (1 - markNoPageInset) * (width - 1);
    final double b = (1 - markNoPageInset) * (height - 1);
    return <math.Point<double>>[
      math.Point<double>(l, t),
      math.Point<double>(r, t),
      math.Point<double>(r, b),
      math.Point<double>(l, b),
    ];
  }
  final double f = suggestion.evidence == PageQuadEvidence.ink
      ? markInkInset
      : markPaperInset;
  return _insideQuad(quad, f, f);
}

/// Four handles at fractions [fx] across and [fy] down inside [quad],
/// clockwise from its first corner.
PageQuad _insideQuad(PageQuad quad, double fx, double fy) {
  final Float64List m = pageHomography(quad, inverse: true);
  math.Point<double> at(double u, double v) {
    final double w = m[6] * u + m[7] * v + m[8];
    return math.Point<double>(
      (m[0] * u + m[1] * v + m[2]) / w,
      (m[3] * u + m[4] * v + m[5]) / w,
    );
  }

  return <math.Point<double>>[
    at(fx, fy),
    at(1 - fx, fy),
    at(1 - fx, 1 - fy),
    at(fx, 1 - fy),
  ];
}

/// Where the corner handles start and whether they sit on the marks.
typedef ChartStart = ({PageQuad quad, bool snapped, bool tooFarAway});

/// Where the handles start on [photo] (spec §7.4): [chartStartQuad] from the
/// suggested page, snapped to the registration marks when they are found.
ChartStart findChartStart(PagePixels photo) {
  final PageQuadSuggestion? suggestion = suggestPageQuad(
    photo.rgba,
    photo.width,
    photo.height,
  );
  final PageQuad start = chartStartQuad(suggestion, photo.width, photo.height);
  bool tooFar = false;
  for (final PageQuad candidate in chartStartCandidates(
    suggestion,
    photo.width,
    photo.height,
  )) {
    final MarkSnap snap = snapToMarks(photo, candidate);
    tooFar = tooFar || snap.tooFarAway;
    if (snap.quad != null) {
      return (quad: snap.quad!, snapped: true, tooFarAway: false);
    }
  }
  return (quad: start, snapped: false, tooFarAway: tooFar);
}

/// The handles [findChartStart] tries, in order: [chartStartQuad] first.
///
/// The page finder's evidence can be wrong: a mostly blank page (the last
/// page of a chart, with a few boxes) gives it little ink, and it may report
/// a quad around the paper as fitting the ink, whose 1 % inset is then too
/// far from the marks (QA 1.8.0 F2). So the suggested quad is also tried as
/// the paper, with the handles where the marks sit on a page that fills it,
/// upright or on its side, and with the other inset. Last, since a page that
/// fills the photo has its marks close to the photo's edge, quads nearer the
/// photo's edge.
List<PageQuad> chartStartCandidates(
  PageQuadSuggestion? suggestion,
  int width,
  int height,
) {
  final PageQuad? quad = suggestion?.quad;
  const double across = ReadableChart.markInset / ReadableChart.pageWidth;
  const double down = ReadableChart.markInset / ReadableChart.pageHeight;
  return <PageQuad>[
    chartStartQuad(suggestion, width, height),
    if (suggestion != null && quad != null && isConvexPageQuad(quad)) ...[
      _insideQuad(quad, across, down),
      _insideQuad(quad, down, across),
      if (suggestion.evidence != PageQuadEvidence.ink)
        _insideQuad(quad, markInkInset, markInkInset),
    ],
    for (final double inset in const <double>[0.04, 0.07, 0.10, 0.13])
      _photoInset(width, height, inset),
  ];
}

/// Four handles [inset] of the photo inside its edges.
PageQuad _photoInset(int width, int height, double inset) {
  final double l = inset * (width - 1), t = inset * (height - 1);
  final double r = (1 - inset) * (width - 1);
  final double b = (1 - inset) * (height - 1);
  return <math.Point<double>>[
    math.Point<double>(l, t),
    math.Point<double>(r, t),
    math.Point<double>(r, b),
    math.Point<double>(l, b),
  ];
}

/// The outcome of snapping the handles to the registration marks.
final class MarkSnap {
  const MarkSnap({this.quad, this.tooFarAway = false});

  /// The four mark centres, clockwise in the handles' order, or `null` when
  /// snapping was discarded and the handles stay where they are.
  final PageQuad? quad;

  /// Some handle only found marks smaller than [markMinSide]: the photo was
  /// taken too far away.
  final bool tooFarAway;

  bool get snapped => quad != null;
}

/// Moves each handle to the centre of the registration mark next to it.
///
/// Around each handle (a window of [markWindowFraction] of the long side),
/// dark pixels (below half the local paper, the 90th percentile of luma)
/// form 4-connected components. A component is a mark when it fills its
/// minimum-area rectangle (rotating calipers over its convex hull), is
/// square, has sharp corners, has the area the handles predict and a side
/// of at least [markMinSide]. The nearest one wins. The four together must
/// be distinct, convex and alike, or nothing snaps.
MarkSnap snapToMarks(PagePixels photo, PageQuad handles) {
  if (photo.width <= 0 ||
      photo.height <= 0 ||
      photo.rgba.length < photo.width * photo.height * 4) {
    throw ArgumentError('Invalid source RGBA dimensions.');
  }
  if (!isConvexPageQuad(handles)) return const MarkSnap();
  final ChartMapping mapping = ChartMapping(handles);
  final double radius =
      markWindowFraction * math.max(photo.width, photo.height);
  final List<_Mark> marks = <_Mark>[];
  bool tooFar = false;
  for (int i = 0; i < 4; i++) {
    final _ChartRect rect = _markRect(i);
    final double expected = mapping.photoArea(
      rect.left,
      rect.top,
      rect.right,
      rect.bottom,
    );
    final _Search search = _search(photo, handles[i], radius, expected);
    tooFar = tooFar || search.sawSmall;
    final _Mark? mark = search.mark;
    if (mark == null) return MarkSnap(tooFarAway: tooFar);
    marks.add(mark);
  }
  final PageQuad centres = <math.Point<double>>[
    for (final _Mark m in marks) m.centre,
  ];
  final double minSide = marks.map((m) => m.side).reduce(math.min);
  for (int a = 0; a < 4; a++) {
    for (int b = a + 1; b < 4; b++) {
      if (centres[a].distanceTo(centres[b]) < 2 * minSide) {
        return const MarkSnap();
      }
    }
  }
  if (!isConvexPageQuad(centres)) return const MarkSnap();
  final List<double> areas = <double>[for (final m in marks) m.area];
  if (areas.reduce(math.max) > markMaxAreaSpread * areas.reduce(math.min)) {
    return const MarkSnap();
  }
  double side(int i) => centres[i].distanceTo(centres[(i + 1) % 4]);
  bool alike(double a, double b) =>
      math.max(a, b) <= markMaxOppositeSideRatio * math.min(a, b);
  if (!alike(side(0), side(2)) || !alike(side(1), side(3))) {
    return const MarkSnap();
  }
  return MarkSnap(quad: List<math.Point<double>>.unmodifiable(centres));
}

/// A rectangle in chart pixels, for the expected mark area.
typedef _ChartRect = ({double left, double top, double right, double bottom});

_ChartRect _markRect(int i) {
  final ChartPoint c = ReadableChart.markCentres[i];
  const double h = ReadableChart.markSide / 2;
  return (left: c.x - h, top: c.y - h, right: c.x + h, bottom: c.y + h);
}

final class _Mark {
  _Mark(this.centre, this.area, this.side);

  final math.Point<double> centre;
  final double area, side;
}

typedef _Search = ({_Mark? mark, bool sawSmall});

_Search _search(
  PagePixels photo,
  math.Point<double> handle,
  double radius,
  double expected,
) {
  final int width = photo.width, height = photo.height;
  final int x0 = math.max(0, (handle.x - radius).floor());
  final int y0 = math.max(0, (handle.y - radius).floor());
  final int x1 = math.min(width - 1, (handle.x + radius).ceil());
  final int y1 = math.min(height - 1, (handle.y + radius).ceil());
  if (x1 - x0 < 4 || y1 - y0 < 4 || !(expected > 0)) {
    return (mark: null, sawSmall: false);
  }
  final int ww = x1 - x0 + 1, wh = y1 - y0 + 1;
  final Uint8List luma = Uint8List(ww * wh);
  final Int32List histogram = Int32List(256);
  final Uint8List rgba = photo.rgba;
  for (int y = 0; y < wh; y++) {
    int p = ((y0 + y) * width + x0) * 4;
    for (int x = 0; x < ww; x++, p += 4) {
      final int l = rgbLuma(rgba[p], rgba[p + 1], rgba[p + 2]);
      luma[y * ww + x] = l;
      histogram[l]++;
    }
  }
  final int target = (0.9 * ww * wh).ceil();
  int paper = 0;
  for (int count = 0; paper < 256; paper++) {
    count += histogram[paper];
    if (count >= target) break;
  }
  if (paper < 32) return (mark: null, sawSmall: false);
  final double threshold = paper / 2;

  final Int32List labels = Int32List(ww * wh);
  final Int32List stack = Int32List(ww * wh);
  final double maxCount = markMaxAreaRatio * expected;
  final double minCount = math.max(
    16,
    markMinFill * markMinAreaRatio * expected,
  );
  _Mark? best;
  double bestDistance = double.infinity;
  bool sawSmall = false;
  int label = 0;
  for (int start = 0; start < ww * wh; start++) {
    if (labels[start] != 0 || luma[start] >= threshold) continue;
    label++;
    int top = 0, count = 0;
    double sumX = 0, sumY = 0;
    int minX = ww, maxX = -1, minY = wh, maxY = -1;
    bool border = false;
    stack[top++] = start;
    labels[start] = label;
    while (top > 0) {
      final int i = stack[--top];
      final int x = i % ww, y = i ~/ ww;
      count++;
      sumX += x;
      sumY += y;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      if (x == 0 || y == 0 || x == ww - 1 || y == wh - 1) border = true;
      if (x > 0) {
        top = _push(i - 1, labels, luma, threshold, label, stack, top);
      }
      if (x < ww - 1) {
        top = _push(i + 1, labels, luma, threshold, label, stack, top);
      }
      if (y > 0) {
        top = _push(i - ww, labels, luma, threshold, label, stack, top);
      }
      if (y < wh - 1) {
        top = _push(i + ww, labels, luma, threshold, label, stack, top);
      }
    }
    // Cheap bounds first, so clutter never reaches the hull: a candidate
    // fills ≥ markMinFill of a rectangle of ≥ markMinAreaRatio × expected,
    // and its bounding box is at most twice that rectangle (at 45°).
    if (border || count < minCount || count > maxCount) continue;
    if ((maxX - minX + 1) * (maxY - minY + 1) > 2 * maxCount + 64) continue;
    final List<double> hull = _hull(labels, label, ww, minX, maxX, minY, maxY);
    final _Rect? rect = _minAreaRect(hull);
    if (rect == null) continue;
    final double area = rect.width * rect.height;
    final double side = math.min(rect.width, rect.height);
    final double long = math.max(rect.width, rect.height);
    if (count < markMinFill * area) continue;
    if (side < markMinAspect * long) continue;
    final double tolerance = math.max(
      markCornerFitMin,
      markCornerFitFraction * math.sqrt(area),
    );
    if (!rect.fits(hull, tolerance)) continue;
    if (area < markMinAreaRatio * expected ||
        area > markMaxAreaRatio * expected) {
      continue;
    }
    if (side < markMinSide) {
      sawSmall = true;
      continue;
    }
    final math.Point<double> centre = math.Point<double>(
      x0 + sumX / count,
      y0 + sumY / count,
    );
    final double distance = centre.distanceTo(handle);
    if (distance < bestDistance) {
      bestDistance = distance;
      best = _Mark(centre, area, side);
    }
  }
  return (mark: best, sawSmall: sawSmall);
}

int _push(
  int i,
  Int32List labels,
  Uint8List luma,
  double threshold,
  int label,
  Int32List stack,
  int top,
) {
  if (labels[i] != 0 || luma[i] >= threshold) return top;
  labels[i] = label;
  stack[top] = i;
  return top + 1;
}

/// Convex hull (counter-clockwise, as x, y pairs) of the pixel squares of
/// component [label]: the outer corners of each row's first and last pixel.
List<double> _hull(
  Int32List labels,
  int label,
  int ww,
  int minX,
  int maxX,
  int minY,
  int maxY,
) {
  final List<math.Point<double>> points = <math.Point<double>>[];
  for (int y = minY; y <= maxY; y++) {
    int first = -1, last = -1;
    for (int x = minX; x <= maxX; x++) {
      if (labels[y * ww + x] == label) {
        if (first < 0) first = x;
        last = x;
      }
    }
    if (first < 0) continue;
    points
      ..add(math.Point<double>(first - 0.5, y - 0.5))
      ..add(math.Point<double>(first - 0.5, y + 0.5))
      ..add(math.Point<double>(last + 0.5, y - 0.5))
      ..add(math.Point<double>(last + 0.5, y + 0.5));
  }
  points.sort((a, b) => a.x != b.x ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
  double cross(
    math.Point<double> o,
    math.Point<double> a,
    math.Point<double> b,
  ) => (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
  final List<math.Point<double>> hull = <math.Point<double>>[];
  for (final math.Point<double> p in points) {
    while (hull.length >= 2 &&
        cross(hull[hull.length - 2], hull.last, p) <= 0) {
      hull.removeLast();
    }
    hull.add(p);
  }
  final int lower = hull.length + 1;
  for (final math.Point<double> p in points.reversed.skip(1)) {
    while (hull.length >= lower &&
        cross(hull[hull.length - 2], hull.last, p) <= 0) {
      hull.removeLast();
    }
    hull.add(p);
  }
  hull.removeLast();
  return <double>[
    for (final math.Point<double> p in hull) ...<double>[p.x, p.y],
  ];
}

final class _Rect {
  _Rect(this.ux, this.uy, this.minA, this.maxA, this.minB, this.maxB);

  final double ux, uy, minA, maxA, minB, maxB;

  double get width => maxA - minA;
  double get height => maxB - minB;

  bool fits(List<double> hull, double tolerance) {
    for (int i = 0; i < hull.length; i += 2) {
      final double a = hull[i] * ux + hull[i + 1] * uy;
      final double b = -hull[i] * uy + hull[i + 1] * ux;
      final double d = math.min(
        math.min(a - minA, maxA - a),
        math.min(b - minB, maxB - b),
      );
      if (d > tolerance) return false;
    }
    return true;
  }
}

/// Minimum-area enclosing rectangle of a convex polygon: one of its sides
/// lies on an edge of the polygon (rotating calipers).
_Rect? _minAreaRect(List<double> hull) {
  final int n = hull.length ~/ 2;
  if (n < 3) return null;
  _Rect? best;
  double bestArea = double.infinity;
  for (int i = 0; i < n; i++) {
    final int j = (i + 1) % n;
    final double ex = hull[2 * j] - hull[2 * i];
    final double ey = hull[2 * j + 1] - hull[2 * i + 1];
    final double length = math.sqrt(ex * ex + ey * ey);
    if (length == 0) continue;
    final double ux = ex / length, uy = ey / length;
    double minA = double.infinity, maxA = -double.infinity;
    double minB = double.infinity, maxB = -double.infinity;
    for (int k = 0; k < n; k++) {
      final double a = hull[2 * k] * ux + hull[2 * k + 1] * uy;
      final double b = -hull[2 * k] * uy + hull[2 * k + 1] * ux;
      minA = math.min(minA, a);
      maxA = math.max(maxA, a);
      minB = math.min(minB, b);
      maxB = math.max(maxB, b);
    }
    final double area = (maxA - minA) * (maxB - minB);
    if (area < bestArea) {
      bestArea = area;
      best = _Rect(ux, uy, minA, maxA, minB, maxB);
    }
  }
  return best;
}

/// Edge widths above this, in pixels of a photo whose long side is 1600,
/// make the photo blurry.
const double markMaxEdgeWidth = 6;

/// Median 10–90 % width of the marks' edges (spec §7.5), in pixels of a
/// photo whose long side is 1600, or `null` when no edge could be measured.
///
/// Each mark is crossed at the middle of each side, from 30 px inside the
/// mark to 22 px into its quiet zone (chart pixels). [mapping] must have the
/// page upright: with another corner as the top left, R's unequal sides
/// stretch the probes along one axis and squeeze them along the other. When
/// the orientation is unknown use [markEdgeWidthAnyTurn].
double? markEdgeWidth(LinearPhoto photo, ChartMapping mapping) {
  const List<(double, double)> directions = <(double, double)>[
    (1, 0),
    (-1, 0),
    (0, 1),
    (0, -1),
  ];
  const double half = ReadableChart.markSide / 2;
  final List<double> widths = <double>[];
  for (final ChartPoint c in ReadableChart.markCentres) {
    for (final (double dx, double dy) in directions) {
      final math.Point<double> from = mapping.chartToPhoto(
        c.x + dx * (half - 30),
        c.y + dy * (half - 30),
      );
      final math.Point<double> to = mapping.chartToPhoto(
        c.x + dx * (half + 22),
        c.y + dy * (half + 22),
      );
      final double? width = _edgeWidth(photo, from, to);
      if (width != null) widths.add(width);
    }
  }
  if (widths.isEmpty) return null;
  widths.sort();
  final int mid = widths.length ~/ 2;
  final double median = widths.length.isOdd
      ? widths[mid]
      : (widths[mid - 1] + widths[mid]) / 2;
  return median * 1600 / photo.longSide;
}

/// [markEdgeWidth] when the page's orientation is not known (its strip
/// could not be read): the wider of the two axis assignments, since only the
/// wrong one can squeeze the probes and under-measure the blur.
double? markEdgeWidthAnyTurn(LinearPhoto photo, ChartMapping mapping) {
  final double? a = markEdgeWidth(photo, mapping);
  final double? b = markEdgeWidth(photo, mapping.turned(1));
  if (a == null) return b;
  if (b == null) return a;
  return math.max(a, b);
}

double? _edgeWidth(
  LinearPhoto photo,
  math.Point<double> from,
  math.Point<double> to,
) {
  if (!photo.contains(from.x, from.y) || !photo.contains(to.x, to.y)) {
    return null;
  }
  final double length = from.distanceTo(to);
  final int n = math.max(16, (length * 4).ceil());
  final Float64List profile = Float64List(n);
  for (int i = 0; i < n; i++) {
    final double t = i / (n - 1);
    profile[i] = photo.luminanceAt(
      from.x + t * (to.x - from.x),
      from.y + t * (to.y - from.y),
    );
  }
  final int quarter = n ~/ 4;
  double lo = 0, hi = 0;
  for (int i = 0; i < quarter; i++) {
    lo += profile[i];
    hi += profile[n - 1 - i];
  }
  lo /= quarter;
  hi /= quarter;
  if (hi - lo < 0.1 * hi) return null;
  double? crossing(double level, int from) {
    for (int i = math.max(1, from); i < n; i++) {
      if (profile[i] >= level && profile[i - 1] < level) {
        return i - 1 + (level - profile[i - 1]) / (profile[i] - profile[i - 1]);
      }
    }
    return null;
  }

  final double? t10 = crossing(lo + 0.1 * (hi - lo), 1);
  if (t10 == null) return null;
  final double? t90 = crossing(lo + 0.9 * (hi - lo), t10.floor() + 1);
  if (t90 == null) return null;
  return (t90 - t10) * length / (n - 1);
}
