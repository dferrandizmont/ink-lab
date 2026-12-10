import 'dart:math' as math;
import 'dart:typed_data';

import 'paint_state.dart';
import 'zone_map.dart';

/// Number of pixels along a full tile edge.
const int tileSize = 256;

/// Zero-based indices in the image's tile grid.
typedef TileCoordinates = ({int x, int y});

/// One tile's tightly packed, opaque RGBA8888 pixels in row-major order.
final class RgbaTile {
  RgbaTile(this.coordinates, this.width, this.height, this.rgba);

  /// Position in the page's tile grid.
  final TileCoordinates coordinates;
  final int width;
  final int height;
  final Uint8List rgba;
}

/// Ink shades at or below this value render as pure black.
const int inkSolidBelow = 90;

/// Ink shades at or above this value keep the photo's own grey.
const int inkSoftFrom = 210;

/// Between the two limits the shade follows `shade * smoothstep(t)`: black
/// at [inkSolidBelow], the original grey at [inkSoftFrom], and a steep,
/// monotonic ramp in between, so a line of two or three pixels reads as solid
/// black while its anti-aliased edge stays smooth.
final Uint8List _inkShades = () {
  final table = Uint8List(256);
  for (var shade = 0; shade < 256; shade++) {
    if (shade <= inkSolidBelow) continue;
    if (shade >= inkSoftFrom) {
      table[shade] = shade;
      continue;
    }
    final t = (shade - inkSolidBelow) / (inkSoftFrom - inkSolidBelow);
    table[shade] = (shade * t * t * (3 - 2 * t)).round();
  }
  return table;
}();

/// The shade an ink pixel is drawn with: [shade], pulled to pure black in the
/// line core. Paper never goes through it.
int solidInkShade(int shade) => _inkShades[shade];

/// Composes one tile from the grayscale ink, zone labels and paint colors.
///
/// Ink (label 0) is redrawn with [solidInkShade], so lines look gone over in
/// black. Paper and its owned ink multiply each painted sRGB byte by
/// shade / 255, rounded to the nearest integer; paper keeps its gray exactly,
/// and pixels without paint retain their shade. The tile is clipped to the
/// image and every alpha byte is 255.
RgbaTile renderTile(
  Uint8List gray,
  ZoneMap zones,
  PaintState paint,
  int tileX,
  int tileY,
) {
  final labels = zones.labels;
  final inkOwners = zones.inkOwners;
  if (gray.length != labels.length) {
    throw ArgumentError(
      'El gris y el mapa de zonas deben tener el mismo tamaño.',
    );
  }
  RangeError.checkValueInInterval(
    tileX,
    0,
    (zones.width - 1) ~/ tileSize,
    'tileX',
  );
  RangeError.checkValueInInterval(
    tileY,
    0,
    (zones.height - 1) ~/ tileSize,
    'tileY',
  );
  final left = tileX * tileSize;
  final top = tileY * tileSize;
  final width = math.min(tileSize, zones.width - left);
  final height = math.min(tileSize, zones.height - top);
  final rgba = Uint8List(width * height * 4);
  for (var y = 0, output = 0; y < height; y++) {
    final start = (top + y) * zones.width + left;
    final end = start + width;
    for (var i = start; i < end; i++, output += 4) {
      final label = labels[i];
      final shade = label == 0 ? _inkShades[gray[i]] : gray[i];
      final color = paint.colorForZone(label == 0 ? inkOwners[i] : label);
      if (color == null) {
        rgba[output] = shade;
        rgba[output + 1] = shade;
        rgba[output + 2] = shade;
      } else {
        rgba[output] = ((color >> 16 & 255) * shade + 127) ~/ 255;
        rgba[output + 1] = ((color >> 8 & 255) * shade + 127) ~/ 255;
        rgba[output + 2] = ((color & 255) * shade + 127) ~/ 255;
      }
      rgba[output + 3] = 255;
    }
  }
  return RgbaTile((x: tileX, y: tileY), width, height, rgba);
}

/// Lists the tiles intersecting the bounds of a zone and its owned ink in
/// row-major order.
/// Returns an empty iterable for ink or an unknown zone.
Iterable<TileCoordinates> tilesForZone(ZoneMap zones, int zone) sync* {
  final bounds = zones.boundsForZone(zone);
  if (bounds == null) return;
  final right = bounds.maxX ~/ tileSize;
  final bottom = bounds.maxY ~/ tileSize;
  for (var y = bounds.minY ~/ tileSize; y <= bottom; y++) {
    for (var x = bounds.minX ~/ tileSize; x <= right; x++) {
      yield (x: x, y: y);
    }
  }
}
