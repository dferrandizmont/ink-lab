import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/color_vision.dart';
import 'package:ink_lab/core/value_view.dart';

void main() {
  group('ValueView', () {
    test('a grey is made of equal channels, and greys stay as they are', () {
      for (final String hex in <String>[
        'ff0000',
        '2d6e9c',
        'f2c94c',
        '82dcfa',
      ]) {
        expect(ValueView.greyHex(hex), matches(RegExp(r'^([0-9a-f]{2})\1\1$')));
      }
      for (final String grey in <String>[
        '000000',
        '282828',
        '808080',
        'c8c8c8',
      ]) {
        expect(ValueView.greyHex(grey), grey);
      }
    });

    test('colours of the same value come out as the same grey', () {
      // A mid red and a mid green that have the same luminance read as the
      // same grey: that is what the view is for.
      int greyLevel(String hex) =>
          colorIntToRgb(hexToColorInt(ValueView.greyHex(hex))).r;
      final int redGrey = greyLevel('c83a3a');
      final int greenGrey = greyLevel('008100');
      expect((redGrey - greenGrey).abs(), lessThanOrEqualTo(3));
      // And a light yellow is far lighter than a dark blue.
      expect(greyLevel('f5e050'), greaterThan(greyLevel('202a80') + 100));
    });

    test('it is the achromatopsia grey of ColorVision', () {
      for (final String hex in <String>['c83a3a', '2f8c2f', '2d6e9c']) {
        expect(
          ValueView.greyHex(hex),
          ColorVision.simulate(hex, ColorVisionType.achromatopsia),
        );
      }
    });

    test('greyHex gives six lower-case digits and leaves a bad hex alone', () {
      expect(ValueView.greyHex('FFFFFF'), 'ffffff');
      expect(ValueView.greyHex('#000000'), '000000');
      expect(
        ValueView.greyHex('2D6E9C'),
        matches(RegExp(r'^([0-9a-f]{2})\1\1$')),
      );
      expect(ValueView.greyHex('not a colour'), 'not a colour');
    });
  });
}
