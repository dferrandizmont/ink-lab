import 'dart:math' as math;
import 'dart:typed_data';

import 'zone_map.dart';

enum CutOffSide { top, right, bottom, left }

/// Evidence that part of the drawing is missing on one or more crop sides.
final class CutOffDrawing {
  const CutOffDrawing._(this.sides, this.score);

  final List<CutOffSide> sides;

  /// Largest fraction of a side spanned by the detected opening or line ends.
  final double score;
}

/// Looks for sustained ink strokes around an opening into the page margin.
///
/// The zero labels in [zones] are the cleaned ink mask. Only cross-sections
/// parallel to the crop sides are sampled. A physical page edge or fold can
/// interrupt lines before they reach the crop perimeter.
CutOffDrawing? detectCutOffDrawing(ZoneMap zones) {
  final ZoneMap(:width, :height, :labels, :areas, :backgroundZones) = zones;
  final shortSide = math.min(width, height);
  if (shortSide < 16 || areas[0] == 0) return null;
  final substantial = {
    for (final zone in backgroundZones)
      if (areas[zone] * 80 >= labels.length) zone,
  };
  if (substantial.isEmpty) return null;

  // Sample roughly every 1% of the shorter dimension. Stop looking for folds
  // at 17% of the inward dimension, even when the minimum step is in use.
  final step = math.max(3, shortSide ~/ 100);
  final sides = <CutOffSide>[];
  var score = 0.0;
  for (final side in CutOffSide.values) {
    final edge = switch (side) {
      CutOffSide.top => (
        origin: 0,
        along: 1,
        inward: width,
        length: width,
        depth: height,
      ),
      CutOffSide.right => (
        origin: width - 1,
        along: width,
        inward: -1,
        length: height,
        depth: width,
      ),
      CutOffSide.bottom => (
        origin: (height - 1) * width,
        along: 1,
        inward: -width,
        length: width,
        depth: height,
      ),
      CutOffSide.left => (
        origin: 0,
        along: width,
        inward: 1,
        length: height,
        depth: width,
      ),
    };
    final lastTip = math.min(17, edge.depth * 17 ~/ (100 * step));
    final lastSample = math.min(lastTip + 3, (edge.depth - 1) ~/ step);
    final stride = (edge.length + _maxProfilePixels - 1) ~/ _maxProfilePixels;
    final profiles = [
      for (var sample = 0; sample <= lastSample; sample++)
        _strokes(labels, edge, sample * step, step, stride),
    ];
    var span = _perimeterOpening(
      profiles,
      labels,
      edge,
      step,
      stride,
      substantial,
    );
    for (var sample = 1; sample + 3 < profiles.length; sample++) {
      span = math.max(
        span,
        _alignedEnds(profiles, labels, edge, sample, step, substantial),
      );
    }
    if (span == 0) continue;
    sides.add(side);
    score = math.max(score, span / edge.length);
  }
  return sides.isEmpty
      ? null
      : CutOffDrawing._(List.unmodifiable(sides), score);
}

typedef _Edge = ({int origin, int along, int inward, int length, int depth});
typedef _Stroke = ({int start, int center2, int before, int after});

const _maxProfilePixels = 2048;
const _maxProfileStrokes = 64;

List<_Stroke>? _strokes(
  Int32List labels,
  _Edge edge,
  int depth,
  int step,
  int stride,
) {
  final strokes = <_Stroke>[];
  // Crossings right at the corners often belong to the paper or tabletop.
  final corner = math.max(1, edge.length ~/ 50);
  var before = 0;
  var start = 0;
  for (
    var i = 0, pixel = edge.origin + depth * edge.inward;
    i < edge.length - corner;
    i += stride, pixel += edge.along * stride
  ) {
    final label = labels[pixel];
    if (label == 0) continue;
    if (start > corner && i > start && i - start <= 2 * step + stride - 1) {
      // Crowded profiles cannot establish a clean opening. Keep this distinct
      // from an empty profile, which can be evidence for an interrupted line.
      if (strokes.length == _maxProfileStrokes) return null;
      strokes.add((
        start: start,
        center2: start + i,
        before: before,
        after: label,
      ));
    }
    before = label;
    start = i + stride;
  }
  return strokes;
}

_Stroke? _nearest(List<_Stroke> strokes, int center2, int reach2) {
  var low = 0;
  var high = strokes.length;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    if (strokes[mid].center2 < center2) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  final left = low == 0 ? null : strokes[low - 1];
  final right = low == strokes.length ? null : strokes[low];
  final nearest =
      right == null ||
          left != null && center2 - left.center2 <= right.center2 - center2
      ? left
      : right;
  return nearest != null && (nearest.center2 - center2).abs() <= reach2
      ? nearest
      : null;
}

// One sample of 45-degree travel plus a pixel for rounding, doubled.
int _strokeReach2(int step) => 2 * step + 2;

int _ordinaryStrokeReach2(int step) => 8 * step ~/ 5;

int? _followStroke(
  List<List<_Stroke>?> profiles,
  int sample,
  _Stroke stroke,
  int step, {
  int? openZone,
  int? approach2,
}) {
  final reach2 = _strokeReach2(step);
  var minMovement = reach2;
  var maxMovement = -reach2;
  for (var i = sample + 1; i <= sample + 3; i++) {
    final profile = profiles[i];
    if (profile == null) return null;
    final next = _nearest(profile, stroke.center2, reach2);
    if (next == null) return null;
    if (openZone != null &&
        (next.before != openZone || next.after != openZone)) {
      return null;
    }
    final movement = next.center2 - stroke.center2;
    minMovement = math.min(minMovement, movement);
    maxMovement = math.max(maxMovement, movement);
    stroke = next;
  }
  // Allow a 45-degree stroke with rounding. Require the displacement to stay
  // within half a sample across steps when following such a steep diagonal.
  final ordinaryReach2 = _ordinaryStrokeReach2(step);
  if (minMovement < -ordinaryReach2 || maxMovement > ordinaryReach2) {
    if (maxMovement - minMovement > step) return null;
    // A fold candidate must begin here. A preceding steep step continues
    // this diagonal if it fits the same range of displacements.
    if (approach2 != null &&
        math.max(maxMovement, approach2) - math.min(minMovement, approach2) <=
            step) {
      return null;
    }
  }
  return stroke.center2;
}

int _perimeterOpening(
  List<List<_Stroke>?> profiles,
  Int32List labels,
  _Edge edge,
  int step,
  int stride,
  Set<int> substantial,
) {
  final perimeter = profiles.first;
  if (perimeter == null) return 0;
  final starts = <int, int>{};
  final sameZoneStarts = <int, ({int start, int center2, int innerCenter2})>{};
  var widest = 0;
  for (final stroke in perimeter) {
    final (:start, :before, :after, :center2) = stroke;
    if (!substantial.contains(before) && !substantial.contains(after)) {
      continue;
    }
    final sameZone = before == after;
    final innerCenter2 = _followStroke(
      profiles,
      0,
      stroke,
      step,
      openZone: sameZone ? before : null,
    );
    if (innerCenter2 == null) continue;
    // A gap elsewhere can connect the wall and margin behind both strokes.
    int? opening;
    if (sameZone) {
      final previous = sameZoneStarts[before];
      sameZoneStarts[after] = (
        start: start,
        center2: center2,
        innerCenter2: innerCenter2,
      );
      if (previous != null) {
        final innerSpan2 = innerCenter2 - previous.innerCenter2;
        final narrowing2 = center2 - previous.center2 - innerSpan2;
        // Allow extra narrowing when both tracks angle into the opening
        // and it still spans at least a tenth of the side inward.
        final converging =
            previous.innerCenter2 > previous.center2 && innerCenter2 < center2;
        if (narrowing2 <= 2 * step ||
            converging && innerSpan2 * 5 >= edge.length) {
          opening = previous.start;
        }
      }
    } else {
      opening = starts.remove(before);
      if (substantial.contains(after)) starts[after] = start;
    }
    if (opening != null) {
      final span = start - opening;
      if (span > widest && span * 10 >= edge.length) {
        var paper = 0;
        for (var i = opening; i < start; i += stride) {
          if (labels[edge.origin + i * edge.along] == before) paper++;
        }
        // A few other ink strokes may interrupt the opening.
        if (paper * 3 * stride >= span * 2) widest = span;
      }
    }
  }
  return widest;
}

int _alignedEnds(
  List<List<_Stroke>?> profiles,
  Int32List labels,
  _Edge edge,
  int sample,
  int step,
  Set<int> substantial,
) {
  final previousProfile = profiles[sample - 1];
  final profile = profiles[sample];
  if (previousProfile == null || profile == null) return 0;
  final reach2 = _strokeReach2(step);
  final ordinaryReach2 = _ordinaryStrokeReach2(step);
  final ends = <int, ({int first, int last, int count})>{};
  var widest = 0;
  for (final stroke in profile) {
    final zone = stroke.before;
    if (stroke.after != zone || !substantial.contains(zone)) continue;
    final previousStroke = _nearest(previousProfile, stroke.center2, reach2);
    final approach2 = previousStroke == null
        ? null
        : stroke.center2 - previousStroke.center2;
    if (approach2 != null && approach2.abs() <= ordinaryReach2) continue;
    final innerCenter2 = _followStroke(
      profiles,
      sample,
      stroke,
      step,
      openZone: zone,
      approach2: approach2,
    );
    if (innerCenter2 == null ||
        _hasCrossStroke(
          labels,
          edge,
          sample * step,
          step,
          stroke.center2 ~/ 2,
        )) {
      continue;
    }
    final previous = ends[zone];
    if (previous != null && stroke.start - previous.last < step) continue;
    final first = previous?.first ?? stroke.start;
    final count = (previous?.count ?? 0) + 1;
    ends[zone] = (first: first, last: stroke.start, count: count);
    // At least three separated tips end in the same exterior region within
    // one sampling interval. A complete outline usually joins its strokes.
    final span = stroke.start - first;
    if (count >= 3 && span * 25 >= edge.length * 6) {
      widest = math.max(widest, span);
    }
  }
  return widest;
}

bool _hasCrossStroke(
  Int32List labels,
  _Edge edge,
  int depth,
  int step,
  int center,
) {
  // An ink line joining the apparent tips can lie between two samples.
  final first = math.max(0, center - 3 * step);
  final last = math.min(edge.length - 1, center + 3 * step);
  for (var offset = depth - step; offset < depth; offset++) {
    final row = edge.origin + offset * edge.inward;
    var run = 0;
    for (var i = first; i <= last; i++) {
      if (labels[row + i * edge.along] == 0) {
        if (++run > 2 * step) return true;
      } else {
        run = 0;
      }
    }
  }
  return false;
}
