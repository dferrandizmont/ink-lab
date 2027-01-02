import 'dart:math' as math;
import 'dart:typed_data';

import 'line_art_params.dart';
import 'page_warp.dart' show pageTryMaxSide;

const _smallZoneArea = 50;
const _minBackgroundArea = 64;

/// Inclusive pixel coordinates of a zone's paintable bounding box.
typedef ZoneBounds = ({int minX, int minY, int maxX, int maxY});

/// A zone for someone who does not see the page: a pixel of its paper, to
/// point at it with, and its bounding box.
typedef PageZone = ({int zone, int x, int y, ZoneBounds bounds});

/// Bands of the page in which zones are read from left to right.
const _readingBands = 12;

/// The fixed paper regions of an image after closing gaps in the ink.
final class ZoneMap {
  ZoneMap._(
    this.width,
    this.height,
    this.labels,
    this.inkOwners,
    this.areas,
    this._bounds,
    this.backgroundZones,
    this.smallZoneCount,
    this.lostSmallZoneCount,
  );

  final int width;
  final int height;

  /// Row-major labels. Zero is ink and positive labels are paintable zones.
  final Int32List labels;

  /// Row-major color owners for ink pixels. Zero means paper or ownerless ink.
  /// Owners are the nearest paper zones by four-connected distance, with ties
  /// going to the lower label.
  final Int32List inkOwners;

  /// Pixel counts indexed by label, including ink at index zero.
  final Int32List areas;

  final Int32List _bounds;

  /// On a cropped page, distinct zones on the perimeter are separated by ink.
  /// This accommodates even a 1600 by 1600 page with alternating paper and ink.
  static const maxBackgroundZones = 2 * pageTryMaxSide;

  /// Zones of at least 64 pixels touching the border, in perimeter order.
  final List<int> backgroundZones;

  int? get backgroundZone => backgroundZones.firstOrNull;
  bool get hasBackground => backgroundZones.isNotEmpty;

  /// Number of zones with fewer than 50 pixels.
  final int smallZoneCount;

  /// Number of small baseline zones with no seed left after dilation.
  final int lostSmallZoneCount;

  int get zoneCount => areas.length - 1;

  /// Bounds of a zone's paper and the ink it colors. Returns null for ink
  /// (label zero) or an unknown label.
  ZoneBounds? boundsForZone(int zone) {
    if (zone <= 0 || zone > zoneCount) return null;
    final i = (zone - 1) * 4;
    return (
      minX: _bounds[i],
      minY: _bounds[i + 1],
      maxX: _bounds[i + 2],
      maxY: _bounds[i + 3],
    );
  }

  /// Every zone a tap can paint, specks included, from the top of the page to
  /// the bottom and from left to right. Each is placed by its pixel of paper
  /// closest to the middle of its bounding box.
  List<PageZone> readingOrder() {
    final points = Int32List(zoneCount + 1);
    final distances = Int32List(zoneCount + 1)
      ..fillRange(0, zoneCount + 1, 0x7fffffff);
    for (var y = 0, i = 0; y < height; y++) {
      for (var x = 0; x < width; x++, i++) {
        final label = labels[i];
        if (label == 0) continue;
        final box = (label - 1) * 4;
        // Twice the distance, to stay in whole numbers.
        final dx = 2 * x - _bounds[box] - _bounds[box + 2];
        final dy = 2 * y - _bounds[box + 1] - _bounds[box + 3];
        final distance = dx * dx + dy * dy;
        if (distance < distances[label]) {
          distances[label] = distance;
          points[label] = i;
        }
      }
    }
    final zones = <PageZone>[
      for (var label = 1; label <= zoneCount; label++)
        (
          zone: label,
          x: points[label] % width,
          y: points[label] ~/ width,
          bounds: boundsForZone(label)!,
        ),
    ];
    int band(PageZone zone) => zone.y * _readingBands ~/ height;
    zones.sort((a, b) {
      var order = band(a).compareTo(band(b));
      if (order == 0) order = a.x.compareTo(b.x);
      if (order == 0) order = a.y.compareTo(b.y);
      return order != 0 ? order : a.zone.compareTo(b.zone);
    });
    return List<PageZone>.unmodifiable(zones);
  }

  /// Looks up paper at ([x], [y]). On ink, searches up to [radius] pixels
  /// by Euclidean distance and prefers the lower label on ties.
  /// Returns null outside the image or when no zone is within reach.
  int? zoneAt(int x, int y, {int radius = 6}) {
    RangeError.checkNotNegative(radius, 'radius');
    if (x < 0 || x >= width || y < 0 || y >= height) return null;
    final direct = labels[y * width + x];
    if (direct != 0) return direct;

    final reach = math.min(radius, width + height);
    var bestDistance = reach * reach;
    int? bestZone;
    final right = math.min(width - 1, x + reach);
    final bottom = math.min(height - 1, y + reach);
    for (var py = math.max(0, y - reach); py <= bottom; py++) {
      final dy = py - y;
      for (var px = math.max(0, x - reach); px <= right; px++) {
        final dx = px - x;
        final distance = dx * dx + dy * dy;
        final label = labels[py * width + px];
        if (label != 0 &&
            (distance < bestDistance ||
                (distance == bestDistance &&
                    (bestZone == null || label < bestZone)))) {
          bestDistance = distance;
          bestZone = label;
        }
      }
    }
    return bestZone;
  }
}

/// Dilates ink by [k] square passes and labels the remaining paper.
///
/// Input is a row-major binary mask with zero for paper. Regions use
/// four-connectivity and expand back to the original ink after dilation.
/// The final paper regions then grow into ink to assign its color owners.
/// Pass [baseline] from k=0 for the same mask to count small original zones
/// with no surviving seed. [reverseGrowth] reverses each breadth-first layer
/// for testing the tie rule.
ZoneMap buildZones(
  Uint8List ink,
  int width,
  int height, {
  int k = LineArtParams.defaultK,
  ZoneMap? baseline,
  bool reverseGrowth = false,
}) {
  if (width <= 0 || height <= 0 || ink.length != width * height) {
    throw ArgumentError('El tamaño de la máscara no coincide con la imagen.');
  }
  RangeError.checkValueInInterval(k, 0, 3, 'k');
  final closedInk = k == 0 ? ink : _dilateInk(ink, width, k);
  final labels = Int32List(ink.length);
  final queue = Int32List(ink.length);
  var count = _labelPaper(closedInk, labels, queue, width, 0);
  final lostSmall = baseline == null || k == 0
      ? 0
      : _lostSmallZones(baseline, closedInk);
  if (k > 0) {
    _growZones(ink, labels, queue, width, reverseGrowth);
    // An original paper island wholly covered by dilation cannot reach a seed.
    count = _labelPaper(ink, labels, queue, width, count);
  }
  final inkOwners = Int32List(ink.length);
  if (count > 0) {
    _growZones(ink, labels, queue, width, reverseGrowth, inkOwners: inkOwners);
  }
  return _measureZones(labels, inkOwners, width, height, count, lostSmall);
}

ZoneMap _measureZones(
  Int32List labels,
  Int32List inkOwners,
  int width,
  int height,
  int count,
  int lostSmall,
) {
  final areas = Int32List(count + 1);
  final bounds = Int32List(count * 4);
  bounds.fillRange(0, bounds.length, -1);
  final perimeter = <int, int>{};
  for (var y = 0, i = 0; y < height; y++) {
    final edgeRow = y == 0 || y == height - 1;
    for (var x = 0; x < width; x++, i++) {
      final label = labels[i];
      areas[label]++;
      final owner = label == 0 ? inkOwners[i] : label;
      if (owner == 0) continue;
      final box = (owner - 1) * 4;
      if (bounds[box + 1] == -1) {
        bounds[box] = x;
        bounds[box + 1] = y;
        bounds[box + 2] = x;
      } else {
        if (x < bounds[box]) bounds[box] = x;
        if (x > bounds[box + 2]) bounds[box + 2] = x;
      }
      // In row-major order the first and last rows give minY and maxY.
      bounds[box + 3] = y;
      if (label != 0 && (edgeRow || x == 0 || x == width - 1)) {
        perimeter[label] = (perimeter[label] ?? 0) + 1;
      }
    }
  }
  var small = 0;
  for (var label = 1; label < areas.length; label++) {
    if (areas[label] < _smallZoneArea) small++;
  }
  final background =
      [
        for (final label in perimeter.keys)
          if (areas[label] >= _minBackgroundArea) label,
      ]..sort((a, b) {
        final hits = perimeter[b]!.compareTo(perimeter[a]!);
        return hits != 0 ? hits : a.compareTo(b);
      });
  return ZoneMap._(
    width,
    height,
    labels.asUnmodifiableView(),
    inkOwners.asUnmodifiableView(),
    areas.asUnmodifiableView(),
    bounds,
    List<int>.unmodifiable(background.take(ZoneMap.maxBackgroundZones)),
    small,
    lostSmall,
  );
}

Uint8List _dilateInk(Uint8List ink, int width, int k) {
  var source = ink;
  var target = Uint8List(ink.length);
  for (var pass = 0; pass < k; pass++) {
    for (var i = 0; i < source.length; i++) {
      if (source[i] == 0) continue;
      final x = i % width;
      final left = x > 0 ? 1 : 0;
      final right = x + 1 < width ? 1 : 0;
      for (var row = i - width; row <= i + width; row += width) {
        if (row >= 0 && row < source.length) {
          target.fillRange(row - left, row + right + 1, 1);
        }
      }
    }
    final previous = source;
    source = target;
    if (pass + 1 < k) {
      target = pass == 0 ? Uint8List(ink.length) : previous;
      if (pass != 0) target.fillRange(0, target.length, 0);
    }
  }
  return source;
}

int _labelPaper(
  Uint8List ink,
  Int32List labels,
  Int32List queue,
  int width,
  int count,
) {
  var tail = 0;

  void visit(int i) {
    if (ink[i] == 0 && labels[i] == 0) {
      labels[i] = count;
      queue[tail++] = i;
    }
  }

  for (var i = 0; i < labels.length; i++) {
    if (ink[i] != 0 || labels[i] != 0) continue;
    count++;
    tail = 0;
    visit(i);
    for (var head = 0; head < tail; head++) {
      final pixel = queue[head];
      final x = pixel % width;
      if (x > 0) visit(pixel - 1);
      if (x + 1 < width) visit(pixel + 1);
      if (pixel >= width) visit(pixel - width);
      if (pixel + width < labels.length) visit(pixel + width);
    }
  }
  return count;
}

int _lostSmallZones(ZoneMap baseline, Uint8List closedInk) {
  if (baseline.smallZoneCount == 0) return 0;
  final lost = Uint8List(baseline.areas.length);
  for (var label = 1; label < lost.length; label++) {
    if (baseline.areas[label] < _smallZoneArea) lost[label] = 1;
  }
  var count = baseline.smallZoneCount;
  for (var i = 0; i < closedInk.length && count > 0; i++) {
    final label = baseline.labels[i];
    if (closedInk[i] == 0 && lost[label] == 1) {
      lost[label] = 0;
      count--;
    }
  }
  return count;
}

void _growZones(
  Uint8List ink,
  Int32List labels,
  Int32List queue,
  int width,
  bool reverse, {
  Int32List? inkOwners,
}) {
  final target = inkOwners ?? labels;
  final growIntoInk = inkOwners != null;
  var tail = 0;
  // Seed the first layer from neighboring labeled pixels. Negative labels are
  // provisional, so a later proposal at the same distance can win the tie.
  for (var i = 0; i < labels.length; i++) {
    if ((ink[i] != 0) != growIntoInk || target[i] != 0) continue;
    var best = 0x7fffffff;
    final x = i % width;
    if (x > 0 && labels[i - 1] > 0) best = math.min(best, labels[i - 1]);
    if (x + 1 < width && labels[i + 1] > 0) {
      best = math.min(best, labels[i + 1]);
    }
    if (i >= width && labels[i - width] > 0) {
      best = math.min(best, labels[i - width]);
    }
    if (i + width < labels.length && labels[i + width] > 0) {
      best = math.min(best, labels[i + width]);
    }
    if (best != 0x7fffffff) {
      target[i] = -best;
      queue[tail++] = i;
    }
  }

  void offer(int i, int proposal) {
    if ((ink[i] != 0) != growIntoInk) return;
    final current = target[i];
    if (current == 0) {
      queue[tail++] = i;
      target[i] = proposal;
    } else if (current < 0 && proposal > current) {
      target[i] = proposal;
    }
  }

  var start = 0;
  while (start < tail) {
    final end = tail;
    for (var j = start; j < end; j++) {
      final i = queue[j];
      target[i] = -target[i];
    }
    for (var j = start; j < end; j++) {
      final i = queue[reverse ? end - 1 - (j - start) : j];
      final proposal = -target[i];
      final x = i % width;
      if (x > 0) offer(i - 1, proposal);
      if (x + 1 < width) offer(i + 1, proposal);
      if (i >= width) offer(i - width, proposal);
      if (i + width < labels.length) offer(i + width, proposal);
    }
    start = end;
  }
}
