import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/compact_chart_layout.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/share/compact_chart_renderer.dart';
import 'package:ink_lab/ui/share/share_actions.dart';

import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';

MarkerColor _marker(
  String code, {
  String brand = 'ohuhu_oahu',
  String hex = 'FF0000',
}) => MarkerColor(
  brandId: brand,
  newCode: code,
  newName: 'Name $code',
  oldCode: code,
  oldName: 'Name $code',
  hex: hex,
  sets: const <String>[],
);

List<MarkerColor> _markers(int count, {List<MarkerBrand>? brands}) =>
    <MarkerColor>[
      for (int i = 0; i < count; i++)
        _marker(
          'B${i + 1}',
          brand:
              (brands ?? <MarkerBrand>[MarkerBrand.ohuhuOahu])[i %
                      (brands?.length ?? 1)]
                  .id,
        ),
    ];

/// RGBA of the pixel at ([x], [y]) of the PNG [bytes].
Future<List<int>> _pixel(Uint8List bytes, int x, int y) async {
  final ui.Codec codec = await ui.instantiateImageCodec(bytes);
  final ui.FrameInfo frame = await codec.getNextFrame();
  final ByteData data = (await frame.image.toByteData())!;
  final int at = (y * frame.image.width + x) * 4;
  final List<int> rgba = <int>[
    for (int i = 0; i < 4; i++) data.getUint8(at + i),
  ];
  frame.image.dispose();
  codec.dispose();
  return rgba;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadAppFonts();
  });

  Future<({String name, Uint8List bytes})> share(
    WidgetTester tester,
    CompactChart chart,
  ) async {
    final FakeShareSink sink = FakeShareSink();
    await tester.runAsync(
      () => shareCompactChart(sink, compactChartSpec(l10n, chart)),
    );
    expect(sink.shared, isEmpty);
    expect(sink.subjects.single, startsWith(l10n.chartSheetTitle));
    final file = sink.sharedFiles.single;
    expect(file.mimeType, 'application/pdf');
    return (name: file.name, bytes: file.bytes);
  }

  testWidgets('one brand on A4: a PDF of one landscape page named after it', (
    WidgetTester tester,
  ) async {
    final ({String name, Uint8List bytes}) file = await share(
      tester,
      layoutCompactChart(_markers(40)),
    );
    expect(file.name, 'ink-lab-ohuhu-sheet-a4.pdf');
    expect(pdfPages(file.bytes), <Object>[(width: 297, height: 210)]);
  });

  testWidgets('several brands on A3 are a "collection" sheet', (
    WidgetTester tester,
  ) async {
    final ({String name, Uint8List bytes}) file = await share(
      tester,
      layoutCompactChart(
        _markers(
          60,
          brands: <MarkerBrand>[MarkerBrand.ohuhuOahu, MarkerBrand.copic],
        ),
        paper: CompactPaper.a3,
      ),
    );
    expect(file.name, 'ink-lab-collection-sheet-a3.pdf');
    expect(pdfPages(file.bytes), <Object>[(width: 420, height: 297)]);
  });

  testWidgets('several sheets are pages of the same PDF', (
    WidgetTester tester,
  ) async {
    final ({String name, Uint8List bytes}) file = await share(
      tester,
      layoutCompactChart(_markers(1000)),
    );
    expect(file.name, 'ink-lab-ohuhu-sheet-a4.pdf');
    expect(pdfPages(file.bytes), hasLength(2));
  });

  testWidgets('the catalogue colour is a strip at the bottom of the cell', (
    WidgetTester tester,
  ) async {
    final CompactChart chart = layoutCompactChart(_markers(1));
    final CompactCell cell = chart.pages.single.cells.firstWhere(
      (CompactCell c) => !c.isSpare,
    );
    final double scale =
        compactChartPixels(chart.paper).width / chart.paper.width;
    final int x = ((cell.box.left + cell.box.width / 2) * scale).round();
    final int inStrip = ((cell.box.bottom - 0.9) * scale).round();
    final int middle = ((cell.box.top + cell.box.height / 2) * scale).round();
    for (final bool strip in <bool>[false, true]) {
      final Uint8List png = (await tester.runAsync(
        () => renderCompactChartPage(
          compactChartSpec(l10n, chart, showCatalogueColour: strip),
          chart.pages.single,
        ),
      ))!;
      expect(await tester.runAsync(() => _pixel(png, x, inStrip)), <int>[
        255,
        if (strip) 0 else 255,
        if (strip) 0 else 255,
        255,
      ]);
      // The rest of the box stays empty for the ink.
      expect(await tester.runAsync(() => _pixel(png, x, middle)), <int>[
        255,
        255,
        255,
        255,
      ]);
    }
  });

  group('the words of the sheet', () {
    test('one brand: named in the subtitle, no legend', () {
      final CompactChartSpec spec = compactChartSpec(
        l10n,
        layoutCompactChart(_markers(3)),
      );
      expect(spec.subtitle, '${l10n.chartSheetColours(3)} · Ohuhu');
      expect(spec.legend, isEmpty);
      expect(spec.noMarkLabel, isNull);
      expect(layoutCompactLegend(spec, left: 100, right: 287).items, isEmpty);
    });

    test('two brands: both in the subtitle', () {
      final CompactChartSpec spec = compactChartSpec(
        l10n,
        layoutCompactChart(
          _markers(
            5,
            brands: <MarkerBrand>[MarkerBrand.ohuhuOahu, MarkerBrand.arrtx],
          ),
        ),
      );
      expect(
        spec.subtitle,
        '${l10n.chartSheetColours(5)} · '
        '${l10n.chartSheetBrandPair('Ohuhu', 'Arrtx')}',
      );
      expect(spec.legend.single.label, 'Arrtx');
      expect(spec.noMarkLabel, l10n.chartSheetNoMark('Ohuhu'));
    });

    test('the legend fits the header with 2, 5 and every brand, '
        'in every language', () {
      for (final AppLocalizations language in <AppLocalizations>[
        l10n,
        ...l10nTranslated,
      ]) {
        for (final int count in <int>[2, 5, MarkerBrand.values.length]) {
          for (final CompactPaper paper in CompactPaper.values) {
            final CompactChartSpec spec = compactChartSpec(
              language,
              layoutCompactChart(
                _markers(
                  count * 3,
                  brands: MarkerBrand.values.sublist(0, count),
                ),
                paper: paper,
              ),
            );
            // The room the title and the subtitle leave on A4, at worst.
            const double left = 130;
            final double right = paper.width - CompactGeometry.margin;
            final ({double size, List<CompactLegendItem> items}) legend =
                layoutCompactLegend(spec, left: left, right: right);
            final String where = '${language.localeName} $count ${paper.id}';
            // Every mark and the brand without one.
            expect(legend.items, hasLength(count), reason: where);
            expect(legend.size, greaterThanOrEqualTo(2), reason: where);
            for (final CompactLegendItem item in legend.items) {
              expect(item.left, greaterThanOrEqualTo(left - 0.01));
              expect(item.left + item.width, lessThanOrEqualTo(right + 0.01));
              // Under the top margin, over the family names.
              expect(item.baseline, inInclusiveRange(12, 19));
            }
          }
        }
      }
    });
  });
}
