import 'dart:math' as math;
import 'dart:typed_data';

import 'line_art_params.dart';
import 'paper_color.dart';

part 'frame_recovery.dart';

const _paperCutoff = 230;
const _solidInkLuma = 45;

/// The grayscale ink and binary fill barrier for the same image.
final class LineArt {
  LineArt._(
    this.gray,
    this.ink,
    this.inkPixels,
    this.paperColor,
    this.colorMask,
    this.frame,
  );

  /// One grayscale byte per pixel in row-major order. Paper is 255.
  final Uint8List gray;

  /// One byte per pixel in row-major order, with 1 for ink and 0 for paper.
  final Uint8List ink;

  /// The number of pixels marked as ink in [ink].
  final int inkPixels;

  /// Samples of the photo with its paper white balance.
  final PaperColor paperColor;

  /// Photographed pigment after accounting for the cleaned outlines.
  final Uint8List colorMask;

  /// Dominant closed illustration frame, with 2 for pixels outside it.
  final Uint8List? frame;
}

Uint8List _rgbaLuminance(Uint8List rgba, int width, int height) {
  final count = width * height;
  if (width <= 0 || height <= 0 || rgba.length != count * 4) {
    throw ArgumentError('El tamaño del búfer RGBA no coincide con la imagen.');
  }
  final luma = Uint8List(count);
  for (var i = 0, j = 0; i < count; i++, j += 4) {
    final alpha = rgba[j + 3];
    luma[i] = rgbLuma(
      overWhite(rgba[j], alpha),
      overWhite(rgba[j + 1], alpha),
      overWhite(rgba[j + 2], alpha),
    );
  }
  return luma;
}

void _checkSize(Uint8List pixels, int width, int height) {
  if (width <= 0 || height <= 0 || pixels.length != width * height) {
    throw ArgumentError('El tamaño del búfer no coincide con la imagen.');
  }
}

/// Summed-area table padded with a zero row and column, stride width + 1.
Uint32List integralImage(Uint8List pixels, int width, int height) {
  _checkSize(pixels, width, height);
  // 1600 * 1200 * 255 = 489,600,000, below 2^32 - 1.
  if (pixels.length > 0xffffffff ~/ 255) {
    throw ArgumentError(
      'La imagen excede la capacidad de la integral de 32 bits.',
    );
  }
  final stride = width + 1;
  final integral = Uint32List(stride * (height + 1));
  for (var y = 0; y < height; y++) {
    final row = (y + 1) * stride;
    var sum = 0;
    for (var x = 0; x < width; x++) {
      sum += pixels[y * width + x];
      integral[row + x + 1] = sum + integral[row + x + 1 - stride];
    }
  }
  return integral;
}

/// Visits clipped windows with the given extents on either side of each pixel.
void _localSums(
  Uint32List integral,
  int width,
  int height,
  int before,
  int after,
  void Function(int index, int sum, int area) visit,
) {
  final stride = width + 1;
  for (var y = 0; y < height; y++) {
    final top = math.max(0, y - before);
    final bottom = math.min(height, y + after + 1);
    final topRow = top * stride;
    final bottomRow = bottom * stride;
    for (var x = 0; x < width; x++) {
      final left = math.max(0, x - before);
      final right = math.min(width, x + after + 1);
      final sum =
          integral[bottomRow + right] -
          integral[bottomRow + left] -
          integral[topRow + right] +
          integral[topRow + left];
      visit(y * width + x, sum, (right - left) * (bottom - top));
    }
  }
}

Uint8List _normalizePaper(Uint8List luma, int width, int height, int radius) {
  final normalized = Uint8List(luma.length);
  _localSums(
    integralImage(luma, width, height),
    width,
    height,
    radius,
    radius,
    (i, sum, area) {
      if (sum != 0) {
        normalized[i] = math.min(255, (255 * luma[i] * area + sum ~/ 2) ~/ sum);
      }
    },
  );
  return normalized;
}

int _globalPaperLuma(Uint8List luma) {
  final histogram = Uint32List(256);
  for (final value in luma) {
    histogram[value]++;
  }
  final rank = (luma.length * 9 + 9) ~/ 10;
  var count = 0;
  for (var value = 0; value < 255; value++) {
    count += histogram[value];
    if (count >= rank) return value;
  }
  return 255;
}

/// Cleans a tightly packed, premultiplied RGBA8888 image in row-major order.
///
/// The image is composited over white before calculating luminance. The
/// input buffer is left intact.
LineArt cleanLineArt(
  Uint8List rgba,
  int width,
  int height, {
  LineArtParams params = const LineArtParams(),
}) {
  return LineArtPhoto(rgba, width, height).clean(params);
}

/// The luminance and chromatic analysis shared by previews of the same photo.
final class LineArtPhoto {
  LineArtPhoto(Uint8List rgba, this.width, this.height)
    : _rgba = rgba,
      _luma = _rgbaLuminance(rgba, width, height);

  final Uint8List _rgba, _luma;
  final int width, height;
  late final _paper = PaperColor(_rgba, _luma, width, height);
  late final _paperLuma = _globalPaperLuma(_luma);
  Uint8List? _normalized;
  int? _radius;

  LineArt clean(LineArtParams params) {
    final luma = _luma;
    final LineArtParams(
      :paperRadius,
      :bradleyWindow,
      :bradleyT,
      :minSpeck,
      :darkSpeckLuma,
      :solidInkPercent,
    ) = params;
    final shortSide = math.min(width, height);
    final radius = paperRadius ?? math.max(1, (shortSide / 8).round());
    final window = bradleyWindow ?? math.max(3, (shortSide / 16).round());
    final speckArea = minSpeck ?? math.max(4, (luma.length * 0.00002).round());
    RangeError.checkValueInInterval(radius, 1, 0x7fffffff, 'paperRadius');
    RangeError.checkValueInInterval(window, 1, 0x7fffffff, 'bradleyWindow');
    RangeError.checkValueInInterval(speckArea, 0, 0x7fffffff, 'minSpeck');
    RangeError.checkValueInInterval(darkSpeckLuma, 0, 255, 'darkSpeckLuma');
    RangeError.checkValueInInterval(solidInkPercent, 0, 100, 'solidInkPercent');
    if (!bradleyT.isFinite || bradleyT < 0 || bradleyT >= 1) {
      throw ArgumentError.value(bradleyT, 'bradleyT', 'Debe estar en [0, 1).');
    }

    final paperColor = _paper;
    final color = paperColor.mask;
    if (radius != _radius) {
      _normalized = _normalizePaper(luma, width, height, radius);
      _radius = radius;
    }
    final normalized = _normalized!;
    final paperLuma = _paperLuma;
    final solidInkLuma = math.max(
      _solidInkLuma,
      paperLuma * solidInkPercent ~/ 100,
    );
    final ink = Uint8List(luma.length);
    final bradleyFactor = 1 - bradleyT;
    _localSums(
      integralImage(normalized, width, height),
      width,
      height,
      window ~/ 2,
      (window - 1) ~/ 2,
      (i, sum, area) {
        final value = normalized[i];
        // A window filled with ink can have no local contrast.
        if (luma[i] <= solidInkLuma ||
            (value < _paperCutoff && value * area < sum * bradleyFactor)) {
          ink[i] = color[i] == 0 ? 1 : 2;
        }
      },
    );
    final queue = Int32List(ink.length);
    final (:outline, :hasInterior, :dominant, :openBounds) = _illustrationFrame(
      ink,
      width,
      height,
      queue,
    );
    final colorMask = paperColor.refineInk(
      ink,
      hasInterior ? outline : null,
      dominant,
      queue,
    );
    for (var i = 0; i < ink.length; i++) {
      if (ink[i] == 2) ink[i] = 0;
    }
    if (speckArea > 1) {
      _removeSpecks(ink, luma, width, speckArea, darkSpeckLuma, queue);
    }

    final gray = Uint8List(luma.length);
    var inkPixels = 0;
    for (var i = 0; i < gray.length; i++) {
      if (ink[i] == 0) {
        gray[i] = 255;
        continue;
      }
      ink[i] = 1;
      inkPixels++;
      var value = normalized[i];
      if (luma[i] <= _solidInkLuma) {
        value = luma[i];
      } else if (luma[i] <= solidInkLuma) {
        value = math.min(value, 255 * luma[i] ~/ paperLuma);
      }
      gray[i] =
          ((value - _solidInkLuma) * 255 ~/ (_paperCutoff - _solidInkLuma))
              .clamp(0, 255);
    }
    final recovery = openBounds == null
        ? null
        : _recoverFrameStrokes(
            luma,
            ink,
            gray,
            colorMask,
            paperColor,
            width,
            openBounds,
            queue,
            scratch: dominant == null ? outline : null,
            dominantFrame: dominant,
          );
    return LineArt._(
      gray,
      ink,
      inkPixels + (recovery?.pixels ?? 0),
      recovery == null
          ? paperColor
          : paperColor.withRecoveredPaper(recovery.paper),
      colorMask,
      dominant,
    );
  }
}

typedef _FrameBounds = ({int left, int top, int right, int bottom});

({
  Uint8List? outline,
  bool hasInterior,
  Uint8List? dominant,
  _FrameBounds? openBounds,
})
_illustrationFrame(Uint8List ink, int width, int height, Int32List queue) {
  const noFrame = (
    outline: null,
    hasInterior: false,
    dominant: null,
    openBounds: null,
  );
  if (width < 3 || height < 3) return noFrame;
  var tail = 0;
  var largest = 0;
  Uint8List? outline;
  _FrameBounds? bounds;
  var outlineArea = 0;
  var nearlyFullPage = false;

  void visit(int pixel) {
    if (ink[pixel] != 1) return;
    ink[pixel] = 3;
    queue[tail++] = pixel;
  }

  for (var i = 0; i < ink.length; i++) {
    if (ink[i] != 1) continue;
    tail = 0;
    visit(i);
    var left = width, right = 0, top = height, bottom = 0;
    for (var head = 0; head < tail; head++) {
      final pixel = queue[head];
      final x = pixel % width;
      final y = pixel ~/ width;
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
      for (
        var row = math.max(0, y - 1);
        row <= math.min(height - 1, y + 1);
        row++
      ) {
        for (
          var col = math.max(0, x - 1);
          col <= math.min(width - 1, x + 1);
          col++
        ) {
          visit(row * width + col);
        }
      }
    }
    final spanX = right - left + 1;
    final spanY = bottom - top + 1;
    final boundsArea = spanX * spanY;
    if (tail > largest &&
        (right - left) * 2 >= width &&
        (bottom - top) * 2 >= height &&
        left < width ~/ 2 &&
        right > width ~/ 2 &&
        top < height ~/ 2 &&
        bottom > height ~/ 2) {
      largest = tail;
      bounds = (left: left, top: top, right: right, bottom: bottom);
      outlineArea = boundsArea;
      nearlyFullPage =
          spanX * 5 >= width * 4 &&
          spanY * 5 >= height * 4 &&
          tail * 100 <= boundsArea * 14;
      final selected = outline ??= Uint8List(ink.length);
      selected.fillRange(0, selected.length, 0);
      for (var index = 0; index < tail; index++) {
        selected[queue[index]] = 1;
      }
    }
  }
  for (var i = 0; i < ink.length; i++) {
    if (ink[i] == 3) ink[i] = 1;
  }
  final frame = outline;
  if (frame == null) return noFrame;

  // Four-connected exterior flood keeps diagonal joins sealed.
  tail = _floodFramePaper(frame, width, queue, mask: 3, open: 0, mark: 2);
  final interior = ink.length - largest - tail;
  final closed = interior * 10 >= outlineArea * 7;
  final hasInterior = interior * 4 >= ink.length;
  // A large sealed compartment can satisfy the area check while the margin
  // still reaches a smaller compartment inside the drawing.
  final needsRecovery = _hasExteriorInCore(
    frame,
    width,
    _frameCore(bounds!),
    3,
  );
  return (
    outline: frame,
    hasInterior: hasInterior,
    dominant: hasInterior && nearlyFullPage && closed ? frame : null,
    openBounds: needsRecovery ? bounds : null,
  );
}

void _removeSpecks(
  Uint8List ink,
  Uint8List luma,
  int width,
  int minArea,
  int darkLuma,
  Int32List queue,
) {
  var tail = 0;

  void visit(int i) {
    if (ink[i] == 1) {
      ink[i] = 2;
      queue[tail++] = i;
    }
  }

  for (var i = 0; i < ink.length; i++) {
    if (ink[i] != 1) continue;
    tail = 0;
    visit(i);
    var lumaSum = 0;
    for (var head = 0; head < tail; head++) {
      final pixel = queue[head];
      lumaSum += luma[pixel];
      final x = pixel % width;
      // Diagonally touching ink belongs to the same speck.
      for (var row = pixel - width; row <= pixel + width; row += width) {
        if (row < 0 || row >= ink.length) continue;
        if (x > 0) visit(row - 1);
        visit(row);
        if (x + 1 < width) visit(row + 1);
      }
    }
    if (tail < minArea && lumaSum > darkLuma * tail) {
      for (var j = 0; j < tail; j++) {
        ink[queue[j]] = 0;
      }
    }
  }
}
