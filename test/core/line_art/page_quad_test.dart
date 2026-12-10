import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/line_art/line_art.dart';

const _sheet = [
  math.Point(166.0, 62.0),
  math.Point(1128.0, 184.0),
  math.Point(1016.0, 834.0),
  math.Point(56.0, 705.0),
];

const _frame = [
  math.Point(219.0, 126.0),
  math.Point(1050.0, 233.0),
  math.Point(964.0, 767.0),
  math.Point(130.0, 659.0),
];

double _distance(math.Point<double> p, PageQuad polygon) {
  var nearest = double.infinity;
  for (var i = 0; i < 4; i++) {
    final a = polygon[i];
    final edge = polygon[(i + 1) % 4] - a;
    final delta = p - a;
    final cross = edge.x * delta.y - edge.y * delta.x;
    nearest = math.min(nearest, cross / edge.magnitude);
  }
  return nearest;
}

math.Point<double> _onSheet(double u, double v) {
  final m = pageHomography(_sheet, inverse: true);
  final z = m[6] * u + m[7] * v + m[8];
  return math.Point(
    (m[0] * u + m[1] * v + m[2]) / z,
    (m[3] * u + m[4] * v + m[5]) / z,
  );
}

final _innerBox = [
  _onSheet(.18, .19),
  _onSheet(.81, .19),
  _onSheet(.81, .77),
  _onSheet(.18, .77),
];
final _details = [
  _onSheet(.17, .12),
  _onSheet(.88, .21),
  _onSheet(.14, .87),
  _onSheet(.83, .91),
];

Uint8List _photo({
  bool framed = false,
  bool innerBox = false,
  bool showThrough = false,
  bool finger = false,
  bool warm = false,
  bool lowContrast = false,
  bool shadow = false,
}) {
  final rgba = Uint8List(1200 * 900 * 4);
  for (var y = 0, i = 0; y < 900; y++) {
    for (var x = 0; x < 1200; x++, i += 4) {
      final p = math.Point(x.toDouble(), y.toDouble());
      final d = _distance(p, _frame);
      final stroke = framed && d >= 0 && d < 8;
      final boxDistance = innerBox ? _distance(p, _innerBox) : -1;
      final drawing =
          (p.distanceTo(const math.Point(590.0, 452.0)) - 130).abs() < 5 ||
          boxDistance >= 0 && boxDistance < 8 ||
          innerBox && _details.any((detail) => p.distanceTo(detail) < 6);
      final paper = lowContrast
          ? 171 - y ~/ 250
          : 240 - x ~/ 60 - y ~/ 40 - (shadow && x < 475 ? 78 : 0);
      final ghost =
          showThrough &&
          ((_distance(p, _sheet) - 13).abs() < 4 ||
              (p.distanceTo(const math.Point(350.0, 370.0)) - 80).abs() < 4);
      final onPaper = _distance(p, _sheet) >= 0;
      final value = stroke || drawing
          ? 31
          : onPaper
          ? paper - (ghost ? 18 : 0)
          : (lowContrast ? 155 : 64) - (shadow && x < 475 ? 28 : 0);
      rgba[i] = rgba[i + 1] = rgba[i + 2] = value;
      if (warm && onPaper && !stroke && !drawing) {
        rgba[i] = math.min(255, value + 14);
        rgba[i + 2] = value - 61;
      }
      if (finger && _sheet.first.distanceTo(p) <= 165) {
        rgba[i] = 181;
        rgba[i + 1] = 104;
        rgba[i + 2] = 88;
      }
      rgba[i + 3] = 255;
    }
  }
  return rgba;
}

PageQuad _detect(Uint8List photo) => detectPageQuad(photo, 1200, 900)!;

Uint8List _drawPhoto(
  int width,
  int height,
  int Function(math.Point<double>) shade,
) {
  final rgba = Uint8List(width * height * 4);
  for (var y = 0, i = 0; y < height; y++) {
    for (var x = 0; x < width; x++, i += 4) {
      final value = shade(math.Point(x.toDouble(), y.toDouble()));
      rgba[i] = rgba[i + 1] = rgba[i + 2] = value;
      rgba[i + 3] = 255;
    }
  }
  return rgba;
}

void main() {
  for (final (name, makePhoto) in <(String, Uint8List Function())>[
    ('tilted paper with a printed frame', () => _photo(framed: true)),
    ('warm paper on a dark table', () => _photo(warm: true)),
    ('low-contrast paper', () => _photo(lowContrast: true)),
    ('paper with a shadow on one side', () => _photo(shadow: true)),
  ]) {
    test('finds the four edges of $name', () {
      final result = suggestPageQuad(makePhoto(), 1200, 900)!;
      expect(result.evidence, PageQuadEvidence.paper);
      for (var i = 0; i < 4; i++) {
        expect(result.quad[i].distanceTo(_sheet[i]), lessThan(14));
      }
    });
  }

  test('insets clear sides and renders ink five pixels from a paper edge', () {
    const width = 1100, height = 750;
    final rgba = _drawPhoto(width, height, (p) {
      if (p.x == 55 && p.y >= 140 && p.y <= 610) return 0;
      return p.x >= 50 && p.x <= 1049 && p.y >= 45 && p.y <= 705 ? 245 : 80;
    });
    final result = suggestPageQuad(rgba, width, height)!;
    expect(result.evidence, PageQuadEvidence.paper);
    final applied = result.appliedQuad;
    expect(applied[0].x, closeTo(result.quad[0].x, 2));
    expect(applied[1].x, lessThan(result.quad[1].x - 5));
    final page = warpPageQuad(rgba, width, height, applied);
    for (var y = page.height ~/ 4; y < page.height * 3 ~/ 4; y++) {
      final row = y * page.width * 4;
      expect(
        [for (var x = 0; x < 12; x++) page.rgba[row + x * 4]].reduce(math.min),
        lessThan(150),
      );
    }
  });

  test('keeps a wide stroke between a paper edge and the inset probe', () {
    const width = 512, height = 384;
    final rgba = _drawPhoto(width, height, (p) {
      if (p.x >= 18 && p.x <= 26 && p.y >= 120 && p.y <= 176) return 0;
      return p.x >= 16 && p.x <= 496 && p.y >= 24 && p.y <= 359 ? 245 : 80;
    });

    final result = suggestPageQuad(rgba, width, height)!;
    expect(result.evidence, PageQuadEvidence.paper);
    for (final p in [
      const math.Point(18.0, 120.0),
      const math.Point(18.0, 176.0),
    ]) {
      expect(_distance(p, result.appliedQuad), greaterThanOrEqualTo(0));
    }
    expect(result.appliedQuad[1].x, lessThan(result.quad[1].x - 3));
  });

  test('keeps the visible tilted frame when a page corner is off photo', () {
    const width = 386, height = 512;
    const sheet = [
      math.Point(-8.0, 285.0),
      math.Point(200.0, 80.0),
      math.Point(408.0, 251.0),
      math.Point(211.0, 471.0),
    ];
    const frame = [
      math.Point(20.0, 258.0),
      math.Point(198.0, 95.0),
      math.Point(375.0, 253.0),
      math.Point(207.0, 440.0),
    ];
    final rgba = _drawPhoto(width, height, (p) {
      final distance = _distance(p, frame);
      final frameLine = distance >= 0 && distance < 3;
      final interiorLines = distance >= 10 && (p.x % 35 == 0 || p.y % 41 == 0);
      if (frameLine || interiorLines) return 0;
      return _distance(p, sheet) >= 0 ? 240 : 78;
    });
    final result = suggestPageQuad(rgba, width, height)!;
    expect(result.evidence, isNot(PageQuadEvidence.paper));
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        if (rgba[(y * width + x) * 4] != 0) continue;
        final p = math.Point(x.toDouble(), y.toDouble());
        expect(
          _distance(p, result.appliedQuad),
          greaterThanOrEqualTo(-1e-8),
          reason: '$p',
        );
      }
    }
  });

  for (final left in [5, -20]) {
    test('distinguishes a visible border at x=$left from a clipped side', () {
      const width = 512, height = 384;
      final rgba = _drawPhoto(width, height, (p) {
        if ((p.distanceTo(const math.Point(240.0, 185.0)) - 55).abs() < 3) {
          return 0;
        }
        return p.x >= left && p.x <= 483 && p.y >= 23 && p.y <= 355 ? 240 : 68;
      });
      final result = suggestPageQuad(rgba, width, height)!;
      if (left > 0) {
        expect(result.evidence, PageQuadEvidence.paper);
        expect(result.quad.first.x, closeTo(left, 2));
      } else {
        expect(result.evidence, isNot(PageQuadEvidence.paper));
      }
    });
  }

  test('keeps a one-pixel margin stroke between downsampling points', () {
    const width = 1536, height = 900;
    const lineX = 3 * 40 + 1;
    final rgba = Uint8List(width * height * 4)
      ..fillRange(0, width * height * 4, 255);
    for (var y = 250; y <= 650; y++) {
      for (var x = 450; x <= 1050; x++) {
        if (x > 456 && x < 1044 && y > 256 && y < 644) continue;
        final i = (y * width + x) * 4;
        rgba.fillRange(i, i + 3, 0);
      }
    }
    final result = suggestPageQuad(rgba, width, height)!;
    expect(result.evidence, PageQuadEvidence.ink);
    final central = result.quad;
    expect(_distance(const math.Point(lineX * 1.0, 450), central), isNegative);
    for (var y = 350; y <= 550; y++) {
      final i = (y * width + lineX) * 4;
      rgba.fillRange(i, i + 3, 0);
    }
    final found = detectPageQuad(rgba, width, height)!;
    for (var y = 350; y <= 550; y++) {
      expect(
        _distance(math.Point(lineX.toDouble(), y.toDouble()), found),
        isPositive,
      );
    }
  });

  test('keeps a detached pencil stroke outside a black printed frame', () {
    const width = 512, height = 384;
    final frame = [
      const math.Point(80.0, 58.0),
      const math.Point(430.0, 58.0),
      const math.Point(430.0, 327.0),
      const math.Point(80.0, 327.0),
    ];
    final rgba = _drawPhoto(width, height, (p) {
      final distance = _distance(p, frame);
      if (distance >= 0 && distance < 3) return 0;
      if (p.x == 48 && p.y >= 120 && p.y <= 255) return 128;
      return 255;
    });

    final result = suggestPageQuad(rgba, width, height)!;
    expect(result.evidence, PageQuadEvidence.ink);
    for (final p in [
      const math.Point(48.0, 120.0),
      const math.Point(48.0, 255.0),
    ]) {
      expect(_distance(p, result.appliedQuad), isPositive);
    }
  });

  test('keeps printed details outside a large inner box', () {
    final found = _detect(_photo(innerBox: true));
    for (final detail in _details) {
      expect(_distance(detail, found), greaterThan(6));
    }
    for (final corner in _innerBox) {
      expect(_distance(corner, found), greaterThan(12));
    }
  });

  test('faint show-through outside the drawing leaves the same crop', () {
    final clean = _detect(_photo());
    final ghosted = _detect(_photo(showThrough: true));
    for (var i = 0; i < 4; i++) {
      expect(ghosted[i].distanceTo(clean[i]), lessThan(6));
    }
  });

  test('a finger-covered paper corner preserves perspective and ink', () {
    final clear = _detect(_photo(innerBox: true));
    final occluded = _detect(_photo(innerBox: true, finger: true));
    for (var i = 0; i < 4; i++) {
      expect(occluded[i].distanceTo(clear[i]), lessThan(18));
    }
    for (final detail in _details) {
      expect(_distance(detail, occluded), greaterThan(6));
    }
  });

  test('returns null for a plain image and a tiny rectangle', () {
    final rgba = Uint8List(240 * 180 * 4)..fillRange(0, 240 * 180 * 4, 255);
    expect(detectPageQuad(rgba, 240, 180), isNull);
    for (var y = 40; y < 65; y++) {
      for (var x = 45; x < 80; x++) {
        if (x >= 48 && x < 77 && y >= 43 && y < 62) continue;
        final i = (y * 240 + x) * 4;
        rgba.fillRange(i, i + 3, 0);
      }
    }
    expect(detectPageQuad(rgba, 240, 180), isNull);
  });

  test('identity warp preserves every byte', () {
    final rgba = Uint8List.fromList(List.generate(13 * 9 * 4, (i) => i % 251));
    final result = warpPageQuad(rgba, 13, 9, const [
      math.Point(0.0, 0.0),
      math.Point(12.0, 0.0),
      math.Point(12.0, 8.0),
      math.Point(0.0, 8.0),
    ]);
    expect((result.width, result.height), (13, 9));
    expect(result.rgba, orderedEquals(rgba));
  });

  test('known projective warp round-trips a gradient', () {
    // The projected image uses x = (20 + 70u)/(1 + .25v) and
    // y = (15 + 75v)/(1 + .25v). Invert those equations pixel by pixel.
    final rgba = Uint8List(112 * 96 * 4);
    for (var y = 0, i = 0; y < 96; y++) {
      final v = (y - 15) / (75 - .25 * y);
      for (var x = 0; x < 112; x++, i += 4) {
        final u = (x * (1 + .25 * v) - 20) / 70;
        rgba[i] = (50 + 80 * u).round().clamp(0, 255);
        rgba[i + 1] = (60 + 90 * v).round().clamp(0, 255);
        rgba[i + 2] = 7;
        rgba[i + 3] = 255;
      }
    }
    final result = warpPageQuad(rgba, 112, 96, const [
      math.Point(20.0, 15.0),
      math.Point(90.0, 15.0),
      math.Point(72.0, 72.0),
      math.Point(16.0, 72.0),
    ]);
    for (var y = 0, i = 0; y < result.height; y++) {
      for (var x = 0; x < result.width; x++, i += 4) {
        expect(result.rgba[i], closeTo(50 + 80 * x / (result.width - 1), 1.1));
        expect(
          result.rgba[i + 1],
          closeTo(60 + 90 * y / (result.height - 1), 1.1),
        );
      }
    }
  });

  test('caps output size and samples white outside the source', () {
    final size = pageWarpSize(const [
      math.Point(0.0, 0.0),
      math.Point(3199.0, 0.0),
      math.Point(3199.0, 2399.0),
      math.Point(0.0, 2399.0),
    ]);
    expect(size, (width: 1600, height: 1200));
    final result = warpPageQuad(Uint8List(4 * 3 * 4), 4, 3, const [
      math.Point(-1.0, 0.0),
      math.Point(2.0, 0.0),
      math.Point(2.0, 2.0),
      math.Point(-1.0, 2.0),
    ]);
    expect(result.rgba.sublist(0, 8), [255, 255, 255, 255, 0, 0, 0, 0]);
  });

  test('collinear diagonal corners use axis-aligned bounds', () {
    final rgba = Uint8List.fromList(List.generate(4 * 3 * 4, (i) => i));
    const corners = [
      math.Point(1.0, 0.0),
      math.Point(2.0, 1.0),
      math.Point(3.0, 2.0),
      math.Point(2.0, 1.0),
    ];
    expect(pageWarpSize(corners), (width: 3, height: 3));
    final result = warpPageQuad(rgba, 4, 3, corners);
    expect((result.width, result.height), (3, 3));
    expect(result.rgba, [
      ...rgba.sublist(4, 16),
      ...rgba.sublist(20, 32),
      ...rgba.sublist(36, 48),
    ]);
  });
}
