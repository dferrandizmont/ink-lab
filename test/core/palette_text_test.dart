import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/palette_text.dart';

void main() {
  test(
    'v2 round trips brand-scoped IDs, preserving identical codes and escaping',
    () {
      final ids = ['ohuhu_oahu:91', 'decotime:91', 'copic:a,b:c'];
      final text = PaletteText.compactMixedLine(ids);
      expect(
        text,
        'inklab:palette:v2:ohuhu_oahu:91,decotime:91,copic:a%2Cb%3Ac',
      );
      final found = PaletteText.parse(text);
      expect(found.codes, ids);
      expect(found.brandId, isNull);
      expect(found.compact, isTrue);
      expect(found.repeated, 0);
    },
  );
  test('a line of another version is skipped and a later v1 line is read', () {
    final found = PaletteText.parse(
      'inklab:palette:v3:decotime:01\ninklab:palette:v1:decotime:03,05',
    );
    expect(found.codes, ['03', '05']);
    expect(found.brandId, 'decotime');
    expect(PaletteText.parse('inklab:palette:v3:decotime:01').compact, isFalse);
  });
  test('format writes v2 for colour ids and v1 with the bare codes', () {
    const lines = <PaletteTextLine>[
      (code: 'Ohuhu 91', name: 'Black', role: 'Base'),
      (code: 'DecoTime 91', name: 'Grey', role: null),
    ];
    expect(
      PaletteText.format(
        header: 'H',
        brandId: 'ohuhu_oahu',
        lines: lines,
        colorIds: ['ohuhu_oahu:91', 'decotime:91'],
      ).split('\n').last,
      'inklab:palette:v2:ohuhu_oahu:91,decotime:91',
    );
    // The readable lines may carry the brand; the v1 line never does.
    final single = PaletteText.format(
      header: 'H',
      brandId: 'decotime',
      lines: lines,
      compactCodes: ['91', '92'],
    );
    expect(single.split('\n').last, 'inklab:palette:v1:decotime:91,92');
    expect(PaletteText.parse(single).codes, ['91', '92']);
    expect(() => PaletteText.compactMixedLine(['91']), throwsArgumentError);
  });
  test('v2 never reads beyond 4096 characters and rejects malformed IDs', () {
    expect(
      PaletteText.parse('${'x' * 4096}\ninklab:palette:v2:decotime:91').codes,
      isEmpty,
    );
    expect(
      PaletteText.parse(
        'inklab:palette:v2:decotime:91,broken,:12,ohuhu_oahu:91',
      ).codes,
      ['decotime:91', 'ohuhu_oahu:91'],
    );
    expect(
      PaletteText.parse('inklab:palette:v2:decotime:${'9' * 65}').codes,
      isEmpty,
    );
  });
  test('a text cut by the limit never yields the code the cut fell in', () {
    // The limit falls inside "decotime:912": read whole it is another marker
    // than the "decotime:91" a blind cut would leave.
    const String head = 'inklab:palette:v2:ohuhu_oahu:B08,';
    final String pad = 'x' * (PaletteText.maxLength - head.length - 12);
    final String text = '$pad\n${head}decotime:912,decotime:92';
    expect(text.indexOf('decotime:912') + 11, PaletteText.maxLength);
    expect(PaletteText.parse(text).codes, ['ohuhu_oahu:B08']);
    // The same for a plain list of codes: "E0" is not what was written.
    final String list = '${' ' * (PaletteText.maxLength - 6)}E01 E08 E09';
    expect(PaletteText.parse(list).codes, ['E01']);
    // A code that ends exactly at the limit is whole.
    final String whole = '${' ' * (PaletteText.maxLength - 3)}E08 E09';
    expect(PaletteText.parse(whole).codes, ['E08']);
  });

  test('codes with control or text-direction characters are dropped', () {
    expect(
      PaletteText.parse(
        'inklab:palette:v1:decotime:91,9%0A2,%E2%80%AE93,9%1B4,95%E2%80%8B',
      ).codes,
      ['91'],
    );
    expect(
      PaletteText.parse(
        'inklab:palette:v2:decotime:91,decotime:%E2%80%AE19,copic:E%0908',
      ).codes,
      ['decotime:91'],
    );
  });

  test('codes with a character outside the basic plane are dropped', () {
    // An emoji is two code units: cut by length, half of it would be left.
    expect(
      PaletteText.parse(
        'inklab:palette:v1:decotime:91,9%F0%9F%8E%A8,%F0%9F%8E%A8',
      ).codes,
      ['91'],
    );
    expect(
      PaletteText.parse('inklab:palette:v2:decotime:91,decotime:%F0%9F%8E%A892')
          .codes,
      ['decotime:91'],
    );
  });

  test('a brand id longer than any real one is not read', () {
    final String brand = 'b' * (PaletteText.maxBrandLength + 1);
    expect(PaletteText.parse('inklab:palette:v1:$brand:91').isEmpty, isTrue);
    expect(PaletteText.parse('inklab:palette:v2:$brand:91,decotime:92').codes, [
      'decotime:92',
    ]);
    final String longest = 'b' * PaletteText.maxBrandLength;
    expect(PaletteText.parse('inklab:palette:v2:$longest:91').codes, [
      '$longest:91',
    ]);
    // Every real brand id fits.
    for (final MarkerBrand b in MarkerBrand.values) {
      expect(b.id.length, lessThanOrEqualTo(PaletteText.maxBrandLength));
    }
  });

  test('a code shown back in a message is cut to a few characters', () {
    expect(PaletteText.echo('B99'), 'B99');
    expect(PaletteText.echo('9' * 16), '9' * 16);
    expect(PaletteText.echo('9' * 64), '${'9' * 16}…');
  });

  group('PaletteText.compactLine', () {
    test('is scheme, version, brand and the codes', () {
      expect(
        PaletteText.compactLine(
          brandId: 'decotime',
          codes: <String>['03', '05', '12'],
        ),
        'inklab:palette:v1:decotime:03,05,12',
      );
    });

    test('percent-encodes what could split a code', () {
      expect(
        PaletteText.compactLine(
          brandId: 'copic',
          codes: <String>['C-1', 'a,b'],
        ),
        'inklab:palette:v1:copic:C-1,a%2Cb',
      );
    });
  });

  group('PaletteText.format', () {
    const List<PaletteTextLine> lines = <PaletteTextLine>[
      (code: '03', name: 'Soft Rose', role: 'Base'),
      (code: 'WG0.5', name: 'Ivory', role: null),
      (code: 'C-1', name: 'Cool Grey', role: ''),
    ];

    test(
      'writes the header, one line per marker and the compact line last',
      () {
        final String text = PaletteText.format(
          header: 'Ink Lab palette · DecoTime · Recommended',
          brandId: 'decotime',
          lines: lines,
        );
        expect(text.split('\n'), <String>[
          'Ink Lab palette · DecoTime · Recommended',
          '03 · Soft Rose · Base',
          'WG0.5 · Ivory',
          'C-1 · Cool Grey',
          '',
          'inklab:palette:v1:decotime:03,WG0.5,C-1',
        ]);
      },
    );

    test('round trips: what is written is what is read back', () {
      final String text = PaletteText.format(
        header: 'Ink Lab palette · DecoTime · Recommended',
        brandId: 'decotime',
        lines: lines,
      );
      final PaletteTextImport read = PaletteText.parse(text);
      expect(read.compact, isTrue);
      expect(read.brandId, 'decotime');
      expect(read.codes, <String>['03', 'WG0.5', 'C-1']);
    });

    test('round trips codes with commas, colons and spaces', () {
      const List<String> odd = <String>['a,b', 'x:y', 'p q', 'é1'];
      final PaletteTextImport read = PaletteText.parse(
        PaletteText.compactLine(brandId: 'copic', codes: odd),
      );
      expect(read.codes, odd);
    });
  });

  group('PaletteText.parse: the compact line', () {
    test('is found anywhere in the text', () {
      final PaletteTextImport read = PaletteText.parse(
        'Look at my palette!\n'
        'inklab:palette:v1:copic:E08,E09\n'
        'Thanks',
      );
      expect(read.codes, <String>['E08', 'E09']);
      expect(read.brandId, 'copic');
    });

    test('ignores letter case, spaces after commas and end punctuation', () {
      final PaletteTextImport read = PaletteText.parse(
        'INKLAB:PALETTE:V1:Copic: E08 ,  e09,R20 .',
      );
      expect(read.compact, isTrue);
      expect(read.brandId, 'copic');
      expect(read.codes, <String>['E08', 'e09', 'R20']);
    });

    test('works with Windows line breaks', () {
      final PaletteTextImport read = PaletteText.parse(
        'Ink Lab palette\r\ninklab:palette:v1:copic:E08,E09\r\n',
      );
      expect(read.codes, <String>['E08', 'E09']);
    });

    test('keeps the order, drops repeats (any case) and caps the size', () {
      expect(
        PaletteText.parse('inklab:palette:v1:copic:E08,e08,E09,E08').codes,
        <String>['E08', 'E09'],
      );
      final String many = List<String>.generate(
        20,
        (int i) => 'E${i + 1}',
      ).join(',');
      expect(
        PaletteText.parse('inklab:palette:v1:copic:$many').codes,
        hasLength(PaletteText.maxColors),
      );
    });

    test('counts the repeats it dropped, in both forms', () {
      expect(
        PaletteText.parse('inklab:palette:v1:copic:E08,e08,E09,E08').repeated,
        2,
      );
      expect(PaletteText.parse('inklab:palette:v1:copic:E08,E09').repeated, 0);
      expect(PaletteText.parse('B08 R16 b08').repeated, 1);
    });

    test('a line of another version is skipped for the readable lines', () {
      final PaletteTextImport read = PaletteText.parse(
        'inklab:palette:v9:copic:ZZ9\n03 · Soft Rose · Base',
        knownCodes: <String>{'03'},
      );
      expect(read.compact, isFalse);
      expect(read.codes, <String>['03']);
    });

    test('an empty compact line falls back to the rest', () {
      final PaletteTextImport read = PaletteText.parse(
        'inklab:palette:v1:copic:\nE08, E09',
      );
      expect(read.compact, isFalse);
      expect(read.codes, <String>['E08', 'E09']);
    });

    test('a bad percent escape is read as written', () {
      expect(
        PaletteText.parse('inklab:palette:v1:copic:E%ZZ,E09').codes,
        <String>['E%ZZ', 'E09'],
      );
    });
  });

  group('PaletteText.parse: hostile input', () {
    // One long run of punctuation then a letter used to be quadratic.
    Duration timeOf(String text) {
      final Stopwatch watch = Stopwatch()..start();
      PaletteText.parse(text, knownCodes: <String>{'E08'});
      return watch.elapsed;
    }

    test('a huge token in the compact line is instant', () {
      final String text = 'inklab:palette:v1:copic:${'!' * 50000}a';
      expect(timeOf(text), lessThan(const Duration(milliseconds: 100)));
      expect(PaletteText.parse(text).isEmpty, isTrue);
    });

    test('a huge token without the compact line is instant', () {
      final String text = '${'!' * 50000}a';
      expect(timeOf(text), lessThan(const Duration(milliseconds: 100)));
      expect(PaletteText.parse(text).isEmpty, isTrue);
      expect(
        timeOf('E08, ${'-' * 50000}1 ${'(' * 50000}B1${')' * 50000}'),
        lessThan(const Duration(milliseconds: 100)),
      );
    });

    test('a token of 4000 punctuation marks is instant too', () {
      final String text = 'inklab:palette:v1:copic:E08,${'!' * 4000}a';
      expect(timeOf(text), lessThan(const Duration(milliseconds: 100)));
      expect(PaletteText.parse(text).codes, <String>['E08']);
    });

    test('only the first ${PaletteText.maxLength} characters are read', () {
      final String text = '${' ' * PaletteText.maxLength}E08, E09';
      expect(PaletteText.parse(text).isEmpty, isTrue);
      final String near = '${' ' * (PaletteText.maxLength - 3)}E08, E09';
      expect(PaletteText.parse(near).codes, <String>['E08']);
    });

    test('a word over the code length is never a code', () {
      final String long = 'E${'0' * PaletteText.maxCodeLength}';
      expect(
        PaletteText.parse(
          '$long E08',
          knownCodes: <String>{long.toUpperCase()},
        ).codes,
        <String>['E08'],
      );
      expect(
        PaletteText.parse('inklab:palette:v1:copic:$long,E08').codes,
        <String>['E08'],
      );
    });

    test('trimming still removes punctuation at both ends', () {
      expect(PaletteText.parse('((B08)), --R16--, "Y02".').codes, <String>[
        'B08',
        'R16',
        'Y02',
      ]);
      expect(
        PaletteText.parse('inklab:palette:v1:copic:E08..., E09;;').codes,
        <String>['E08', 'E09'],
      );
    });
  });

  group('PaletteText.parse: without the compact line', () {
    test('reads the readable lines of a shared palette', () {
      final PaletteTextImport read = PaletteText.parse(
        'Ink Lab palette · DecoTime · Recommended\n'
        '03 · Soft Rose · Base\n'
        '05 · Dusty Plum · Shadow\n'
        'FB · Fresh Blue\n',
        knownCodes: <String>{'03', '05', 'FB'},
      );
      expect(read.compact, isFalse);
      expect(read.brandId, isNull);
      expect(read.codes, <String>['03', '05', 'FB']);
    });

    test('reads a plain list of codes however it is separated', () {
      const Set<String> known = <String>{'B08', 'R16', 'FB'};
      for (final String text in <String>[
        'B08, R16, FB',
        'B08 R16 FB',
        'B08;R16;FB',
        'b08\nr16\nfb',
        '- B08\n- R16\n- FB',
        '1. B08\n2. R16\n3. FB',
        '(B08) [R16] "FB".',
      ]) {
        expect(
          PaletteText.parse(
            text,
            knownCodes: known,
          ).codes.map((String c) => c.toUpperCase()),
          <String>['B08', 'R16', 'FB'],
          reason: text,
        );
      }
    });

    test('keeps a code that looks real but is unknown, to report it', () {
      final PaletteTextImport read = PaletteText.parse(
        'B08, B99, hello, my picks',
        knownCodes: <String>{'B08'},
      );
      expect(read.codes, <String>['B08', 'B99']);
    });

    test('ignores words that are neither known nor code-like', () {
      final PaletteTextImport read = PaletteText.parse(
        'Here are the markers I use for skin: please try them',
        knownCodes: <String>{'E08'},
      );
      expect(read.isEmpty, isTrue);
    });

    test('a text with no codes is empty', () {
      expect(PaletteText.parse('').isEmpty, isTrue);
      expect(PaletteText.parse('   \n\n').isEmpty, isTrue);
      expect(PaletteText.parse('no codes here').isEmpty, isTrue);
    });
  });
}
