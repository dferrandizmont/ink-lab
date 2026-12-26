import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/line_art/line_art.dart';

const _width = 80;
const _height = 64;

Uint8List _photo(int light, {required bool warm}) {
  final rgba = Uint8List(_width * _height * 4);
  for (var y = 0, i = 0; y < _height; y++) {
    for (var x = 0; x < _width; x++, i += 4) {
      final value = switch (x) {
        38 || 40 => 120,
        39 => 10,
        _ => light - 36 * y ~/ (_height - 1),
      };
      rgba[i] = value;
      rgba[i + 1] = warm ? (value - 8).clamp(0, 255) : value;
      rgba[i + 2] = warm ? (value - 24).clamp(0, 255) : value;
      rgba[i + 3] = 255;
    }
  }
  return rgba;
}

bool _nearInk(Uint8List ink, int x, int y) {
  // Every integer pixel offset with Euclidean distance < 3 is in this square.
  for (var dy = -2; dy <= 2; dy++) {
    final py = y + dy;
    if (py < 0 || py >= _height) continue;
    for (var dx = -2; dx <= 2; dx++) {
      final px = x + dx;
      if (px >= 0 && px < _width && ink[py * _width + px] != 0) return true;
    }
  }
  return false;
}

void main() {
  test('highlight keeps both sides of shared ink dark across a tile seam', () {
    const width = tileSize + 32;
    const height = 12;
    final ink = Uint8List(width * height);
    final gray = Uint8List(width * height)..fillRange(0, width * height, 255);
    for (var y = 0; y < height; y++) {
      final row = y * width;
      for (final (start, end) in [(tileSize - 3, tileSize + 3), (272, 276)]) {
        ink.fillRange(row + start, row + end, 1);
        gray.fillRange(row + start, row + end, 70);
      }
    }
    final zones = buildZones(ink, width, height, k: 0);
    final left = zones.zoneAt(100, 4)!;
    final middle = zones.zoneAt(265, 4)!;
    final paint = PaintState()
      ..paintZone(left, 0xffa04020)
      ..paintZone(middle, 0xff24486c);
    final tiles = [
      for (var x = 0; x < 2; x++)
        renderTile(gray, zones, paint, x, 0, highlightedZones: {left}),
    ];
    List<int> pixel(int x) {
      final tile = tiles[x ~/ tileSize];
      final i = (4 * tile.width + x % tileSize) * 4;
      return tile.rgba.sublist(i, i + 4);
    }

    expect(zones.inkOwners[4 * width + tileSize + 2], middle);
    expect(pixel(100), [160, 64, 32, 255]);
    for (var x = tileSize - 3; x < tileSize + 3; x++) {
      expect(pixel(x), [0, 0, 0, 255], reason: 'shared ink at $x');
    }
    expect(pixel(265), [200, 209, 218, 255]);
    for (var x = 272; x < 276; x++) {
      expect(pixel(x), [128, 128, 128, 255]);
    }
    expect(pixel(280), [255, 255, 255, 255]);
  });

  const colors = [
    'FFF5E1',
    'FFE1D3', // Ohuhu YR00 Barely Blush.
    '290069', // Ohuhu V416 Deep Purple.
    '6A29FF', // Ohuhu FY04 Fluorescent Violet.
  ];
  for (final (light, warm, k) in [
    (255, false, 0),
    (255, false, 1),
    (245, true, 1),
    (245, true, 2),
    (180, false, 1),
    (180, true, 3),
  ]) {
    test('RGB y ΔE76 exactos con luz $light, cálida $warm y k=$k', () {
      final lines = cleanLineArt(_photo(light, warm: warm), _width, _height);
      final zones = buildZones(lines.ink, _width, _height, k: k);
      final zone = zones.zoneAt(60, 32)!;
      expect(zone, isNot(zones.zoneAt(20, 32)));
      final interior = [
        for (var y = 0; y < _height; y++)
          for (var x = 0; x < _width; x++)
            if (zones.labels[y * _width + x] == zone &&
                !_nearInk(lines.ink, x, y))
              y * _width + x,
      ];
      expect(interior.length, greaterThan(500));
      final paint = PaintState();
      for (final hex in colors) {
        paint.paintZone(zone, hexToColorInt(hex));
        final tile = renderTile(lines.gray, zones, paint, 0, 0);
        final lab = hexToLab(hex);
        for (final pixel in interior) {
          final i = pixel * 4;
          final actual = RgbColor(
            tile.rgba[i],
            tile.rgba[i + 1],
            tile.rgba[i + 2],
          );
          expect(rgbToHex(actual), hex, reason: 'píxel $pixel');
          expect(deltaE76(lab, hexToLab(rgbToHex(actual))), 0);
          expect(tile.rgba[i + 3], 255);
        }
      }
    });
  }

  test('el trazo suavizado multiplica el color del lado más cercano', () {
    const size = tileSize;
    const center = size ~/ 2;
    final rgba = Uint8List(size * size * 4)..fillRange(0, size * size * 4, 255);
    for (var y = 0; y < size; y++) {
      for (var dx = -1; dx <= 1; dx++) {
        final i = (y * size + center + dx) * 4;
        rgba.fillRange(i, i + 3, dx == 0 ? 75 : 175);
      }
    }
    final lines = cleanLineArt(rgba, size, size);
    final zones = buildZones(lines.ink, size, size, reverseGrowth: true);
    expect(zones.zoneCount, 2);
    expect(lines.inkPixels, size * 3);
    final left = zones.zoneAt(center - 10, center)!;
    final right = zones.zoneAt(center + 10, center)!;
    expect(left, lessThan(right));
    final paint = PaintState()..paintZone(left, 0xff6a29ff);
    final oneSide = renderTile(lines.gray, zones, paint, 0, 0);
    paint.paintZone(right, 0xfff10803);
    final bothSides = renderTile(lines.gray, zones, paint, 0, 0);

    List<int> pixel(RgbaTile tile, int i) =>
        tile.rgba.sublist(i * 4, i * 4 + 4);

    for (var y = 0; y < size; y++) {
      final row = y * size;
      expect(pixel(oneSide, row + center - 10), [106, 41, 255, 255]);
      expect(pixel(oneSide, row + center + 10), [255, 255, 255, 255]);
      expect(pixel(bothSides, row + center + 10), [241, 8, 3, 255]);
      for (var dx = -1; dx <= 1; dx++) {
        final i = row + center + dx;
        final raw = lines.gray[i];
        final shade = solidInkShade(raw);
        expect(zones.labels[i], 0);
        expect(shade, dx == 0 ? 0 : lessThanOrEqualTo(raw));
        expect(
          raw,
          dx == 0 ? inInclusiveRange(1, 60) : inInclusiveRange(150, 254),
        );

        final expected = [
          for (final channel in dx <= 0 ? [106, 41, 255] : [241, 8, 3])
            (channel * shade / 255).round(),
          255,
        ];
        final colored = pixel(bothSides, i);
        expect(colored, expected, reason: 'borde en $i');
        final [r, g, b, _] = colored;
        expect(r == g && g == b && b > 60, isFalse);
        expect(
          pixel(oneSide, i),
          dx <= 0 ? expected : [shade, shade, shade, 255],
        );
      }
    }
  });

  test('la tinta de una zona amplía la caja hasta el mosaico vecino', () {
    const width = tileSize + 2;
    final ink = Uint8List(width)..fillRange(tileSize - 3, tileSize, 1);
    final zones = buildZones(ink, width, 1, k: 0);
    final reversed = buildZones(ink, width, 1, k: 0, reverseGrowth: true);
    final right = zones.zoneAt(tileSize, 0)!;

    expect(zones.inkOwners.getRange(tileSize - 3, tileSize), [1, 1, right]);
    expect(reversed.inkOwners, zones.inkOwners);
    expect(zones.areas[right], 2);
    expect(zones.boundsForZone(right), (
      minX: tileSize - 1,
      minY: 0,
      maxX: tileSize + 1,
      maxY: 0,
    ));
    expect(tilesForZone(zones, right), [(x: 0, y: 0), (x: 1, y: 0)]);
  });

  test(
    'los mosaicos reconstruyen la imagen, incluidos los bordes parciales',
    () {
      const width = 530;
      const height = 269;
      final ink = Uint8List(width * height);
      final gray = Uint8List(width * height);
      for (var y = 0, i = 0; y < height; y++) {
        for (var x = 0; x < width; x++, i++) {
          ink[i] = x == 245 || x == 275 || y == 248 ? 1 : 0;
          gray[i] = (x * 11 + y * 17) % 256;
        }
      }
      final zones = buildZones(ink, width, height);
      final topMiddle = zones.zoneAt(260, 100)!;
      final bottomMiddle = zones.zoneAt(260, 260)!;
      expect(zones.boundsForZone(topMiddle), (
        minX: 246,
        minY: 0,
        maxX: 275,
        maxY: 248,
      ));
      expect(tilesForZone(zones, topMiddle), [(x: 0, y: 0), (x: 1, y: 0)]);
      expect(tilesForZone(zones, bottomMiddle), [
        (x: 0, y: 0),
        (x: 1, y: 0),
        (x: 0, y: 1),
        (x: 1, y: 1),
      ]);
      expect(tilesForZone(zones, 0), isEmpty);
      expect(tilesForZone(zones, zones.zoneCount + 1), isEmpty);
      final paint = PaintState()
        ..paintZone(topMiddle, 0xffb236ad)
        ..paintZone(bottomMiddle, 0xff28d060);

      final reconstructed = Uint8List(width * height * 4);
      for (var ty = 0; ty < 2; ty++) {
        for (var tx = 0; tx < 3; tx++) {
          final tile = renderTile(gray, zones, paint, tx, ty);
          expect(tile.width, tx == 2 ? 18 : 256);
          expect(tile.height, ty == 1 ? 13 : 256);
          expect(tile.rgba.length, tile.width * tile.height * 4);
          for (var y = 0; y < tile.height; y++) {
            final start = ((ty * tileSize + y) * width + tx * tileSize) * 4;
            reconstructed.setRange(
              start,
              start + tile.width * 4,
              tile.rgba,
              y * tile.width * 4,
            );
          }
        }
      }

      final expected = Uint8List(reconstructed.length);
      for (var i = 0, j = 0; i < gray.length; i++, j += 4) {
        final x = i % width;
        final shade = zones.labels[i] == 0 ? solidInkShade(gray[i]) : gray[i];
        final (r, g, b) = x < 246 || x > 275
            ? (255, 255, 255)
            : i ~/ width <= 248
            ? (178, 54, 173)
            : (40, 208, 96);
        expected[j] = (r * shade / 255).round();
        expected[j + 1] = (g * shade / 255).round();
        expected[j + 2] = (b * shade / 255).round();
        expected[j + 3] = 255;
      }
      expect(reconstructed, expected);
      expect(() => renderTile(gray, zones, paint, 3, 0), throwsRangeError);
    },
  );

  test('la curva de la tinta: núcleo negro, borde suave y monótona', () {
    expect(solidInkShade(0), 0);
    for (var shade = 0; shade <= inkSolidBelow; shade++) {
      expect(solidInkShade(shade), 0, reason: 'gris $shade');
    }
    for (var shade = inkSoftFrom; shade < 256; shade++) {
      expect(solidInkShade(shade), shade, reason: 'gris $shade');
    }
    var previous = 0;
    for (var shade = 0; shade < 256; shade++) {
      final out = solidInkShade(shade);
      expect(out, lessThanOrEqualTo(shade));
      expect(out, greaterThanOrEqualTo(previous), reason: 'gris $shade');
      // No jump between neighbours: the edge stays smooth.
      expect(out - previous, lessThanOrEqualTo(8), reason: 'gris $shade');
      previous = out;
    }
    // A pen core that the photo left dark grey now reads as solid black.
    expect(solidInkShade(60), 0);
    expect(solidInkShade(85), 0);
    // The faint edge keeps most of its grey.
    expect(solidInkShade(180), inInclusiveRange(120, 160));
  });

  test('la tinta se vuelve negra y el papel no cambia', () {
    const width = 12;
    final ink = Uint8List(width)..[6] = 1;
    final gray = Uint8List(width)..fillRange(0, width, 255);
    gray[6] = 70; // dark grey core
    final zones = buildZones(ink, width, 1, k: 0);
    final left = zones.zoneAt(2, 0)!;
    final right = zones.zoneAt(10, 0)!;
    final bare = renderTile(gray, zones, PaintState(), 0, 0);
    expect(bare.rgba.sublist(6 * 4, 7 * 4), [0, 0, 0, 255]);
    for (final x in [0, 2, 5, 7, 11]) {
      expect(bare.rgba.sublist(x * 4, x * 4 + 4), [255, 255, 255, 255]);
    }
    final paint = PaintState()
      ..paintZone(left, 0xff6a29ff)
      ..paintZone(right, 0xfff10803);
    final painted = renderTile(gray, zones, paint, 0, 0);
    expect(painted.rgba.sublist(2 * 4, 3 * 4), [106, 41, 255, 255]);
    expect(painted.rgba.sublist(10 * 4, 11 * 4), [241, 8, 3, 255]);
    // The ink between painted zones is black, not tinted dark grey.
    expect(painted.rgba.sublist(6 * 4, 7 * 4), [0, 0, 0, 255]);
  });
}
