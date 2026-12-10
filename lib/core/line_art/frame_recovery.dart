part of 'line_cleaner.dart';

const _existingBarrier = 1;
const _exteriorPaper = 2;
const _trialBarrier = 4;
const _remainingExterior = 8;
const _visitedPocket = 16;
const _sealedPaper = 32;
const _ridgeCenter = 64;
const _exteriorAfterRecovery = 128;

({int pixels, Uint8List paper})? _recoverFrameStrokes(
  Uint8List luma,
  Uint8List ink,
  Uint8List gray,
  Uint8List pigment,
  PaperColor paperColor,
  int width,
  _FrameBounds bounds,
  Int32List queue, {
  Uint8List? scratch,
  Uint8List? dominantFrame,
}) {
  final height = ink.length ~/ width;
  final shortSide = math.min(width, height);
  if (shortSide < 7) return null;
  // Keep the stroke-width test proportional to the crop at photo resolution.
  final ridgeRadius = (shortSide ~/ 100).clamp(3, 10);
  final radii = [
    3,
    if (ridgeRadius >= 7) ridgeRadius - 3,
    if (ridgeRadius > 3) ridgeRadius,
  ];
  final flags = scratch ?? Uint8List(ink.length);
  scratch?.fillRange(0, ink.length, 0);
  for (var i = 0; i < ink.length; i++) {
    if (ink[i] != 0) _markBarrier(flags, width, i, _existingBarrier);
  }
  _floodFramePaper(
    flags,
    width,
    queue,
    mask: _existingBarrier | _exteriorPaper,
    open: 0,
    mark: _exteriorPaper,
  );

  // Use the detected drawing's bounds. A rotated or loosely cropped drawing
  // can legitimately put margin inside the center of the photo.
  final core = _frameCore(bounds);
  if (!_hasExteriorInCore(flags, width, core, _exteriorPaper)) return null;

  final normals = [1, width, width + 1, width - 1];
  final ridgeVisited = Uint8List((flags.length + 7) >> 3);
  final candidates = _traceFrameRidges(
    flags,
    luma,
    ink,
    pigment,
    paperColor,
    width,
    normals,
    radii,
    queue,
    ridgeVisited,
  );
  if (candidates == 0) return null;
  _floodFramePaper(
    flags,
    width,
    queue,
    mask: _exteriorPaper | _trialBarrier | _remainingExterior,
    open: _exteriorPaper,
    mark: _remainingExterior,
  );

  // Keep the candidate pixels at a newly sealed, substantial paper pocket.
  // Test the local topology before writing anything to the cleaned image.
  const pocketMask =
      _exteriorPaper | _trialBarrier | _remainingExterior | _visitedPocket;
  final minArea = (ink.length + 149) ~/ 150;
  final minSpan = (shortSide + 19) ~/ 20;
  var sealsCore = false;
  for (var i = 0; i < flags.length; i++) {
    if (flags[i] & pocketMask != _exteriorPaper) continue;
    final size = _floodFramePaper(
      flags,
      width,
      queue,
      mask: pocketMask,
      open: _exteriorPaper,
      mark: _visitedPocket,
      seed: i,
    );
    if (size < minArea) continue;
    var left = width, top = height, right = 0, bottom = 0;
    var overlapsCore = false, touchesInk = false;
    for (var j = 0; j < size; j++) {
      final pixel = queue[j];
      final x = pixel % width;
      final y = pixel ~/ width;
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
      overlapsCore |=
          x >= core.left &&
          x <= core.right &&
          y >= core.top &&
          y <= core.bottom;
      if (!touchesInk) {
        touchesInk = _hasRecoveryPixel(
          flags,
          width,
          pixel,
          1,
          _existingBarrier,
        );
      }
    }
    if (!overlapsCore ||
        !touchesInk ||
        right - left + 1 < minSpan ||
        bottom - top + 1 < minSpan) {
      continue;
    }
    sealsCore = true;
    for (var j = 0; j < size; j++) {
      flags[queue[j]] |= _sealedPaper;
    }
  }
  if (!sealsCore) return null;

  var recovered = 0;
  for (var i = 0; i < flags.length; i++) {
    if (flags[i] & _ridgeCenter == 0) continue;
    if (!_hasRecoveryPixel(flags, width, i, 2, _sealedPaper) ||
        !_hasRecoveryPixel(flags, width, i, 14, _remainingExterior)) {
      flags[i] &= ~_ridgeCenter;
      continue;
    }
    _markBarrier(flags, width, i, _existingBarrier);
    recovered++;
  }
  if (recovered == 0) return null;

  // Find paper newly enclosed by the retained strokes, including smaller
  // adjacent pockets, so white balance and prefill use the repaired frame.
  const recoveryMask =
      _exteriorPaper | _existingBarrier | _exteriorAfterRecovery;
  _floodFramePaper(
    flags,
    width,
    queue,
    mask: recoveryMask,
    open: _exteriorPaper,
    mark: _exteriorAfterRecovery,
  );
  if (!_hasExteriorInCore(flags, width, core, recoveryMask)) return null;

  // The ridge visited set is no longer needed. Reuse its packed storage.
  final paper = ridgeVisited..fillRange(0, ridgeVisited.length, 0);
  for (var i = 0; i < flags.length; i++) {
    if (flags[i] & _ridgeCenter != 0) {
      final x = i % width;
      final y = i ~/ width;
      final room = math.min(
        math.min(x, width - 1 - x),
        math.min(y, height - 1 - y),
      );
      final cast = pigment[i] == 0 ? null : paperColor;
      final depth = _ridgeDepth(luma, i, width, normals, radii, room, cast);
      ink[i] = 1;
      // Keep the recovered outline soft, with shade proportional to contrast.
      gray[i] = 255 - depth.clamp(24, 95);
      pigment[i] = 0;
      dominantFrame?[i] = 1;
    }
    final newlyEnclosed = flags[i] & recoveryMask == _exteriorPaper;
    if (newlyEnclosed) {
      if (dominantFrame?[i] == 2) dominantFrame![i] = 0;
      paper[i >> 3] |= 1 << (i & 7);
    }
  }
  return (pixels: recovered, paper: paper);
}

int _traceFrameRidges(
  Uint8List flags,
  Uint8List luma,
  Uint8List ink,
  Uint8List pigment,
  PaperColor paperColor,
  int width,
  List<int> normals,
  List<int> radii,
  Int32List queue,
  Uint8List visited,
) {
  final height = flags.length ~/ width;
  var tail = 0;
  void visit(int x, int y) {
    final i = y * width + x;
    final bit = 1 << (i & 7);
    if (visited[i >> 3] & bit != 0) return;
    visited[i >> 3] |= bit;
    if (ink[i] != 0) return;
    if (flags[i] & _exteriorPaper == 0 &&
        (flags[i] & _existingBarrier == 0 ||
            !_hasRecoveryPixel(flags, width, i, 1, _exteriorPaper))) {
      return;
    }
    final cast = pigment[i] == 0 ? null : paperColor;
    if (cast != null && luma[i] > _solidInkLuma) return;
    final room = math.min(
      math.min(x, width - 1 - x),
      math.min(y, height - 1 - y),
    );
    if (_ridgeDepth(
          luma,
          i,
          width,
          normals,
          radii,
          room,
          cast,
          firstMatch: true,
        ) ==
        0) {
      return;
    }
    flags[i] |= _ridgeCenter;
    _markBarrier(flags, width, i, _trialBarrier);
    queue[tail++] = i;
  }

  void visitNear(int x, int y, int radius) {
    final left = math.max(3, x - radius);
    final right = math.min(width - 4, x + radius);
    final bottom = math.min(height - 4, y + radius);
    for (var row = math.max(3, y - radius); row <= bottom; row++) {
      for (var col = left; col <= right; col++) {
        visit(col, row);
      }
    }
  }

  // Start at the exterior edge of established ink. Each further step needs
  // its own ridge evidence, including in the middle of a long faint side.
  for (var y = 1; y < height - 1; y++) {
    for (var x = 1; x < width - 1; x++) {
      final i = y * width + x;
      if (flags[i] & _existingBarrier != 0 &&
          (flags[i - 1] | flags[i + 1] | flags[i - width] | flags[i + width]) &
                  _exteriorPaper !=
              0) {
        visitNear(x, y, 2);
      }
    }
  }
  for (var head = 0; head < tail; head++) {
    final i = queue[head];
    // At most two missing pixels between successive supported centers. The
    // one-pixel barrier on each side handles gaps of this size in the trial.
    visitNear(i % width, i ~/ width, 3);
  }
  return tail;
}

_FrameBounds _frameCore(_FrameBounds bounds) {
  final insetX = (bounds.right - bounds.left + 1) ~/ 5;
  final insetY = (bounds.bottom - bounds.top + 1) ~/ 5;
  return (
    left: bounds.left + insetX,
    top: bounds.top + insetY,
    right: bounds.right - insetX,
    bottom: bounds.bottom - insetY,
  );
}

bool _hasExteriorInCore(
  Uint8List flags,
  int width,
  _FrameBounds core,
  int mask,
) {
  final requiredArea = (flags.length + 499) ~/ 500;
  var area = 0;
  for (var y = core.top; y <= core.bottom; y++) {
    final end = y * width + core.right;
    for (var i = y * width + core.left; i <= end; i++) {
      if (flags[i] & mask == _exteriorPaper && ++area >= requiredArea) {
        return true;
      }
    }
  }
  return false;
}

int _ridgeDepth(
  Uint8List luma,
  int i,
  int width,
  List<int> normals,
  List<int> radii,
  int room,
  PaperColor? cast, {
  bool firstMatch = false,
}) {
  final center = luma[i];
  var depth = 0;
  // This branch is limited to small crops from tests and tiny photos.
  final smallCrop = radii.last <= 4;
  final wideRadius = radii.last + 4;
  for (final normal in normals) {
    final before = luma[i - normal] - center;
    final after = luma[i + normal] - center;
    if (before < 0 || after < 0) continue;
    final middleLeft = luma[i - 2 * normal] - center;
    final middleRight = luma[i + 2 * normal] - center;
    // At photo resolution, retain the center check that keeps shallow paper
    // texture from joining otherwise distinct strokes during tracing.
    if (!smallCrop && before < 3 && after < 3) {
      final nearLeft = luma[i - 3 * normal] - center;
      final nearRight = luma[i + 3 * normal] - center;
      if ((!_bendsAtStroke(before, middleLeft, nearLeft) &&
              !_bendsAtStroke(after, middleRight, nearRight)) ||
          (_keepsRising(before, middleLeft, nearLeft) &&
              _keepsRising(after, middleRight, nearRight))) {
        continue;
      }
    }
    int? farLeft;
    var farRight = 0;
    for (final radius in radii) {
      if (radius > room || (cast != null && radius > 3)) break;
      final left = luma[i - radius * normal] - center;
      final right = luma[i + radius * normal] - center;
      final contrast = math.min(left, right);
      if (contrast < 4) continue;
      if (smallCrop) {
        if (middleLeft <= left &&
            middleRight <= right &&
            4 * math.min(middleLeft, middleRight) < 3 * contrast) {
          continue;
        }
        if (normal > 1 && normal != width) {
          final tangent = normal == width + 1 ? width - 1 : width + 1;
          if (center - math.min(luma[i - tangent], luma[i + tangent]) >
              contrast) {
            continue;
          }
        }
      }
      // Wide samples can veto a ridge. Compare each shoulder to its own
      // reference so a lighting slope on one side can preserve a thin edge.
      if (farLeft == null) {
        var leftReference = 0;
        for (
          var reach = wideRadius;
          reach <= room && reach <= wideRadius + 3;
          reach += 3
        ) {
          final offset = reach * normal;
          leftReference = math.max(leftReference, luma[i - offset] - center);
          farRight = math.max(farRight, luma[i + offset] - center);
        }
        farLeft = leftReference;
      }
      if (5 * left < 3 * farLeft && 5 * right < 3 * farRight) continue;
      // Chroma vetoes recovery unless a dark, sharp outline shares the cast
      // of the photographed paper on both sides of the same ridge.
      if (cast != null &&
          (contrast < 16 || !cast.explainsStrokeChroma(i, 3 * normal))) {
        continue;
      }
      if (firstMatch) return contrast;
      depth = math.max(depth, contrast);
    }
  }
  return depth >= 4 ? depth : 0;
}

bool _bendsAtStroke(int near, int middle, int far) =>
    (middle - 2 * near).abs() >= 2 || (far - 2 * middle + near).abs() >= 2;

bool _keepsRising(int near, int middle, int far) {
  final rise = middle - near;
  return rise >= 2 && far - middle >= rise - 1;
}

void _markBarrier(Uint8List flags, int width, int pixel, int mark) {
  final x = pixel % width;
  final left = x == 0 ? 0 : -1;
  final right = x + 1 == width ? 0 : 1;
  for (var row = pixel - width; row <= pixel + width; row += width) {
    if (row < 0 || row >= flags.length) continue;
    for (var i = row + left; i <= row + right; i++) {
      flags[i] |= mark;
    }
  }
}

bool _hasRecoveryPixel(
  Uint8List flags,
  int width,
  int pixel,
  int radius,
  int mark,
) {
  final x = pixel % width;
  final left = math.max(-radius, -x);
  final right = math.min(radius, width - 1 - x);
  final first = math.max(pixel - radius * width, x);
  final last = math.min(pixel + radius * width, flags.length - width + x);
  for (var row = first; row <= last; row += width) {
    for (var i = row + left; i <= row + right; i++) {
      if (flags[i] & mark != 0) return true;
    }
  }
  return false;
}

int _floodFramePaper(
  Uint8List flags,
  int width,
  Int32List queue, {
  required int mask,
  required int open,
  required int mark,
  int? seed,
}) {
  var tail = 0, area = 0;
  final size = flags.length;
  final words = Uint32List.view(flags.buffer, flags.offsetInBytes, size >> 2);
  const repeatByte = 0x01010101;
  final wordMask = mask * repeatByte;
  final wordOpen = open * repeatByte;
  final wordMark = mark * repeatByte;

  int visit(int pixel, int row) {
    var left = pixel, right = pixel + 1;
    while (left > row) {
      if (left & 3 == 0 &&
          left - 4 >= row &&
          ((words[(left - 4) >> 2] & wordMask) >>> 0) == wordOpen) {
        left -= 4;
      } else if (flags[left - 1] & mask == open) {
        left--;
      } else {
        break;
      }
    }
    final end = row + width;
    while (right < end) {
      if (right & 3 == 0 &&
          right + 4 <= end &&
          ((words[right >> 2] & wordMask) >>> 0) == wordOpen) {
        right += 4;
      } else if (flags[right] & mask == open) {
        right++;
      } else {
        break;
      }
    }
    // A singleton takes one slot and longer runs take two, so the shared
    // queue can hold every run. Adjacent rows only need one visit per run.
    queue[tail++] = right == left + 1 ? ~left : left;
    if (right > left + 1) queue[tail++] = right;
    var i = left;
    for (; i < right && i & 3 != 0; i++) {
      flags[i] |= mark;
    }
    for (; i + 4 <= right; i += 4) {
      words[i >> 2] |= wordMark;
    }
    for (; i < right; i++) {
      flags[i] |= mark;
    }
    area += right - left;
    return right;
  }

  void visitEdge(int pixel, int row) {
    if (flags[pixel] & mask == open) visit(pixel, row);
  }

  if (seed != null) {
    visitEdge(seed, seed - seed % width);
  } else {
    for (var x = 0; x < width; x++) {
      visitEdge(x, 0);
      visitEdge(size - width + x, size - width);
    }
    for (var row = 0; row < size; row += width) {
      visitEdge(row, row);
      visitEdge(row + width - 1, row);
    }
  }

  void visitRow(int start, int end, int row) {
    for (var i = start; i < end;) {
      // Neighboring runs often cover the same long strip of paper.
      if (i & 3 == 0 &&
          i + 4 <= end &&
          ((words[i >> 2] & wordMark) >>> 0) == wordMark) {
        i += 4;
      } else {
        i = flags[i] & mask == open ? visit(i, row) : i + 1;
      }
    }
  }

  for (var head = 0; head < tail;) {
    final entry = queue[head++];
    final start = entry < 0 ? ~entry : entry;
    final end = entry < 0 ? start + 1 : queue[head++];
    final row = start - start % width;
    if (row > 0) {
      visitRow(start - width, end - width, row - width);
    }
    if (row + width < size) {
      visitRow(start + width, end + width, row + width);
    }
  }
  if (seed != null) {
    // The pocket caller needs every pixel. Expand backwards because each
    // run uses at most as many slots as it has pixels.
    for (var i = area; tail > 0;) {
      final entry = queue[--tail];
      if (entry < 0) {
        queue[--i] = ~entry;
      } else {
        final start = queue[--tail];
        for (var pixel = entry - 1; pixel >= start; pixel--) {
          queue[--i] = pixel;
        }
      }
    }
  }
  return area;
}
