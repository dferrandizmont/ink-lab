import 'dart:math' as math;
import 'dart:typed_data';

import 'line_cleaner.dart' show integralImage;
import 'page_warp.dart';

part 'paper_edges.dart';

enum PageQuadEvidence {
  /// The crop fits the drawing.
  ink,

  /// Some edges follow the paper, with weaker evidence or clipped corners.
  partialPaper,

  /// All four edges follow visible paper boundaries.
  paper,
}

/// The handles, the crop used for sampling, and the paper edge evidence.
typedef PageQuadSuggestion = ({
  PageQuad quad,
  PageQuad appliedQuad,
  PageQuadEvidence evidence,
});

typedef _PageFit = ({PageQuad quad, PageQuadEvidence evidence});
typedef _InkCluster = ({PageQuad hull, int darkest});
typedef _InkClusters = ({List<_InkCluster> groups, int mainInkLimit});

/// Fits a crop in premultiplied RGBA. The corners are TL, TR, BR and BL
/// in the input image's pixel coordinates.
PageQuad? detectPageQuad(Uint8List rgba, int width, int height) =>
    suggestPageQuad(rgba, width, height)?.quad;

/// Suggests a crop and reports the evidence for the paper boundaries.
PageQuadSuggestion? suggestPageQuad(Uint8List rgba, int width, int height) {
  if (width <= 0 || height <= 0 || rgba.length != width * height * 4) {
    throw ArgumentError('Invalid source RGBA dimensions.');
  }
  final scale = math.min(1.0, 512 / math.max(width, height));
  final w = (width * scale).round();
  final h = (height * scale).round();
  if (w < 24 || h < 24) return null;
  final luma = Uint8List(w * h);
  final dark = Uint8List(w * h);
  final paperTone = Uint8List(w * h);
  final colorCast = Uint8List(w * h);
  final histogram = Int32List(256);
  // Sample the paper tone, but pool every pixel for ink so a stroke between
  // the paper samples is still visible.
  final x0 = [for (var x = 0; x < w; x++) ((x + .25) * width / w).floor() * 4];
  final x1 = [for (var x = 0; x < w; x++) ((x + .75) * width / w).floor() * 4];
  final edges = [for (var x = 0; x <= w; x++) (x * width ~/ w) * 4];
  final stride = width * 4;
  for (var y = 0, i = 0; y < h; y++) {
    final y0 = ((y + .25) * height / h).floor() * stride;
    final y1 = ((y + .75) * height / h).floor() * stride;
    final firstRow = (y * height ~/ h) * stride;
    final endRow = ((y + 1) * height ~/ h) * stride;
    for (var x = 0; x < w; x++, i++) {
      final a = y0 + x0[x], b = y0 + x1[x];
      final c = y1 + x0[x], d = y1 + x1[x];
      final la = _luma(rgba, a), lb = _luma(rgba, b);
      final lc = _luma(rgba, c), ld = _luma(rgba, d);
      final value = (la + lb + lc + ld + 2) ~/ 4;
      luma[i] = value;
      var darkest = 255;
      for (var row = firstRow; row < endRow; row += stride) {
        final end = row + edges[x + 1];
        for (var p = row + edges[x]; p < end; p += 4) {
          darkest = math.min(darkest, _luma(rgba, p));
        }
      }
      dark[i] = darkest;
      final r = rgba[a] + rgba[b] + rgba[c] + rgba[d];
      final g = rgba[a + 1] + rgba[b + 1] + rgba[c + 1] + rgba[d + 1];
      final blue = rgba[a + 2] + rgba[b + 2] + rgba[c + 2] + rgba[d + 2];
      final chroma =
          (math.max(r, math.max(g, blue)) - math.min(r, math.min(g, blue))) ~/
          4;
      // This feature limits false ink ridges on wood. Paper-edge scoring
      // uses local luminance and color differences across the boundary.
      final tone = (value - chroma ~/ 3 + (blue - r) ~/ 10).clamp(0, 255);
      paperTone[i] = tone;
      colorCast[i] =
          128 + ((blue - r) * 32 ~/ math.max(64, value)).clamp(-128, 127);
      histogram[tone]++;
    }
  }

  final suggestion = _QuadDetector(
    luma,
    dark,
    paperTone,
    colorCast,
    w,
    h,
  ).find(histogram);
  if (suggestion == null) return null;
  PageQuad toSource(PageQuad quad) => [
    for (final p in quad)
      math.Point(
        _sourceCoordinate(p.x, w, width),
        _sourceCoordinate(p.y, h, height),
      ),
  ];
  final quad = toSource(suggestion.quad);
  if (!isConvexPageQuad(quad)) return null;
  final applied = toSource(suggestion.appliedQuad);
  return (
    quad: quad,
    appliedQuad: isConvexPageQuad(applied) ? applied : quad,
    evidence: suggestion.evidence,
  );
}

double _sourceCoordinate(double point, int sampledSide, int originalSide) {
  if (point == 0) return 0;
  if (point == sampledSide - 1) return originalSide - 1.0;
  return (point + .5) * originalSide / sampledSide - .5;
}

int _luma(Uint8List rgba, int i) => math.min(
  255,
  ((77 * rgba[i] + 150 * rgba[i + 1] + 29 * rgba[i + 2] + 128) >> 8) +
      255 -
      rgba[i + 3],
);

typedef _Point = math.Point<double>;

final class _QuadDetector {
  _QuadDetector(
    this.luma,
    this.dark,
    this.paperTone,
    this.colorCast,
    this.width,
    this.height,
  );

  final Uint8List luma;
  final Uint8List dark;
  final Uint8List paperTone;
  final Uint8List colorCast;
  final int width;
  final int height;

  PageQuadSuggestion? find(Int32List histogram) {
    final bright = _percentile(histogram, luma.length * .15);
    final initial = _sheetHulls([
      (bright * .84).round(),
      (bright * .70).round(),
    ], bright).toList();
    final sheet = _findSheet(initial);
    final ink = _findInk(bright, sheet);
    final inkHull = _inkHull(ink);
    final edges = _PaperEdges(
      luma,
      dark,
      colorCast,
      width,
      height,
      inkHull,
      // The confirmed sheet also admits darker strokes in its shadowed
      // areas. Keep those hits even when they are detached.
      () => sheet == null ? _inkClusters(ink) : null,
    );
    for (final (quad, _, _) in initial) {
      edges.consider(quad);
    }
    if (!edges.hasStrongFit) {
      // Include a close background tone and paper falling into shadow only
      // when the original thresholds do not yield a confident, safe crop.
      for (final (quad, _, _) in _sheetHulls([
        bright - 8,
        (bright * .59).round(),
      ], bright)) {
        edges.consider(quad);
        if (edges.hasStrongFit) break;
      }
    }
    if (!edges.hasStrongFit) edges.searchLines();
    if (edges.best case final paper?) {
      return (
        quad: paper.quad,
        appliedQuad: _safeInset(paper.quad, bright, ink),
        evidence: paper.evidence,
      );
    }
    final fallback = _framedInk(edges.clusters, ink) ?? _inkCrop(sheet, ink);
    return fallback == null
        ? null
        : (
            quad: fallback,
            appliedQuad: fallback,
            evidence: PageQuadEvidence.ink,
          );
  }

  PageQuad? _framedInk(_InkClusters? clusters, List<int> ink) {
    if (clusters == null) return null;
    final drawing = clusters.groups.first.hull;
    if (_area(drawing) < luma.length * .16) return null;
    final enclosing = _encloseHull(drawing);
    if (!isConvexPageQuad(enclosing) || !_rightAngles(enclosing)) return null;
    final frame = _ordered(enclosing);

    // A continuous printed frame can provide safe axes when the paper itself
    // is clipped or folded. Require an ink ridge on all four sides.
    final maxInk = clusters.mainInkLimit;
    for (var side = 0; side < 4; side++) {
      final a = frame[side], b = frame[(side + 1) % 4];
      final edge = b - a;
      final normal = _Point(-edge.y, edge.x) * (1 / edge.magnitude);
      var hits = 0;
      for (var i = 0; i < 32; i++) {
        final p = a + edge * ((i + .5) / 32);
        for (var offset = -2; offset <= 6; offset++) {
          final q = p + normal * offset;
          final x = q.x.round(), y = q.y.round();
          if (x >= 0 &&
              x < width &&
              y >= 0 &&
              y < height &&
              dark[y * width + x] <= maxInk) {
            hits++;
            break;
          }
        }
      }
      if (hits < 24) return null;
    }

    // The frame supplies the axes. Without a supported paper boundary,
    // detected strokes beyond the frame can still belong to the drawing.
    return _fitInk(frame, ink);
  }

  _InkClusters? _inkClusters(List<int> ink) {
    // Group nearby ridge hits. A sheet of dense drawing usually forms one
    // component, while the texture beyond a visible edge is detached.
    const tile = 8;
    final columns = (width + tile - 1) ~/ tile;
    final rows = (height + tile - 1) ~/ tile;
    int block(int p) => (p ~/ width ~/ tile) * columns + (p % width ~/ tile);
    final counts = Uint8List(columns * rows);
    for (final p in ink) {
      counts[block(p)]++;
    }
    final labels = Int32List(counts.length);
    final queue = Int32List(counts.length);
    final groups = <List<int>>[];
    for (var start = 0; start < counts.length; start++) {
      if (counts[start] < 3 || labels[start] != 0) continue;
      groups.add([]);
      final label = groups.length;
      var tail = 1;
      queue[0] = start;
      labels[start] = label;
      for (var head = 0; head < tail; head++) {
        final cell = queue[head];
        final x = cell % columns, y = cell ~/ columns;
        for (
          var dy = math.max(0, y - 1);
          dy <= math.min(rows - 1, y + 1);
          dy++
        ) {
          for (
            var dx = math.max(0, x - 1);
            dx <= math.min(columns - 1, x + 1);
            dx++
          ) {
            final neighbor = dy * columns + dx;
            if (counts[neighbor] < 3 || labels[neighbor] != 0) continue;
            labels[neighbor] = label;
            queue[tail++] = neighbor;
          }
        }
      }
    }
    for (final p in ink) {
      final label = labels[block(p)];
      if (label > 0) groups[label - 1].add(p);
    }
    if (groups.isEmpty) return null;
    groups.sort((a, b) {
      final size = b.length.compareTo(a.length);
      return size == 0 ? a.first.compareTo(b.first) : size;
    });
    final main = groups.first;
    if (main.length < 24 || main.length * 10 < ink.length * 9) return null;
    final shades = Int32List(256);
    for (final p in main) {
      shades[dark[p]]++;
    }
    return (
      groups: [
        for (final group in groups)
          (
            hull: _inkHull(group),
            darkest: group.map((p) => dark[p]).reduce(math.min),
          ),
      ],
      mainInkLimit: math.min(100, _percentile(shades, main.length * .12) + 10),
    );
  }

  PageQuad _safeInset(PageQuad quad, int bright, List<int> ink) {
    const margin = .01;
    final clear = [true, true, true, true];
    final toPage = pageHomography(quad);
    for (final hit in ink) {
      final p = _project(
        toPage,
        _Point((hit % width).toDouble(), (hit ~/ width).toDouble()),
      );
      if (p.x < 0 || p.x > 1 || p.y < 0 || p.y > 1) continue;
      if (p.y < margin) clear[0] = false;
      if (p.x > 1 - margin) clear[1] = false;
      if (p.y > 1 - margin) clear[2] = false;
      if (p.x < margin) clear[3] = false;
    }

    final toImage = pageHomography(quad, inverse: true);
    // Close to a physical edge, a stroke may lack the lighter flanks used
    // by the ink detector. Check the inset strips against the pooled dark
    // pixels too, allowing a working pixel for resampling.
    for (var side = 0; side < 4; side++) {
      final samples = quad[side].distanceTo(quad[(side + 1) % 4]).ceil() * 2;
      final depth = math.max(
        quad[side].distanceTo(quad[(side + 3) % 4]),
        quad[(side + 1) % 4].distanceTo(quad[(side + 2) % 4]),
      );
      final probes = (depth * margin).ceil() * 2 + 2;
      for (var i = 0; i <= samples && clear[side]; i++) {
        final along = i / samples;
        // Avoid treating the background in a pooled pixel on the fitted
        // boundary as ink. A dark stroke has paper on both flanks or is
        // darker than the background immediately across the edge.
        int? sample(double inward, Uint8List pixels) {
          final p = _project(toImage, switch (side) {
            0 => _Point(along, inward),
            1 => _Point(1 - inward, along),
            2 => _Point(along, 1 - inward),
            _ => _Point(inward, along),
          });
          final x = p.x.round(), y = p.y.round();
          return x >= 0 && x < width && y >= 0 && y < height
              ? pixels[y * width + x]
              : null;
        }

        final outside = sample(-3 / depth, dark);
        final inside = sample(margin + 3 / depth, luma) ?? bright;
        final flank = math.min(outside ?? inside, inside);
        var lighterInStrip = 0;
        for (var j = 0; j <= probes; j++) {
          final inward = j * (margin + 1 / depth) / probes;
          final darkest = sample(inward, dark)!;
          if (darkest + 20 < math.max(flank, lighterInStrip)) {
            clear[side] = false;
            break;
          }
          // Paper seen earlier in the strip can reveal a wide stroke that
          // covers the interior probe. Ignore this cue close to corners,
          // where the strip can cross the neighboring paper edge.
          if (i >= 4 && i <= samples - 4) {
            lighterInStrip = math.max(lighterInStrip, darkest);
          }
        }
      }
    }
    if (!clear.contains(true)) return quad;
    return [
      for (final p in _rectangle(
        clear[3] ? margin : 0,
        clear[0] ? margin : 0,
        clear[1] ? 1 - margin : 1,
        clear[2] ? 1 - margin : 1,
      ))
        _project(toImage, p),
    ];
  }

  List<_Point> _inkHull(List<int> ink) {
    // Ink indices are in scan order. Only the two extremes of each row can
    // lie on the hull. A convex crop containing the hull contains every hit.
    final extremes = <_Point>[];
    for (var i = 0; i < ink.length;) {
      final first = ink[i++];
      final y = first ~/ width;
      while (i < ink.length && ink[i] ~/ width == y) {
        i++;
      }
      final last = ink[i - 1];
      extremes.add(_Point((first % width).toDouble(), y.toDouble()));
      if (last != first) {
        extremes.add(_Point((last % width).toDouble(), y.toDouble()));
      }
    }
    return extremes.length < 3 ? extremes : _hull(extremes);
  }

  PageQuad? _inkCrop(PageQuad? sheet, List<int> ink) {
    if (ink.length < 24) {
      return sheet != null && _coversInk(sheet, ink) ? sheet : null;
    }

    final axes = sheet ?? _inkAxes(ink);
    final fitted = _fitInk(axes, ink);
    if (fitted != null) return fitted;
    if (sheet != null && _coversInk(sheet, ink)) return sheet;

    // A tilted crop may require a corner outside the photo. Image axes can
    // still safely crop it when there is enough space on the remaining sides.
    return _fitInk(_photoBounds, ink);
  }

  PageQuad get _photoBounds => _rectangle(0, 0, width - 1.0, height - 1.0);

  Iterable<(PageQuad, int, int)> _sheetHulls(
    List<int> levels,
    int bright,
  ) sync* {
    if (bright < 78) return;
    final mask = Uint8List(luma.length);
    final queue = Int32List(luma.length);
    final left = Int32List(height);
    final right = Int32List(height);
    for (final level in levels) {
      for (var i = 0; i < mask.length; i++) {
        mask[i] = paperTone[i] >= level ? 1 : 0;
      }
      for (var start = 0; start < mask.length; start++) {
        if (mask[start] == 0) continue;
        final minY = start ~/ width;
        var maxY = minY;
        var tail = 1;
        queue[0] = start;
        mask[start] = 0;
        for (var head = 0; head < tail; head++) {
          final p = queue[head];
          final y = p ~/ width;
          final x = p - y * width;
          maxY = y > maxY ? y : maxY;
          if (x > 0 && mask[p - 1] != 0) {
            queue[tail++] = p - 1;
            mask[p - 1] = 0;
          }
          if (x + 1 < width && mask[p + 1] != 0) {
            queue[tail++] = p + 1;
            mask[p + 1] = 0;
          }
          if (y > 0 && mask[p - width] != 0) {
            queue[tail++] = p - width;
            mask[p - width] = 0;
          }
          if (y + 1 < height && mask[p + width] != 0) {
            queue[tail++] = p + width;
            mask[p + width] = 0;
          }
        }
        if (tail < luma.length * .09) continue;

        left.fillRange(minY, maxY + 1, width);
        right.fillRange(minY, maxY + 1, -1);
        for (var i = 0; i < tail; i++) {
          final p = queue[i];
          final y = p ~/ width;
          final x = p - y * width;
          left[y] = math.min(left[y], x);
          right[y] = math.max(right[y], x);
        }
        final hull = _hull([
          for (var y = minY; y <= maxY; y++)
            if (left[y] < width) ...[
              _Point(left[y].toDouble(), y.toDouble()),
              if (right[y] > left[y]) _Point(right[y].toDouble(), y.toDouble()),
            ],
        ]);
        if (hull.length < 4) continue;
        final quad = _encloseHull(hull);
        if (!isConvexPageQuad(quad) ||
            _area(quad) < luma.length * .20 ||
            _area(hull) < _area(quad) * .74 ||
            !_rightAngles(quad) ||
            !_inPhoto(quad, slack: 8)) {
          continue;
        }
        yield (quad, tail, level);
      }
    }
  }

  PageQuad? _findSheet(List<(PageQuad, int, int)> candidates) {
    PageQuad? best;
    var bestScore = 0.0;
    for (final (quad, count, level) in candidates) {
      if (count < luma.length * .15 || count < _area(quad) * .52) continue;
      final bounded = _ordered(_clampToPhoto(quad));
      if (!isConvexPageQuad(bounded)) continue;
      final support = _paperEdges(bounded, level);
      if (support == null) continue;
      final score = support * math.sqrt(_area(bounded) / luma.length);
      if (score > bestScore) {
        best = bounded;
        bestScore = score;
      }
    }
    return best;
  }

  double? _paperEdges(PageQuad quad, int level) {
    var evidence = 0.0;
    var transitions = 0;
    var weakSides = 0;
    for (var side = 0; side < 4; side++) {
      final a = quad[side], b = quad[(side + 1) % 4];
      final edge = b - a;
      final length = edge.magnitude;
      final step = _Point(-edge.y / length, edge.x / length) * 6;
      var hits = 0;
      var border = 0;
      for (var i = 0; i < 24; i++) {
        final p = a + edge * ((i + .5) / 24);
        final inner = _sample(p + step);
        if (inner == null || inner < level) continue;
        final outer = _sample(p - step);
        if (outer == null) {
          border++;
        } else if (inner - outer >= 12 && outer < level) {
          hits++;
        }
      }
      if (hits >= 9) transitions++;
      if (hits + border < 9) weakSides++;
      evidence += hits + .7 * border;
    }
    return weakSides <= 1 && transitions >= 1 && evidence >= 46
        ? evidence / 96
        : null;
  }

  int? _sample(_Point p) {
    final x = p.x.round(), y = p.y.round();
    return x >= 0 && x < width && y >= 0 && y < height
        ? paperTone[y * width + x]
        : null;
  }

  List<int> _findInk(int bright, PageQuad? sheet) {
    final sums = integralImage(luma, width, height);
    final stride = width + 1;
    final radius = math.max(4, math.min(width, height) ~/ 65);
    final minimumPaper = math.max(48, (bright * .38).round());
    final shadowPaper = math.max(30, minimumPaper ~/ 2);
    final mask = Uint8List(luma.length);
    final surrounds = Uint8List(luma.length);
    final casts = Int32List(256);
    var candidates = 0;
    for (var y = 0, i = 0; y < height; y++) {
      final firstRow = math.max(0, y - radius);
      final lastRow = math.min(height, y + radius + 1);
      final top = firstRow * stride, bottom = lastRow * stride;
      for (var x = 0; x < width; x++, i++) {
        final left = math.max(0, x - radius);
        final right = math.min(width, x + radius + 1);
        final sum =
            sums[bottom + right] -
            sums[top + right] -
            sums[bottom + left] +
            sums[top + left];
        final area = (right - left) * (lastRow - firstRow);
        final value = dark[i];
        if ((value + 14) * area >= sum || value * area * 5 >= sum * 4) {
          continue;
        }

        // A stroke has lighter paper on opposite sides in at least one
        // direction. A cast shadow or the edge of the sheet is a step.
        final light = value + math.max<int>(17, value ~/ 4);
        final cast = _strokeCast(i, x, y, radius, light, minimumPaper);
        if (cast > 0) {
          mask[i] = cast;
          surrounds[i] = sum ~/ area;
          casts[cast]++;
          candidates++;
        }
        // A darker part of a confirmed sheet can still contain strong ink.
        // Keep it eligible even if most of the paper is much brighter.
        if (sheet != null &&
            sum * 2 < bright * area &&
            value * area * 10 < sum * 7 &&
            _inside(sheet, x, y) &&
            (cast > 0 ||
                _strokeCast(i, x, y, radius, light, shadowPaper) > 0)) {
          mask[i] = 255;
          surrounds[i] = 255;
        }
      }
    }

    // Under distinctly cool lighting the paper flanks of most strokes
    // share a blue cast. Reject warmer background ridges only when that
    // separation is visible across the photo.
    final cool = candidates == 0 ? 0 : _percentile(casts, candidates * .75);
    final minCast = cool >= 154 ? cool - 24 : 1;
    if (minCast > 1) {
      for (var i = 0; i < mask.length; i++) {
        if (surrounds[i] * 2 < bright) mask[i] = 0;
      }
    }
    final ink = <int>[];
    for (var y = 0, i = 0; y < height; y++) {
      for (var x = 0; x < width; x++, i++) {
        if (mask[i] < minCast) continue;
        if ((x > 0 && mask[i - 1] >= minCast) ||
            (x + 1 < width && mask[i + 1] >= minCast) ||
            (y > 0 && _inkOnRow(mask, i - width, x, minCast)) ||
            (y + 1 < height && _inkOnRow(mask, i + width, x, minCast))) {
          ink.add(i);
        }
      }
    }
    return ink;
  }

  bool _inkOnRow(Uint8List mask, int i, int x, int minCast) =>
      mask[i] >= minCast ||
      (x > 0 && mask[i - 1] >= minCast) ||
      (x + 1 < width && mask[i + 1] >= minCast);

  int _strokeCast(int i, int x, int y, int radius, int light, int floor) {
    var cast = 0;
    final diagonal = radius - 1;
    if (x >= radius && x + radius < width) {
      cast = _ridgeCast(i, radius, light, floor);
    }
    if (y >= radius && y + radius < height) {
      cast = math.max(cast, _ridgeCast(i, radius * width, light, floor));
    }
    if (x >= diagonal &&
        x + diagonal < width &&
        y >= diagonal &&
        y + diagonal < height) {
      cast = math.max(
        cast,
        _ridgeCast(i, diagonal * (width + 1), light, floor),
      );
      cast = math.max(
        cast,
        _ridgeCast(i, diagonal * (width - 1), light, floor),
      );
    }
    return cast;
  }

  int _ridgeCast(int i, int step, int light, int floor) {
    final a = i - step, b = i + step;
    final left = paperTone[a], right = paperTone[b];
    if (luma[a] < light ||
        luma[b] < light ||
        left < floor ||
        right < floor ||
        (left - right).abs() > 10 + (left + right) ~/ 8) {
      return 0;
    }
    return math.max(1, math.min(colorCast[a], colorCast[b]));
  }

  PageQuad _inkAxes(List<int> ink) {
    // At the stroke angle, a long line produces a sharp peak over the
    // surrounding bins. Broad concentrations of ink are weaker evidence.
    final extent = (math.sqrt(width * width + height * height) / 3).ceil() + 1;
    final horizontal = Int32List(extent * 2);
    final vertical = Int32List(extent * 2);
    var bestAngle = 0.0;
    var best = 0;
    var axisScore = 0;
    for (var degrees = -42; degrees <= 45; degrees += 3) {
      final angle = degrees * math.pi / 180;
      final cos = math.cos(angle), sin = math.sin(angle);
      horizontal.fillRange(0, horizontal.length, 0);
      vertical.fillRange(0, vertical.length, 0);
      for (var i = 0; i < ink.length; i += 3) {
        final p = ink[i];
        final y = p ~/ width, x = p - y * width;
        horizontal[((x * cos + y * sin) / 3).round() + extent]++;
        vertical[((y * cos - x * sin) / 3).round() + extent]++;
      }
      final score = _lineScore(horizontal) + _lineScore(vertical);
      if (degrees == 0) axisScore = score;
      if (score > best) {
        best = score;
        bestAngle = angle;
      }
    }
    if (best <= axisScore * 1.15) return _photoBounds;
    final u = _Point(math.cos(bestAngle), math.sin(bestAngle));
    final v = _Point(-u.y, u.x);
    return [const _Point(0.0, 0.0), u, u + v, v];
  }

  int _lineScore(Int32List bins) {
    var score = 0;
    for (var i = 3; i < bins.length - 3; i++) {
      final peak = bins[i] - (bins[i - 3] + bins[i + 3]) ~/ 2;
      if (peak >= 10) score += peak * peak;
    }
    return score;
  }

  PageQuad? _fitInk(PageQuad axes, List<int> ink) {
    final toPage = pageHomography(axes);
    var left = double.infinity, top = double.infinity;
    var right = double.negativeInfinity, bottom = double.negativeInfinity;
    for (final p in ink) {
      final y = p ~/ width, x = p - y * width;
      final w = toPage[6] * x + toPage[7] * y + toPage[8];
      if (w <= 1e-8) return null;
      final u = (toPage[0] * x + toPage[1] * y + toPage[2]) / w;
      final v = (toPage[3] * x + toPage[4] * y + toPage[5]) / w;
      left = math.min(left, u);
      right = math.max(right, u);
      top = math.min(top, v);
      bottom = math.max(bottom, v);
    }
    final marginU = (right - left) * .02;
    final marginV = (bottom - top) * .02;
    final toImage = pageHomography(axes, inverse: true);
    final crop = [
      for (final p in _rectangle(
        left - marginU,
        top - marginV,
        right + marginU,
        bottom + marginV,
      ))
        _project(toImage, p),
    ];
    if (!_inPhoto(crop, slack: math.max(width, height) * .025)) return null;
    final quad = _clampToPhoto(crop);
    final fraction = _area(quad) / luma.length;
    return fraction >= .07 &&
            fraction < .98 &&
            isConvexPageQuad(quad) &&
            _coversInk(quad, ink)
        ? quad
        : null;
  }

  bool _coversInk(PageQuad quad, List<int> ink) {
    // Recheck in source coordinates after applying the image bounds. Even
    // a small isolated ornament can account for very little of the ink.
    var outside = 0;
    for (final p in ink) {
      final y = p ~/ width;
      if (!_inside(quad, p - y * width, y)) outside++;
    }
    return outside == 0;
  }

  bool _inPhoto(PageQuad quad, {required double slack}) => quad.every(
    (p) =>
        p.x >= -slack &&
        p.x <= width - 1 + slack &&
        p.y >= -slack &&
        p.y <= height - 1 + slack,
  );

  PageQuad _clampToPhoto(PageQuad quad) => [
    for (final p in quad)
      _Point(p.x.clamp(0.0, width - 1.0), p.y.clamp(0.0, height - 1.0)),
  ];
}

int _percentile(Int32List histogram, double countFromTop) {
  for (var i = 255; i > 0; i--) {
    countFromTop -= histogram[i];
    if (countFromTop <= 0) return i;
  }
  return 0;
}

PageQuad _rectangle(double left, double top, double right, double bottom) => [
  _Point(left, top),
  _Point(right, top),
  _Point(right, bottom),
  _Point(left, bottom),
];

_Point _project(Float64List m, _Point p) {
  final z = m[6] * p.x + m[7] * p.y + m[8];
  return _Point(
    (m[0] * p.x + m[1] * p.y + m[2]) / z,
    (m[3] * p.x + m[4] * p.y + m[5]) / z,
  );
}

bool _inside(PageQuad quad, num x, num y) {
  for (var i = 0; i < quad.length; i++) {
    final a = quad[i], b = quad[(i + 1) % quad.length];
    if ((b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x) < -1e-7) {
      return false;
    }
  }
  return true;
}

PageQuad _ordered(PageQuad quad) {
  var tl = 0;
  for (var i = 1; i < 4; i++) {
    if (quad[i].x + quad[i].y < quad[tl].x + quad[tl].y) tl = i;
  }
  return [for (var i = 0; i < 4; i++) quad[(tl + i) % 4]];
}

double _cross(_Point a, _Point b, _Point c) =>
    (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);

double _area(PageQuad polygon) {
  var twice = 0.0;
  for (var i = 1; i + 1 < polygon.length; i++) {
    twice += _cross(polygon.first, polygon[i], polygon[i + 1]);
  }
  return twice / 2;
}

PageQuad _hull(PageQuad points) {
  points.sort((a, b) => a.x == b.x ? a.y.compareTo(b.y) : a.x.compareTo(b.x));
  final hull = <_Point>[];
  void append(Iterable<_Point> order) {
    final end = hull.length;
    for (final point in order) {
      while (hull.length >= end + 2 &&
          _cross(hull[hull.length - 2], hull.last, point) <= 0) {
        hull.removeLast();
      }
      hull.add(point);
    }
    hull.removeLast();
  }

  append(points);
  append(points.reversed);
  return hull;
}

// Drop the side that adds the least area, extending its neighbors to meet.
// This recovers a clipped or occluded corner without cutting into the hull.
PageQuad _encloseHull(PageQuad hull) {
  final polygon = List<_Point>.of(hull);
  while (polygon.length > 4) {
    var slot = -1;
    var extra = double.infinity;
    _Point? corner;
    for (var i = 0; i < polygon.length; i++) {
      final n = polygon.length;
      final a = polygon[(i - 1) % n], b = polygon[i];
      final c = polygon[(i + 1) % n], d = polygon[(i + 2) % n];
      final ab = b - a, cd = d - c;
      final determinant = ab.x * cd.y - ab.y * cd.x;
      if (determinant <= 0) continue;
      final delta = c - b;
      final t = (delta.x * cd.y - delta.y * cd.x) / determinant;
      final p = b + ab * t;
      final gain = _cross(b, p, c);
      if (gain < extra) {
        slot = i;
        extra = gain;
        corner = p;
      }
    }
    if (slot < 0) return const [];
    polygon[slot] = corner!;
    polygon.removeAt((slot + 1) % polygon.length);
  }
  return polygon;
}

bool _rightAngles(PageQuad quad) {
  for (var i = 0; i < 4; i++) {
    final v = quad[i];
    final a = quad[(i - 1) % 4] - v;
    final b = quad[(i + 1) % 4] - v;
    final cosine = (a.x * b.x + a.y * b.y) / (a.magnitude * b.magnitude);
    if (cosine.abs() > .55) return false;
  }
  return true;
}
