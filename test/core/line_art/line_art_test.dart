import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/line_art/line_art.dart';
import 'package:ink_lab/core/model/marker_color.dart';
import 'package:ink_lab/core/line_art/line_cleaner.dart' show integralImage;

LineArt _cleanGray(
  Uint8List luma,
  int width,
  int height, {
  LineArtParams params = const LineArtParams(),
}) {
  final rgba = Uint8List(luma.length * 4);
  for (var i = 0, j = 0; i < luma.length; i++, j += 4) {
    rgba[j] = rgba[j + 1] = rgba[j + 2] = luma[i];
    rgba[j + 3] = 255;
  }
  return cleanLineArt(rgba, width, height, params: params);
}

const _width = 48;
const _height = 40;

Uint8List _paper(int width, int height) =>
    Uint8List(width * height)..fillRange(0, width * height, 255);

Uint8List _colorPhoto(int width, int height, int Function(int, int) argbAt) {
  final rgba = Uint8List(width * height * 4);
  for (var y = 0, i = 0; y < height; y++) {
    for (var x = 0; x < width; x++, i += 4) {
      final rgb = colorIntToRgb(argbAt(x, y));
      rgba.setAll(i, [rgb.r, rgb.g, rgb.b, 255]);
    }
  }
  return rgba;
}

Uint8List _rectangle({int gap = 0}) {
  final luma = _paper(_width, _height);
  for (var y = 8; y < 33; y++) {
    for (var x = 8; x < 40; x++) {
      if (x < 11 ||
          x >= 37 ||
          y >= 30 ||
          (y < 11 && (x < 21 || x >= 21 + gap))) {
        luma[y * _width + x] = 0;
      }
    }
  }
  return _cleanGray(luma, _width, _height).ink;
}

void main() {
  test('recovers a faint frame side in a gutter on any edge', () {
    const side = 100;
    for (var turn = 0; turn < 4; turn++) {
      for (final strokeWidth in [0, 1, 2, 3]) {
        final luma = Uint8List(side * side);
        for (var y = 0; y < side; y++) {
          for (var x = 0; x < side; x++) {
            final (u, v) = switch (turn) {
              0 => (x, y),
              1 => (y, side - 1 - x),
              2 => (side - 1 - x, side - 1 - y),
              _ => (side - 1 - y, x),
            };
            final onHorizontal = u >= 13 && u <= 85 && (v == 17 || v == 86);
            final onRight = u == 85 && v >= 17 && v <= 86;
            final onFaintSide =
                u >= 13 && u < 13 + strokeWidth && v > 17 && v < 86;
            final paper = 128 + (2 * u).clamp(0, 100);
            luma[y * side + x] = onHorizontal || onRight
                ? 0
                : paper - (onFaintSide ? 10 : 0);
          }
        }
        final lines = _cleanGray(luma, side, side);
        final zones = buildZones(lines.ink, side, side);
        final faintSide = strokeWidth > 0;
        expect(
          zones.zoneCount,
          faintSide ? 2 : 1,
          reason: 'turn $turn, stroke width $strokeWidth',
        );
        final (x, y) = switch (turn) {
          0 => (13, 50),
          1 => (49, 13),
          2 => (86, 49),
          _ => (50, 86),
        };
        final sample = y * side + x;
        expect(lines.ink[sample], faintSide ? 1 : 0);
        expect(lines.gray[sample] == 255, !faintSide);
        if (!faintSide) expect(lines.inkPixels, 214);
      }
    }
  });

  test('recovers the open compartment beside an already sealed one', () {
    const side = 100;
    final luma = _paper(side, side);
    for (var y = 0; y < side; y++) {
      for (var x = 0; x < side; x++) {
        final horizontal = x >= 20 && x <= 85 && (y == 17 || y == 86);
        final vertical = (x == 35 || x == 85) && y >= 17 && y <= 86;
        final faint = x == 20 && y > 17 && y < 86;
        luma[y * side + x] = horizontal || vertical
            ? 0
            : 128 + (2 * x).clamp(0, 100) - (faint ? 10 : 0);
      }
    }
    final zones = buildZones(_cleanGray(luma, side, side).ink, side, side);
    final wall = zones.zoneAt(30, 50, radius: 0);
    final margin = zones.zoneAt(10, 50, radius: 0);
    expect(margin, isNotNull);
    expect(wall, isNotNull);
    expect(wall, isNot(margin));
    expect(zones.zoneAt(50, 50, radius: 0), isNot(wall));
  });

  test('prefills a recovered compartment in a dominant frame', () {
    const side = 100;
    final rgba = _colorPhoto(side, side, (x, y) {
      final horizontal = x >= 5 && x <= 94 && (y == 5 || y == 94);
      final vertical = (x == 28 || x == 94) && y >= 5 && y <= 94;
      if (horizontal || vertical) return 0xff000000;
      if (y > 5 && y < 94) {
        if (x == 5) return 0xffbebebe;
        // Match the paper luma and leave room for both ridge shoulders.
        if (x >= 9 && x < 28) return 0xfff9aecf;
      }
      return 0xffc8c8c8;
    });
    final lines = cleanLineArt(rgba, side, side);
    final zones = buildZones(lines.ink, side, side);
    final wall = zones.zoneAt(15, 50, radius: 0);
    final margin = zones.zoneAt(1, 50, radius: 0);
    expect(zones.zoneCount, 3);
    expect(wall, isNotNull);
    expect(margin, isNotNull);
    expect(wall, isNot(margin));
    expect(lines.frame?[50 * side + 1], 2);
    expect(lines.frame?[50 * side + 15], 0);
    expect(detectPrefilledZones(lines, rgba, zones).map((fill) => fill.zone), [
      wall,
    ]);
  });

  test('gutter recovery preserves distant white balance and prefill', () {
    const width = 200, height = 180, row = 90;
    Uint8List photo({required bool faintSide}) =>
        _colorPhoto(width, height, (x, y) {
          final horizontal = x >= 13 && x <= 158 && (y == 22 || y == 151);
          final vertical = (x == 60 || x == 158) && y >= 22 && y <= 151;
          if (horizontal || vertical) return 0xff000000;
          if (x > 60 && x < 158 && y > 22 && y < 151) return 0xffdf91b9;
          final faint = faintSide && x == 13 && y > 22 && y < 151;
          final light = (2 * x).clamp(0, 100) - (faint ? 10 : 0);
          return 0xff000000 |
              (146 + light) << 16 |
              (120 + light) << 8 |
              (70 + light);
        });

    final open = photo(faintSide: false);
    final faint = photo(faintSide: true);
    final base = cleanLineArt(open, width, height);
    final recovered = cleanLineArt(faint, width, height);
    final openZones = buildZones(base.ink, width, height);
    final recoveredZones = buildZones(recovered.ink, width, height);
    expect(openZones.zoneCount, 2);
    expect(recoveredZones.zoneCount, 3);

    for (final x in [80, 110, 150, 175]) {
      final pixel = row * width + x;
      expect(
        deltaE76(
          recovered.paperColor.labAt(faint, pixel),
          base.paperColor.labAt(open, pixel),
        ),
        0,
      );
      expect(
        recovered.paperColor.colorExtent.contains(pixel),
        base.paperColor.colorExtent.contains(pixel),
      );
    }

    final baseFill = detectPrefilledZones(base, open, openZones).single;
    final fill = detectPrefilledZones(recovered, faint, recoveredZones).single;
    expect(baseFill.zone, openZones.zoneAt(110, row));
    expect(fill.zone, recoveredZones.zoneAt(110, row));
    expect(fill.colorFraction, baseFill.colorFraction);
    expect(deltaE76(fill.color, baseFill.color), 0);
  });

  test('follows a faint frame ridge beyond the reach of either endpoint', () {
    const width = 300, height = 300;
    final luma = _paper(width, height);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final horizontal = x >= 23 && x <= 265 && (y == 40 || y == 260);
        final right = x == 265 && y >= 40 && y <= 260;
        final faint = x == 23 && y > 40 && y < 260;
        luma[y * width + x] = horizontal || right
            ? 0
            : 128 + (2 * x).clamp(0, 100) - (faint ? 10 : 0);
      }
    }
    final lines = _cleanGray(luma, width, height);
    final zones = buildZones(lines.ink, width, height);
    final wall = zones.zoneAt(100, 150, radius: 0);
    final margin = zones.zoneAt(10, 150, radius: 0);
    expect(lines.ink[150 * width + 23], 1);
    expect(wall, isNotNull);
    expect(margin, isNotNull);
    expect(wall, isNot(margin));
  });

  final gaussian = [
    for (var x = 0; x <= 13; x++) (24 * math.exp(-x * x / (2 * 3 * 3))).round(),
  ];
  for (final (name, stripe, paperLuma, trough) in [
    ('pink marker', 0xffd868a1, null, const <int>[]), // Luma 144.
    ('dark pink marker', 0xff630a36, null, const <int>[]),
    ('dark purple marker on white paper', 0xff2d172d, 255, const <int>[]),
    ('two-sided shadow', null, 154, const [10, 9, 8, 6, 4, 2, 1]),
    ('Gaussian shadow', null, 200, gaussian),
  ]) {
    test('an open frame stays open beside a $name', () {
      const side = 100;
      final rgba = _colorPhoto(side, side, (x, y) {
        final horizontal = x >= 13 && x <= 85 && (y == 17 || y == 86);
        final right = x == 85 && y >= 17 && y <= 86;
        if (horizontal || right) return 0xff000000;
        final paper = paperLuma ?? 128 + (2 * x).clamp(0, 100);
        var shade = 0;
        if (y > 17 && y < 86) {
          final distance = (x - 13).abs();
          if (distance == 0 && stripe != null) return stripe;
          if (distance < trough.length) shade = trough[distance];
        }
        final gray = paper - shade;
        return 0xff000000 | gray << 16 | gray << 8 | gray;
      });
      final lines = cleanLineArt(rgba, side, side);
      expect(lines.inkPixels, 214);
      expect(lines.ink[50 * side + 13], 0);
      expect(lines.colorMask[50 * side + 13], stripe == null ? 0 : 1);
      final zones = buildZones(lines.ink, side, side);
      expect(zones.zoneCount, 1);
      expect(detectPrefilledZones(lines, rgba, zones), isEmpty);
    });
  }

  test('Gaussian shadows do not add closures across the width sweep', () {
    for (final paper in [150, 180, 200, 230]) {
      for (final depth in [10, 16, 24, 32, 48]) {
        for (final sigma in [1.5, 2.0, 3.0, 4.0, 6.0]) {
          for (final offset in [0.0, 0.25, 0.5]) {
            // This deep, narrow trough was already ink in the base cleaner.
            final baseCloses =
                paper == 150 && depth == 48 && sigma == 1.5 && offset == 0;
            _checkFrameShadow(100, paper, depth, sigma, offset, baseCloses);
          }
        }
      }
    }
    for (final paper in [150, 180, 200, 230]) {
      for (final offset in [0.0, 0.25, 0.5]) {
        _checkFrameShadow(400, paper, 48, 12, offset, false);
      }
    }
  });

  test('wide gutter shadows do not close open frames at photo resolution', () {
    final closingCases = <String>[];
    for (final paper in [200, 220]) {
      for (final depth in [32, 48]) {
        for (final sigma in [8.0, 10.0, 12.0]) {
          for (final offset in [0.0, 0.5]) {
            if (_checkFrameShadow(
              1000,
              paper,
              depth,
              sigma,
              offset,
              false,
              collectClosures: true,
            )) {
              closingCases.add(
                'paper=$paper depth=$depth sigma=$sigma offset=$offset',
              );
            }
          }
        }
      }
    }
    // Ink Lab 1.7.0 (8a7e3af, before frame recovery) already closes exactly
    // these six: a 48-level shadow σ ≤ 10 is dark enough for the base Bradley
    // pass to call it ink. Recovery must not add any closure on top of them.
    const closedByBase = <String>{
      'paper=200 depth=48 sigma=8.0 offset=0.0',
      'paper=200 depth=48 sigma=8.0 offset=0.5',
      'paper=200 depth=48 sigma=10.0 offset=0.0',
      'paper=200 depth=48 sigma=10.0 offset=0.5',
      'paper=220 depth=48 sigma=8.0 offset=0.0',
      'paper=220 depth=48 sigma=8.0 offset=0.5',
    };
    expect(
      closingCases.toSet().difference(closedByBase),
      isEmpty,
      reason: 'Closures not present in 1.7.0: $closingCases',
    );
  });

  test('a faint gutter stroke closes an open frame at photo resolution', () {
    const side = 1000;
    const left = side * 13 ~/ 100;
    const right = side * 85 ~/ 100;
    const top = side * 17 ~/ 100;
    const bottom = side * 86 ~/ 100;
    final luma = Uint8List(side * side);
    for (var y = 0, i = 0; y < side; y++) {
      for (var x = 0; x < side; x++, i++) {
        final horizontal = x >= left && x <= right && (y == top || y == bottom);
        final vertical = x == right && y >= top && y <= bottom;
        final stroke = (24 * math.exp(-math.pow(x - left, 2) / 2)).round();
        final gutterGradient = (20 * math.exp(-math.pow(x - left, 2) / 200))
            .round();
        luma[i] = horizontal || vertical
            ? 0
            : 220 - (y > top && y < bottom ? stroke + gutterGradient : 0);
      }
    }
    final lines = _cleanGray(luma, side, side);
    final zones = buildZones(lines.ink, side, side);
    expect(zones.zoneCount, 2);
    expect(
      zones.zoneAt(left + 15, side ~/ 2),
      isNot(zones.zoneAt(left - 15, side ~/ 2)),
    );
  });

  test('dark marker fills stay white while black outlines keep four zones', () {
    const width = 140, height = 50;
    const colors = [0xff4a1029, 0xff103d22, 0xffad171c, 0xff0f1948];
    final rgba = Uint8List(width * height * 4);
    final expectedInk = Uint8List(width * height);
    for (var y = 0, i = 0; y < height; y++) {
      for (var x = 0; x < width; x++, i++) {
        final inside = x >= 5 && x < 133 && y >= 5 && y < 45;
        final ink =
            inside && (y < 8 || y >= 42 || (x - 5) % 31 < 3 || x >= 129);
        expectedInk[i] = ink ? 1 : 0;
        final rgb = colorIntToRgb(
          ink
              ? 0xff000000
              : inside
              ? colors[(x - 5) ~/ 31]
              : 0xffffffff,
        );
        rgba.setAll(i * 4, [rgb.r, rgb.g, rgb.b, 255]);
      }
    }
    final lines = cleanLineArt(rgba, width, height);
    expect(lines.ink, expectedInk);
    for (var i = 0; i < expectedInk.length; i++) {
      expect(lines.gray[i], expectedInk[i] == 0 ? 255 : 0);
    }
    final zones = buildZones(lines.ink, width, height);
    expect(zones.zoneCount, 5);
    final detected = detectPrefilledZones(lines, rgba, zones);
    expect(detected.map((zone) => zone.colorFraction), [1, 1, 1, 1]);
    for (var i = 0; i < colors.length; i++) {
      expect(
        deltaE76(detected[i].color, colorIntToLab(colors[i])),
        lessThan(1),
      );
    }

    for (var y = 8; y < 42; y++) {
      rgba.fillRange((y * width + 115) * 4, (y * width + 129) * 4, 255);
    }
    final partial = cleanLineArt(rgba, width, height);
    final analysis = analyzeZonePhotoColors(partial, rgba, zones);
    expect(analysis.prefilledZones.length, 3);
    final navy = analysis.forZone(zones.zoneAt(102, 20)!);
    expect(navy.colorFraction, 0.5);
    expect(deltaE76(navy.color!, colorIntToLab(colors.last)), lessThan(1));
    expect(analysis.forZone(zones.zoneAt(0, 0)!), (
      colorFraction: 0.0,
      color: null,
    ));
  });

  test('warm paper and a neutral shadow never count as marker color', () {
    const width = 90, height = 70;
    final rgba = Uint8List(width * height * 4);
    final warmPaper = [255, 227, 181];
    for (var y = 0, i = 0; y < height; y++) {
      for (var x = 0; x < width; x++, i += 4) {
        final illumination = x < 35 ? 0.22 : 1.0;
        final outline =
            (x == 10 || x == 78) && y >= 10 && y <= 60 ||
            (y == 10 || y == 60) && x >= 10 && x <= 78;
        for (var c = 0; c < 3; c++) {
          final light = linearizeSrgbChannel(warmPaper[c] / 255);
          rgba[i + c] = outline
              ? 0
              : (255 * encodeSrgbChannel(light * illumination)).round();
        }
        rgba[i + 3] = 255;
      }
    }
    final lines = cleanLineArt(rgba, width, height);
    expect(lines.paperColor.colorPixels, 0);
    expect(lines.ink[35 * width + 10], 1);
    final zones = buildZones(lines.ink, width, height);
    expect(detectPrefilledZones(lines, rgba, zones), isEmpty);
    expect(
      deltaE76(lines.paperColor.labAt(rgba, 80), const LabColor(100, 0, 0)),
      lessThan(0.1),
    );
    final shadow = lines.paperColor.labAt(rgba, 5);
    expect(shadow.l, lessThan(70));
    expect(shadow.a.abs(), lessThan(1));
    expect(shadow.b.abs(), lessThan(1));
  });

  test('a phone shadow with a different white point stays uncolored', () {
    const width = 90, height = 70;
    final rgba = Uint8List(width * height * 4);
    for (var y = 0, i = 0; y < height; y++) {
      for (var x = 0; x < width; x++, i += 4) {
        rgba.setAll(
          i,
          x == 12
              ? [0, 0, 0, 255]
              : x < 42
              ? [102, 106, 126, 255]
              : [232, 214, 186, 255],
        );
      }
    }
    final lines = cleanLineArt(rgba, width, height);
    expect(lines.paperColor.colorPixels, 0);
    expect(
      detectPrefilledZones(lines, rgba, buildZones(lines.ink, width, height)),
      isEmpty,
    );
  });

  const pastelFill = 0xffe6e2d5, plainPaper = 0xfffafafa;
  for (final (name, rimColor) in [
    ('a soft warm shadow across a closed outline stays uncolored', null),
    ('a flat warm pastel inside the same outline is detected', pastelFill),
    ('a flat warm pastel with a one-pixel paper rim is detected', plainPaper),
    ('a flat warm pastel with a one-pixel tinted rim is detected', 0xfff0eee8),
  ]) {
    test(name, () {
      const side = 624;
      const left = 120, right = 135, top = 100, bottom = 136;
      final rgba = _colorPhoto(side, side, (x, y) {
        final inside = x >= left && x <= right && y >= top && y <= bottom;
        if (inside && (x == left || x == right || y == top || y == bottom)) {
          return 0xff000000;
        }
        if (rimColor != null) {
          if (!inside) return plainPaper;
          final onRim =
              x == left + 1 ||
              x == right - 1 ||
              y == top + 1 ||
              y == bottom - 1;
          return onRim ? rimColor : pastelFill;
        }
        // The shadow reaches 8 ΔE76 near the ink and keeps deepening inward.
        final shade = 1 / (1 + math.exp((x - right) / 1.5));
        return RgbColor(
          (250 - 25 * shade).round(),
          (250 - 29 * shade).round(),
          (250 - 40 * shade).round(),
        ).colorInt;
      });
      final lines = cleanLineArt(rgba, side, side);
      final zones = buildZones(lines.ink, side, side);
      final interior = zones.zoneAt((left + right) ~/ 2, (top + bottom) ~/ 2);
      expect(interior, isNotNull);
      expect(interior, isNot(zones.backgroundZone));
      final fills = detectPrefilledZones(lines, rgba, zones);
      expect(
        fills.map((fill) => fill.zone),
        rimColor == null ? isEmpty : [interior],
      );
      if (rimColor == plainPaper) expect(fills.single.colorFraction, 396 / 490);
    });
  }

  test('pale lavender and pastel blue are detected on lilac paper', () {
    const width = 126, height = 72;
    final rgba = _colorPhoto(width, height, (x, y) {
      if (x >= 8 && x < 118 && y >= 11 && y < 61) {
        if (x < 11 ||
            x >= 115 ||
            y < 14 ||
            y >= 58 ||
            (x >= 43 && x < 46) ||
            (x >= 81 && x < 84)) {
          return 0xff000000;
        }
        if (x < 43) return 0xffb5a0ca;
        if (x < 81) return 0xffabc3d5;
      }
      return 0xffdecfeb;
    });
    final lines = cleanLineArt(rgba, width, height);
    final zones = buildZones(lines.ink, width, height);
    final detected = detectPrefilledZones(lines, rgba, zones);
    expect(detected.map((zone) => zone.zone), [
      zones.zoneAt(25, 30),
      zones.zoneAt(62, 30),
    ]);
  });

  test('unpainted lilac paper stays uncolored under uneven light', () {
    const width = 90, height = 72;
    final rgba = _colorPhoto(width, height, (x, y) {
      if (x >= 13 &&
          x < 77 &&
          y >= 13 &&
          y < 59 &&
          (x < 16 || x >= 74 || y < 16 || y >= 56)) {
        return 0xff000000;
      }
      final shade = x ~/ 4;
      return RgbColor(222 - shade, 207 - shade, 235 - shade).colorInt;
    });
    final lines = cleanLineArt(rgba, width, height);
    final zones = buildZones(lines.ink, width, height);
    expect(detectPrefilledZones(lines, rgba, zones), isEmpty);
  });

  test('wide dark green with variable chroma does not become ink specks', () {
    const width = 94, height = 78;
    final rgba = _colorPhoto(width, height, (x, y) {
      if (x < 16 || x >= 78 || y < 15 || y >= 63) return 0xffc9bdce;
      if (x < 19 || x >= 75 || y < 18 || y >= 60) return 0xff000000;
      final variation = (x + 2 * y) % 7;
      return RgbColor(30 + variation, 55 - variation, 56).colorInt;
    });
    final lines = cleanLineArt(rgba, width, height);
    expect(lines.ink[38 * width + 17], 1);
    for (var y = 22; y < 56; y++) {
      for (var x = 23; x < 71; x++) {
        expect(lines.ink[y * width + x], 0, reason: '($x, $y)');
      }
    }
    final zones = buildZones(lines.ink, width, height);
    final detected = detectPrefilledZones(lines, rgba, zones);
    expect(detected.single.zone, zones.zoneAt(45, 37));
  });

  test('a colored zone that touches the image edge is never offered', () {
    const width = 96, height = 72;
    final rgba = _colorPhoto(width, height, (x, y) {
      if (x >= 30 || y >= 31) return 0xffdecfeb;
      if (x >= 27 || y >= 28) return 0xff000000;
      return 0xffc64678;
    });
    final lines = cleanLineArt(rgba, width, height);
    final zones = buildZones(lines.ink, width, height);
    expect(zones.zoneAt(10, 10), isNot(zones.zoneAt(60, 30)));
    expect(detectPrefilledZones(lines, rgba, zones), isEmpty);
  });

  test('only a thin, nearly full-page frame excludes exterior shapes', () {
    const width = 150, height = 100;
    final rgba = _colorPhoto(width, height, (x, y) {
      if (x >= 4 &&
          x < 128 &&
          y >= 7 &&
          y < 93 &&
          (x < 7 || x >= 125 || y < 10 || y >= 90)) {
        return 0xff000000;
      }
      if (x >= 132 && x < 147 && y >= 38 && y < 67) {
        if (x < 134 || x >= 145 || y < 40 || y >= 65) return 0xff000000;
        return 0xff74a00c;
      }
      return 0xfff4ede0;
    });
    final lines = cleanLineArt(rgba, width, height);
    final zones = buildZones(lines.ink, width, height);
    expect(lines.frame, isNotNull);
    expect(zones.zoneAt(139, 51), isNot(zones.zoneAt(0, 0)));
    expect(detectPrefilledZones(lines, rgba, zones), isEmpty);
  });

  test('two independent painted figures inside the crop both count', () {
    const width = 126, height = 100;
    final rgba = _colorPhoto(width, height, (x, y) {
      if (x >= 8 && x < 97 && y >= 9 && y < 91) {
        if (x < 11 || x >= 94 || y < 12 || y >= 88) return 0xff101010;
        return 0xffc64678;
      }
      if (x >= 102 && x < 121 && y >= 38 && y < 67) {
        if (x < 105 || x >= 118 || y < 41 || y >= 64) return 0xff101010;
        return 0xff74a00c;
      }
      return 0xfff4ede0;
    });
    final lines = cleanLineArt(rgba, width, height);
    final zones = buildZones(lines.ink, width, height);
    expect(lines.frame, isNull);
    expect(
      detectPrefilledZones(lines, rgba, zones).map((fill) => fill.zone),
      unorderedEquals([zones.zoneAt(45, 50), zones.zoneAt(111, 51)]),
    );
  });

  for (final (name, pigment) in [
    ('maroon', 0xff39262f),
    ('navy', 0xff293343),
    ('muted purple', 0xff3c3042),
    ('green', 0xff283a29),
  ]) {
    test('a broad dark $name fill leaves the printed ink intact', () {
      const width = 110, height = 84;
      final rgba = _colorPhoto(width, height, (x, y) {
        if (x >= 13 && x < 72 && y >= 15 && y < 68) {
          if (x < 16 || x >= 69 || y < 18 || y >= 65) return 0xff111111;
          final shade = (x + 2 * y) % 5 - 2;
          return RgbColor(
            (pigment >> 16 & 255) + shade,
            (pigment >> 8 & 255) + shade,
            (pigment & 255) + shade,
          ).colorInt;
        }
        if (x >= 78 && x < 98 && y >= 24 && y < 59) return 0xff303030;
        if (x == 103 && y >= 24 && y < 59) return pigment;
        return 0xfffafafa;
      });
      final lines = cleanLineArt(rgba, width, height);
      for (var y = 18; y < 65; y++) {
        for (var x = 16; x < 69; x++) {
          expect(lines.ink[y * width + x], 0, reason: '($x, $y)');
        }
      }
      expect(lines.ink[42 * width + 14], 1);
      expect(lines.ink[42 * width + 86], 1);
      expect(lines.ink[42 * width + 103], 1);
      final zones = buildZones(lines.ink, width, height);
      expect(
        detectPrefilledZones(lines, rgba, zones).single.zone,
        zones.zoneAt(45, 42),
      );
    });
  }

  test('a small color mark does not hide an outlined navy fill', () {
    const width = 110, height = 84;
    final rgba = _colorPhoto(width, height, (x, y) {
      if (x >= 13 && x < 97 && y >= 15 && y < 68) {
        if (x < 16 || x >= 94 || y < 18 || y >= 65 || x >= 69 && x < 72) {
          return 0xff111111;
        }
        if (x < 69) return 0xff293343;
        if (x >= 79 && x < 85 && y >= 40 && y < 46) return 0xffd12a61;
      }
      return 0xfff9f4ee;
    });
    final lines = cleanLineArt(rgba, width, height);
    expect(lines.ink[42 * width + 70], 1);
    expect(lines.colorMask[42 * width + 81], 1);
    expect(lines.ink[42 * width + 45], 0);
    final zones = buildZones(lines.ink, width, height);
    expect(
      detectPrefilledZones(lines, rgba, zones).single.zone,
      zones.zoneAt(45, 42),
    );
  });

  test('a small neutral reflection does not unbalance warm paper', () {
    const width = 110, height = 84;
    final rgba = _colorPhoto(width, height, (x, y) {
      if (x >= 4 &&
          x < 106 &&
          y >= 4 &&
          y < 80 &&
          (x < 7 || x >= 103 || y < 7 || y >= 77)) {
        return 0xff111111;
      }
      if (x >= 44 && x < 46 && y >= 42 && y < 44) return 0xffffffff;
      return 0xffffcd87;
    });
    final lines = cleanLineArt(rgba, width, height);
    expect(lines.frame, isNotNull);
    expect(lines.paperColor.colorPixels, 0);
    expect(
      deltaE76(
        lines.paperColor.labAt(rgba, 40 * width + 40),
        const LabColor(100, 0, 0),
      ),
      lessThan(0.1),
    );
    final zones = buildZones(lines.ink, width, height);
    expect(detectPrefilledZones(lines, rgba, zones), isEmpty);
  });

  test('strong warm paper is neutral even inside printed outlines', () {
    const width = 110, height = 84;
    final rgba = _colorPhoto(width, height, (x, y) {
      if (x >= 13 &&
          x < 94 &&
          y >= 15 &&
          y < 68 &&
          (x < 16 || x >= 91 || y < 18 || y >= 65)) {
        return 0xff111111;
      }
      return 0xffffcd87;
    });
    final lines = cleanLineArt(rgba, width, height);
    expect(lines.paperColor.colorPixels, 0);
    final zones = buildZones(lines.ink, width, height);
    expect(detectPrefilledZones(lines, rgba, zones), isEmpty);
  });

  test('the same pigment matches the same marker on both sides of shade', () {
    const width = 216, height = 110;
    const pigment = RgbColor(178, 109, 91);
    const litWhite = RgbColor(255, 232, 210);
    const shadedWhite = RgbColor(161, 168, 180);
    int under(int color, int light) =>
        (255 *
                encodeSrgbChannel(
                  linearizeSrgbChannel(color / 255) *
                      linearizeSrgbChannel(light / 255),
                ))
            .round();
    final rgba = _colorPhoto(width, height, (x, y) {
      final left = x < width ~/ 2;
      final white = left ? litWhite : shadedWhite;
      final localX = x % (width ~/ 2);
      if (localX < 21 || localX >= 79 || y < 23 || y >= 84) {
        return white.colorInt;
      }
      if (localX < 24 || localX >= 76 || y < 26 || y >= 81) {
        return 0xff101010;
      }
      return RgbColor(
        under(pigment.r, white.r),
        under(pigment.g, white.g),
        under(pigment.b, white.b),
      ).colorInt;
    });
    MarkerColor marker(String code, String hex) => MarkerColor(
      newCode: code,
      newName: code,
      oldCode: code,
      oldName: code,
      hex: hex,
      sets: const [],
    );
    final target = marker('target', '#b26d5b');
    final shadowMatch = marker('shadow', '#6b4641');
    final lines = cleanLineArt(rgba, width, height);
    final zones = buildZones(lines.ink, width, height);
    final fills = detectPrefilledZones(lines, rgba, zones);
    expect(
      fills.map((fill) => fill.zone),
      unorderedEquals([zones.zoneAt(48, 50), zones.zoneAt(156, 50)]),
    );
    expect(
      fills.map((fill) => deltaE76(fill.color, hexToLab(target.hex))),
      everyElement(lessThan(3)),
    );
    expect(matchPrefilledZones(fills, [shadowMatch, target]).values, [
      target,
      target,
    ]);
  });

  test('equidistant local whites use the first grid cell in photo order', () {
    const width = 96, height = 96;
    final rgba = _colorPhoto(width, height, (x, y) {
      if (x >= 36 && x < 48 && y >= 36 && y < 48) {
        if (x < 38 || x >= 46 || y < 38 || y >= 46) return 0xff000000;
        return 0xffa95473;
      }
      return y < 36 ? 0xffe0e0e0 : 0xfff6f6f6;
    });
    final lines = cleanLineArt(rgba, width, height);
    final zones = buildZones(lines.ink, width, height, k: 0);
    final fill = detectPrefilledZones(lines, rgba, zones).single;
    expect(fill.zone, zones.zoneAt(42, 42));

    const pigment = 42 * width + 42;
    final first = lines.paperColor.localLabAt(pigment, 30 * width + 42);
    final later = lines.paperColor.localLabAt(pigment, 42 * width + 30);
    expect(first.l.round(), isNot(later.l.round()));
    expect(
      (fill.color.l, fill.color.a, fill.color.b),
      (first.l.round(), first.a.round(), first.b.round()),
    );
  });

  test('a low-chroma pastel is independent of a saturated neighbor', () {
    const width = 124, height = 94;
    const pastel = 0xffe6e2d5;
    PrefilledZone detect(bool vivid) {
      final rgba = _colorPhoto(width, height, (x, y) {
        if (x < 17 || x >= 111 || y < 12 || y >= 79) return 0xfffafafa;
        if (x < 20 || x >= 108 || y < 15 || y >= 76 || x >= 74 && x < 77) {
          return 0xff111111;
        }
        return x < 74
            ? pastel
            : vivid
            ? 0xffdb2579
            : 0xfffafafa;
      });
      final lines = cleanLineArt(rgba, width, height);
      final zones = buildZones(lines.ink, width, height);
      final detected = detectPrefilledZones(lines, rgba, zones);
      expect(detected, hasLength(vivid ? 2 : 1));
      return detected.singleWhere((fill) => fill.zone == zones.zoneAt(42, 42));
    }

    final alone = detect(false);
    final together = detect(true);
    expect(together.colorFraction, alone.colorFraction);
    expect(deltaE76(together.color, alone.color), lessThan(1.5));
    final color = alone.color;
    expect(color.a * color.a + color.b * color.b, inInclusiveRange(25, 64));
  });

  test(
    'cleaning again reuses photo color analysis without modifying its mask',
    () {
      const width = 110, height = 84;
      final rgba = _colorPhoto(width, height, (x, y) {
        if (x > 12 && x < 80 && y > 16 && y < 68) return 0xff39262f;
        return 0xfff9f2ee;
      });
      final photo = LineArtPhoto(rgba, width, height);
      final first = photo.clean(const LineArtParams());
      final oldMask = Uint8List.fromList(first.colorMask);
      const settings = LineArtParams(bradleyT: 0.06, k: 3);
      final updated = photo.clean(settings);
      final fresh = cleanLineArt(rgba, width, height, params: settings);
      expect(identical(first.paperColor, updated.paperColor), isTrue);
      expect(first.colorMask, oldMask);
      expect(updated.ink, fresh.ink);
      expect(updated.gray, fresh.gray);
      expect(updated.colorMask, fresh.colorMask);
    },
  );

  test('el rectángulo cerrado tiene interior y fondo con k=0', () {
    final zones = buildZones(_rectangle(), _width, _height, k: 0);
    expect(zones.zoneCount, 2);
    expect(zones.labels[0], 1);
    expect(zones.labels[20 * _width + 20], 2);
  });

  for (var gap = 1; gap <= 3; gap++) {
    test('el hueco de $gap px se cierra con ceil(hueco/2) pasadas', () {
      final ink = _rectangle(gap: gap);
      final closesAt = (gap + 1) ~/ 2;
      expect(buildZones(ink, _width, _height).zoneCount, closesAt == 1 ? 2 : 1);
      for (var k = 0; k <= 3; k++) {
        final zones = buildZones(ink, _width, _height, k: k);
        expect(zones.zoneCount, k < closesAt ? 1 : 2, reason: 'k=$k');
      }
    });
  }

  test('la conectividad 4 no cruza una diagonal de un píxel', () {
    const size = 15;
    final luma = _paper(size, size);
    for (var i = 0; i < size; i++) {
      luma[i * (size + 1)] = 0;
    }
    final ink = _cleanGray(luma, size, size).ink;
    final zones = buildZones(ink, size, size, k: 0);
    expect(zones.zoneCount, 2);
    expect(zones.labels[1], isNot(zones.labels[size]));
  });

  test('el crecimiento cubre todo el papel y desempata por etiqueta menor', () {
    const width = 21;
    const height = 17;
    const gap = 8 * width + 10;
    final ink = Uint8List(width * height)
      ..fillRange(8 * width, 9 * width, 1)
      ..[gap] = 0;
    final forward = buildZones(ink, width, height);
    final reverse = buildZones(ink, width, height, k: 1, reverseGrowth: true);
    expect(forward.zoneCount, 2);
    expect(forward.labels[gap - width], 1);
    expect(forward.labels[gap + width], 2);
    expect(forward.labels[gap], 1);
    expect(reverse.labels[gap], 1);
    expect(forward.labels, orderedEquals(reverse.labels));
    expect(forward.areas, [width - 1, width * 8 + 1, width * 8]);
    expect(forward.boundsForZone(1), (minX: 0, minY: 0, maxX: 20, maxY: 8));
    expect(forward.boundsForZone(2), (minX: 0, minY: 9, maxX: 20, maxY: 16));
    expect(forward.boundsForZone(0), isNull);
    for (var i = 0; i < ink.length; i++) {
      expect(forward.labels[i] == 0, ink[i] == 1, reason: 'píxel $i');
    }
  });

  test('zoneAt encuentra el papel cercano y desempata por etiqueta', () {
    const width = 21;
    const height = 22;
    final ink = Uint8List(width * height);
    for (var y = 0; y < height; y++) {
      ink.fillRange(y * width + 3, y * width + 18, 1);
    }
    final zones = buildZones(ink, width, height);
    expect(zones.zoneAt(1, 2), 1);
    expect(zones.zoneAt(3, 2), 1);
    expect(zones.zoneAt(14, 2), 2);
    expect(zones.zoneAt(8, 2), 1);
    expect(zones.zoneAt(9, 2), isNull);
    expect(zones.zoneAt(10, 2, radius: 8), 1);
    expect(zones.zoneAt(3, 2, radius: 0), isNull);
    expect(zones.zoneAt(-1, 2), isNull);
    expect(zones.backgroundZone, 1);
  });

  test('zoneAt prefiere la etiqueta menor aunque la visite después', () {
    final zones = buildZones(
      Uint8List.fromList([
        0,
        1,
        1,
        1,
        1,
        0,
        1,
        1,
        1,
        1,
        0,
        1,
        0,
        1,
        1,
        0,
        1,
        1,
        1,
        1,
        0,
        0,
        0,
        1,
        1,
      ]),
      5,
      5,
      k: 0,
    );
    expect(zones.zoneAt(2, 2), 2);
    expect(zones.zoneAt(2, 4), 1);
    expect(zones.zoneAt(2, 3, radius: 1), 1);
  });

  test('el fondo se identifica por el perímetro y el área mínima', () {
    final split = buildZones(
      Uint8List.fromList([
        for (var y = 0; y < 64; y++) ...[0, 1, 0, 0, 0],
      ]),
      5,
      64,
      k: 0,
    );
    expect(split.backgroundZone, 2);
    final enclosed = buildZones(
      Uint8List.fromList([1, 0, 1, 1, 1, 1, 1, 1, 1]),
      3,
      3,
    );
    expect(enclosed.zoneCount, 1);
    expect(enclosed.backgroundZone, isNull);
    final inkBorder = buildZones(
      Uint8List.fromList([1, 1, 1, 1, 0, 1, 1, 1, 1]),
      3,
      3,
    );
    expect(inkBorder.zoneCount, 1);
    expect(inkBorder.backgroundZone, isNull);
  });

  test('cuenta la zona pequeña sin semilla y etiqueta su papel aislado', () {
    const size = 7;
    final ink = Uint8List(size * size);
    for (var y = 2; y <= 4; y++) {
      for (var x = 2; x <= 4; x++) {
        if (x != 3 || y != 3) ink[y * size + x] = 1;
      }
    }
    final baseline = buildZones(ink, size, size, k: 0);
    final closed = buildZones(ink, size, size, k: 1, baseline: baseline);
    expect(closed.zoneCount, 2);
    expect(closed.smallZoneCount, 2);
    expect(closed.lostSmallZoneCount, 1);
    expect(closed.labels[3 * size + 3], isNot(0));
    expect(closed.labels[3 * size + 3], isNot(closed.labels[0]));
  });

  test('se quitan las motas grises y se conserva el ojo negro', () {
    final luma = _paper(_width, _height)
      ..[5 * _width + 5] = 145
      ..fillRange(8 * _width + 9, 8 * _width + 11, 135);
    for (var y = 20; y < 23; y++) {
      luma.fillRange(y * _width + 20, y * _width + 23, 0);
    }
    final result = _cleanGray(
      luma,
      _width,
      _height,
      params: const LineArtParams(minSpeck: 10),
    );
    expect(result.inkPixels, 9);
    expect(result.gray[5 * _width + 5], 255);
    expect(result.gray[21 * _width + 21], 0);
    final noFilter = _cleanGray(
      luma,
      _width,
      _height,
      params: const LineArtParams(minSpeck: 0),
    );
    expect(noFilter.inkPixels, 12);
    expect(noFilter.gray[5 * _width + 5], inInclusiveRange(1, 254));
  });

  test('negros fotografiados de 40×40 conservan todo el interior', () {
    const width = 128;
    const height = 80;
    final luma = Uint8List(width * height);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        luma[y * width + x] = 230 - 40 * x ~/ (width - 1);
      }
    }
    for (var y = 20; y < 60; y++) {
      luma.fillRange(y * width + 16, y * width + 56, 50);
      // Con el suelo al 28 %, una luminancia de 70 ya puede no ser tinta sólida.
      luma.fillRange(y * width + 72, y * width + 112, 60);
    }
    final lines = _cleanGray(luma, width, height);
    expect(lines.inkPixels, 3200);
    for (var y = 20; y < 60; y++) {
      for (final x in [16, 72]) {
        final start = y * width + x;
        expect(lines.ink.getRange(start, start + 40), everyElement(1));
        expect(
          lines.gray.getRange(start, start + 40),
          everyElement(lessThan(255)),
        );
      }
    }
  });

  test('la sombra dura sigue siendo papel y conserva una zona interior', () {
    const width = 600;
    const height = 500;
    const shadowLeft = 10;
    const shadowRight = 590;
    const shadowTop = 10;
    const shadowBottom = 490;
    const rectLeft = 250;
    const rectRight = 350;
    const rectTop = 200;
    const rectBottom = 300;
    final luma = Uint8List(width * height)..fillRange(0, width * height, 230);
    for (var y = shadowTop; y < shadowBottom; y++) {
      luma.fillRange(y * width + shadowLeft, y * width + shadowRight, 100);
    }
    for (var y = rectTop; y < rectBottom; y++) {
      for (var x = rectLeft; x < rectRight; x++) {
        if (x < rectLeft + 3 ||
            x >= rectRight - 3 ||
            y < rectTop + 3 ||
            y >= rectBottom - 3) {
          luma[y * width + x] = 20;
        }
      }
    }

    final lines = _cleanGray(luma, width, height);
    var shadowInk = 0;
    var shadowPaper = 0;
    for (var y = shadowTop; y < shadowBottom; y++) {
      for (var x = shadowLeft; x < shadowRight; x++) {
        final onStroke =
            x >= rectLeft &&
            x < rectRight &&
            y >= rectTop &&
            y < rectBottom &&
            (x < rectLeft + 3 ||
                x >= rectRight - 3 ||
                y < rectTop + 3 ||
                y >= rectBottom - 3);
        if (onStroke) {
          continue; // Excluye solo el trazo; mide también el papel interior.
        }
        shadowPaper++;
        if (lines.ink[y * width + x] == 1) shadowInk++;
      }
    }
    expect(shadowInk / shadowPaper, lessThan(0.02));

    final zones = buildZones(lines.ink, width, height, k: 0);
    expect(zones.labels[250 * width + 300], isNot(zones.labels[5 * width + 5]));
  });

  test('el gradiente de papel cálido tiene cero tinta y una zona', () {
    const width = 96;
    const height = 64;
    final rgba = Uint8List(width * height * 4);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final value = 255 - 105 * x ~/ (width - 1);
        final i = (y * width + x) * 4;
        rgba[i] = value;
        rgba[i + 1] = value - 10;
        rgba[i + 2] = value - 32;
        rgba[i + 3] = 255;
      }
    }
    final lines = cleanLineArt(rgba, width, height);
    expect(lines.inkPixels, 0);
    expect(lines.gray, everyElement(255));
    for (var k = 0; k <= 3; k++) {
      expect(buildZones(lines.ink, width, height, k: k).zoneCount, 1);
    }
  });

  test(
    'compone RGBA premultiplicado y conserva la transparencia como papel',
    () {
      final rgba = Uint8List(_width * _height * 4);
      final opaque = Uint8List(rgba.length);
      for (var y = 0; y < _height; y++) {
        for (var x = 0; x < _width; x++) {
          final i = (y * _width + x) * 4;
          final (value, alpha, overWhite) = switch (x) {
            < 16 => (0, 0, 255),
            < 32 => (20, 32, 243),
            36 || 37 => (90, 205, 140),
            _ => (255, 255, 255),
          };
          rgba[i] = rgba[i + 1] = rgba[i + 2] = value;
          rgba[i + 3] = alpha;
          opaque[i] = opaque[i + 1] = opaque[i + 2] = overWhite;
          opaque[i + 3] = 255;
        }
      }
      final lines = cleanLineArt(rgba, _width, _height);
      final reference = cleanLineArt(opaque, _width, _height);
      expect(lines.ink, reference.ink);
      expect(lines.gray, reference.gray);
      for (var y = 0; y < _height; y++) {
        final row = y * _width;
        expect(lines.ink.getRange(row, row + 32), everyElement(0));
        expect(lines.gray.getRange(row, row + 32), everyElement(255));
        expect(lines.ink[row + 36], 1);
      }
    },
  );

  test('el mismo trazo conserva su máscara con luz proporcional', () {
    const width = 96;
    const height = 64;

    Uint8List mask(int light) {
      final luma = Uint8List(width * height);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final paper = light * (120 - 24 * x ~/ (width - 1)) ~/ 120;
          var value = paper;
          if (y >= 12 && y < 52 && x >= 46 && x <= 50) {
            value = paper * (x == 46 || x == 50 ? 70 : 34) ~/ 100;
          }
          luma[y * width + x] = value;
        }
      }
      return _cleanGray(luma, width, height).ink;
    }

    final bright = mask(240);
    final dim = mask(140);
    var intersection = 0;
    var union = 0;
    for (var i = 0; i < bright.length; i++) {
      if (bright[i] == 1 && dim[i] == 1) intersection++;
      if (bright[i] == 1 || dim[i] == 1) union++;
    }
    expect(intersection, greaterThan(0));
    expect(intersection / union, greaterThanOrEqualTo(0.9));
  });

  test('la integral blanca de 1600×1200 no desborda', () {
    const width = 1600;
    const height = 1200;
    final integral = integralImage(_paper(width, height), width, height);
    expect(integral.length, (width + 1) * (height + 1));
    expect(integral.last, 489600000);
    expect(integral[width], 0);
    expect(integral[width + 1], 0);
    expect(integral[width + 2], 255);
  });
}

bool _checkFrameShadow(
  int side,
  int paper,
  int depth,
  double sigma,
  double offset,
  bool baseCloses, {
  bool collectClosures = false,
}) {
  final left = side * 13 ~/ 100;
  final right = side * 85 ~/ 100;
  final top = side * 17 ~/ 100;
  final bottom = side * 86 ~/ 100;
  final luma = Uint8List(side * side);
  final shadow = [
    for (var x = 0; x < side; x++)
      (depth * math.exp(-math.pow(x - left - offset, 2) / (2 * sigma * sigma)))
          .round(),
  ];
  for (var y = 0, i = 0; y < side; y++) {
    for (var x = 0; x < side; x++, i++) {
      final horizontal = x >= left && x <= right && (y == top || y == bottom);
      final vertical = x == right && y >= top && y <= bottom;
      luma[i] = horizontal || vertical
          ? 0
          : paper - (y > top && y < bottom ? shadow[x] : 0);
    }
  }
  final lines = _cleanGray(luma, side, side);
  final zones = buildZones(lines.ink, side, side);
  final closes = zones.zoneCount > 1;
  if (!collectClosures) {
    expect(
      zones.zoneCount,
      baseCloses ? 2 : 1,
      reason: '${side}px paper=$paper depth=$depth sigma=$sigma offset=$offset',
    );
  }
  if (side >= 1000 && !closes) {
    expect(
      zones.zoneAt(left + 15, side ~/ 2),
      zones.zoneAt(left - 15, side ~/ 2),
      reason: 'wall and margin must remain connected',
    );
  }
  if (side == 100 && sigma >= 3) expect(lines.inkPixels, 214);
  return closes;
}
