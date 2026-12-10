part of 'page_quad.dart';

typedef _PaperLine = ({_Point outward, double distance, int votes});

final class _PaperEdges {
  _PaperEdges(
    this.luma,
    this.dark,
    this.cast,
    this.width,
    this.height,
    this.inkHull,
    this.findClusters,
  ) : center = _Point((width - 1) / 2, (height - 1) / 2);

  final Uint8List luma;
  final Uint8List dark;
  final Uint8List cast;
  final int width;
  final int height;
  final _Point center;
  final List<_Point> inkHull;
  final _InkClusters? Function() findClusters;
  late final _InkClusters? clusters = findClusters();

  _PageFit? best;
  PageQuad? _bestFit;
  double _bestScore = 0;
  bool get hasStrongFit =>
      best?.evidence == PageQuadEvidence.paper && _bestScore >= 3.75;

  late final int _centralCast = _sampleCentralCast();

  int _sampleCentralCast() {
    final histogram = Int32List(256);
    var count = 0;
    for (var y = height * 2 ~/ 5; y < height * 3 ~/ 5; y += 3) {
      for (var x = width * 2 ~/ 5; x < width * 3 ~/ 5; x += 3) {
        final i = y * width + x;
        if (luma[i] < 70) continue;
        histogram[cast[i]]++;
        count++;
      }
    }
    return count == 0 ? 128 : _percentile(histogram, count / 2);
  }

  void consider(PageQuad quad, {bool expand = true}) {
    final shortSide = math.min(width, height);
    if (!isConvexPageQuad(quad) || !_rightAngles(quad)) return;
    if (quad.any(
      (p) =>
          p.x < -shortSide * .18 ||
          p.y < -shortSide * .18 ||
          p.x > width - 1 + shortSide * .18 ||
          p.y > height - 1 + shortSide * .18,
    )) {
      return;
    }

    final bounded = _ordered([
      for (final p in quad)
        _Point(p.x.clamp(0, width - 1.0), p.y.clamp(0, height - 1.0)),
    ]);
    if (!isConvexPageQuad(bounded) || !_rightAngles(bounded)) return;
    final area = _area(bounded) / luma.length;
    if (area < .19 || area > .96 || 4 + .4 * area <= _bestScore) return;
    final sides = [
      for (var i = 0; i < 4; i++) bounded[i].distanceTo(bounded[(i + 1) % 4]),
    ];
    if (sides.any((length) => length < shortSide * .31)) return;
    for (var i = 0; i < 4; i++) {
      if (sides[i] > 1.65 * sides[(i + 2) % 4]) return;
    }
    final support = [
      for (var i = 0; i < 4; i++)
        _edgeSupport(bounded[i], bounded[(i + 1) % 4]),
    ];
    final supported = support.where((strength) => strength >= .58).length;
    final strength = support.reduce((a, b) => a + b);
    final edge = bounded[1] - bounded[0];
    final tilted = math.min(edge.x.abs(), edge.y.abs()) > edge.magnitude * .20;
    if (supported < 3 || strength < 2.33) return;
    if (supported < 4 && !tilted && area > .49) return;

    final score = strength + .4 * area;
    if (score <= _bestScore) return;
    if (inkHull.any((p) => !_inside(bounded, p.x, p.y))) {
      final ink = clusters;
      if (ink == null) return;
      final drawing = ink.groups.first.hull;
      if (drawing.any((p) => !_inside(bounded, p.x, p.y))) {
        if (expand) {
          final expanded = _expandToInk(bounded, drawing);
          if (expanded != null) consider(expanded, expand: false);
        }
        return;
      }
      if (supported == 4) {
        // A tight fit that discards detached ridges is ambiguous when the
        // retained drawing nearly touches a paper edge. Keep more margin.
        for (var side = 0; side < 4; side++) {
          final a = bounded[side], b = bounded[(side + 1) % 4];
          if (drawing.any((p) => _cross(a, b, p) < 3 * sides[side])) return;
        }
      }
      // Discard detached texture only across a supported paper boundary.
      // A component straddling a crop side can be a short drawing stroke.
      for (final (hull: cluster, :darkest) in ink.groups.skip(1)) {
        if (cluster.every((p) => _inside(bounded, p.x, p.y))) continue;
        if (!support.indexed.any((edge) {
          final (side, strength) = edge;
          final a = bounded[side], b = bounded[(side + 1) % 4];
          if (strength >= .58 &&
              cluster.every((p) => _cross(a, b, p) < -1e-7)) {
            return true;
          }
          // A weak seam outside the sheet can overlap the edge by one
          // pooled pixel. Require a visible transition and a group extending
          // well past it, with a different darkness from the drawing.
          final length = sides[side];
          return strength >= .42 &&
              darkest > ink.mainInkLimit + 15 &&
              cluster.every((p) => _cross(a, b, p) < 2.5 * length) &&
              cluster.any((p) => _cross(a, b, p) < -10 * length);
        })) {
          return;
        }
      }
    }
    for (var side = 0; side < 4; side++) {
      if (_cutsStroke(bounded[side], bounded[(side + 1) % 4])) return;
    }
    final visible = quad.every(
      (p) => p.x >= 2 && p.y >= 2 && p.x <= width - 3 && p.y <= height - 3,
    );
    _bestScore = score;
    _bestFit = _ordered(quad);
    best = (
      quad: bounded,
      evidence: supported == 4 && visible
          ? PageQuadEvidence.paper
          : PageQuadEvidence.partialPaper,
    );
  }

  bool _cutsStroke(_Point a, _Point b) {
    final edge = b - a;
    final length = edge.magnitude;
    final tangent = edge * (1 / length);
    final inward = _Point(-tangent.y, tangent.x);
    int shade(_Point p) {
      final i = _index(p.x, p.y);
      return i < 0 ? 255 : dark[i];
    }

    for (var i = 1; i < length; i++) {
      final p = a + tangent * i.toDouble();
      final inner = p + inward * 1.5;
      final outer = p - inward * 1.5;
      final darkest = math.max(shade(inner), math.max(shade(p), shade(outer)));
      final flank = tangent * 4;
      if (darkest + 28 < math.min(shade(inner - flank), shade(inner + flank)) &&
          darkest + 20 < math.min(shade(outer - flank), shade(outer + flank))) {
        return true;
      }
    }
    return false;
  }

  PageQuad? _expandToInk(PageQuad quad, PageQuad drawing) {
    final toPage = pageHomography(quad);
    var left = 0.0, top = 0.0, right = 1.0, bottom = 1.0;
    for (final ink in drawing) {
      final p = _project(toPage, ink);
      if (p.x < 0) left = math.min(left, p.x - .003);
      if (p.y < 0) top = math.min(top, p.y - .003);
      if (p.x > 1) right = math.max(right, p.x + .003);
      if (p.y > 1) bottom = math.max(bottom, p.y + .003);
    }
    if (left < -.06 || top < -.06 || right > 1.06 || bottom > 1.06) {
      return null;
    }
    final toImage = pageHomography(quad, inverse: true);
    return [
      for (final p in _rectangle(left, top, right, bottom))
        _project(toImage, p),
    ];
  }

  void searchLines() {
    final lines = _lines();
    final tried = <(_PaperLine, _PaperLine, _PaperLine, _PaperLine)>{};
    for (var degrees = 0; degrees < 90; degrees += 15) {
      final angle = degrees * math.pi / 180;
      final choices = <List<_PaperLine>>[];
      for (var side = 0; side < 4; side++) {
        final normal = _Point(
          math.cos(angle + side * math.pi / 2),
          math.sin(angle + side * math.pi / 2),
        );
        choices.add(
          lines
              .where((line) => _dot(normal, line.outward) > .91)
              .take(4)
              .toList(),
        );
      }
      for (final a in choices[0]) {
        for (final b in choices[1]) {
          final ab = _intersection(a, b);
          for (final c in choices[2]) {
            final bc = _intersection(b, c);
            for (final d in choices[3]) {
              if (tried.add((a, b, c, d))) {
                consider([ab, bc, _intersection(c, d), _intersection(d, a)]);
              }
            }
          }
        }
      }
    }
    if (_bestFit case final fit?
        when best!.evidence == PageQuadEvidence.partialPaper) {
      final refined = [
        for (var i = 0; i < 4; i++) _refine(fit[i], fit[(i + 1) % 4]),
      ];
      consider([
        for (var i = 0; i < 4; i++)
          _intersection(refined[(i - 1) % 4], refined[i]),
      ]);
    }
  }

  _PaperLine _refine(_Point a, _Point b) {
    final edge = b - a;
    final inward = _Point(-edge.y, edge.x) * (1 / edge.magnitude);
    var first = a, last = b;
    var best = _edgeSupport(a, b);
    // The accumulator quantizes angles. Resample the fitted edge against
    // the photo before intersecting it with its neighbors.
    for (var start = -12; start <= 12; start += 3) {
      for (var end = -12; end <= 12; end += 3) {
        final p = a + inward * start, q = b + inward * end;
        final score = _edgeSupport(p, q) - .002 * (start.abs() + end.abs());
        if (score > best) {
          best = score;
          first = p;
          last = q;
        }
      }
    }
    final refined = last - first;
    final outward = _Point(refined.y, -refined.x) * (1 / refined.magnitude);
    return (
      outward: outward,
      distance: _dot(first - center, outward),
      votes: 0,
    );
  }

  _Point _intersection(_PaperLine a, _PaperLine b) {
    final u = a.outward, v = b.outward;
    final det = u.x * v.y - u.y * v.x;
    return center +
        _Point(
          (a.distance * v.y - b.distance * u.y) / det,
          (b.distance * u.x - a.distance * v.x) / det,
        );
  }

  List<_PaperLine> _lines() {
    const angles = 60;
    const binSize = 2;
    final half = (center.magnitude / binSize).ceil() + 2;
    final normals = [
      for (var i = 0; i < angles; i++)
        _Point(math.cos(i * math.pi / angles), math.sin(i * math.pi / angles)),
    ];
    final votes = [for (var i = 0; i < angles; i++) Int32List(half * 2)];
    for (var y = 4; y < height - 4; y += 2) {
      for (var x = 4; x < width - 4; x += 2) {
        final i = y * width + x;
        var dx = luma[i + 3] - luma[i - 3];
        var dy = luma[i + 3 * width] - luma[i - 3 * width];
        final cx = cast[i + 3] - cast[i - 3];
        final cy = cast[i + 3 * width] - cast[i - 3 * width];
        if (cx.abs() + cy.abs() > dx.abs() + dy.abs()) {
          dx = cx;
          dy = cy;
        }
        final contrast = dx.abs() + dy.abs();
        if (contrast < 8) continue;
        final direction = (math.atan2(dy, dx) * angles / math.pi).round();
        for (var delta = -2; delta <= 2; delta++) {
          final angle = (direction + delta) % angles;
          final normal = normals[angle];
          final d = (x - center.x) * normal.x + (y - center.y) * normal.y;
          final bin = (d / binSize).round() + half;
          votes[angle][bin] += math.min(contrast, 34);
        }
      }
    }

    final minDistance = math.min(width, height) * .17;
    final peaks = <_PaperLine>[];
    for (var angle = 0; angle < angles; angle++) {
      final bins = votes[angle];
      for (var i = 2; i < bins.length - 2; i++) {
        final distance = (i - half) * binSize;
        if (distance.abs() < minDistance ||
            bins[i] < 120 ||
            bins[i] < bins[i - 1] ||
            bins[i] <= bins[i + 1]) {
          continue;
        }
        final normal = normals[angle];
        peaks.add((
          outward: distance < 0 ? normal * -1 : normal,
          distance: distance.abs().toDouble(),
          votes: bins[i],
        ));
      }
    }
    peaks.sort((a, b) {
      final votes = b.votes.compareTo(a.votes);
      if (votes != 0) return votes;
      final x = a.outward.x.compareTo(b.outward.x);
      if (x != 0) return x;
      final y = a.outward.y.compareTo(b.outward.y);
      return y == 0 ? a.distance.compareTo(b.distance) : y;
    });
    final lines = <_PaperLine>[];
    for (final line in peaks) {
      if (lines.any(
        (other) =>
            _dot(line.outward, other.outward) > .994 &&
            (line.distance - other.distance).abs() <= 9,
      )) {
        continue;
      }
      lines.add(line);
      if (lines.length == 80) break;
    }
    return lines;
  }

  double _edgeSupport(_Point a, _Point b) {
    final edge = b - a;
    final length = edge.magnitude;
    final step = _Point(-edge.y / length, edge.x / length);
    var lighterInside = 0.0;
    var darkerInside = 0.0;
    const samples = 24;
    final nx = step.x, ny = step.y;
    for (var i = 0; i < samples; i++) {
      final t = .07 + .86 * (i + .5) / samples;
      final x = a.x + edge.x * t, y = a.y + edge.y * t;
      final inner = _index(x + nx * 3, y + ny * 3);
      final outer = _index(x - nx * 3, y - ny * 3);
      if (inner < 0 || outer < 0) continue;
      var farInner = _index(x + nx * 8, y + ny * 8);
      var farOuter = _index(x - nx * 8, y - ny * 8);
      for (var distance = 7; distance >= 4; distance--) {
        if (farInner < 0) {
          farInner = _index(x + nx * distance, y + ny * distance);
        }
        if (farOuter < 0) {
          farOuter = _index(x - nx * distance, y - ny * distance);
        }
        if (farInner >= 0 && farOuter >= 0) break;
      }
      if (farInner < 0) farInner = inner;
      if (farOuter < 0) farOuter = outer;
      final near = luma[inner] - luma[outer];
      final far = luma[farInner] - luma[farOuter];
      final nearCast = cast[inner] - cast[outer];
      final farCast = cast[farInner] - cast[farOuter];
      // On clearly blue-lit paper, a transition whose inside still has a
      // warm cast is likely a table or keyboard edge.
      final weight = _centralCast >= 144 && cast[farInner] < _centralCast - 21
          ? .35
          : 1.0;
      if (near >= 6 && far >= 8 || nearCast >= 6 && farCast >= 8) {
        lighterInside += weight;
      } else if (near <= -6 && far <= -8 || nearCast <= -6 && farCast <= -8) {
        darkerInside += weight;
      }
    }
    return math.max(lighterInside, darkerInside * .85) / samples;
  }

  int _index(double px, double py) {
    final x = px.round(), y = py.round();
    return x >= 0 && x < width && y >= 0 && y < height ? y * width + x : -1;
  }
}

double _dot(_Point a, _Point b) => a.x * b.x + a.y * b.y;
