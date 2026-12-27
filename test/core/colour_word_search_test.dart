import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/colour_word_search.dart';
import 'package:ink_lab/core/colourless_blender.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';

void main() {
  final List<MarkerColor> catalog = <MarkerColor>[
    for (final MarkerBrand brand in MarkerBrand.values)
      if (brand != MarkerBrand.custom)
        ...parseColors(File(brand.assetPath).readAsStringSync(), brand: brand),
  ];

  List<String> codes(String query) => colourWordMatches(
    query,
    catalog,
  ).map((MarkerColor marker) => marker.colorId).toList();

  test('rosa finds pink markers in bundled catalogues', () {
    final List<String> pinks = codes('rosa');
    expect(pinks, containsAll(<String>['copic:RV06', 'copic:RV14']));
    expect(pinks, isNot(contains('copic:G07')));
    expect(
      pinks.map((String id) => id.split(':').first).toSet().length,
      greaterThan(1),
    );
    expect(codes('ros'), isEmpty);
    expect(codes('rosa pastel'), isEmpty);
  });

  test('colour words accept case, accents, and common inflections', () {
    for (final List<String> words in <List<String>>[
      <String>['pink', 'RÓSA', 'RO\u0301SA', 'rosadas', 'rosés', 'rosate'],
      <String>['green', 'verdes', 'vertes', 'grüne', 'verdi'],
      <String>['purple', 'violets', 'moradas', 'roxas', 'lila'],
      <String>['yellow', 'amarillas', 'jaunes', 'gialle', 'gelben'],
      <String>['grey', 'gray', 'grauen', 'grises', 'cinzentas'],
    ]) {
      final List<String> expected = codes(words.first);
      expect(expected, isNotEmpty, reason: words.first);
      for (final String word in words.skip(1)) {
        expect(codes(word), expected, reason: word);
      }
    }
  });

  test('neutrals use lightness and blenders stay out of family matches', () {
    expect(codes('black'), contains('copic:100'));
    expect(codes('grey'), isNot(contains('copic:100')));
    expect(
      colourWordMatches('white', catalog).any(isColourlessBlender),
      isFalse,
    );
    expect(codes('white'), isNot(contains('copic:100')));
  });

  test('classification uses the effective hex instead of the name or code', () {
    final MarkerColor pink = catalog.firstWhere(
      (m) => m.colorId == 'copic:RV14',
    );
    final MarkerColor green = catalog.firstWhere(
      (m) => m.colorId == 'copic:G07',
    );
    final MarkerColor recoloured = pink.copyWith(hex: green.hex);
    expect(colourWordMatches('rosa', <MarkerColor>[recoloured]), isEmpty);
    expect(colourWordMatches('green', <MarkerColor>[recoloured]), [recoloured]);
  });
}
