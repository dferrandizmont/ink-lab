import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/custom_marker_codes.dart';
import 'package:ink_lab/core/set_sharing/set_text_format.dart';
import 'package:ink_lab/core/set_sharing/shared_set.dart';

void main() {
  test('writes the fenced version 1 grammar exactly', () {
    final SharedSet set = SharedSet(
      name: 'Ohuhu Amazon 80',
      markers: const [
        SharedMarker(code: '3572', name: 'Incarnadine Pink', hex: 'e8a0a8'),
        SharedMarker(code: 'B.O.C'),
        SharedMarker(code: '0', name: 'Pale', hex: 'abcdef'),
        SharedMarker(
          code: 'X0',
          name: 'Colorless Blender',
          hex: 'ffffff',
          blender: true,
        ),
        SharedMarker(code: 'A1', name: '[blender] red #ABCDEF'),
        SharedMarker(code: 'A2', name: r'\[Mauve]'),
      ],
    );
    expect(encodeSetText(set), r'''
```
Ink Lab set v1: Ohuhu Amazon 80

3572 Incarnadine Pink #E8A0A8
B.O.C #none
0 Pale #ABCDEF
X0 [blender] Colorless Blender #FFFFFF
A1 \[blender] red #ABCDEF #none
A2 \\[Mauve] #none
```''');
    _expectSet(
      parseMarkerText(encodeSetText(set), strict: parseStrictSetText),
      set,
    );
  });

  test('round trips randomized Unicode names, spaces and escapes', () {
    final Random random = Random(1807);
    const List<String> names = [
      '',
      '  ',
      ' Rouge ',
      '紅色 🖍️',
      'Red #ABCDEF',
      '[blender]',
      r'\#_.*',
      '\uFEFFInk\u00a0Lab\u3000淡',
      'blender',
      r'\[',
      r'\',
    ];
    for (int i = 0; i < 50; i++) {
      final SharedSet set = SharedSet(
        name: 'Set #ABCDEF $i',
        markers: [
          for (int j = 0; j < 1 + i; j++)
            SharedMarker(
              code: j == 0 ? '0' : 'ABC-$j',
              name: names[random.nextInt(names.length)],
              hex: j % 3 == 0 ? 'abcdef' : (j % 3 == 1 ? 'ffffff' : null),
              blender: j % 3 == 1 && random.nextBool(),
            ),
        ],
      );
      _expectSet(parseSetText(encodeSetText(set)), set);
    }
  });

  test(
    'handles CRLF, BOM, fences and whitespace around records and headers',
    () {
      final ParsedMarkerText parsed = parseSetText(
        '\uFEFF  ~~~\r\n  Ink Lab set v1:\tX\r\n  \t\r\n'
        ' \tA1\tRed  #ABCDEF\t#none \r\n~~~',
      );
      expect(parsed.setName, 'X');
      expect(parsed.lines.single.name, 'Red  #ABCDEF');
      expect(parsed.lines.single.raw, ' \tA1\tRed  #ABCDEF\t#none ');
      expect(parsed.lines.single.lineNumber, 4);
    },
  );

  test(
    'accepts a clean header without a blank line and trims its right edge',
    () {
      final ParsedMarkerText parsed = parseSetText(
        'Ink Lab set v1: Ohuhu Amazon 80 \t\n3572 Pink #E8A0A8',
      );
      expect(parsed.strict, isTrue);
      expect(parsed.setName, 'Ohuhu Amazon 80');
      expect(parsed.lines.single.code, '3572');
      expect(parsed.lines.single.hex, 'e8a0a8');
    },
  );

  test('refuses invalid set names in a strict title', () {
    for (final String name in ['   ', ' X ', '\ud800', '🎨' * 41]) {
      final ParsedMarkerText parsed = parseSetText(
        'Ink Lab set v1: $name\n\nA1 #none',
      );
      expect(parsed.strict, isTrue);
      expect(parsed.setName, isNull);
      expect(parsed.lines.first.problem, MarkerLineProblem.mergedTitle);
      expect(parsed.lines.last.code, 'A1');
    }
  });

  test('validates set names in tolerant titles', () {
    expect(parseSetText('Ink Lab set:   Ohuhu  \nA1').setName, 'Ohuhu');
    for (final String name in ['   ', '🎨' * 41, '\ud800']) {
      expect(parseSetText('Ink Lab set: $name\nA1').setName, isNull);
    }
  });

  test('keeps the recoverable records after a forum-merged title', () {
    for (final (String first, String second, String? hex) in [
      ('#E8A0A8', '#D8333F', 'd8333f'),
      ('#none', '#none', null),
    ]) {
      final ParsedMarkerText parsed = parseSetText(
        'Ink Lab set v1: Ohuhu 3572 Pink $first 193 Red $second',
      );
      expect(parsed.strict, isFalse);
      expect(parsed.setName, isNull);
      expect(parsed.lines, hasLength(2));
      expect(parsed.lines.first.problem, MarkerLineProblem.mergedTitle);
      expect(parsed.lines.last.code, '193');
      expect(parsed.lines.last.name, 'Red');
      expect(parsed.lines.last.hex, hex);
    }
  });

  test(
    'exports parts below the message limit and appends repeated headers',
    () {
      final SharedSet set = SharedSet(
        name: '🎨' * 40,
        markers: [
          for (int i = 0; i < 120; i++)
            SharedMarker(code: 'X$i', name: '🎨' * 40),
        ],
      );
      final List<String> parts = encodeSetTextParts(set);
      expect(parts.length, greaterThan(1));
      expect(parts.every((part) => part.length <= 1900), isTrue);
      expect(
        parts.every((part) => parseSetText(part).setName == set.name),
        isTrue,
      );
      _expectSet(parseSetText(parts.join('\n')), set);
    },
  );

  test('reports newer headers anywhere in pasted parts', () {
    for (final String title in ['Ink Lab set v2: X', 'Ink Lab set v12: X']) {
      final int version = title.contains('v12') ? 12 : 2;
      for (final String prefix in ['', 'Ink Lab set v1: Y\n\nA1 #none\n']) {
        final ParsedMarkerText parsed = parseSetText(
          '$prefix$title\n\nB2 #none',
        );
        expect(parsed.newerVersion, version);
        expect(parsed.lines, isEmpty);
      }
    }
  });

  test('reports newer headers before choosing a parser', () {
    for (final parser in [parseSetText, parseMarkerText]) {
      for (final String prefix in [
        '',
        'Ink Lab set v0: First\nA1 Red #ABCDEF\n',
        'Ink Lab set v1: First\n\nA1 #none\n',
      ]) {
        final ParsedMarkerText parsed = parser(
          '${prefix}Ink Lab set v2: X #ABCDEF\n\nB2 #none',
        );
        expect(parsed.newerVersion, 2);
        expect(parsed.lines, isEmpty);
      }
      final ParsedMarkerText parsed = parser(
        'Ink Lab set v99999999999999999999: X\n\nA1 #none',
      );
      expect(parsed.newerVersion, greaterThan(1));
      expect(parsed.lines, isEmpty);
    }
  });

  test(
    'cuts strict marker names at 40 scalars and refuses malformed names',
    () {
      final String name = '🎨' * 40;
      final ParsedMarkerText parsed = parseSetText(
        'Ink Lab set v1: X\n\n'
        'A1 ${name}x #none\n'
        r'A2 \foo #none'
        '\n'
        'A3 \ud800 #none\n'
        'A4 $name\ud800 #none\n'
        'A5 \ud800$name #none',
      );
      expect(parsed.lines.first.name, name);
      expect(parsed.lines.first.nameCut, isTrue);
      expect(parsed.lines.first.readable, isTrue);
      expect(
        parsed.lines.skip(1).map((line) => line.problem),
        everyElement(MarkerLineProblem.noColour),
      );
    },
  );

  test('reports malformed records, invalid headers, and code clashes', () {
    final ParsedMarkerText parsed = parseSetText(
      'Ink Lab set v1:  X \n'
      'A1 White\nA2 White #ffffff\nA3 [blender] #none\n'
      'A4 [blender] #123456\nA5 [unescaped] #none\nA6 Bad\u0007 #none\n'
      'A/7 #none\nA8 #FFFFFF\nA8 #none\nA-9 #none\nA9 #none',
    );
    expect(parsed.setName, isNull);
    expect(parsed.lines.map((line) => line.problem), [
      MarkerLineProblem.mergedTitle,
      for (int i = 0; i < 6; i++) MarkerLineProblem.noColour,
      MarkerLineProblem.invalidCode,
      null,
      MarkerLineProblem.repeated,
      null,
      MarkerLineProblem.tooClose,
    ]);
    expect(parsed.lines[7].codeProblem, CustomCodeProblem.character);
    expect(parsed.lines[8].blender, isFalse);
  });

  test('preserves a record whose code and name resemble a header', () {
    final SharedSet set = SharedSet(
      name: 'Cover',
      markers: const [
        SharedMarker(code: 'INK', name: 'Lab set v2: Red', hex: '123456'),
      ],
    );
    final String text = encodeSetText(set)
        .replaceFirst('#123456\n', '#123456\n\n');
    _expectSet(parseSetText(text), set);
  });

  test('uses the tolerant parser without a strict header', () {
    final ParsedMarkerText parsed = parseSetText('0 Colorless Blender');
    expect(parsed.strict, isFalse);
    expect(parsed.lines.single.blender, isTrue);
  });
}

void _expectSet(ParsedMarkerText parsed, SharedSet set) {
  expect(parsed.strict, isTrue);
  expect(parsed.setName, set.name);
  expect(parsed.lines, hasLength(set.markers.length));
  for (final (int i, SharedMarker marker) in set.markers.indexed) {
    final ParsedMarkerLine line = parsed.lines[i];
    expect(line.problem, isNull, reason: line.raw);
    expect(
      (line.code, line.name, line.hex, line.blender),
      (marker.code, marker.name, marker.hex, marker.blender),
    );
  }
}
