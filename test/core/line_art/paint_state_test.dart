import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/line_art/line_art.dart';

const _cream = 0xfffff5e1;
const _purple = 0xff290069;
const _violet = 0xff6a29ff;

void main() {
  test('pinta, repinta, vuelve al papel y deshace los cambios en orden', () {
    final paint = PaintState();
    expect(paint.revision, 0);
    expect(paint.undo(), isEmpty);
    expect(paint.eraseZone(2), isFalse);
    expect(paint.revision, 0);

    expect(paint.paintZone(2, _cream), isTrue);
    expect(paint.revision, 1);
    expect(paint.paintZone(2, _cream), isFalse);
    expect(paint.revision, 1);
    expect(paint.paintZone(2, _purple), isTrue);
    expect(paint.revision, 2);
    expect(paint.eraseZone(2), isTrue);
    expect(paint.revision, 3);
    expect(paint.colorForZone(2), isNull);
    expect(paint.usedColors, isEmpty);

    for (final (index, color) in [_purple, _cream, null].indexed) {
      expect(paint.undo(), [2]);
      expect(paint.colorForZone(2), color);
      expect(paint.revision, 4 + index);
    }
    for (final (index, color) in [_cream, _purple, null].indexed) {
      expect(paint.redo(), [2]);
      expect(paint.colorForZone(2), color);
      expect(paint.revision, 7 + index);
    }
    expect(paint.redo(), isEmpty);
    expect(paint.revision, 9);
  });

  test('rellena el fondo y lista solo los colores que siguen en la página', () {
    final zones = buildZones(
      Uint8List.fromList([
        for (var y = 0; y < 64; y++) ...[0, 1, 0, 0, 0],
      ]),
      5,
      64,
      k: 0,
    );
    final paint = PaintState()..paintZone(1, _violet);
    expect(paint.fillBackground(zones, _violet), [2]);
    expect(paint.fillBackground(zones, _violet), isEmpty);
    expect(paint.usedColors, [_violet]);
    expect(paint.eraseZone(1), isTrue);
    expect(paint.usedColors, [_violet]);
    expect(paint.undo(), [1]);
    expect(paint.paintZone(1, _cream), isTrue);
    expect(paint.canRedo, isFalse);
    expect(paint.usedColors, [_violet, _cream]);
    expect(() => paint.paintZone(0, _cream), throwsRangeError);
    expect(() => paint.paintZone(1, 0x7ffff5e1), throwsRangeError);
  });

  test('rellena ambas zonas del borde aunque sus perímetros difieran', () {
    const rows = [
      [0, 0, 0, 0, 0, 0, 0],
      [1, 1, 1, 1, 1, 1, 1],
      [1, 0, 0, 0, 0, 0, 1],
      [1, 0, 0, 0, 0, 0, 1],
      [1, 0, 0, 0, 0, 0, 1],
      [1, 1, 1, 0, 1, 1, 1],
    ];
    const scale = 4;
    final ink = Uint8List.fromList([
      for (final row in rows)
        for (var y = 0; y < scale; y++)
          for (final pixel in row)
            for (var x = 0; x < scale; x++) pixel,
    ]);
    final zones = buildZones(ink, 7 * scale, 6 * scale, k: 0);
    final paint = PaintState();
    expect(zones.areas[1], 7 * scale * scale);
    expect(zones.areas[2], 16 * scale * scale);
    expect(paint.fillBackground(zones, _violet), [1, 2]);
    expect(paint.colorForZone(1), _violet);
    expect(paint.colorForZone(2), _violet);
  });

  test('acota la historia a 200 cambios y conserva la pintura anterior', () {
    final paint = PaintState()..paintZone(1, _cream);
    for (var i = 0; i < PaintState.maxHistory; i++) {
      paint.paintZone(2, i.isEven ? _violet : _purple);
    }
    for (var i = 0; i < PaintState.maxHistory; i++) {
      expect(paint.undo(), [2]);
    }
    expect(paint.undo(), isEmpty);
    expect(paint.colorForZone(1), _cream);
    expect(paint.colorForZone(2), isNull);
    for (var i = 0; i < PaintState.maxHistory; i++) {
      expect(paint.redo(), [2]);
    }
    expect(paint.redo(), isEmpty);
    expect(paint.colorForZone(2), _purple);
    expect(paint.revision, 601);
  });

  test('rellena un margen estrecho, excluye una mota y deshace en bloque', () {
    const width = 520, height = 80;
    final ink = Uint8List(width * height);
    for (var y = 0; y < height; y++) {
      ink[y * width + 1] = 1;
    }
    // The white pixel at (0, 0) is a separate zone with one pixel.
    ink[width] = 1;
    final zones = buildZones(ink, width, height, k: 0);
    final speck = zones.zoneAt(0, 0)!;
    final left = zones.zoneAt(0, 10)!;
    final right = zones.zoneAt(30, 10)!;
    expect(zones.areas[left], 78);
    expect(zones.backgroundZones, unorderedEquals([left, right]));
    final paint = PaintState()..paintZone(left, _cream);
    expect(
      paint.fillBackground(zones, _violet),
      unorderedEquals([left, right]),
    );
    expect(paint.revision, 2);
    expect(paint.colorForZone(speck), isNull);
    final restored = PaintState.fromJson(paint.toJson());
    expect(restored.undo(), unorderedEquals([left, right]));
    expect(restored.revision, 3);
    expect(restored.colorForZone(left), _cream);
    expect(restored.colorForZone(right), isNull);
    expect(restored.redo(), unorderedEquals([left, right]));
    expect(restored.colorForZone(left), _violet);
    expect(restored.colorForZone(right), _violet);
  });

  test('JSON restaura los colores, las dos pilas y la revisión', () {
    final paint = PaintState()
      ..paintZone(2, _cream)
      ..paintZone(2, _purple)
      ..paintZone(3, _violet)
      ..eraseZone(2)
      ..undo()
      ..undo();
    final json = paint.toJson();
    expect(json.keys, unorderedEquals(['colors', 'undo', 'redo', 'revision']));
    expect(json['undo'], [
      [2, null, _cream],
      [2, _cream, _purple],
    ]);
    expect(json['redo'], [
      [2, _purple, null],
      [3, null, _violet],
    ]);
    final restored = PaintState.fromJson(
      jsonDecode(jsonEncode(paint)) as Map<String, Object?>,
    );
    expect(restored.toJson(), json);
    expect(restored.usedColors, [_purple]);
    expect(restored.undo(), [2]);
    expect(restored.colorForZone(2), _cream);
    expect(restored.redo(), [2]);
    expect(restored.redo(), [3]);
    expect(restored.usedColors, [_purple, _violet]);
    expect(restored.redo(), [2]);
    expect(restored.colorForZone(2), isNull);
    expect(restored.revision, 10);
  });

  test('JSON acepta el color previo a los últimos 200 cambios', () {
    final paint = PaintState()..paintZone(1, _cream);
    for (var i = 0; i < PaintState.maxHistory; i++) {
      paint.paintZone(1, i.isEven ? _purple : _violet);
    }
    paint.undo();
    final restored = PaintState.fromJson(paint.toJson());
    expect(restored.toJson(), paint.toJson());
    while (restored.canUndo) {
      expect(restored.undo(), [1]);
    }
    expect(restored.colorForZone(1), _cream);
    expect(PaintState.fromJson(restored.toJson()).redo(), [1]);
  });

  test('JSON rechaza contradicciones en cualquiera de las dos pilas', () {
    for (final (undo, redo) in [
      (
        [
          [1, null, _purple],
        ],
        [],
      ),
      (
        [
          [1, null, _violet],
          [1, _purple, _cream],
        ],
        [],
      ),
      (
        [],
        [
          [1, _purple, null],
        ],
      ),
      (
        [],
        [
          [1, null, _violet],
          [1, _cream, _purple],
        ],
      ),
    ]) {
      expect(
        () => PaintState.fromJson({
          'colors': {'1': _cream},
          'undo': undo,
          'redo': redo,
          'revision': 3,
        }),
        throwsFormatException,
      );
    }
  });

  test('JSON rechaza tipos erróneos', () {
    for (final invalid in [
      {'colors': []},
      {
        'colors': {'1': 'fffff5e1'},
      },
      {'undo': false},
      {
        'redo': [
          [1, null, 'fffff5e1'],
        ],
      },
      {'revision': '1'},
      {'revision': PaintState.maxRevision + 1},
      {'photo': 'extra'},
    ]) {
      expect(
        () => PaintState.fromJson({...PaintState().toJson(), ...invalid}),
        throwsFormatException,
      );
    }
  });

  test('el límite de revisión protege los colores y las dos pilas', () {
    final original = PaintState()
      ..paintZone(1, _cream)
      ..paintZone(2, _purple)
      ..undo();
    final paint = PaintState.fromJson({
      ...original.toJson(),
      'revision': PaintState.maxRevision - 1,
    });
    expect(paint.redo(), [2]);
    expect(paint.revision, PaintState.maxRevision);
    final before = paint.toJson();
    expect(paint.paintZone(2, _purple), isFalse);
    expect(paint.redo(), isEmpty);
    final limit = throwsA(isA<PaintRevisionLimitException>());
    expect(() => paint.paintZone(2, _violet), limit);
    expect(() => paint.eraseZone(1), limit);
    expect(paint.undo, limit);
    expect(paint.toJson(), before);

    final withRedo = PaintState.fromJson({
      ...original.toJson(),
      'revision': PaintState.maxRevision,
    });
    final beforeRedo = withRedo.toJson();
    expect(withRedo.redo, limit);
    expect(withRedo.toJson(), beforeRedo);
  });
}
