import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/blending_chain.dart' show isColourlessBlender;
import 'package:ink_lab/core/compact_chart_layout.dart';
import 'package:ink_lab/core/layout_rect.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';

MarkerColor _marker(
  String code, {
  String brand = 'ohuhu_oahu',
  String hex = '37BFBF',
  String? oldCode,
  String name = 'Ink',
}) => MarkerColor(
  brandId: brand,
  newCode: code,
  newName: name,
  oldCode: oldCode ?? code,
  oldName: name,
  hex: hex,
  sets: const <String>[],
);

/// [count] markers with colours all over the place, the same every run.
List<MarkerColor> _collection(int count, {int seed = 7}) {
  final math.Random random = math.Random(seed);
  return <MarkerColor>[
    for (int i = 0; i < count; i++)
      _marker(
        'C${i + 1}',
        brand: i % 3 == 2 ? 'copic' : 'ohuhu_oahu',
        hex: random.nextInt(0x1000000).toRadixString(16).padLeft(6, '0'),
      ),
  ];
}

/// The cell with its label.
LayoutRect _area(CompactCell cell) => LayoutRect(
  cell.label.left,
  cell.label.top,
  cell.label.width,
  cell.box.bottom - cell.label.top,
);

/// Every marker once, everything inside the margins, nothing on top of
/// anything else, no cell under the minimum or over the caps.
void _expectSound(CompactChart chart, List<MarkerColor> markers) {
  final CompactPaper paper = chart.paper;
  final LayoutRect grid = LayoutRect(
    CompactGeometry.margin - 1e-6,
    CompactGeometry.gridTop - 1e-6,
    paper.width - 2 * CompactGeometry.margin + 2e-6,
    paper.height - CompactGeometry.margin - CompactGeometry.gridTop + 2e-6,
  );
  final List<String> placed = <String>[
    for (final CompactPage page in chart.pages)
      for (final CompactCell cell in page.cells)
        if (!cell.isSpare) cell.marker!.colorId,
  ];
  expect(placed, hasLength(markers.length));
  expect(placed.toSet(), markers.map((MarkerColor c) => c.colorId).toSet());
  expect(chart.markerCount, markers.length);

  for (final CompactPage page in chart.pages) {
    expect(
      page.cellWidth,
      greaterThanOrEqualTo(CompactGeometry.minCellWidth - 1e-6),
    );
    expect(
      page.cellHeight,
      greaterThanOrEqualTo(CompactGeometry.minCellHeight - 1e-6),
    );
    expect(
      page.cellWidth,
      lessThanOrEqualTo(CompactGeometry.maxCellWidth * paper.capScale + 1e-6),
    );
    expect(
      page.cellHeight,
      lessThanOrEqualTo(CompactGeometry.maxCellHeight * paper.capScale + 1e-6),
    );
    final List<LayoutRect> areas = <LayoutRect>[
      for (final CompactCell cell in page.cells) _area(cell),
      for (final CompactBlock block in page.blocks)
        LayoutRect(
          block.name.left,
          block.name.top,
          // A name may run into the gap after its block, not into cells.
          block.name.width,
          block.name.height - 1e-6,
        ),
    ];
    for (final LayoutRect area in areas) {
      expect(grid.contains(area), isTrue, reason: '$area outside $grid');
    }
    for (int i = 0; i < areas.length; i++) {
      for (int j = i + 1; j < areas.length; j++) {
        if (areas[i].overlaps(areas[j])) {
          fail('page ${page.number}: ${areas[i]} overlaps ${areas[j]}');
        }
      }
    }
  }
}

String _describe(CompactChart chart) => chart.pages
    .map(
      (CompactPage p) =>
          '${p.cellWidth.toStringAsFixed(1)}x${p.cellHeight.toStringAsFixed(1)}',
    )
    .join(' ');

/// Where everything of [chart] is, as text.
String _print(CompactChart chart) => <String>[
  for (final CompactPage page in chart.pages)
    for (final CompactBlock block in page.blocks) ...<String>[
      '${page.number} ${block.family.name} ${block.name}',
      for (final CompactCell cell in block.cells)
        '${cell.marker?.colorId} ${cell.code} ${cell.codeSize} ${cell.box}',
    ],
].join('\n');

void main() {
  group('sheets', () {
    for (final int count in <int>[1, 40, 120, 538, 1000, 3000]) {
      for (final CompactPaper paper in CompactPaper.values) {
        test('$count markers on ${paper.id}', () {
          final List<MarkerColor> markers = _collection(count);
          final CompactChart chart = layoutCompactChart(markers, paper: paper);
          _expectSound(chart, markers);
          // ignore: avoid_print
          print(
            '$count on ${paper.id}: ${chart.pages.length} pages, '
            '${_describe(chart)}',
          );
          if (count <= 538) expect(chart.pages, hasLength(1));
          if (count == 3000) expect(chart.pages.length, greaterThan(1));
        });
      }
    }

    test('A3 is laid out for itself: bigger cells, never more pages', () {
      for (final int count in <int>[40, 538, 3000]) {
        final CompactChart a4 = layoutCompactChart(_collection(count));
        final CompactChart a3 = layoutCompactChart(
          _collection(count),
          paper: CompactPaper.a3,
        );
        expect(a3.pages.length, lessThanOrEqualTo(a4.pages.length));
        expect(a3.pages.first.cellWidth, greaterThan(0));
        if (count <= 538) {
          expect(
            a3.pages.first.cellHeight,
            greaterThan(a4.pages.first.cellHeight),
          );
        }
      }
    });

    test('no markers, no pages', () {
      final CompactChart chart = layoutCompactChart(const <MarkerColor>[]);
      expect(chart.pages, isEmpty);
      expect(chart.brands, isEmpty);
      expect(chart.markerCount, 0);
    });

    test('a family bigger than a page is split, in order', () {
      // One family only: greys from light to dark.
      final List<MarkerColor> greys = <MarkerColor>[
        for (int i = 0; i < 1700; i++)
          _marker(
            'G${i + 1}',
            hex: ((i * 255) ~/ 1700).toRadixString(16).padLeft(2, '0') * 3,
          ),
      ];
      final CompactChart chart = layoutCompactChart(greys);
      _expectSound(chart, greys);
      expect(chart.pages.length, greaterThan(1));
      for (final CompactPage page in chart.pages) {
        expect(page.blocks.single.family, CompactFamily.greys);
      }
    });

    test('a family that fits on a page is not split between two', () {
      final CompactChart chart = layoutCompactChart(_collection(3000));
      final Map<CompactFamily, Set<int>> pagesOf = <CompactFamily, Set<int>>{};
      for (final CompactPage page in chart.pages) {
        for (final CompactBlock block in page.blocks) {
          (pagesOf[block.family] ??= <int>{}).add(page.number);
        }
      }
      for (final MapEntry<CompactFamily, Set<int>> e in pagesOf.entries) {
        if (e.value.length == 1) continue;
        final List<MarkerColor> alone = <MarkerColor>[
          for (final MarkerColor c in _collection(3000))
            if (compactFamily(c.hex) == e.key) c,
        ];
        expect(
          layoutCompactChart(alone).pages.length,
          greaterThan(1),
          reason: '${e.key} fits on a page but was split',
        );
      }
    });

    test('rows run light to dark and hues run inside a row', () {
      final CompactChart chart = layoutCompactChart(<MarkerColor>[
        _marker('dark', hex: '004080'),
        _marker('light', hex: 'CfE4F5'),
      ]);
      final List<String> codes = <String>[
        for (final CompactCell c in chart.pages.single.cells)
          if (!c.isSpare) c.code,
      ];
      expect(codes, <String>['light', 'dark']);
    });

    test('the order of the input does not matter', () {
      final List<MarkerColor> markers = _collection(700);
      final List<MarkerColor> shuffled = markers.toList()
        ..shuffle(math.Random(3));
      expect(
        _print(layoutCompactChart(shuffled)),
        _print(layoutCompactChart(markers)),
      );
    });

    test('1000 markers are laid out quickly', () {
      final List<MarkerColor> markers = _collection(1000);
      // Warm up, then measure.
      layoutCompactChart(markers);
      final Stopwatch watch = Stopwatch()..start();
      for (int i = 0; i < 10; i++) {
        layoutCompactChart(markers);
      }
      watch.stop();
      final double each = watch.elapsedMicroseconds / 10000;
      // ignore: avoid_print
      print('layout of 1000 markers: ${each.toStringAsFixed(1)} ms');
      expect(each, lessThan(500));
    });

    test('the whole catalogues of the app make sound sheets', () async {
      final MarkerRepository repository = MarkerRepository(
        loadAsset: (String path) => File(path).readAsStringSync(),
      );
      final List<MarkerColor> all = <MarkerColor>[
        for (final MarkerBrand brand in MarkerBrand.bundled)
          ...await repository.loadColors(brand),
      ];
      // One marker per id: a catalogue never repeats one.
      final Map<String, MarkerColor> byId = <String, MarkerColor>{
        for (final MarkerColor c in all) c.colorId: c,
      };
      final CompactChart chart = layoutCompactChart(byId.values);
      final List<String> placed = <String>[
        for (final CompactPage p in chart.pages)
          for (final CompactCell c in p.cells)
            if (!c.isSpare) c.marker!.colorId,
      ]..sort();
      final List<String> expected = <String>[
        for (final MarkerColor c in byId.values)
          if (!isColourlessBlender(c)) c.colorId,
      ]..sort();
      expect(placed, expected);
    });
  });

  group('families', () {
    const Map<String, CompactFamily> known = <String, CompactFamily>{
      'fcdfe5': CompactFamily.pinks, // Ballet Pink
      'a4000b': CompactFamily.reds,
      'ff8c28': CompactFamily.oranges,
      'fae0d7': CompactFamily.oranges, // Cameo Rose
      '996660': CompactFamily.browns,
      'd7bb9f': CompactFamily.browns, // Sand
      'f7e5d3': CompactFamily.browns, // Sandy Beige
      'eee1cd': CompactFamily.browns, // a warm, pale "grey"
      'ebd383': CompactFamily.yellows,
      'fbf1d9': CompactFamily.yellows, // Eggnog Yellow
      '13904e': CompactFamily.greens,
      '37bfbf': CompactFamily.turquoises,
      '2a6fb8': CompactFamily.blues,
      'a669b8': CompactFamily.violets,
      'eae8e1': CompactFamily.greys, // Pearl
      '000000': CompactFamily.greys,
      'ffffff': CompactFamily.greys,
    };
    for (final MapEntry<String, CompactFamily> e in known.entries) {
      test('${e.key} is ${e.value.name}', () {
        expect(compactFamily(e.key), e.value);
      });
    }

    test('a hex that cannot be read is a grey, and still gets a cell', () {
      for (final String bad in <String>['', 'zzz', '12345', '#GG0000']) {
        expect(compactFamily(bad), CompactFamily.greys);
      }
      final List<MarkerColor> markers = <MarkerColor>[
        _marker('A', hex: 'not a colour'),
        _marker('B'),
      ];
      _expectSound(layoutCompactChart(markers), markers);
    });
  });

  group('content', () {
    test('the colourless blender is left out', () {
      final CompactChart chart = layoutCompactChart(<MarkerColor>[
        _marker('0', hex: 'ffffff'),
        _marker('0.5', name: 'Colourless blender', brand: 'decotime'),
        _marker('B1'),
      ]);
      expect(chart.markerCount, 1);
      expect(chart.brands.single.brand, MarkerBrand.ohuhuOahu);
    });

    List<CompactCell> cellsOf(CompactChart chart) => <CompactCell>[
      for (final CompactPage p in chart.pages)
        for (final CompactCell c in p.cells)
          if (!c.isSpare) c,
    ];

    test('new and old codes follow the chosen mode', () {
      final List<MarkerColor> markers = <MarkerColor>[
        _marker('B1', oldCode: 'Y1'),
        _marker('B2', oldCode: 'Y2'),
      ];
      String codes(NameDisplayMode mode) =>
          cellsOf(layoutCompactChart(markers, nameDisplay: mode))
              .map((CompactCell c) => c.code)
              .join(',');
      expect(codes(NameDisplayMode.newOnly), 'B1,B2');
      expect(codes(NameDisplayMode.oldOnly), 'Y1,Y2');
      expect(codes(NameDisplayMode.both), 'B1/Y1,B2/Y2');
    });

    test('both codes only when every one stays readable', () {
      final List<MarkerColor> long = <MarkerColor>[
        for (final MarkerColor c in _collection(400))
          c.copyWith(oldCode: 'OLD${c.newCode}'),
      ];
      final CompactChart chart = layoutCompactChart(
        long,
        nameDisplay: NameDisplayMode.both,
      );
      expect(chart.bothCodes, isFalse);
      expect(
        cellsOf(chart).every((CompactCell c) => c.code == c.marker!.newCode),
        isTrue,
      );

      final CompactChart few = layoutCompactChart(
        long.take(20),
        nameDisplay: NameDisplayMode.both,
      );
      expect(few.bothCodes, isTrue);
      for (final CompactCell c in cellsOf(few)) {
        expect(c.codeSize, greaterThanOrEqualTo(2));
      }
    });

    test('double codes share the size of the longest one', () {
      final CompactChart chart = layoutCompactChart(<MarkerColor>[
        _marker('B1', oldCode: 'Y1'),
        for (final MarkerColor c in _collection(119))
          c.copyWith(oldCode: 'BGY${c.newCode}'),
      ], nameDisplay: NameDisplayMode.both);
      expect(chart.bothCodes, isTrue);
      expect(
        cellsOf(chart).map((CompactCell c) => c.codeSize).toSet(),
        hasLength(1),
      );
    });

    test('double codes share one size across pages', () {
      final CompactChart chart = layoutCompactChart(<MarkerColor>[
        for (int i = 0; i < 900; i++)
          _marker(
            i.toRadixString(36).padLeft(2, '0'),
            oldCode: 'X',
            hex: '2a6fb8',
          ),
      ], nameDisplay: NameDisplayMode.both);
      expect(chart.pages.length, greaterThan(1));
      expect(chart.bothCodes, isTrue);
      expect(
        cellsOf(chart).map((CompactCell c) => c.codeSize).toSet(),
        hasLength(1),
      );
    });

    test('markers that differ only in the old code keep one order', () {
      final List<MarkerColor> twins = <MarkerColor>[
        _marker('B1', oldCode: 'Y1'),
        _marker('B1', oldCode: 'Y2'),
      ];
      List<String> codes(Iterable<MarkerColor> m) => <String>[
        for (final CompactCell c in cellsOf(
          layoutCompactChart(m, nameDisplay: NameDisplayMode.oldOnly),
        ))
          c.code,
      ];
      expect(codes(twins.reversed), codes(twins));
    });

    test('Roman numerals the code font lacks are printed as letters', () {
      final CompactChart chart = layoutCompactChart(<MarkerColor>[
        _marker('CG18', oldCode: 'CG\u216104'),
      ], nameDisplay: NameDisplayMode.oldOnly);
      expect(cellsOf(chart).single.code, 'CGII04');
    });

    test('one type size, and a long code shrinks alone', () {
      final CompactChart chart = layoutCompactChart(<MarkerColor>[
        for (final MarkerColor c in _collection(500)) c,
        _marker('A very long custom code', brand: 'custom'),
      ]);
      final List<CompactCell> cells = cellsOf(chart);
      final double size = cells
          .map((CompactCell c) => c.codeSize)
          .reduce(math.max);
      expect(
        cells.where((CompactCell c) => c.codeSize == size).length,
        greaterThan(cells.length ~/ 2),
      );
      final CompactCell long = cells.singleWhere(
        (CompactCell c) => c.marker!.brandId == 'custom',
      );
      expect(long.codeSize, lessThan(size));
      expect(
        long.code.length * CompactGeometry.charAdvance * long.codeSize,
        lessThanOrEqualTo(long.label.width),
      );
    });

    test('the most numerous brand has no mark, every other its own', () {
      final List<MarkerColor> markers = <MarkerColor>[
        for (final MarkerBrand brand in MarkerBrand.values)
          _marker('A', brand: brand.id),
        _marker('B', brand: MarkerBrand.copic.id),
      ];
      final CompactChart chart = layoutCompactChart(markers);
      expect(chart.brands, hasLength(MarkerBrand.values.length));
      expect(chart.brands.first.brand, MarkerBrand.copic);
      expect(chart.brands.first.mark, isNull);
      final List<CompactMark?> marks = <CompactMark?>[
        for (final CompactBrand b in chart.brands.skip(1)) b.mark,
      ];
      expect(marks, everyElement(isNotNull));
      expect(marks.toSet(), hasLength(marks.length));
      for (final CompactCell cell in cellsOf(chart)) {
        expect(cell.mark == null, cell.marker!.brandId == 'copic');
      }
    });

    test('a single brand has no marks', () {
      final CompactChart chart = layoutCompactChart(<MarkerColor>[
        _marker('A'),
        _marker('B'),
      ]);
      expect(cellsOf(chart).every((CompactCell c) => c.mark == null), isTrue);
    });
  });
}
