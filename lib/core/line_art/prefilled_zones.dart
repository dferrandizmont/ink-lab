import 'dart:math' as math;
import 'dart:typed_data';

import '../color_utils.dart';
import '../model/marker_color.dart';
import 'line_cleaner.dart';
import 'paper_color.dart';
import 'zone_map.dart';

/// A zone with enough marker color to retain it when opening the page.
final class PrefilledZone {
  const PrefilledZone(this.zone, this.colorFraction, this.color);

  final int zone;
  final double colorFraction;
  final LabColor color;
}

/// Color coverage and representative Lab color from the original photo.
final class ZonePhotoColors {
  const ZonePhotoColors._(
    this._zoneCount,
    this._fractions,
    this._lab,
    this.prefilledZones,
  );

  final int _zoneCount;
  final Float64List? _fractions;
  final Int8List? _lab;
  final List<PrefilledZone> prefilledZones;

  /// A zone without chromatic pixels has zero coverage and no Lab sample.
  ({double colorFraction, LabColor? color}) forZone(int zone) {
    RangeError.checkValueInInterval(zone, 1, _zoneCount, 'zone');
    final fraction = _fractions?[zone] ?? 0.0;
    if (fraction == 0) return (colorFraction: 0.0, color: null);
    final index = zone * 3;
    final lab = _lab!;
    return (
      colorFraction: fraction,
      color: LabColor(
        lab[index].toDouble(),
        lab[index + 1].toDouble(),
        lab[index + 2].toDouble(),
      ),
    );
  }
}

ZonePhotoColors analyzeZonePhotoColors(
  LineArt lines,
  Uint8List rgba,
  ZoneMap zones,
) {
  final paper = lines.paperColor;
  final border = _borderZones(zones);
  final strides = Uint32List(zones.areas.length);
  final starts = Uint32List(zones.areas.length);
  var total = 0;
  for (var zone = 1; zone <= zones.zoneCount; zone++) {
    if (border[zone] != 0) continue;
    final area = zones.areas[zone];
    final stride = strides[zone] = (area + 4095) ~/ 4096;
    starts[zone] = total;
    total += (area + stride - 1) ~/ stride;
  }
  final samples = Uint32List(total);
  final seen = Uint32List(starts.length);
  for (var i = 0; i < zones.labels.length; i++) {
    final zone = zones.labels[i];
    final stride = strides[zone];
    if (stride == 0) continue;
    final index = seen[zone]++;
    if (index % stride == 0) samples[starts[zone] + index ~/ stride] = i;
  }

  final fractions = Float64List(starts.length);
  final lab = Int8List(starts.length * 3);
  final prefilled = <PrefilledZone>[];
  final frame = lines.frame;
  final extent = frame == null ? paper.colorExtent : null;
  final paperGrid = _PaperGrid(
    paper,
    rgba,
    zones,
    border,
    frame,
    lines.colorMask,
  );
  final checked = Uint32List(paperGrid.cells.length);
  final distinct = Uint8List(checked.length);
  final references = Int8List(checked.length);
  final whitePixels = Int32List(checked.length);
  final histogram = _LabHistogram();
  final strong = _LabHistogram();
  final colors = <LabColor>[];

  void record(int zone, double fraction, LabColor color) {
    fractions[zone] = fraction;
    final index = zone * 3;
    lab[index] = color.l.toInt();
    lab[index + 1] = color.a.toInt();
    lab[index + 2] = color.b.toInt();
  }

  for (var zone = 1; zone <= zones.zoneCount; zone++) {
    final stride = strides[zone];
    if (stride == 0) continue;
    final area = zones.areas[zone];
    final count = (area + stride - 1) ~/ stride;
    final start = starts[zone];
    var strongCount = 0;
    for (var sample = start; sample < start + count; sample++) {
      final pixel = samples[sample];
      final color = paper.labAt(rgba, pixel);
      histogram.add(color);
      colors.add(color);
      if (lines.colorMask[pixel] == 0) continue;
      strongCount++;
      strong.add(color);
    }
    final median = histogram.takeMedian(count);
    final chroma = _chroma(median);
    final delta = deltaE76(median, _paperWhite);
    final minChroma = area < 220 ? 11 : 8;
    final minArea = median.l < 35 ? 64 : 50;
    final standard = area >= minArea && chroma >= minChroma && delta >= 10;
    // For pale pigment, use both a uniform interior and nearby paper contrast.
    final paleCandidate =
        area >= 220 &&
        median.l >= 75 &&
        chroma >= 5 &&
        chroma < minChroma &&
        delta >= 9;
    var similar = 0;
    var uniform = 0;
    var compared = 0;
    if (standard || paleCandidate) {
      final tolerance = math.max(9.0, chroma * 0.35);
      for (var i = 0; i < count; i++) {
        final color = colors[i];
        if (_chroma(color) < (standard ? 6 : 4) ||
            deltaE76(color, median) > tolerance) {
          continue;
        }
        final pixel = samples[start + i];
        if (frame?[pixel] == 2 || extent?.contains(pixel) == false) continue;
        uniform++;
        final cell = paperGrid.cellAt(pixel);
        if (checked[cell] != zone) {
          checked[cell] = zone;
          references[cell] = paleCandidate
              ? paperGrid.pastelContrast(cell, zone, median)
              : paperGrid.differsFromPaper(cell, zone, median)
              ? 1
              : -1;
        }
        if (references[cell] != 0) compared++;
        if (references[cell] == 1) similar++;
      }
    }
    final strongMedian = strongCount == 0
        ? null
        : strong.takeMedian(strongCount);
    final contrast =
        paleCandidate &&
            25 * uniform >= 18 * count &&
            compared >= 20 &&
            3 * similar >= 2 * compared
        ? paperGrid.pastelContour(
            paper,
            rgba,
            samples,
            start,
            count,
            zone,
            median,
          )
        : _PastelContour.insufficient;
    final pastel = contrast != _PastelContour.insufficient;
    final filled = (standard && 5 * similar >= 3 * count) || pastel;
    if (filled) {
      var correctedCount = 0;
      final tolerance = math.max(9.0, chroma * 0.35);
      for (var i = 0; i < count; i++) {
        final pixel = samples[start + i];
        if (deltaE76(colors[i], median) > tolerance ||
            frame?[pixel] == 2 ||
            extent?.contains(pixel) == false) {
          continue;
        }
        final cell = paperGrid.cellAt(pixel);
        if (distinct[cell] != 1) {
          distinct[cell] = 1;
          whitePixels[cell] = paperGrid.nearestPaper(cell, zone, median.l);
        }
        final white = whitePixels[cell];
        histogram.add(white < 0 ? colors[i] : paper.localLabAt(pixel, white));
        correctedCount++;
      }
      distinct.fillRange(0, distinct.length, 0);
      final color = correctedCount == 0
          ? median
          : histogram.takeMedian(correctedCount);
      if (contrast == _PastelContour.limited &&
          _chroma(color) >= 4 &&
          color.a * median.a + color.b * median.b < 0) {
        // With only a short contrasting segment, conflicting hues under
        // the two white estimates are evidence of mixed illumination.
        colors.clear();
        continue;
      }
      final fraction = (pastel ? uniform : similar) / count;
      record(zone, fraction, color);
      prefilled.add(PrefilledZone(zone, fraction, color));
    } else if (strongMedian != null) {
      record(zone, strongCount / count, strongMedian);
    }
    colors.clear();
  }
  // Keep the entire prefill within one grouped paint edit.
  if (prefilled.length > ZoneMap.maxBackgroundZones) {
    prefilled.sort((a, b) {
      final byArea = zones.areas[b.zone].compareTo(zones.areas[a.zone]);
      return byArea == 0 ? a.zone.compareTo(b.zone) : byArea;
    });
    prefilled.length = ZoneMap.maxBackgroundZones;
  }
  prefilled.sort((a, b) => a.zone.compareTo(b.zone));
  return ZonePhotoColors._(
    zones.zoneCount,
    fractions,
    lab,
    List.unmodifiable(prefilled),
  );
}

const _paperWhite = LabColor(100, 0, 0);

double _chroma(LabColor color) =>
    math.sqrt(color.a * color.a + color.b * color.b);

/// Nearby smooth, bright samples let shaded paper have a local white point.
/// A candidate always uses samples from outside its own paintable zone.
final class _PaperGrid {
  _PaperGrid(
    PaperColor paper,
    Uint8List rgba,
    this.zones,
    Uint8List border,
    Uint8List? frame,
    Uint8List colorMask,
  ) : size = math.max(12, math.min(zones.width, zones.height) ~/ 26) {
    columns = (zones.width + size - 1) ~/ size;
    rows = (zones.height + size - 1) ~/ size;
    cells = List.generate(columns * rows, (_) => []);
    paperGroups = List.filled(cells.length, null);
    final step = math.max(2, size ~/ 8);
    for (var row = 0; row < rows; row++) {
      for (var col = 0; col < columns; col++) {
        final cell = cells[row * columns + col];
        var maxLightness = 0.0;
        for (
          var y = row * size;
          y < math.min((row + 1) * size, zones.height);
          y += step
        ) {
          for (
            var x = col * size;
            x < math.min((col + 1) * size, zones.width);
            x += step
          ) {
            final i = y * zones.width + x;
            final zone = zones.labels[i];
            if (zone == 0 || colorMask[i] != 0) continue;
            final color = paper.labAt(rgba, i);
            final chroma = _chroma(color);
            if (color.l < 35 || chroma > 30) continue;
            if (x + 2 < zones.width &&
                    deltaE76(color, paper.labAt(rgba, i + 2)) > 4 ||
                y + 2 < zones.height &&
                    deltaE76(color, paper.labAt(rgba, i + 2 * zones.width)) >
                        4) {
              continue;
            }
            final margin = border[zone] != 0 || frame?[i] == 2;
            maxLightness = math.max(maxLightness, color.l);
            cell.add((zone: zone, color: color, margin: margin, pixel: i));
          }
        }
        cell.removeWhere(
          (sample) =>
              !sample.margin &&
              sample.color.l < maxLightness - 18 &&
              _chroma(sample.color) < 18,
        );
        // The middle sample of a uniform local group is less sensitive to
        // isolated reflections, marker flecks and JPEG compression.
        final margins = cell
            .where(
              (sample) =>
                  sample.margin &&
                  sample.color.l >= 55 &&
                  _chroma(sample.color) <= 24,
            )
            .toList();
        if (margins.length >= 5) {
          margins.sort((a, b) => a.color.l.compareTo(b.color.l));
          final middle = margins[margins.length ~/ 2];
          if (margins
                  .where((sample) => deltaE76(sample.color, middle.color) <= 6)
                  .length >=
              5) {
            paperGroups[row * columns + col] = middle;
          }
        }
      }
    }
  }

  final ZoneMap zones;
  final int size;
  late final int columns;
  late final int rows;
  late final List<List<_PaperSample>> cells;
  late final List<_PaperSample?> paperGroups;

  int cellAt(int pixel) =>
      (pixel ~/ zones.width ~/ size) * columns + pixel % zones.width ~/ size;

  int nearestPaper(int cell, int zone, double lightness) {
    final x = cell % columns;
    final y = cell ~/ columns;
    final minLightness = lightness - 3;
    var best = -1;
    var distance = 1 << 30;
    void consider(int col, int row) {
      final i = row * columns + col;
      final sample = paperGroups[i];
      if (sample == null ||
          sample.zone == zone ||
          sample.color.l < minLightness) {
        return;
      }
      final dx = col - x, dy = row - y;
      final squared = dx * dx + dy * dy;
      if (squared > distance || squared == distance && i >= best) return;
      distance = squared;
      best = i;
    }

    consider(x, y);
    final maxRadius = math.max(
      math.max(x, columns - 1 - x),
      math.max(y, rows - 1 - y),
    );
    // The nearest point in the next ring is at least radius² away. Keep
    // searching at equality so the first cell in photo order wins ties.
    for (
      var radius = 1;
      radius <= maxRadius && radius * radius <= distance;
      radius++
    ) {
      final left = x - radius, right = x + radius;
      final top = y - radius, bottom = y + radius;
      for (
        var col = math.max(0, left);
        col <= math.min(columns - 1, right);
        col++
      ) {
        if (top >= 0) consider(col, top);
        if (bottom < rows) consider(col, bottom);
      }
      for (
        var row = math.max(0, top + 1);
        row <= math.min(rows - 1, bottom - 1);
        row++
      ) {
        if (left >= 0) consider(left, row);
        if (right < columns) consider(right, row);
      }
    }
    return best < 0 ? -1 : paperGroups[best]!.pixel;
  }

  bool differsFromPaper(int cell, int zone, LabColor color) {
    final x = cell % columns;
    final y = cell ~/ columns;
    final dark = color.l < 45;
    final needsMoreEvidence = dark || _chroma(color) >= 18;
    final brighterThreshold = color.l + (dark ? 14 : 4);
    final regions = <int>{};
    for (
      var row = math.max(0, y - 2);
      row <= math.min(rows - 1, y + 2);
      row++
    ) {
      for (
        var col = math.max(0, x - 2);
        col <= math.min(columns - 1, x + 2);
        col++
      ) {
        var matches = 0;
        final byRegion = <int, int>{};
        for (final sample in cells[row * columns + col]) {
          final white = sample.color;
          if (sample.zone == zone || white.l < color.l - 10) {
            continue;
          }
          // A neutral shade scales all three Lab axes (with L offset by 16).
          // Compare a*/b* at the same lightness so a shadow alone adds no color.
          final scale = (color.l + 16) / (white.l + 16);
          final a = color.a - scale * white.a;
          final b = color.b - scale * white.b;
          if (a * a + b * b >= 8 * 8) continue;
          if (!needsMoreEvidence ||
              sample.margin ||
              white.l >= brighterThreshold) {
            if (++matches >= 5) return false;
            continue;
          }
          final count = byRegion.update(
            sample.zone,
            (count) => count + 1,
            ifAbsent: () => 1,
          );
          if (count >= 5) {
            regions.add(sample.zone);
            if (regions.length >= 3) return false;
          }
        }
      }
    }
    return true;
  }

  _PastelContour pastelContour(
    PaperColor paper,
    Uint8List rgba,
    Uint32List samples,
    int start,
    int count,
    int zone,
    LabColor median,
  ) {
    final width = zones.width;
    final labels = zones.labels;
    final reach = (size ~/ 2).clamp(7, 24);
    var compared = 0, different = 0, differentAtInk = 0;

    double contrast(LabColor color, LabColor white) {
      final scale = (color.l + 16) / (white.l + 16);
      final a = color.a - scale * white.a;
      final b = color.b - scale * white.b;
      return white.l >= color.l + 4 && a * a + b * b >= 3.5 * 3.5
          ? deltaE76(white, color)
          : 0;
    }

    for (var n = 0; n < count; n += (count ~/ 1100).clamp(1, 4)) {
      final i = samples[start + n];
      final x = i % width, y = i ~/ width;
      for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        final step = dx + dy * width;
        var crossedInk = false;
        var inside = i, inner = i;
        for (var d = 1; d <= reach; d++) {
          final col = x + d * dx, row = y + d * dy;
          if (col < 0 || col >= width || row < 0 || row >= zones.height) {
            break;
          }
          final neighbor = row * width + col;
          final label = labels[neighbor];
          if (label == 0) {
            crossedInk = true;
            continue;
          }
          if (label == zone) {
            if (crossedInk) break;
            inner = inside;
            inside = neighbor;
            continue;
          }
          if (!crossedInk) break;
          final sample = neighbor + 2 * step;
          if (sample < 0 ||
              sample >= labels.length ||
              labels[sample] != label) {
            break;
          }
          final white = paper.labAt(rgba, sample);
          final color = paper.labAt(rgba, i);
          if (white.l < color.l - 5 || _chroma(white) > 16) break;
          compared++;
          final sampleContrast = contrast(color, white);
          if (sampleContrast < 8) break;
          different++;
          // Use the zone median as a reference even when the ray starts in
          // the inner band, where a gradual shadow may have faded already.
          final fullContrast = math.max(
            sampleContrast,
            deltaE76(median, white),
          );
          final minBandContrast = math.max(8, 0.9 * fullContrast);
          final edge = inside == i ? color : paper.labAt(rgba, inside);
          // A one-pixel rim can split the transition into two small steps.
          if (contrast(edge, white) >= minBandContrast ||
              (inner != inside &&
                  contrast(paper.labAt(rgba, inner), white) >=
                      minBandContrast)) {
            differentAtInk++;
          }
          break;
        }
      }
    }
    // At least a quarter of the contrasting rays must develop most of their
    // contrast within the two pixels next to the ink.
    if (compared < 5 || 4 * differentAtInk < different) {
      return _PastelContour.insufficient;
    }
    if (16 * different >= 7 * compared) return _PastelContour.broad;
    // Small bright fills can border other pale colors along most of the
    // contour. Keep them when a measurable segment contrasts with paper.
    return median.l >= 85 &&
            zones.areas[zone] <= size * size &&
            different >= 16 &&
            16 * different >= compared
        ? _PastelContour.limited
        : _PastelContour.insufficient;
  }

  int pastelContrast(int cell, int zone, LabColor color) {
    final x = cell % columns;
    final y = cell ~/ columns;
    var references = 0;
    var different = 0;
    for (
      var row = math.max(0, y - 1);
      row <= math.min(rows - 1, y + 1);
      row++
    ) {
      for (
        var col = math.max(0, x - 1);
        col <= math.min(columns - 1, x + 1);
        col++
      ) {
        for (final sample in cells[row * columns + col]) {
          final white = sample.color;
          if (sample.zone == zone ||
              white.l < color.l + 4 ||
              _chroma(white) > 16) {
            continue;
          }
          references++;
          final scale = (color.l + 16) / (white.l + 16);
          final a = color.a - scale * white.a;
          final b = color.b - scale * white.b;
          if (a * a + b * b >= 3.5 * 3.5 && deltaE76(white, color) >= 8) {
            different++;
          }
        }
      }
    }
    if (references < 5) return 0;
    return 3 * different >= 2 * references ? 1 : -1;
  }
}

enum _PastelContour { insufficient, limited, broad }

typedef _PaperSample = ({int zone, LabColor color, bool margin, int pixel});

Uint8List _borderZones(ZoneMap zones) {
  final border = Uint8List(zones.areas.length);
  final width = zones.width;
  final bottom = (zones.height - 1) * width;
  for (var x = 0; x < width; x++) {
    border[zones.labels[x]] = 1;
    border[zones.labels[bottom + x]] = 1;
  }
  for (var row = 0; row <= bottom; row += width) {
    border[zones.labels[row]] = 1;
    border[zones.labels[row + width - 1]] = 1;
  }
  return border;
}

List<PrefilledZone> detectPrefilledZones(
  LineArt lines,
  Uint8List rgba,
  ZoneMap zones,
) => analyzeZonePhotoColors(lines, rgba, zones).prefilledZones;

// One Lab unit per bin. Channel medians are robust to strokes, specular
// highlights and other differently colored pixels within the same zone.
final class _LabHistogram {
  final _l = Uint32List(101);
  final _a = Uint32List(256);
  final _b = Uint32List(256);

  void add(LabColor color) {
    _l[color.l.round().clamp(0, 100)]++;
    _a[(color.a.round() + 128).clamp(0, 255)]++;
    _b[(color.b.round() + 128).clamp(0, 255)]++;
  }

  LabColor takeMedian(int count) {
    final result = LabColor(
      histogramMedian(_l, count).toDouble(),
      (histogramMedian(_a, count) - 128).toDouble(),
      (histogramMedian(_b, count) - 128).toDouble(),
    );
    _l.fillRange(0, _l.length, 0);
    _a.fillRange(0, _a.length, 0);
    _b.fillRange(0, _b.length, 0);
    return result;
  }
}

/// Matches each zone against the given markers with Emparejar's CIELAB ΔE76.
/// Equal distances keep the original candidate order and marker identity.
Map<int, MarkerColor> matchPrefilledZones(
  List<PrefilledZone> zones,
  List<MarkerColor> candidates,
) {
  final markers = <(MarkerColor, LabColor)>[];
  for (final marker in candidates) {
    try {
      markers.add((marker, hexToLab(marker.hex)));
    } on FormatException {
      // As in Emparejar, skip malformed catalogue colors.
    }
  }
  final matches = <int, MarkerColor>{};
  for (final zone in zones) {
    var closest = double.infinity;
    for (final (marker, lab) in markers) {
      final distance = deltaE76(zone.color, lab);
      if (distance < closest) {
        closest = distance;
        matches[zone.zone] = marker;
      }
    }
  }
  return matches;
}
