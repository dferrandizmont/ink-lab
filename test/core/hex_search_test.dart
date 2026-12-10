import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/hex_search.dart';
import 'package:ink_lab/core/models.dart';

MarkerColor marker(String code, String hex, {String oldCode = ''}) =>
    MarkerColor(
      newCode: code,
      oldCode: oldCode,
      newName: 'Name $code',
      oldName: '',
      hex: hex,
      sets: const <String>[],
    );

void main() {
  final List<MarkerColor> markers = <MarkerColor>[
    marker('B08', '82DCFA', oldCode: 'B289'),
    marker('E17', 'AA5533'),
    marker('BG1', '2D6E9C'),
    marker('B1', '3070A0'),
    marker('R14', 'CC2222'),
    marker('Y9', 'F2C94C'),
  ];

  group('hexSearchColor', () {
    test('is a colour with exactly 3 or 6 hex digits, with or without #', () {
      expect(hexSearchColor('#2D6E9C', markers), 0xFF2D6E9C);
      expect(hexSearchColor('2d6e9c', markers), 0xFF2D6E9C);
      expect(hexSearchColor('#2d6', markers), 0xFF22DD66);
      expect(hexSearchColor('2D6', markers), 0xFF22DD66);
      expect(hexSearchColor('  #FfFfFf ', markers), 0xFFFFFFFF);
    });

    test('is not a colour with another number of digits or other symbols', () {
      for (final String text in <String>[
        '',
        '#',
        '2',
        '2d',
        '2d6e',
        '2d6e9',
        '2d6e9c0',
        '#2d6e9c00',
        '2d6e9g',
        '##2d6e9c',
        '2d 6e9c',
        'ocean',
      ]) {
        expect(hexSearchColor(text, markers), isNull, reason: '"$text"');
      }
    });

    test('a text that is a code stays a code', () {
      // B08, E17 and BG1 look like hex but they are codes; so is the old
      // code, in any case.
      expect(hexSearchColor('B08', markers), isNull);
      expect(hexSearchColor('b08', markers), isNull);
      expect(hexSearchColor('E17', markers), isNull);
      expect(hexSearchColor('e17', markers), isNull);
      // A prefix of a code is not a hex either: B1 has two digits, and the
      // three digits of an old code on the way to B289 are still the code.
      expect(hexSearchColor('B1', markers), isNull);
      expect(hexSearchColor('B28', markers), isNull);
      expect(hexSearchColor('b28', markers), isNull);
    });

    test('a name that is only hex digits stays a name', () {
      final List<MarkerColor> named = <MarkerColor>[
        MarkerColor(
          newCode: 'Z1',
          oldCode: 'Z1',
          newName: 'Facade',
          oldName: 'Fachada',
          hex: '808080',
          sets: const <String>[],
        ),
      ];
      expect(hexSearchColor('facade', named), isNull);
      expect(hexSearchColor('#facade', named), 0xFFFACADE);
      expect(hexSearchColor('decade', named), 0xFFDECADE);
    });

    test('a code that is a 3-digit hex is a hex when it is not a code', () {
      // "B08" is a hex when there is no marker with that code.
      expect(
        hexSearchColor('B08', <MarkerColor>[marker('R14', 'CC2222')]),
        0xFFBB0088,
      );
    });

    test('with a # it is a colour even when a code reads the same', () {
      expect(hexSearchColor('#B08', markers), 0xFFBB0088);
      expect(hexSearchColor('#E17', markers), 0xFFEE1177);
    });
  });

  group('nearestMarkers', () {
    test('puts the closest first, an exact colour at distance zero', () {
      final List<MarkerColor> nearest = nearestMarkers(0xFF2D6E9C, markers);
      expect(nearest.first.newCode, 'BG1');
      // B1 (3070A0) is the next closest to 2D6E9C.
      expect(nearest[1].newCode, 'B1');
      // The whole list, sorted by distance: the red and the yellow are last.
      expect(nearest, hasLength(markers.length));
      expect(nearest.last.newCode, anyOf('R14', 'Y9'));
    });

    test('keeps at most the limit, and the order of equal distances', () {
      expect(nearestMarkers(0xFF000000, markers, limit: 3), hasLength(3));
      final List<MarkerColor> twins = <MarkerColor>[
        marker('A', '808080'),
        marker('B', '808080'),
        marker('C', '808080'),
      ];
      expect(
        nearestMarkers(0xFF808080, twins).map((MarkerColor m) => m.newCode),
        <String>['A', 'B', 'C'],
      );
    });

    test('skips a malformed colour and tolerates an empty list', () {
      final List<MarkerColor> withBad = <MarkerColor>[
        marker('X', 'zzzzzz'),
        marker('Y', '000000'),
      ];
      expect(
        nearestMarkers(0xFF010101, withBad).map((MarkerColor m) => m.newCode),
        <String>['Y'],
      );
      expect(nearestMarkers(0xFF010101, const <MarkerColor>[]), isEmpty);
    });

    test('is perceptual: it follows OKLab, not the raw RGB difference', () {
      const int target = 0xFF2D6E9C;
      final List<MarkerColor> two = <MarkerColor>[
        marker('RGB', '2D6E9C'),
        marker('FAR', 'FFFFFF'),
      ];
      final List<MarkerColor> nearest = nearestMarkers(target, two);
      expect(nearest.first.newCode, 'RGB');
      expect(
        deltaEOklab(rgbToOklab(colorIntToRgb(target)), hexToOklab('FFFFFF')),
        greaterThan(0.3),
      );
    });
  });
}
