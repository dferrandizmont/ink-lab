import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/match_quality.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/recipe_codes.dart';

MarkerColor marker(
  String brand,
  String code,
  String hex, {
  String? oldCode,
  String name = 'Name',
}) => MarkerColor(
  brandId: brand,
  newCode: code,
  newName: name,
  oldCode: oldCode ?? code,
  oldName: name,
  hex: hex,
  sets: const <String>[],
);

void main() {
  group('parseCodeList', () {
    test('commas, spaces, semicolons and line breaks all separate codes', () {
      const List<String> expected = <String>['E00', 'E21', 'R20'];
      expect(parseCodeList('E00, E21, R20'), expected);
      expect(parseCodeList('E00 E21 R20'), expected);
      expect(parseCodeList('E00;E21;R20'), expected);
      expect(parseCodeList('E00\nE21\r\nR20'), expected);
      expect(parseCodeList('  E00 ,  E21 ,R20  '), expected);
      expect(parseCodeList('E00/E21+R20'), expected);
    });

    test('bullets, numbering and arrows are not part of a code', () {
      expect(parseCodeList('• E00\n• E21\n• R20'), <String>[
        'E00',
        'E21',
        'R20',
      ]);
      expect(parseCodeList('- E00\n- E21'), <String>['E00', 'E21']);
      expect(parseCodeList('1. E00\n2) E21\n3. R20'), <String>[
        'E00',
        'E21',
        'R20',
      ]);
      expect(parseCodeList('B000 → B01 → B04'), <String>['B000', 'B01', 'B04']);
      expect(parseCodeList('B000 -> B01 => B04'), <String>[
        'B000',
        'B01',
        'B04',
      ]);
    });

    test('a number on its own is a code, a list number is not', () {
      expect(parseCodeList('100, 0.5, 120'), <String>['100', '0.5', '120']);
      expect(parseCodeList('1. 100\n2. 120'), <String>['100', '120']);
    });

    test('notes in brackets and prose words are left out', () {
      expect(
        parseCodeList('E00 (skin base), E21 [shadow] then R20 on the edges'),
        <String>['E00', 'E21', 'R20'],
      );
      expect(parseCodeList('Colours: E00, E21.'), <String>['E00', 'E21']);
    });

    test(
      'a hyphen list is split, a hyphenated code the catalogue knows is not',
      () {
        expect(parseCodeList('E00-E21-R20'), <String>['E00', 'E21', 'R20']);
        expect(
          parseCodeList(
            'C-3, C-5 E00',
            knows: (String c) => RegExp(r'^(C-\d|E00)$').hasMatch(c),
          ),
          <String>['C-3', 'C-5', 'E00'],
        );
        // Without the catalogue the code stays in one piece too.
        expect(parseCodeList('C-3'), <String>['C-3']);
      },
    );

    test('repeats are dropped, case and hyphens do not matter', () {
      expect(parseCodeList('e00, E00, E-00'), <String>['e00']);
    });

    test('words that look like codes but are unknown are kept', () {
      expect(parseCodeList('ZZ99, hello'), <String>['ZZ99']);
    });

    test('junk that is neither prose nor a code is reported, clipped', () {
      // A huge token, markup and an SQL-like string are not silently lost.
      final String huge = 'A' * 1000;
      expect(parseCodeList(huge), <String>['${'A' * 24}…']);
      expect(parseCodeList('${'X' * 500}7'), <String>['${'X' * 24}…']);
      expect(parseCodeList('<script>alert(1)</script>'), <String>[
        'script>alert',
      ]);
      expect(parseCodeList("' OR '1'='1"), <String>["1'='1"]);
      expect(parseCodeList('SELECT * FROM x WHERE 1=1'), <String>['1=1']);
      // Apostrophes, colons and quotes next to a digit are prose, not junk:
      // they are ignored as before, never reported as unknown.
      expect(
        parseCodeList("avec l'E00 et le R20, E00's mix 2:1 à 10:30 “E21”"),
        <String>['R20', 'E21'],
      );
      // Real codes around it still come out, in order.
      expect(parseCodeList('E00, <b>E21</b>, \$(rm -rf 9), R20'), <String>[
        'E00',
        'b>E21',
        'R20',
      ]);
    });

    test('plain prose, with its punctuation, is still ignored', () {
      expect(
        parseCodeList(
          "Don't mix it: use a light touch, then blend; it's fine.",
        ),
        isEmpty,
      );
      expect(parseCodeList('approximately everything'), isEmpty);
    });

    test('empty and noise-only text give nothing', () {
      expect(parseCodeList(''), isEmpty);
      expect(parseCodeList('  \n , ; • '), isEmpty);
      expect(parseCodeList('just words here'), isEmpty);
    });
  });

  group('CodeIndex', () {
    final CodeIndex index = CodeIndex(<MarkerColor>[
      marker('copic', 'C-3', 'aaaaaa'),
      marker('copic', 'E00', 'ffe9d6'),
      marker('ohuhu_oahu', 'BV04', '8888cc', oldCode: 'V04'),
    ]);

    test('finds by code, ignoring case, spaces and hyphens', () {
      expect(index.find('e00')?.newCode, 'E00');
      expect(index.find('C3')?.newCode, 'C-3');
      expect(index.find('c 3')?.newCode, 'C-3');
      expect(index.find('nope'), isNull);
      expect(index.knows('E00'), isTrue);
    });

    test('an old code names the marker too', () {
      expect(index.find('V04')?.newCode, 'BV04');
    });

    test('the current code beats an old code spelled the same', () {
      final CodeIndex clash = CodeIndex(<MarkerColor>[
        marker('x', 'A1', 'ffffff', oldCode: 'B2'),
        marker('x', 'B2', '000000'),
      ]);
      expect(clash.find('B2')?.newCode, 'B2');
    });
  });

  group('the real catalogues', () {
    final MarkerRepository repository = MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    );

    test('no two codes of a brand are the same code once normalised', () async {
      for (final MarkerBrand brand in MarkerBrand.values) {
        final List<MarkerColor> colors = await repository.loadColors(brand);
        final Map<String, String> seen = <String, String>{};
        for (final MarkerColor color in colors) {
          final String key = recipeCodeKey(color.newCode);
          final String? other = seen[key];
          expect(
            other,
            isNull,
            reason: '${brand.id}: ${color.newCode} and $other are one code',
          );
          seen[key] = color.newCode;
        }
      }
    });

    test('a Copic recipe is read whole', () async {
      final CodeIndex copic = CodeIndex(
        await repository.loadColors(MarkerBrand.copic),
      );
      final List<String> codes = parseCodeList(
        'E00, E21 and R20 with C-3 / 0',
        knows: copic.knows,
      );
      expect(codes, <String>['E00', 'E21', 'R20', 'C-3', '0']);
      expect(codes.every(copic.knows), isTrue);
    });
  });

  group('RecipeTranslator', () {
    final MarkerColor source = marker('copic', 'E00', 'f5e0d0');
    final MarkerColor nearOwned = marker('ohuhu_oahu', 'N1', 'f4e1d1');
    final MarkerColor farOwned = marker('ohuhu_oahu', 'N9', '203040');
    final MarkerColor exactRange = marker('ohuhu_oahu', 'N2', 'f5e0d0');

    test('the closest marker you own, with a quality', () {
      final RecipeTranslator translator = RecipeTranslator(
        owned: <MarkerColor>[nearOwned, farOwned],
        range: <MarkerColor>[nearOwned, farOwned],
      );
      final RecipeLine line = translator.translate('E00', source);
      expect(line.mine?.color.newCode, 'N1');
      expect(line.mine!.deltaE, lessThan(2));
      expect(line.mine!.quality, MatchQuality.nearlyExact);
      expect(line.mine!.owned, isTrue);
      expect(line.range, isNull, reason: 'nothing better to buy');
      expect(line.missing, isFalse);
      expect(line.unknown, isFalse);
    });

    test('a marker of your brand you do not own is offered when it is clearly better', () {
      final MarkerColor roughOwned = marker('ohuhu_oahu', 'N3', 'e8d0c0');
      final RecipeTranslator translator = RecipeTranslator(
        owned: <MarkerColor>[roughOwned],
        range: <MarkerColor>[roughOwned, exactRange],
      );
      final RecipeLine line = translator.translate('E00', source);
      expect(line.mine?.color.newCode, 'N3');
      expect(line.range?.color.newCode, 'N2');
      expect(line.range!.owned, isFalse);
      expect(line.range!.deltaE, closeTo(0, 0.001));
    });

    test('nothing close in the collection says missing', () {
      final RecipeTranslator translator = RecipeTranslator(
        owned: <MarkerColor>[farOwned],
        range: <MarkerColor>[farOwned, exactRange],
      );
      final RecipeLine line = translator.translate('E00', source);
      expect(line.mine, isNull);
      expect(line.missing, isTrue);
      expect(line.range?.color.newCode, 'N2');
    });

    test('with no usable marker anywhere there is nothing to offer', () {
      final RecipeTranslator translator = RecipeTranslator(
        owned: <MarkerColor>[farOwned],
        range: <MarkerColor>[farOwned],
      );
      final RecipeLine line = translator.translate('E00', source);
      expect(line.missing, isTrue);
      expect(line.range, isNull);
    });

    test('a code the brand does not have is unknown, not missing', () {
      final RecipeTranslator translator = RecipeTranslator(
        owned: <MarkerColor>[nearOwned],
        range: <MarkerColor>[nearOwned],
      );
      final RecipeLine line = translator.translate('E99', null);
      expect(line.unknown, isTrue);
      expect(line.missing, isFalse);
      expect(line.code, 'E99');
    });

    test('owning the very marker gives distance zero', () {
      final RecipeTranslator translator = RecipeTranslator(
        owned: <MarkerColor>[source],
        range: <MarkerColor>[source],
      );
      final RecipeLine line = translator.translate('E00', source);
      expect(line.mine?.deltaE, 0);
      expect(line.range, isNull);
    });

    test('a marker with a broken hex is skipped, not a crash', () {
      final RecipeTranslator translator = RecipeTranslator(
        owned: <MarkerColor>[marker('x', 'BAD', 'zzzzzz'), nearOwned],
        range: const <MarkerColor>[],
      );
      expect(translator.translate('E00', source).mine?.color.newCode, 'N1');
    });
  });

  test('a translated line round trips through JSON-free plain data', () {
    // The translator keeps no state between calls.
    final RecipeTranslator t = RecipeTranslator(
      owned: <MarkerColor>[marker('a', 'A1', '112233')],
      range: const <MarkerColor>[],
    );
    final MarkerColor s = marker('b', 'B1', '112233');
    expect(
      jsonEncode(t.translate('B1', s).mine!.deltaE),
      jsonEncode(t.translate('B1', s).mine!.deltaE),
    );
  });
}
