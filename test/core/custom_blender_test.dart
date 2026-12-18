import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/blending_chain.dart';
import 'package:ink_lab/core/ideas_engine.dart';
import 'package:ink_lab/core/models.dart';

MarkerColor _custom(String code, String hex, {String? name, bool? blender}) =>
    MarkerColor(
      brandId: 'custom',
      newCode: code,
      newName: name ?? code,
      oldCode: code,
      oldName: name ?? code,
      hex: hex,
      sets: const <String>[],
      lines: const <String>['s00000001'],
      blender: blender,
    );

MarkerColor _bundled(String code, String name) => MarkerColor(
  newCode: code,
  newName: name,
  oldCode: code,
  oldName: name,
  hex: 'ffffff',
  sets: const <String>['classic_40'],
);

void main() {
  group('MarkerColor.blender', () {
    test('bundled JSON keeps its shape: no key while it is null', () {
      final MarkerColor plain = _bundled('0', 'Colorless Blender');
      expect(plain.blender, isNull);
      expect(plain.toJson().containsKey('blender'), isFalse);
      expect(MarkerColor.fromJson(plain.toJson()), plain);
    });

    test('copyWith, toJson and equality carry it', () {
      final MarkerColor zero = _custom('0', 'cc2222', blender: false);
      expect(zero.toJson()['blender'], isFalse);
      expect(MarkerColor.fromJson(zero.toJson()).blender, isFalse);
      expect(MarkerColor.fromJson(zero.toJson()), zero);
      expect(zero.copyWith(hex: 'dd3333').blender, isFalse);
      expect(zero.withOwnHex('dd3333').blender, isFalse);
      expect(zero.copyWith(blender: true).blender, isTrue);
      expect(zero, isNot(zero.copyWith(blender: true)));
      expect(zero, isNot(_custom('0', 'cc2222')));
    });
  });

  group('isColourlessBlender', () {
    test('bundled brands keep the code and name heuristic', () {
      expect(isColourlessBlender(_bundled('0', 'Colorless Blender')), isTrue);
      expect(isColourlessBlender(_bundled('B0', 'Blender')), isTrue);
      expect(isColourlessBlender(_bundled('R1', 'Red')), isFalse);
    });

    test('an explicit flag wins: a coloured 0, a prefixed blender', () {
      expect(
        isColourlessBlender(_custom('0', 'cc2222', blender: false)),
        isFalse,
      );
      expect(
        isColourlessBlender(
          _custom('X0', 'ffffff', name: 'Clear', blender: true),
        ),
        isTrue,
      );
      expect(
        isColourlessBlender(
          _custom('X1', 'eeeeee', name: 'Blender grey', blender: false),
        ),
        isFalse,
      );
    });
  });

  test('Ideas use the coloured 0 and never the prefixed blender', () {
    final List<MarkerColor> collection = <MarkerColor>[
      _custom('0', 'd02020', name: 'Scarlet', blender: false),
      _custom('R1', 'f08a8a', blender: false),
      _custom('R2', 'a01414', blender: false),
      _custom('R3', '6a0a0a', blender: false),
      _custom('G1', '2aa048', blender: false),
      _custom('B1', '2848c0', blender: false),
      _custom('Y1', 'f0d020', blender: false),
      _custom('N1', '808080', blender: false),
      _custom('OH0', 'ffffff', name: 'Clear', blender: true),
    ];
    final Set<String> used = <String>{};
    for (final IdeaPreset preset in IdeasEngine.presets) {
      for (int seed = 0; seed < 3; seed++) {
        final IdeaPlan plan = IdeasEngine.generatePlan(
          preset,
          collection,
          seed: seed,
        );
        used.addAll(plan.palette.map((s) => s.color.newCode));
      }
    }
    expect(used, contains('0'));
    expect(used, isNot(contains('OH0')));
  });
}
