import 'dart:math' as math;
import 'dart:typed_data';

import '../color_vision.dart';
import 'paint_state.dart';
import 'tile_color_vision.dart';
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

typedef _TileBounds = ({int left, int top, int width, int height});

_TileBounds _tileBounds(ZoneMap zones, int x, int y) => (
  left: x * tileSize,
  top: y * tileSize,
  width: math.min(tileSize, zones.width - x * tileSize),
  height: math.min(tileSize, zones.height - y * tileSize),
);

/// Composes one tile from the grayscale ink, zone labels and paint colors.
///
/// Ink (label 0) is redrawn with [solidInkShade], so lines look gone over in
/// black. Paper and its owned ink multiply each painted sRGB byte by
/// shade / 255, rounded to the nearest integer; paper keeps its gray exactly,
/// and pixels without paint retain their shade. The tile is clipped to the
/// image and every alpha byte is 255.
///
/// With [highlightedZones], selected paint keeps its ordinary shading and
/// other paint blends 75% toward white. Unpainted paper is white and ink is
/// neutral, with black cores lifted to RGB 128 away from selected zones.
RgbaTile renderTile(
  Uint8List gray,
  ZoneMap zones,
  PaintState paint,
  int tileX,
  int tileY, {
  Set<int>? highlightedZones,
  ColorVisionType? simulation,
}) {
  if (gray.length != zones.labels.length) {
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
  final bounds = _tileBounds(zones, tileX, tileY);
  final (:left, :top, :width, :height) = bounds;
  final rgba = Uint8List(width * height * 4);
  final focusedInk = highlightedZones == null
      ? null
      : _focusedInk(zones, bounds, highlightedZones);
  for (var y = 0, output = 0; y < height; y++) {
    final start = (top + y) * zones.width + left;
    final end = start + width;
    for (var i = start; i < end; i++, output += 4) {
      final rgb = _pixelRgb(
        gray[i],
        zones,
        paint,
        i,
        highlightedZones,
        focusedInk,
        output ~/ 4,
      );
      rgba[output] = rgb >> 16;
      rgba[output + 1] = rgb >> 8 & 255;
      rgba[output + 2] = rgb & 255;
      rgba[output + 3] = 255;
    }
  }
  if (simulation != null) simulateTileRgba(rgba, simulation);
  return RgbaTile((x: tileX, y: tileY), width, height, rgba);
}

int _pixelRgb(
  int gray,
  ZoneMap zones,
  PaintState paint,
  int pixel,
  Set<int>? highlighted,
  Uint8List? focusedInk,
  int tilePixel,
) {
  final label = zones.labels[pixel];
  final shade = label == 0 ? _inkShades[gray] : gray;
  if (label == 0 && focusedInk != null) {
    final ink = focusedInk[tilePixel] != 0
        ? shade
        : 128 + (shade * 127 + 127) ~/ 255;
    return ink * 0x010101;
  }
  final color = paint.colorForZone(label == 0 ? zones.inkOwners[pixel] : label);
  if (color == null) return (highlighted == null ? shade : 255) * 0x010101;
  final fade = highlighted != null && !highlighted.contains(label);
  return _paintChannel(color >> 16 & 255, shade, fade) << 16 |
      _paintChannel(color >> 8 & 255, shade, fade) << 8 |
      _paintChannel(color & 255, shade, fade);
}

int _paintChannel(int value, int shade, bool fade) {
  final mixed = (value * shade + 127) ~/ 255;
  return fade ? (mixed + 3 * 255 + 2) ~/ 4 : mixed;
}

/// Whether any pixel would change between two highlight selections.
///
/// A null selection means ordinary paint. Only tile-sized ink scratch space
/// is needed, and no RGBA tiles are produced by this check.
bool tileChangesHighlight(
  Uint8List gray,
  ZoneMap zones,
  PaintState paint,
  TileCoordinates tile,
  Set<int>? before,
  Set<int>? after,
) {
  final bounds = _tileBounds(zones, tile.x, tile.y);
  final (:left, :top, :width, :height) = bounds;
  final oldInk = before == null ? null : _focusedInk(zones, bounds, before);
  final newInk = after == null ? null : _focusedInk(zones, bounds, after);
  for (var y = 0, output = 0; y < height; y++) {
    final start = (top + y) * zones.width + left;
    for (var i = start; i < start + width; i++, output++) {
      if (_pixelRgb(gray[i], zones, paint, i, before, oldInk, output) !=
          _pixelRgb(gray[i], zones, paint, i, after, newInk, output)) {
        return true;
      }
    }
  }
  return false;
}

// Use the nearest owner and both banks of the shortest horizontal or vertical
// crossing. Short crossings keep foreground ink local at junctions. Runs
// extend past tile edges so a shared stroke stays dark across its whole width.
Uint8List _focusedInk(ZoneMap zones, _TileBounds tile, Set<int> highlighted) {
  final (:left, :top, :width, :height) = tile;
  final labels = zones.labels;
  final focused = Uint8List(width * height);
  final horizontalLengths = Uint32List(focused.length);
  for (final vertical in [false, true]) {
    final lineStart = vertical ? left : top;
    final lineEnd = lineStart + (vertical ? width : height);
    final clipStart = vertical ? top : left;
    final clipEnd = clipStart + (vertical ? height : width);
    final length = vertical ? zones.height : zones.width;
    final stride = vertical ? zones.width : 1;
    for (var line = lineStart; line < lineEnd; line++) {
      final base = vertical ? line : line * zones.width;
      var position = clipStart;
      while (position < clipEnd) {
        if (labels[base + position * stride] != 0) {
          position++;
          continue;
        }
        var start = position;
        var end = position + 1;
        while (start > 0 && labels[base + (start - 1) * stride] == 0) {
          start--;
        }
        while (end < length && labels[base + end * stride] == 0) {
          end++;
        }
        if (start > 0 && end < length) {
          final near = labels[base + (start - 1) * stride];
          final far = labels[base + end * stride];
          final dark = highlighted.contains(near) || highlighted.contains(far);
          final span = end - start;
          for (var p = position; p < math.min(end, clipEnd); p++) {
            final offset = vertical
                ? (p - top) * width + line - left
                : (line - top) * width + p - left;
            final across = horizontalLengths[offset];
            if (!vertical) horizontalLengths[offset] = span;
            if (across == 0 || span < across || span == across && dark) {
              focused[offset] = dark ? 1 : 0;
            }
          }
        }
        position = end;
      }
    }
  }
  for (var y = 0, offset = 0; y < height; y++) {
    final start = (top + y) * zones.width + left;
    for (var x = 0; x < width; x++, offset++) {
      if (highlighted.contains(zones.inkOwners[start + x])) focused[offset] = 1;
    }
  }
  return focused;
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
