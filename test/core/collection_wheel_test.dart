import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/blending_chain.dart';
import 'package:ink_lab/core/collection_wheel.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';

MarkerColor marker(String code, String hex, {String brand = 'copic'}) =>
    MarkerColor(
      brandId: brand,
      newCode: code,
      newName: code,
      oldCode: code,
      oldName: code,
      hex: hex,
      sets: const <String>[],
    );

void main() {
  group('WheelDot', () {
    test('pure primaries land in the expected hue bands', () {
      expect(WheelDot.of(marker('R', 'ff0000'))!.family, HueFamily.red);
      expect(WheelDot.of(marker('Y', 'ffe000'))!.family, HueFamily.yellow);
      expect(WheelDot.of(marker('G', '00a000'))!.family, HueFamily.green);
      expect(WheelDot.of(marker('B', '0000ff'))!.family, HueFamily.blue);
      expect(WheelDot.of(marker('O', 'ff8000'))!.family, HueFamily.orange);
      expect(WheelDot.of(marker('M', 'ff00ff'))!.family, HueFamily.magenta);
      expect(WheelDot.of(marker('C', '00c0c0'))!.family, HueFamily.teal);
      expect(WheelDot.of(marker('V', '8000ff'))!.family, HueFamily.violet);
    });

    test('greys have no hue worth plotting', () {
      for (final String hex in <String>[
        '000000',
        '808080',
        'ffffff',
        'c8c8c8',
      ]) {
        expect(WheelDot.of(marker('G', hex))!.isGrey, isTrue, reason: hex);
      }
      // A warm grey is still a grey; a skin tone is not.
      expect(WheelDot.of(marker('W', 'cfc8c2'))!.isGrey, isTrue);
      expect(WheelDot.of(marker('E', 'f2c9b0'))!.isGrey, isFalse);
    });

    test('lightness runs from black to white and picks the band', () {
      final WheelDot black = WheelDot.of(marker('K', '000000'))!;
      final WheelDot white = WheelDot.of(marker('W', 'ffffff'))!;
      expect(black.lightness, closeTo(0, 0.01));
      expect(white.lightness, closeTo(1, 0.01));
      expect(black.band, LightnessBand.dark);
      expect(white.band, LightnessBand.light);
      expect(WheelDot.of(marker('M', '808080'))!.band, LightnessBand.mid);
    });

    test('an unreadable hex is not placed', () {
      expect(WheelDot.of(marker('X', 'nothex')), isNull);
    });
  });

  group('HueFamily', () {
    test('the bands tile the circle without gaps or overlaps', () {
      expect(
        HueFamily.values.fold<double>(
          0,
          (double sum, HueFamily f) => sum + f.span,
        ),
        360,
      );
      for (double hue = 0; hue < 360; hue += 0.5) {
        final int hits = HueFamily.values
            .where((HueFamily f) => HueFamily.of(hue) == f)
            .length;
        expect(hits, 1);
      }
    });

    test('the edges belong to the next band', () {
      expect(HueFamily.of(349.9), HueFamily.magenta);
      expect(HueFamily.of(350), HueFamily.red);
      expect(HueFamily.of(0), HueFamily.red);
      expect(HueFamily.of(39.9), HueFamily.red);
      expect(HueFamily.of(40), HueFamily.orange);
      expect(HueFamily.of(-10), HueFamily.red);
      expect(HueFamily.of(725), HueFamily.red);
    });

    test('the map starts at red and runs to magenta', () {
      expect(wheelX(350), 0);
      expect(wheelX(0), closeTo(10 / 360, 1e-9));
      expect(wheelX(349.99), lessThan(1));
      final List<double> xs = <double>[
        for (final HueFamily f in HueFamily.values) wheelX(f.from),
      ];
      expect(xs, orderedEquals(List<double>.of(xs)..sort()));
      expect(wheelY(1), 0);
      expect(wheelY(0), 1, reason: 'clamped at the bottom');
      expect(wheelY(0.5), inInclusiveRange(0, 1));
    });
  });

  group('CollectionWheel', () {
    final CollectionWheel wheel = CollectionWheel.of(<MarkerColor>[
      marker('R1', 'ff0000'),
      marker('R2', 'ff6060'),
      marker('B1', '0000ff'),
      marker('N1', '808080'),
      marker('N2', 'e0e0e0'),
      marker('X', 'nothex'),
    ]);

    test('splits coloured markers from greys and drops unreadable ones', () {
      expect(wheel.coloured.map((WheelDot d) => d.color.newCode), <String>[
        'R1',
        'R2',
        'B1',
      ]);
      expect(wheel.greys.map((WheelDot d) => d.color.newCode), <String>[
        'N1',
        'N2',
      ], reason: 'darkest first');
    });

    test('counts the cells and finds the empty ones', () {
      expect(wheel.familyCount(HueFamily.red), 2);
      expect(wheel.familyCount(HueFamily.blue), 1);
      expect(wheel.familyCount(HueFamily.green), 0);
      expect(
        wheel.count(HueFamily.red, LightnessBand.dark) +
            wheel.count(HueFamily.red, LightnessBand.mid) +
            wheel.count(HueFamily.red, LightnessBand.light),
        2,
      );
      expect(CollectionWheel.cellCount, 24);
      expect(
        wheel.emptyCells,
        24 - 2,
        reason: 'R1 and R2 share a cell, B1 has its own',
      );
      expect(
        wheel.inFamily(HueFamily.red).first.color.newCode,
        'R2',
        reason: 'lightest first',
      );
    });

    test('an empty collection has every cell empty', () {
      final CollectionWheel empty = CollectionWheel.of(const <MarkerColor>[]);
      expect(empty.emptyCells, 24);
      expect(empty.coloured, isEmpty);
      expect(empty.greys, isEmpty);
    });

    test('the strip colour is a real colour for every hue', () {
      for (double hue = 0; hue < 360; hue += 15) {
        final c = wheelStripColor(hue);
        expect(c.r, inInclusiveRange(0, 255));
      }
    });
  });

  test('every colour of every brand is placed in the map', () async {
    final MarkerRepository repository = MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    );
    for (final MarkerBrand brand in MarkerBrand.values) {
      final List<MarkerColor> colors = await repository.loadColors(brand);
      final CollectionWheel wheel = CollectionWheel.of(colors);
      expect(
        wheel.coloured.length + wheel.greys.length,
        // The colourless blender is a tool: it has no place in the map.
        colors.where((MarkerColor c) => !isColourlessBlender(c)).length,
        reason: brand.id,
      );
      for (final WheelDot dot in wheel.coloured) {
        expect(dot.hue, inInclusiveRange(0, 360), reason: dot.color.colorId);
        expect(dot.lightness, inInclusiveRange(-0.001, 1.001));
      }
    }
  });
}
