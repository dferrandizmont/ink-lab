import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/collection_export.dart';
import 'package:ink_lab/core/models.dart';

MarkerColor marker(
  String brand,
  String code,
  String name,
  String hex, {
  String? oldCode,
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
  final List<MarkerColor> owned = <MarkerColor>[
    marker('copic', 'B01', 'Mist Blue', 'e3f1fa'),
    marker('ohuhu_oahu', 'BV04', 'Blue Violet', '8888cc'),
    marker('ohuhu_oahu', 'B2', 'Name, with "quotes"', '#aabbcc'),
    marker('copic', 'B00', 'Frost Blue', 'ecf5fb'),
  ];

  test('custom brand resolver is used in CSV and text exports', () {
    final custom = marker('custom', 'C1', 'Blue', '123456');
    String label(MarkerBrand brand) =>
        brand == MarkerBrand.custom ? 'Rotuladores propios' : brand.label;
    expect(
      collectionCsv([custom], brandLabel: label),
      contains('Rotuladores propios,C1,'),
    );
    expect(
      collectionTextList([custom], brandLabel: label),
      'Rotuladores propios (1): C1',
    );
    expect(collectionTextList([custom]), 'Custom markers (1): C1');
  });

  group('collectionCsv', () {
    test(
      'a header, then the brands in the app order and codes in natural order',
      () {
        final List<String> lines = collectionCsv(owned).trimRight().split('\n');
        expect(lines.first, 'brand,code,name,hex,ink');
        expect(lines.skip(1).map((String l) => l.split(',').first), <String>[
          'Ohuhu',
          'Ohuhu',
          'Copic',
          'Copic',
        ]);
        expect(lines[1], startsWith('Ohuhu,B2,'));
        expect(lines[2], startsWith('Ohuhu,BV04,'));
        expect(lines[3], startsWith('Copic,B00,'));
        expect(lines[4], startsWith('Copic,B01,'));
      },
    );

    test('colours are #RRGGBB in capitals and the ink says ok or dried', () {
      final String csv = collectionCsv(owned, driedIds: <String>{'copic:B01'});
      expect(csv, contains('Copic,B01,Mist Blue,#E3F1FA,dried'));
      expect(csv, contains('Copic,B00,Frost Blue,#ECF5FB,ok'));
      expect(
        csv,
        contains(',#AABBCC,ok'),
        reason: 'a leading # is not doubled',
      );
    });

    test('text with commas or quotes is quoted the CSV way', () {
      expect(
        collectionCsv(owned),
        contains('Ohuhu,B2,"Name, with ""quotes""",#AABBCC,ok'),
      );
    });

    test('nothing owned is just the header', () {
      expect(collectionCsv(const <MarkerColor>[]), 'brand,code,name,hex,ink\n');
    });
  });

  group('collectionTextList', () {
    test('one line per brand with a count and the codes', () {
      expect(
        collectionTextList(owned),
        'Ohuhu (2): B2, BV04\nCopic (2): B00, B01',
      );
    });

    test('nothing owned is an empty text', () {
      expect(collectionTextList(const <MarkerColor>[]), '');
    });
  });

  group('previewCodeImport', () {
    final List<MarkerColor> range = <MarkerColor>[
      marker('ohuhu_oahu', 'B114', 'Blue', '0000ff'),
      marker('ohuhu_oahu', 'G07', 'Green', '00aa00'),
      marker('ohuhu_oahu', 'R29', 'Red', 'ff0000'),
      marker('ohuhu_oahu', 'BV04', 'Violet', '8888cc', oldCode: 'V04'),
    ];

    test('sorts the list into new, already yours and unknown', () {
      final CodeImportPreview preview = previewCodeImport(
        text: 'B114, G07, R29\nZZ1, G07',
        range: range,
        ownedIds: <String>{'ohuhu_oahu:G07'},
      );
      expect(preview.toAdd.map((MarkerColor c) => c.newCode), <String>[
        'B114',
        'R29',
      ]);
      expect(preview.alreadyOwned.map((MarkerColor c) => c.newCode), <String>[
        'G07',
      ]);
      expect(preview.unknown, <String>['ZZ1']);
      expect(preview.isEmpty, isFalse);
    });

    test('one per line, with bullets, in lower case, works', () {
      final CodeImportPreview preview = previewCodeImport(
        text: '- b114\n- r29\n',
        range: range,
        ownedIds: const <String>{},
      );
      expect(preview.toAdd.map((MarkerColor c) => c.colorId), <String>[
        'ohuhu_oahu:B114',
        'ohuhu_oahu:R29',
      ]);
    });

    test('an old code and its new code are one marker, listed once', () {
      final CodeImportPreview preview = previewCodeImport(
        text: 'V04 BV04',
        range: range,
        ownedIds: const <String>{},
      );
      expect(preview.toAdd.map((MarkerColor c) => c.newCode), <String>['BV04']);
      expect(preview.unknown, isEmpty);
    });

    test('junk tokens count as not recognised, like an unknown code', () {
      final CodeImportPreview preview = previewCodeImport(
        text: 'ZZ99 ${'Q' * 1000} <script>alert(1)</script> 1=1',
        range: range,
        ownedIds: const <String>{},
      );
      expect(preview.toAdd, isEmpty);
      expect(preview.unknown, hasLength(4));
      expect(preview.unknown.first, 'ZZ99');
      expect(
        preview.unknown.every((String c) => c.length <= 25),
        isTrue,
        reason: 'nothing long is kept',
      );
      expect(preview.isEmpty, isFalse);
    });

    test('empty text names nothing', () {
      final CodeImportPreview preview = previewCodeImport(
        text: '',
        range: range,
        ownedIds: const <String>{},
      );
      expect(preview.isEmpty, isTrue);
    });
  });
}
