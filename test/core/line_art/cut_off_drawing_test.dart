import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/line_art/cut_off_drawing.dart';
import 'package:ink_lab/core/line_art/zone_map.dart';

const _width = 120;
const _height = 100;

void main() {
  test('a closed frame with white margin has no hint', () {
    final ink = Uint8List(_width * _height);
    _frame(ink, 79, closeBottom: true);
    expect(detectCutOffDrawing(buildZones(ink, _width, _height)), isNull);
  });

  test('two frame strokes cut by the crop mark the bottom side', () {
    final ink = Uint8List(_width * _height);
    _frame(ink, _height - 1, closeBottom: false);
    final cut = detectCutOffDrawing(buildZones(ink, _width, _height));
    expect(cut?.sides, [CutOffSide.bottom]);
    expect(cut?.score, closeTo(2 / 3, .01));
  });

  test('crop-edge strokes can share the wall and margin label', () {
    const k = 1;
    final ink = Uint8List(_width * _height);
    _frame(ink, _height - 1, closeBottom: false);
    ink.fillRange(20 * _width + 54, 20 * _width + 67, 0);
    final zones = buildZones(ink, _width, _height, k: k);
    expect(zones.zoneAt(60, _height - 1), zones.zoneAt(10, _height - 1));
    final cut = detectCutOffDrawing(zones);
    expect(cut?.sides, [CutOffSide.bottom]);
    expect(cut?.score, closeTo(2 / 3, .01));
  });

  test('a leaking diagonal frame can narrow inward from the crop', () {
    final ink = Uint8List(_width * _height);
    for (var y = 59; y < _height; y++) {
      final halfSpan = y - 59;
      if (y < 71 || y > 81) ink[y * _width + 60 - halfSpan] = 1;
      ink[y * _width + 60 + halfSpan] = 1;
    }
    final zones = buildZones(ink, _width, _height);
    expect(zones.zoneAt(60, _height - 1), zones.zoneAt(10, _height - 1));
    final cut = detectCutOffDrawing(zones);
    expect(cut?.sides, [CutOffSide.bottom]);
    expect(cut?.score, closeTo(2 / 3, .01));
  });

  for (final (rotate, side) in [
    (false, CutOffSide.bottom),
    (true, CutOffSide.left),
  ]) {
    test('a 45-degree frame cut at the ${side.name} is detected', () {
      final ink = Uint8List(_width * _height);
      for (var y = 10; y < _height; y++) {
        final halfSpan = 55 - (y - 65).abs();
        for (final x in [60 - halfSpan, 60 + halfSpan]) {
          ink[rotate ? x * _height + _height - 1 - y : y * _width + x] = 1;
        }
      }
      final zones = buildZones(
        ink,
        rotate ? _height : _width,
        rotate ? _width : _height,
      );
      expect(detectCutOffDrawing(zones)?.sides, [side]);
    });
  }

  test('aligned stroke ends at a fold can have paper beyond the cut', () {
    final ink = Uint8List(_width * _height);
    _frame(ink, 84, closeBottom: false);
    for (var y = 20; y <= 84; y++) {
      ink[y * _width + 60] = 1;
    }
    final cut = detectCutOffDrawing(buildZones(ink, _width, _height));
    expect(cut?.sides, [CutOffSide.bottom]);
  });

  test('continuous diagonal teeth below a bar have no fold hint', () {
    final ink = Uint8List(_width * _height);
    ink.fillRange(6 * _width + 24, 6 * _width + 85, 1);
    for (var y = 7; y <= 24; y++) {
      for (final x in [24, 54, 84]) {
        ink[y * _width + x + y - 6] = 1;
      }
    }
    expect(detectCutOffDrawing(buildZones(ink, _width, _height)), isNull);
  });

  test('a border shadow and small contacts have no hint', () {
    final ink = Uint8List(_width * _height);
    _frame(ink, 79, closeBottom: true);
    ink.fillRange(0, 7 * _width, 1);
    for (final x in [30, 60, 90]) {
      ink[(_height - 1) * _width + x] = 1;
      ink[(_height - 2) * _width + x] = 1;
    }
    expect(detectCutOffDrawing(buildZones(ink, _width, _height)), isNull);
  });

  test('aligned decorations far from the crop edge have no hint', () {
    final ink = Uint8List(_width * _height);
    _frame(ink, 40, closeBottom: true);
    for (var y = 41; y <= 60; y++) {
      for (final x in [30, 60, 90]) {
        ink[y * _width + x] = 1;
      }
    }
    expect(detectCutOffDrawing(buildZones(ink, _width, _height)), isNull);
  });
}

void _frame(Uint8List ink, int bottom, {required bool closeBottom}) {
  for (var y = 20; y <= bottom; y++) {
    ink[y * _width + 20] = 1;
    ink[y * _width + 100] = 1;
  }
  ink.fillRange(20 * _width + 20, 20 * _width + 101, 1);
  if (closeBottom) {
    ink.fillRange(bottom * _width + 20, bottom * _width + 101, 1);
  }
}
