import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/custom_marker_codes.dart';

/// The single record of [text], which must hold exactly one.
ParsedMarkerLine _one(String text) {
  final ParsedMarkerText parsed = parseMarkerText(text);
  expect(parsed.lines, hasLength(1), reason: text);
  return parsed.lines.single;
}

void main() {
  group('codes', () {
    test('canonical form is trimmed and upper case', () {
      expect(canonicalCustomCode(' b.o.c '), 'B.O.C');
      expect(canonicalCustomCode('006'), '006');
      expect(canonicalCustomCode('a_1-x'), 'A_1-X');
      expect(isCanonicalCustomCode('B.O.C'), isTrue);
      expect(isCanonicalCustomCode('b.o.c'), isFalse);
    });

    test('ASCII grammar, edges and the 12-character limit', () {
      final Map<String, CustomCodeProblem?> cases =
          <String, CustomCodeProblem?>{
            '0': null,
            '3572': null,
            'B.O.C': null,
            'ABCDEFGHIJKL': null,
            'ABCDEFGHIJKLM': CustomCodeProblem.tooLong,
            '': CustomCodeProblem.empty,
            '   ': CustomCodeProblem.empty,
            '.5': CustomCodeProblem.edge,
            'A-': CustomCodeProblem.edge,
            '_A': CustomCodeProblem.edge,
            'A B': CustomCodeProblem.character,
            'A/B': CustomCodeProblem.character,
            'A+B': CustomCodeProblem.character,
            'A:B': CustomCodeProblem.character,
            'A,B': CustomCodeProblem.character,
            'A;B': CustomCodeProblem.character,
            'A#B': CustomCodeProblem.character,
            '[A': CustomCodeProblem.character,
            '"A"': CustomCodeProblem.character,
            'É1': CustomCodeProblem.character,
            'ß': CustomCodeProblem.character,
            'ﬁ1': CustomCodeProblem.character,
            'A\u0007': CustomCodeProblem.character,
            'ＡＢ': CustomCodeProblem.character,
          };
      cases.forEach((String raw, CustomCodeProblem? problem) {
        expect(customCodeProblem(raw), problem, reason: raw);
        expect(canonicalCustomCode(raw) == null, problem != null, reason: raw);
      });
    });

    test('~custom: plus the longest code fits the 24-byte draft id cap', () {
      final String id = '~custom:${'A' * customCodeMaxLength}';
      expect(utf8.encode(id).length, lessThanOrEqualTo(24));
    });

    test('identity keys: 006/6/06, A-1/A1 clash; B.O.C stands alone', () {
      final CustomCodeIndex index = CustomCodeIndex(<String>['006', 'A-1']);
      expect(index.clash('006'), '006');
      expect(index.clash('6'), '006');
      expect(index.clash('06'), '006');
      expect(index.clash('A1'), 'A-1');
      expect(index.clash('B.O.C'), isNull);
      expect(index.clash('BOC'), isNull);
      expect(index.add('6'), isFalse);
      expect(index.add('B.O.C'), isTrue);
      expect(index.clash('B.O.C'), 'B.O.C');
      expect(index.clash('0'), isNull);
      expect(index.clash('60'), isNull);
    });
  });

  group('blender heuristic', () {
    test('code 0 or a name with blender, unless a colour is given', () {
      expect(defaultCustomBlender(code: '0', name: ''), isTrue);
      expect(defaultCustomBlender(code: 'X1', name: 'My Blender'), isTrue);
      expect(defaultCustomBlender(code: '0', name: '', hex: 'ffffff'), isTrue);
      expect(
        defaultCustomBlender(code: '0', name: 'Black', hex: '123456'),
        isFalse,
      );
      expect(defaultCustomBlender(code: '00', name: 'Red'), isFalse);
    });
  });

  group('names', () {
    test('counted in Unicode scalars, one line, no control characters', () {
      expect(isValidCustomMarkerName(''), isTrue);
      expect(isValidCustomMarkerName('😀' * 40), isTrue);
      expect(isValidCustomMarkerName('😀' * 41), isFalse);
      expect(isValidCustomMarkerName('a\nb'), isFalse);
      expect(isValidCustomMarkerName('a\u2028b'), isFalse);
      expect(isValidCustomSetName(''), isFalse);
      expect(isValidCustomSetName(' Ohuhu'), isFalse);
      expect(isValidCustomSetName('Ohuhu Amazon 80'), isTrue);
      expect(cutToScalars('😀😀😀', 2), '😀😀');
    });

    test('hex normalisation', () {
      expect(normalizeCustomHex('#E8A0A8'), 'e8a0a8');
      expect(normalizeCustomHex('e8a0a8'), 'e8a0a8');
      expect(normalizeCustomHex('#FFF'), isNull);
      expect(normalizeCustomHex('#GGGGGG'), isNull);
    });
  });

  group('tolerant parser', () {
    test('code, name and optional colour by every separator', () {
      final List<(String, String?, String, String?)> cases =
          <(String, String?, String, String?)>[
            ('3572 Incarnadine Pink', '3572', 'Incarnadine Pink', null),
            ('193\tRed', '193', 'Red', null),
            ('193,Red', '193', 'Red', null),
            ('193; Red', '193', 'Red', null),
            ('B.O.C Titian', 'B.O.C', 'Titian', null),
            ('006 Black', '006', 'Black', null),
            (
              '3572 Incarnadine Pink #E8A0A8',
              '3572',
              'Incarnadine Pink',
              'e8a0a8',
            ),
            ('3572,Pink,E8A0A8', '3572', 'Pink', 'e8a0a8'),
            ('3572\tPink\t#e8a0a8', '3572', 'Pink', 'e8a0a8'),
            ('3572 #E8A0A8', '3572', '', 'e8a0a8'),
            ('3572 Pink #FFF', '3572', 'Pink #FFF', null),
            ('3572 E8A0A8', '3572', 'E8A0A8', null),
            ('3572 123456', '3572', '123456', null),
            ('3572 - Incarnadine   Pink', '3572', 'Incarnadine Pink', null),
            ('3572 : Pink', '3572', 'Pink', null),
            ('3572: Pink', '3572', 'Pink', null),
            ('3572=Pink', '3572', 'Pink', null),
            ('3572 = Pink', '3572', 'Pink', null),
            ('b.o.c titian', 'B.O.C', 'titian', null),
            ('E8 Café crème', 'E8', 'Café crème', null),
            ('A1 红色', 'A1', '红色', null),
          ];
      for (final (String text, String? code, String name, String? hex)
          in cases) {
        final ParsedMarkerLine line = _one(text);
        expect(line.code, code, reason: text);
        expect(line.name, name, reason: text);
        expect(line.hex, hex, reason: text);
        expect(line.problem, isNull, reason: text);
      }
    });

    test('blender by heuristic only without a colour or with white', () {
      final ParsedMarkerLine blender = _one('0 Colorless Blender');
      expect(blender.code, '0');
      expect(blender.name, 'Colorless Blender');
      expect(blender.blender, isTrue);
      expect(_one('0 Black #123456').blender, isFalse);
      expect(_one('0 Black #123456').hex, '123456');
      expect(_one('0 #FFFFFF').blender, isTrue);
      expect(_one('B1 Blender pen').blender, isTrue);
      expect(_one('B1 Red').blender, isFalse);
    });

    test('a trailing #none in a headerless list is a missing hex', () {
      for (final (String text, String name) in <(String, String)>[
        ('A1 Sample #none', 'Sample'),
        ('A1 #none', ''),
        ('A1, Sample, #none', 'Sample'),
        ('"A1","Sample","#none"', 'Sample'),
        ('A1 Sample #123456 #none', 'Sample #123456'),
        ('"A1","Sample #none"', 'Sample #none'),
        ('A1 Sample #none pen', 'Sample #none pen'),
      ]) {
        final ParsedMarkerLine line = _one(text);
        expect(line.name, name, reason: text);
        expect(line.hex, isNull, reason: text);
      }
    });

    test('quoted CSV fields and an open quote', () {
      final ParsedMarkerLine quoted = _one('"3572","Pink, light","#E8A0A8"');
      expect(quoted.code, '3572');
      expect(quoted.name, 'Pink, light');
      expect(quoted.hex, 'e8a0a8');
      final ParsedMarkerLine escaped = _one('"A1";"The ""best"" red"');
      expect(escaped.name, 'The "best" red');
      final ParsedMarkerLine open = _one('"3572,Pink');
      expect(open.problem, MarkerLineProblem.openQuote);
      expect(open.code, isNull);
    });

    test('bullets and list numbers, but not codes such as 12.3', () {
      expect(_one('- 3572 Pink').code, '3572');
      expect(_one('* 3572 Pink').code, '3572');
      expect(_one('• 3572 Pink').code, '3572');
      expect(_one('· 3572 Pink').code, '3572');
      expect(_one('12. 3572 Pink').code, '3572');
      expect(_one('12) 3572 Pink').code, '3572');
      expect(_one('12.3 Pink').code, '12.3');
    });

    test('a column header is skipped, a coloured CODE line is not', () {
      for (final String header in <String>[
        'Code Name',
        'No. Name',
        'NO Name',
        '# Name',
        'code\tname\thex',
        '"Code","Name"',
      ]) {
        final ParsedMarkerText parsed = parseMarkerText('$header\n3572 Pink');
        expect(parsed.lines.single.code, '3572', reason: header);
      }
      final ParsedMarkerText coloured = parseMarkerText(
        'CODE Name #112233\n3572 Pink',
      );
      expect(coloured.lines, hasLength(2));
      expect(coloured.lines.first.code, 'CODE');
      expect(coloured.lines.first.hex, '112233');
      // Only the first line can be a header.
      final ParsedMarkerText later = parseMarkerText('3572 Pink\nCode Name');
      expect(later.lines, hasLength(2));
    });

    test(
      'a title line gives the set name; merged with records it does not',
      () {
        final ParsedMarkerText titled = parseMarkerText(
          'Ink Lab set: Ohuhu Amazon 80\n3572 Pink',
        );
        expect(titled.setName, 'Ohuhu Amazon 80');
        expect(titled.lines.single.code, '3572');

        final ParsedMarkerText merged = parseMarkerText(
          'Ink Lab set v1: Ohuhu 3572 Pink #E8A0A8 193 Red #D8333F',
        );
        expect(merged.setName, isNull);
        expect(merged.lines, hasLength(2));
        expect(merged.lines.first.problem, MarkerLineProblem.mergedTitle);
        expect(merged.lines.last.code, '193');
        expect(merged.lines.last.hex, 'd8333f');
      },
    );

    test('code fences, markdown escapes, CRLF, NBSP and BOM', () {
      final ParsedMarkerText parsed = parseMarkerText(
        '\uFEFF```\r\n3572\u00A0Incarnadine\u3000Pink \\#E8A0A8\r\n'
        'B\\_1 Red\r\n\r\n~~~\r\nB\\.O\\.C Titian\r\n```',
      );
      expect(parsed.lines.map((ParsedMarkerLine l) => l.code), <String>[
        '3572',
        'B_1',
        'B.O.C',
      ]);
      expect(parsed.lines.first.name, 'Incarnadine Pink');
      expect(parsed.lines.first.hex, 'e8a0a8');
      expect(parsed.lines.first.lineNumber, 2);
      expect(parsed.lines.last.lineNumber, 6);
    });

    test('lines a forum merged are split after each colour', () {
      final ParsedMarkerText parsed = parseMarkerText(
        '3572 Incarnadine Pink #E8A0A8 193 Red #D8333F B.O.C Titian',
      );
      expect(parsed.lines.map((ParsedMarkerLine l) => l.code), <String>[
        '3572',
        '193',
        'B.O.C',
      ]);
      expect(parsed.lines[1].name, 'Red');
      expect(parsed.lines[2].hex, isNull);
      expect(
        parsed.lines.map((ParsedMarkerLine l) => l.lineNumber).toSet(),
        <int>{1},
      );
    });

    test('invalid codes carry the reason; names are cut at 40 scalars', () {
      final ParsedMarkerLine slash = _one('A/B Red');
      expect(slash.problem, MarkerLineProblem.invalidCode);
      expect(slash.codeProblem, CustomCodeProblem.character);
      expect(slash.code, isNull);
      final ParsedMarkerLine long = _one('ABCDEFGHIJKLM Red');
      expect(long.codeProblem, CustomCodeProblem.tooLong);

      final ParsedMarkerLine cut = _one('A1 ${'é' * 45}');
      expect(cut.nameCut, isTrue);
      expect(scalarLength(cut.name), 40);
      expect(cut.problem, isNull);
    });

    test('repeated codes: the first wins; too-close codes are marked', () {
      final ParsedMarkerText parsed = parseMarkerText(
        '006 Black\n3572 Pink\n006 Other\n6 Six\nA-1 x\nA1 y',
      );
      final List<MarkerLineProblem?> problems = <MarkerLineProblem?>[
        for (final ParsedMarkerLine l in parsed.lines) l.problem,
      ];
      expect(problems, <MarkerLineProblem?>[
        null,
        null,
        MarkerLineProblem.repeated,
        MarkerLineProblem.tooClose,
        null,
        MarkerLineProblem.tooClose,
      ]);
      expect(parsed.lines[3].clashWith, '006');
      expect(parsed.lines[5].clashWith, 'A-1');
    });

    test('501 lines are all read', () {
      final String text = <String>[
        for (int i = 1; i <= 501; i++) 'C$i Colour $i',
      ].join('\n');
      final ParsedMarkerText parsed = parseMarkerText(text);
      expect(parsed.lines, hasLength(501));
      expect(parsed.lines.every((ParsedMarkerLine l) => l.readable), isTrue);
    });
  });

  group('strict header', () {
    const String block =
        '```\nInk Lab set v1: Ohuhu Amazon 80\n\n3572 Pink #E8A0A8\n```';

    test('a v1 block goes to the strict parser when one is given', () {
      String? seen;
      final ParsedMarkerText result = parseMarkerText(
        block,
        strict: (String text) {
          seen = text;
          return const ParsedMarkerText(setName: 'strict', strict: true);
        },
      );
      expect(seen, block);
      expect(result.setName, 'strict');
    });

    test('without one, the tolerant rules read it and keep the name', () {
      final ParsedMarkerText result = parseMarkerText(block);
      expect(result.strict, isFalse);
      expect(result.setName, 'Ohuhu Amazon 80');
      expect(result.lines.single.hex, 'e8a0a8');
    });

    test('a newer header is refused with its version', () {
      final ParsedMarkerText result = parseMarkerText(
        'Ink Lab set v2: X\n\nA1 Red #FF0000',
        strict: (_) => fail('a v2 block is not parsed'),
      );
      expect(result.newerVersion, 2);
      expect(result.lines, isEmpty);
    });
  });
}
