import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/compact_chart_layout.dart';
import 'package:ink_lab/core/chart_reading/chart_page_code.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/layout_rect.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/swatch_chart_layout.dart';
import 'package:ink_lab/ui/share/chart_strip_renderer.dart';
import 'package:ink_lab/ui/share/compact_chart_renderer.dart';
import 'package:ink_lab/ui/share/image_painting.dart';
import 'package:ink_lab/ui/share/image_pdf.dart';
import 'package:ink_lab/ui/share/opaque_image_encoder.dart';
import 'package:ink_lab/ui/share/readable_chart_renderer.dart';
import 'package:ink_lab/ui/share/swatch_chart_renderer.dart';

import '../../core/chart_reading/chart_fixtures.dart';
import '../../support/l10n.dart';

Future<List<ChartMarker>> _copic() async {
  final List<dynamic> data = jsonDecode(
    await File('assets/data/copic_colors.json').readAsString(),
  ) as List<dynamic>;
  final List<MarkerColor> ordered = chartMarkers(<MarkerColor>[
    for (final Map<String, dynamic> row in data.cast<Map<String, dynamic>>())
      MarkerColor(
        brandId: MarkerBrand.copic.id,
        newCode: row['code'] as String,
        newName: row['name'] as String,
        oldCode: row['code'] as String,
        oldName: row['name'] as String,
        hex: row['hex'] as String,
        sets: const <String>[],
      ),
  ]);
  return <ChartMarker>[
    for (final MarkerColor marker in ordered)
      ChartMarker(code: marker.newCode, name: marker.newName, hex: marker.hex),
  ];
}

SwatchChartSpec _detailed(List<ChartMarker> markers, {bool colour = false}) =>
    SwatchChartSpec(
      brand: 'Copic',
      title: l10n.chartImageTitle,
      pageLabel: l10n.chartImagePage,
      markers: markers,
      showCatalogueColour: colour,
    );

CompactChartSpec _compact(CompactPaper paper, {bool spare = false}) {
  final CompactChart chart = layoutCompactChart(<MarkerColor>[
    for (final MarkerBrand brand in MarkerBrand.values.take(5))
      for (int i = 1; i < 10; i++)
        MarkerColor(
          brandId: brand.id,
          newCode: 'G123456789$i',
          oldCode: 'G123456789$i',
          newName: 'An especially long marker label $i',
          oldName: 'An especially long marker label $i',
          hex: i.isEven ? '336699' : 'D58042',
          sets: const <String>[],
        ),
  ], paper: paper);
  if (!spare) return compactChartSpec(l10n, chart, showCatalogueColour: true);

  // Keep the laid-out geometry and leave one box spare so every paper size
  // exercises the dashed path as well as the filled rounded rectangles.
  final CompactPage page = chart.pages.single;
  final CompactBlock block = page.blocks.first;
  final CompactCell last = block.cells.last;
  final CompactChart withSpare = CompactChart(
    paper: paper,
    pages: <CompactPage>[
      CompactPage(
        number: page.number,
        cellWidth: page.cellWidth,
        cellHeight: page.cellHeight,
        blocks: <CompactBlock>[
          CompactBlock(
            family: block.family,
            name: block.name,
            cells: <CompactCell>[
              ...block.cells.take(block.cells.length - 1),
              CompactCell(label: last.label, box: last.box),
            ],
          ),
          ...page.blocks.skip(1),
        ],
      ),
    ],
    brands: chart.brands,
    markerCount: chart.markerCount - 1,
    bothCodes: chart.bothCodes,
  );
  return compactChartSpec(l10n, withSpare, showCatalogueColour: true);
}

ReadableChartSpec _readable() => ReadableChartSpec(
  setName: 'Studio 40',
  title: 'Swatch chart',
  pageLabel: (int n, int total) => 'Page $n of $total',
  entries: fixtureEntries(),
  manifest: fixtureManifest,
);

Future<Uint8List> _decode(Uint8List png) async {
  final ui.Codec codec = await ui.instantiateImageCodec(png);
  try {
    final ui.Image image = (await codec.getNextFrame()).image;
    try {
      return Uint8List.sublistView((await image.toByteData())!);
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

void _comparePixels(
  Uint8List actual,
  Uint8List reference, {
  required int width,
  required int stripHeight,
  required String page,
  int channels = 4,
}) {
  expect(actual.length, reference.length ~/ 4 * channels, reason: page);
  for (int i = 0, j = 0; i < reference.length; i += 4, j += channels) {
    for (int c = 0; c < channels; c++) {
      if (actual[j + c] != reference[i + c]) {
        final int y = i ~/ 4 ~/ width;
        final int x = i ~/ 4 % width;
        final int within = y % stripHeight;
        fail(
          '$page differs first at ($x, $y), channel $c: '
          'expected ${reference[i + c]}, got ${actual[j + c]}. '
          '${math.min(within, stripHeight - within)} px from a strip boundary '
          '($stripHeight rows).',
        );
      }
    }
  }
}

List<Uint8List> _pdfRgbPages(Uint8List pdf) {
  final String document = latin1.decode(pdf);
  return <Uint8List>[
    for (final RegExpMatch stream in RegExp(
      r'/Subtype /Image[^\n]* /Length (\d+) >>\nstream\n',
    ).allMatches(document))
      Uint8List.fromList(
        zlib.decode(
          Uint8List.sublistView(
            pdf,
            stream.end,
            stream.end + int.parse(stream[1]!),
          ),
        ),
      ),
  ];
}

void _checkPageCode(Uint8List rgba, ReadableChartSpec spec, int index) {
  final List<bool> bits = <bool>[];
  for (int b = 0; b < ReadableChart.stripBits; b++) {
    final LayoutRect cell = ReadableChart.stripCellRect(b);
    final int x = (cell.left + cell.width / 2).round();
    final int y = (cell.top + cell.height / 2).round();
    bits.add(rgba[(y * 2480 + x) * 4] < 128);
  }
  expect(decodePageCode(bits), PageCode(spec.manifest.id, index));
}

Future<List<Uint8List>> _benchmarkStrips<T>({
  required String name,
  required List<T> pages,
  required int width,
  required int height,
  required int rows,
  required void Function(Canvas, T) paint,
  CompactChartSpec? compact,
}) async {
  final int startRss = ProcessInfo.currentRss;
  final Stopwatch watch = Stopwatch()..start();
  final OpaqueEncoderSession encoder = await startOpaqueEncoder();
  final List<Uint8List> output = <Uint8List>[];
  int readbacks = 0, largestReadback = 0;
  try {
    for (final T page in pages) {
      if (output.isNotEmpty) await Future<void>.delayed(Duration.zero);
      output.add(
        await renderChartStrips(
          width: width,
          height: height,
          paint: (Canvas canvas) => paint(canvas, page),
          encoder: encoder,
          format: compact == null ? OpaqueFormat.png : OpaqueFormat.pdfRgb,
          stripHeight: rows,
          readbackForTesting: (ui.Image image) {
            readbacks++;
            largestReadback = math.max(
              largestReadback,
              image.width * image.height * 4,
            );
            return image.toByteData(format: ui.ImageByteFormat.rawRgba);
          },
        ),
      );
    }
  } finally {
    await encoder.close();
  }
  watch.stop();
  final Stopwatch assembly = Stopwatch();
  int pdfBytes = 0;
  if (compact != null) {
    final ImagePdf pdf = ImagePdf(
      title: '${compact.title} · ${compact.subtitle}',
    );
    for (final Uint8List page in output) {
      pdf.addCompressedPage(
        width: compact.chart.paper.width,
        height: compact.chart.paper.height,
        columns: width,
        rows: height,
        data: page,
      );
    }
    assembly.start();
    pdfBytes = pdf.build().length;
    assembly.stop();
  }
  // ignore: avoid_print
  print(
    '$name ($rows rows): ${watch.elapsedMilliseconds} ms, '
    'start RSS=$startRss, peak RSS=${ProcessInfo.maxRss}, '
    '$readbacks readbacks, largest=$largestReadback bytes, '
    'compressed=${output.map((Uint8List page) => page.length).toList()} bytes'
    '${compact == null ? '' : ', PDF=$pdfBytes bytes, assembly=${assembly.elapsedMicroseconds} µs'}',
  );
  return output;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (String kind, int rows) in <(String, int)>[
    ('detailed', 128),
    ('detailed', 512),
    ('detailed', 256),
    ('compact', 128),
    ('compact', 512),
    ('compact', 256),
    ('readable', 128),
    ('readable', 512),
    ('copic', 128),
  ]) {
    test(
      'desktop strip benchmark $kind $rows',
      () async {
        await loadAppFonts();
        final SwatchChartSpec detailed = _detailed(
          await _copic(),
          colour: true,
        );
        final CompactChartSpec compact = _compact(CompactPaper.a3);
        final ReadableChartSpec readable = _readable();
        switch (kind) {
          case 'detailed' || 'copic':
            await _benchmarkStrips(
              name: kind,
              rows: rows,
              width: 2480,
              height: 3508,
              pages: kind == 'detailed'
                  ? <SwatchChartPage>[detailed.pages.first]
                  : detailed.pages,
              paint: (Canvas canvas, SwatchChartPage page) =>
                  paintSwatchChartPage(canvas, detailed, page),
            );
          case 'compact':
            final size = compactChartPixels(compact.chart.paper);
            await _benchmarkStrips(
              name: kind,
              rows: rows,
              width: size.width,
              height: size.height,
              pages: compact.chart.pages,
              compact: compact,
              paint: (Canvas canvas, CompactPage page) =>
                  paintCompactChartPage(canvas, compact, page),
            );
          case 'readable':
            final List<Uint8List> pages = await _benchmarkStrips(
              name: kind,
              rows: rows,
              width: 2480,
              height: 3508,
              pages: <int>[0, 1],
              paint: (Canvas canvas, int index) =>
                  paintReadableChartPage(canvas, readable, index),
            );
            for (int i = 0; i < pages.length; i++) {
              _checkPageCode(await _decode(pages[i]), readable, i);
            }
            final Stopwatch cancellation = Stopwatch()..start();
            final OpaqueEncoderSession encoder = await startOpaqueEncoder();
            addTearDown(encoder.close);
            int readbacks = 0;
            await expectLater(
              renderChartStrips(
                width: 2480,
                height: 3508,
                paint: (Canvas canvas) =>
                    paintReadableChartPage(canvas, readable, 0),
                encoder: encoder,
                format: OpaqueFormat.png,
                wanted: () => readbacks < 5,
                readbackForTesting: (ui.Image image) {
                  readbacks++;
                  return image.toByteData(format: ui.ImageByteFormat.rawRgba);
                },
              ),
              throwsA(isA<ChartExportCancelled>()),
            );
            cancellation.stop();
            expect(readbacks, 5);
            // ignore: avoid_print
            print(
              'Readable cancellation: $readbacks readbacks in '
              '${cancellation.elapsedMilliseconds} ms',
            );
        }
      },
      skip: true,
      timeout: const Timeout(Duration(seconds: 55)),
    );
  }

  for (final bool colour in <bool>[false, true]) {
    test('all ten Copic pages match the full-page reference (colour: $colour)', () async {
      await loadAppFonts();
      final SwatchChartSpec spec = _detailed(await _copic(), colour: colour);
      expect(spec.markers.length, 358);
      expect(spec.pages, hasLength(10));
      final List<Uint8List> encoded = await renderSwatchChart(spec);
      expect(encoded, hasLength(10));
      int referenceBytes = 0, outputBytes = 0;
      for (final SwatchChartPage page in spec.pages) {
        final Uint8List original = await renderPng(
          width: 2480,
          height: 3508,
          paint: (Canvas canvas) => paintSwatchChartPage(canvas, spec, page),
        );
        final Uint8List png = encoded[page.number - 1];
        _comparePixels(
          await _decode(png),
          await _decode(original),
          width: 2480,
          stripHeight: 128,
          page: 'Copic page ${page.number}',
        );
        expect(png.length, lessThanOrEqualTo(original.length * 1.25));
        referenceBytes += original.length;
        outputBytes += png.length;
      }
      // ignore: avoid_print
      print(
        'Copic colour=$colour: reference=$referenceBytes bytes, output=$outputBytes bytes',
      );
    }, timeout: const Timeout(Duration(minutes: 5)));
  }

  for (final CompactPaper paper in CompactPaper.values) {
    test(
      'compact ${paper.id} PDF RGB matches the full-page reference',
      () async {
        await loadAppFonts();
        final CompactChartSpec spec = _compact(paper, spare: true);
        expect(spec.legend.length, greaterThan(1));
        expect(spec.chart.pages.single.hasSpare, isTrue);
        final Uint8List reference = await _decode(
          await renderCompactChartPage(spec, spec.chart.pages.single),
        );
        final Uint8List rgb = _pdfRgbPages(await renderCompactChartPdf(spec))
            .single;
        _comparePixels(
          rgb,
          reference,
          width: compactChartPixels(paper).width,
          stripHeight: 128,
          page: paper.id,
          channels: 3,
        );
        final size = compactChartPixels(paper);
        for (final int rows in <int>[127, 256]) {
          final Uint8List compressed = (await renderChartPages(
            pages: spec.chart.pages,
            width: size.width,
            height: size.height,
            format: OpaqueFormat.pdfRgb,
            stripHeight: rows,
            guardRows: compactChartGuardRows(paper),
            paint: (Canvas canvas, CompactPage page) =>
                paintCompactChartPage(canvas, spec, page),
          )).single;
          _comparePixels(
            Uint8List.fromList(zlib.decode(compressed)),
            reference,
            width: size.width,
            stripHeight: rows,
            page: paper.id,
            channels: 3,
          );
        }
      },
    );
  }

  test(
    'readable first and last pages match and decode their page codes',
    () async {
      await loadAppFonts();
      final ReadableChartSpec spec = _readable();
      final List<Uint8List> pngs = await renderReadableChart(spec);
      expect(pngs, hasLength(2));
      for (int i = 0; i < pngs.length; i++) {
        final Uint8List reference = await _decode(
          await renderPng(
            width: 2480,
            height: 3508,
            paint: (Canvas canvas) => paintReadableChartPage(canvas, spec, i),
          ),
        );
        final Uint8List rgba = await _decode(pngs[i]);
        _comparePixels(
          rgba,
          reference,
          width: 2480,
          stripHeight: 128,
          page: 'Readable page ${i + 1}',
        );
        _checkPageCode(rgba, spec, i);
      }
    },
  );

  test(
    'a seam through the readable page-code cells keeps every pixel',
    () async {
      await loadAppFonts();
      final ReadableChartSpec spec = _readable();
      final int index = spec.pageCount - 1;
      final int rows = (ReadableChart.strip.top + 15).round() ~/ 13;
      expect(
        rows * 13,
        inExclusiveRange(
          ReadableChart.strip.top,
          ReadableChart.strip.top + ReadableChart.stripCell,
        ),
      );
      void paint(Canvas canvas) => paintReadableChartPage(canvas, spec, index);
      final Uint8List png = (await renderChartPages(
        pages: <int>[index],
        width: 2480,
        height: 3508,
        format: OpaqueFormat.png,
        stripHeight: rows,
        paint: (Canvas canvas, int _) => paint(canvas),
      )).single;
      final Uint8List rgba = await _decode(png);
      _comparePixels(
        rgba,
        await _decode(await renderPng(width: 2480, height: 3508, paint: paint)),
        width: 2480,
        stripHeight: rows,
        page: 'Readable page code',
      );
      _checkPageCode(rgba, spec, index);
    },
  );
}
