import 'dart:math' as math;
import 'dart:typed_data';

import '../color_utils.dart';

int overWhite(int premultiplied, int alpha) =>
    math.min(255, premultiplied + 255 - alpha);

int rgbLuma(int r, int g, int b) => (299 * r + 587 * g + 114 * b + 500) ~/ 1000;

const _darkCandidate = 1;
const _darkVisited = 2;
const _outlinedPigment = 3;
// The outline search owns the low two bits. Tint evidence uses its own bit.
const _darkFillState = 0x03;
const _pigmentAgainstTint = 4;
const _paperSaturation = 45;
const _warmPaperSaturation = 52;

final _linear = Float64List.fromList([
  for (var value = 0; value < 256; value++) linearizeSrgbChannel(value / 255),
]);

/// White balance and a mask of pixels with clear chroma, in photo order.
final class PaperColor {
  PaperColor(Uint8List rgba, Uint8List luma, int width, int height)
    : this._(rgba, luma, width, height, _paperWhite(rgba, luma));

  PaperColor._(
    Uint8List rgba,
    Uint8List luma,
    int width,
    int height,
    RgbColor white,
  ) : _width = width,
      _height = height,
      _rgba = rgba,
      _luma = luma,
      _maxPaperSaturation = _saturationOver(white, _paperSaturation)
          ? _warmPaperSaturation
          : _paperSaturation,
      _tileSize = math.max(32, math.min(width, height) ~/ 20),
      _balance = _WhiteBalance(
        _interiorWhite(rgba, luma, width, height) ?? white,
      ),
      _recoveredPaper = null,
      _originalLocalPaper = null,
      mask = Uint8List(luma.length) {
    // JPEG backgrounds often repeat the same RGB. A bounded cache keeps
    // those pixels from repeatedly paying for the sRGB-to-Lab conversion.
    final keys = Uint32List(1 << 14);
    final values = Uint8List(keys.length);
    final inkBalance = _WhiteBalance(white);
    for (var i = 0, j = 0; i < luma.length; i++, j += 4) {
      final alpha = rgba[j + 3];
      final r = overWhite(rgba[j], alpha);
      final g = overWhite(rgba[j + 1], alpha);
      final b = overWhite(rgba[j + 2], alpha);
      if (r == g && g == b) continue;
      final key = (r << 16 | g << 8 | b) + 1;
      final slot = (key ^ (key >> 10)) & (keys.length - 1);
      if (keys[slot] != key) {
        keys[slot] = key;
        values[slot] = inkBalance.hasChroma(r, g, b) ? 1 : 0;
      }
      if (values[slot] == 0) continue;
      // Nearby paper under mixed lighting can have a different hue than
      // the brightest paper in the photo, especially in a phone shadow.
      final nearby = _nearbyPaper(i);
      if (nearby != null && !nearby.paper.hasChroma(r, g, b)) continue;
      final shade = nearby?.shade;
      if (shade != null &&
          luma[i] <= shade.paperLuma + 10 &&
          !shade.hasChroma(r, g, b)) {
        continue;
      }
      mask[i] = 1;
      colorPixels++;
    }
  }

  PaperColor._withRecoveredPaper(PaperColor source, this._recoveredPaper)
    : _width = source._width,
      _height = source._height,
      _tileSize = source._tileSize,
      _maxPaperSaturation = source._maxPaperSaturation,
      _rgba = source._rgba,
      _luma = source._luma,
      _balance = source._balance,
      _originalLocalPaper = source._originalLocalPaper ?? source._localPaper,
      mask = source.mask,
      colorPixels = source.colorPixels;

  /// Samples newly closed paper under a strong color cast against local paper.
  /// [paper] stores one bit per pixel in row-major order, least significant
  /// bit first in each byte.
  PaperColor withRecoveredPaper(Uint8List paper) {
    final cast = _balance._cast;
    if (cast.a * cast.a + cast.b * cast.b < 18 * 18) return this;
    return PaperColor._withRecoveredPaper(this, paper);
  }

  final int _width, _height, _tileSize, _maxPaperSaturation;
  final Uint8List _rgba, _luma;
  final _WhiteBalance _balance;
  final Uint8List? _recoveredPaper;
  final Uint8List mask;
  int colorPixels = 0;
  late final extent = PaperExtent(this, _rgba, _width, _height);
  late final colorExtent = PaperExtent(
    this,
    _rgba,
    _width,
    _height,
    mixedLighting: true,
  );
  Uint8List? _darkFills;
  late final _columns = (_width + _tileSize - 1) ~/ _tileSize;
  final _localPaper = <int, _LocalPaper?>{};
  final Map<int, _LocalPaper?>? _originalLocalPaper;
  late final _recoveredTiles = _findRecoveredTiles(_recoveredPaper!);

  Set<int> _findRecoveredTiles(Uint8List paper) {
    final tiles = <int>{};
    for (var y = 0; y < _height; y += _tileSize) {
      final bottom = math.min(y + _tileSize, _height);
      for (var x = 0; x < _width; x += _tileSize) {
        final right = math.min(x + _tileSize, _width);
        final tile = y ~/ _tileSize * _columns + x ~/ _tileSize;
        rows:
        for (var row = y; row < bottom; row++) {
          final start = row * _width + x;
          final end = row * _width + right - 1;
          for (var byte = start >> 3; byte <= end >> 3; byte++) {
            final lo = math.max(0, start - (byte << 3));
            final hi = math.min(7, end - (byte << 3));
            if ((paper[byte] >> lo) & ((2 << (hi - lo)) - 1) == 0) continue;
            tiles.add(tile);
            break rows;
          }
        }
      }
    }
    return tiles;
  }

  _LocalPaper? _nearbyPaper(int pixel) {
    final x = pixel % _width ~/ _tileSize;
    final y = pixel ~/ _width ~/ _tileSize;
    final tile = y * _columns + x;
    final recovered = _recoveredPaper != null && _recoveredTiles.contains(tile);
    final cache = recovered ? _localPaper : _originalLocalPaper ?? _localPaper;
    return cache.putIfAbsent(
      tile,
      () => _localWhite(
        _rgba,
        _luma,
        _width,
        _height,
        x,
        y,
        _tileSize,
        _maxPaperSaturation,
        eligible: recovered ? (i) => !_wasRecovered(i) && mask[i] == 0 : null,
      ),
    );
  }

  Uint8List refineInk(
    Uint8List ink,
    Uint8List? frame,
    Uint8List? dominantFrame,
    Int32List queue,
  ) {
    final paper = frame == null ? extent : null;
    bool inside(int i) => frame?[i] != 2 && (paper?.contains(i) ?? true);
    final darkExtent = dominantFrame == null ? extent : null;
    final refined = Uint8List.fromList(mask);
    final darkFills = _darkFills ??= _findDarkFills(queue);
    final nearbyPigment = _hasPigmentInside(frame);
    for (var i = 0; i < ink.length; i++) {
      if (ink[i] != 1) continue;
      final evidence = darkFills[i];
      final bool recover;
      if ((evidence & _darkFillState) == _outlinedPigment) {
        recover = dominantFrame?[i] != 2 && (darkExtent?.contains(i) ?? true);
      } else {
        recover =
            (evidence & _pigmentAgainstTint) != 0 && nearbyPigment && inside(i);
      }
      if (recover) {
        ink[i] = 0;
        refined[i] = 1;
      }
    }
    _recoverColoredOutlines(
      _rgba,
      _luma,
      ink,
      _width,
      _height,
      inside,
      refined,
    );
    return refined;
  }

  bool _hasPigmentInside(Uint8List? frame) {
    // The correction for uneven dark pigment needs confirmed color inside
    // the illustration. Color in the crop margins can come from the room.
    if (colorPixels == 0) return false;
    final step = math.max(1, mask.length ~/ 50000);
    var area = 0, colored = 0;
    for (var i = 0; i < mask.length; i += step) {
      if (frame == null ? !extent.contains(i) : frame[i] != 0) continue;
      area++;
      colored += mask[i];
    }
    return colored > 0 && colored * 25 >= area;
  }

  Uint8List _findDarkFills(Int32List queue) {
    // At the same lightness, the white-balanced paper has a*=b*=0.
    // Recover chroma only when the pigment spans a window in both directions.
    final width = _width, height = _height;
    final radius = (math.min(width, height) ~/ 400).clamp(2, 4);
    final offsets = [
      for (final y in [-radius, 0, radius])
        for (final x in [-radius, 0, radius]) y * width + x,
    ];
    final cores = Uint8List(_luma.length);
    final fills = Uint8List(_luma.length);
    bool samePigment(int i, int neighbor) {
      final j = i * 4;
      final k = neighbor * 4;
      final alpha = _rgba[j + 3];
      final otherAlpha = _rgba[k + 3];
      for (var c = 0; c < 3; c++) {
        if ((overWhite(_rgba[j + c], alpha) -
                    overWhite(_rgba[k + c], otherAlpha))
                .abs() >
            8) {
          return false;
        }
      }
      return true;
    }

    var found = false;
    for (var y = radius; y < height - radius; y++) {
      for (var x = radius; x < width - radius; x++) {
        final i = y * width + x;
        if (_luma[i] < 23 || _luma[i] > 90) continue;
        final rgb = _rgbAt(_rgba, i);
        final spread =
            math.max(rgb.r, math.max(rgb.g, rgb.b)) -
            math.min(rgb.r, math.min(rgb.g, rgb.b));
        if (spread < 8) continue;
        if (offsets.every((offset) => samePigment(i, i + offset))) {
          final nearby = _nearbyPaper(i);
          final paper = nearby?.shade ?? nearby?.paper ?? _balance;
          final pigment = paper.lab(rgb.r, rgb.g, rgb.b);
          if (pigment.a * pigment.a + pigment.b * pigment.b >= 8 * 8) {
            cores[i] = 1;
            found = true;
          }
        }
        if (colorPixels > 0 && _contrastsWithPaperTint(i, offsets)) {
          fills[i] = _pigmentAgainstTint;
        }
      }
    }
    if (!found) return fills;
    // Carry the coherent pigment out to its edge without crossing a print line.
    for (var y = radius; y < height - radius; y++) {
      for (var x = radius; x < width - radius; x++) {
        final i = y * width + x;
        if (cores[i] == 0) continue;
        for (var dy = -radius; dy <= radius; dy++) {
          for (var dx = -radius; dx <= radius; dx++) {
            final adjacent = i + dy * width + dx;
            if ((fills[adjacent] & _darkFillState) == 0 &&
                _luma[adjacent] >= 23 &&
                samePigment(i, adjacent)) {
              fills[adjacent] |= _darkCandidate;
            }
          }
        }
      }
    }
    // A broad printed shape can itself have a residual tint. A pigment patch
    // inside an outline has darker ink on most sides, even under a color cast.
    final directions = [1, -1, width, -width];
    final minArea = math.max(32, radius * radius * 4);
    for (var i = 0; i < fills.length; i++) {
      if ((fills[i] & _darkFillState) != _darkCandidate) continue;
      var tail = 1, boundary = 0, outlined = 0;
      queue[0] = i;
      fills[i] = (fills[i] & _pigmentAgainstTint) | _darkVisited;
      for (var head = 0; head < tail; head++) {
        final pixel = queue[head];
        for (final direction in directions) {
          final adjacent = pixel + direction;
          if (!_withinPhoto(pixel, adjacent, direction)) continue;
          final state = fills[adjacent] & _darkFillState;
          if (state == _darkCandidate) {
            fills[adjacent] =
                (fills[adjacent] & _pigmentAgainstTint) | _darkVisited;
            queue[tail++] = adjacent;
          } else if (state == 0) {
            boundary++;
            final lightness = _luma[pixel];
            var previous = pixel;
            for (var step = 1; step <= radius * 3; step++) {
              final sample = previous + direction;
              if (!_withinPhoto(previous, sample, direction)) break;
              final luma = _luma[sample];
              if (luma > lightness + 20) break;
              if (luma <= lightness - 11) {
                outlined++;
                break;
              }
              previous = sample;
            }
          }
        }
      }
      if (tail < minArea || 5 * outlined < 3 * boundary) continue;
      for (var j = 0; j < tail; j++) {
        fills[queue[j]] |= _outlinedPigment;
      }
    }
    return fills;
  }

  bool _contrastsWithPaperTint(int i, List<int> offsets) {
    // Paper colored by the illuminant can keep some of that hue at low
    // luminance. A coherent patch shifted against that tint supplies
    // stronger evidence even if shading has obscured the darker outline.
    final tint = _balance._cast;
    final tintChroma = tint.a * tint.a + tint.b * tint.b;
    if (tintChroma < 2 * 2) return false;
    final center = labAt(_rgba, i);
    final chroma = center.a * center.a + center.b * center.b;
    if (chroma < 5 * 5 ||
        chroma > 20 * 20 ||
        center.a * tint.a + center.b * tint.b >= 0) {
      return false;
    }
    var a = 0.0, b = 0.0;
    for (final offset in offsets) {
      final j = i + offset;
      if ((_luma[i] - _luma[j]).abs() > 24) return false;
      final sample = labAt(_rgba, j);
      a += sample.a;
      b += sample.b;
    }
    final magnitude = a * a + b * b;
    return magnitude >= 9 * 9 * offsets.length * offsets.length &&
        center.a * a + center.b * b >= 0.8 * math.sqrt(chroma * magnitude) &&
        a * tint.a + b * tint.b <= -0.3 * math.sqrt(magnitude * tintChroma);
  }

  bool _withinPhoto(int pixel, int next, int direction) =>
      next >= 0 &&
      next < _luma.length &&
      (direction.abs() != 1 || pixel ~/ _width == next ~/ _width);

  void _recoverColoredOutlines(
    Uint8List rgba,
    Uint8List luma,
    Uint8List ink,
    int width,
    int height,
    bool Function(int) inside,
    Uint8List refined,
  ) {
    final reach = (math.min(width, height) ~/ 105).clamp(2, 12);
    final axes = [1, width, width + 1, width - 1];
    for (var y = reach; y < height - reach; y++) {
      for (var x = reach; x < width - reach; x++) {
        final i = y * width + x;
        if (ink[i] != 2 || luma[i] > 90 || !inside(i)) continue;
        final stroke = labAt(rgba, i);
        final inkChroma = stroke.a * stroke.a + stroke.b * stroke.b;
        if (inkChroma > 34 * 34) continue;
        for (final axis in axes) {
          final left = i - axis * reach;
          final right = i + axis * reach;
          if (luma[left] < luma[i] + 11 || luma[right] < luma[i] + 11) {
            continue;
          }
          final a = labAt(rgba, left);
          final b = labAt(rgba, right);
          if (a.a * a.a + a.b * a.b < 19 * 19 ||
              b.a * b.a + b.b * b.b < 19 * 19 ||
              (a.a - b.a) * (a.a - b.a) + (a.b - b.b) * (a.b - b.b) < 18 * 18) {
            continue;
          }
          // A narrow luminance valley between two different pigments is the
          // original printed outline, even when the marker tints the ink.
          ink[i] = 1;
          refined[i] = 0;
          break;
        }
      }
    }
  }

  LabColor labAt(Uint8List rgba, int i) {
    final rgb = _rgbAt(rgba, i);
    final color = _balance.lab(rgb.r, rgb.g, rgb.b);
    if (!_wasRecovered(i) ||
        mask[i] != 0 ||
        color.a * color.a + color.b * color.b >= 18 * 18) {
      return color;
    }
    final nearby = _nearbyPaper(i);
    if (nearby == null) return color;
    final shade = nearby.shade;
    final white = shade != null && _luma[i] <= shade.paperLuma + 10
        ? shade
        : nearby.paper;
    final local = white.lab(rgb.r, rgb.g, rgb.b);
    // Lighting along a gutter can shift slightly across an ink line. Accept
    // the local white only when the nearby paper accounts for that shift.
    return local.l >= 82 && local.a * local.a + local.b * local.b <= 6 * 6
        ? local
        : color;
  }

  bool _wasRecovered(int i) {
    final paper = _recoveredPaper;
    return paper != null && paper[i >> 3] & (1 << (i & 7)) != 0;
  }

  bool _isLocallyLitPaper(int i) {
    if (mask[i] != 0 || _luma[i] < 100) return false;
    final nearby = _nearbyPaper(i);
    if (nearby == null) return false;
    final shade = nearby.shade;
    final white = shade != null && _luma[i] <= shade.paperLuma + 10
        ? shade
        : nearby.paper;
    final rgb = _rgbAt(_rgba, i);
    if (_saturationOver(rgb, 18)) return false;
    final color = white.lab(rgb.r, rgb.g, rgb.b);
    return color.l >= 82 && color.a * color.a + color.b * color.b <= 8 * 8;
  }

  /// Uses the same linear RGB correction as the paper mask, with a white
  /// point measured from the neighboring paper under this illumination.
  LabColor localLabAt(int i, int paperPixel) {
    return _labWithWhite(_rgbAt(_rgba, i), _rgbAt(_rgba, paperPixel));
  }

  /// Both paper shoulders must explain the chroma of a confirmed pigment pixel.
  bool explainsStrokeChroma(int pixel, int offset) {
    final rgb = _rgbAt(_rgba, pixel);
    bool explains(int shoulder) {
      final white = _rgbAt(_rgba, shoulder);
      final local = _labWithWhite(rgb, white);
      final localSquared = local.a * local.a + local.b * local.b;
      if (localSquared > 19 * 19) return false;
      // Compare at the same brightness to isolate the effect of paper hue.
      final luma = _luma[shoulder];
      final neutral = _labWithWhite(rgb, RgbColor(luma, luma, luma));
      return math.sqrt(neutral.a * neutral.a + neutral.b * neutral.b) >=
          math.sqrt(localSquared) + 1;
    }

    return explains(pixel - offset) && explains(pixel + offset);
  }
}

LabColor _labWithWhite(RgbColor rgb, RgbColor white) => linearRgbToLab(
  math.min(1, _linear[rgb.r] / _linear[math.max(1, white.r)]),
  math.min(1, _linear[rgb.g] / _linear[math.max(1, white.g)]),
  math.min(1, _linear[rgb.b] / _linear[math.max(1, white.b)]),
);

RgbColor _rgbAt(Uint8List rgba, int pixel) {
  final j = pixel * 4;
  final alpha = rgba[j + 3];
  return RgbColor(
    overWhite(rgba[j], alpha),
    overWhite(rgba[j + 1], alpha),
    overWhite(rgba[j + 2], alpha),
  );
}

/// Brackets the visible paper in both axes from bright, uniform samples.
final class PaperExtent {
  PaperExtent(
    PaperColor paper,
    Uint8List rgba,
    this.width,
    int height, {
    bool mixedLighting = false,
  }) : step = math.max(2, math.min(width, height) ~/ 200) {
    final cols = (width + 2 * step - 1) ~/ (2 * step);
    final rows = (height + 2 * step - 1) ~/ (2 * step);
    _left = Int32List(rows)..fillRange(0, rows, width);
    _right = Int32List(rows);
    _top = Int32List(cols)..fillRange(0, cols, height);
    _bottom = Int32List(cols);
    for (var y = 0; y < height; y += step) {
      for (var x = 0; x < width; x += step) {
        final i = y * width + x;
        final color = paper.labAt(rgba, i);
        final neutral =
            color.l >= 63 && color.a * color.a + color.b * color.b <= 16 * 16;
        if ((!neutral && !(mixedLighting && paper._isLocallyLitPaper(i))) ||
            x + 2 < width && deltaE76(color, paper.labAt(rgba, i + 2)) > 4 ||
            y + 2 < height &&
                deltaE76(color, paper.labAt(rgba, i + 2 * width)) > 4) {
          continue;
        }
        final row = y ~/ (2 * step);
        final col = x ~/ (2 * step);
        _left[row] = math.min(_left[row], x);
        _right[row] = math.max(_right[row], x);
        _top[col] = math.min(_top[col], y);
        _bottom[col] = math.max(_bottom[col], y);
      }
    }
  }

  final int width, step;
  late final Int32List _left, _right, _top, _bottom;

  bool contains(int i) {
    final x = i % width;
    final y = i ~/ width;
    final row = y ~/ (2 * step);
    final col = x ~/ (2 * step);
    return x >= _left[row] &&
        x <= _right[row] &&
        y >= _top[col] &&
        y <= _bottom[col];
  }
}

final class _WhiteBalance {
  _WhiteBalance(RgbColor white)
    : _red = _balancedChannel(white.r),
      _green = _balancedChannel(white.g),
      _blue = _balancedChannel(white.b),
      paperLuma = rgbLuma(white.r, white.g, white.b),
      _cast = rgbToLab(white);

  final Float64List _red, _green, _blue;
  final LabColor _cast;
  final int paperLuma;

  LabColor lab(int r, int g, int b) =>
      linearRgbToLab(_red[r], _green[g], _blue[b]);

  bool hasChroma(int r, int g, int b) {
    const minChroma = 18;
    final color = lab(r, g, b);
    final chromaSquared = color.a * color.a + color.b * color.b;
    if (chromaSquared < minChroma * minChroma) return false;
    // Some phone photos retain the illuminant hue in dark and midtone
    // neutrals after correction. Require extra chroma in that same direction.
    final castProjection =
        (color.a * _cast.a + color.b * _cast.b) / math.sqrt(chromaSquared);
    final threshold = minChroma + (0.5 * castProjection).clamp(0, 12);
    return chromaSquared >= threshold * threshold;
  }
}

Float64List _balancedChannel(int white) => Float64List.fromList([
  // Von Kries diagonal gains in linear RGB, with gamut clipping.
  for (final value in _linear) math.min(1, value / _linear[math.max(1, white)]),
]);

RgbColor _paperWhite(Uint8List rgba, Uint8List luma) {
  // Sample evenly at photo resolutions. Estimate the white from the channel
  // medians of the brightest 10% of plausible paper pixels. The saturation
  // limit still admits cream paper or a strong warm lamp.
  final step = math.max(1, luma.length ~/ 50000);
  final samples = Iterable<int>.generate(
    (luma.length + step - 1) ~/ step,
    (i) => i * step,
  );
  RgbColor? estimate(int maxSaturation) => _estimateWhite(
    rgba,
    luma,
    samples,
    minLuma: 120,
    minSamples: 1,
    maxSaturation: maxSaturation,
  );
  return estimate(_paperSaturation) ??
      estimate(_warmPaperSaturation) ??
      const RgbColor(255, 255, 255);
}

RgbColor? _interiorWhite(
  Uint8List rgba,
  Uint8List luma,
  int width,
  int height,
) {
  final step = math.max(1, (math.sqrt(luma.length / 50000)).round());
  final insetX = width ~/ 10;
  final insetY = height ~/ 10;
  Iterable<int> samples() sync* {
    for (var y = insetY; y < height - insetY; y += step) {
      for (var x = insetX; x < width - insetX; x += step) {
        final i = y * width + x;
        if (x + 1 < width && (luma[i] - luma[i + 1]).abs() > 4 ||
            y + 1 < height && (luma[i] - luma[i + width]).abs() > 4) {
          continue;
        }
        yield i;
      }
    }
  }

  return _estimateWhite(rgba, luma, samples(), minLuma: 120, minSamples: 1);
}

typedef _LocalPaper = ({_WhiteBalance paper, _WhiteBalance? shade});

_LocalPaper? _localWhite(
  Uint8List rgba,
  Uint8List luma,
  int width,
  int height,
  int tx,
  int ty,
  int size,
  int maxSaturation, {
  bool Function(int)? eligible,
}) {
  final x = tx * size;
  final y = ty * size;
  final right = math.min(width, x + size);
  final bottom = math.min(height, y + size);
  const step = 3;
  Iterable<int> samples() sync* {
    for (var row = y; row < bottom; row += step) {
      for (var col = x; col < right; col += step) {
        final i = row * width + col;
        if (eligible == null || eligible(i)) yield i;
      }
    }
  }

  final minSamples = math.max(
    5,
    (right - x) * (bottom - y) ~/ (step * step * 6),
  );
  final white = _estimateWhite(
    rgba,
    luma,
    samples(),
    minLuma: 70,
    minSamples: minSamples,
    maxSaturation: maxSaturation,
  );
  if (white == null) return null;
  final paper = _WhiteBalance(white);
  // A local window can straddle differently lit parts of the paper. Keep a
  // second reference if there is enough plausible paper under the shadow.
  final shade = _estimateWhite(
    rgba,
    luma,
    samples(),
    minLuma: 70,
    maxLuma: paper.paperLuma * 3 ~/ 4,
    minSamples: minSamples,
    maxSaturation: maxSaturation,
  );
  return (paper: paper, shade: shade == null ? null : _WhiteBalance(shade));
}

RgbColor? _estimateWhite(
  Uint8List rgba,
  Uint8List luma,
  Iterable<int> samples, {
  required int minLuma,
  int maxLuma = 255,
  int maxSaturation = _paperSaturation,
  required int minSamples,
}) {
  final candidates = <int>[];
  final brightness = Uint32List(256);
  var paperSamples = 0;
  for (final i in samples) {
    if (luma[i] < minLuma || luma[i] > maxLuma) continue;
    final rgb = _rgbAt(rgba, i);
    if (_saturationOver(rgb, maxSaturation)) {
      if (maxSaturation < _warmPaperSaturation &&
          !_saturationOver(rgb, _warmPaperSaturation)) {
        paperSamples++;
      }
      continue;
    }
    paperSamples++;
    candidates.add(i);
    brightness[luma[i]]++;
  }
  // A few neutral highlights must not set the white point on warm paper.
  if (candidates.length < minSamples || candidates.length * 6 < paperSamples) {
    return null;
  }
  var cutoff = 255;
  var count = brightness[cutoff];
  final target = (candidates.length + 9) ~/ 10;
  while (count < target) {
    count += brightness[--cutoff];
  }
  final channels = List.generate(3, (_) => Uint32List(256));
  for (final i in candidates) {
    if (luma[i] < cutoff) continue;
    final j = i * 4;
    for (var c = 0; c < 3; c++) {
      channels[c][overWhite(rgba[j + c], rgba[j + 3])]++;
    }
  }
  return RgbColor(
    histogramMedian(channels[0], count),
    histogramMedian(channels[1], count),
    histogramMedian(channels[2], count),
  );
}

bool _saturationOver(RgbColor color, int threshold) {
  final high = math.max(color.r, math.max(color.g, color.b));
  final low = math.min(color.r, math.min(color.g, color.b));
  return 100 * (high - low) > threshold * high;
}

int histogramMedian(Uint32List histogram, int count) {
  final rank = (count + 1) ~/ 2;
  var sum = 0;
  for (var i = 0; i < histogram.length; i++) {
    sum += histogram[i];
    if (sum >= rank) return i;
  }
  throw StateError('The histogram has fewer samples than expected.');
}
