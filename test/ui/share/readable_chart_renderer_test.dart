import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/chart_manifest.dart';
import 'package:ink_lab/core/chart_reading/chart_reader.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/layout_rect.dart';
import 'package:ink_lab/core/line_art/page_warp.dart';
import 'package:ink_lab/ui/share/readable_chart_renderer.dart';

import '../../core/chart_reading/chart_fixtures.dart';
import '../../core/chart_reading/synthetic_chart.dart' show screenOrder;
import '../../support/chart_photo.dart';
import '../../support/fake_share_sink.dart';

// The readable chart as the app prints it, read back from a photo of it
// (spec §11, "Renderer → reader round trip with the real renderer output").

ReadableChartSpec _spec(ChartManifest manifest) => ReadableChartSpec(
  setName: 'Studio 40',
  title: 'Swatch chart',
  pageLabel: (int page, int count) => 'Page $page of $count',
  entries: fixtureEntries(),
  manifest: manifest,
);

void main() {
  testWidgets('the rendered pages are A4 at 300 dpi', (tester) async {
    final List<Uint8List> pages = (await tester.runAsync(
      () => renderReadableChart(_spec(fixtureManifest)),
    ))!;
    expect(pages, hasLength(2));
    for (final Uint8List page in pages) {
      expect(pngSize(page), (width: 2480, height: 3508));
    }
  });

  testWidgets('paints four solid marks, the strip and nothing in the quiet '
      'zones or on reserved paper', (tester) async {
    final PagePixels page = (await tester.runAsync(() async {
      return decodeToPixels(
        await renderReadableChartPage(_spec(fixtureManifest), 0),
      );
    }))!;
    bool dark(double x, double y) {
      final int i = (y.round() * page.width + x.round()) * 4;
      return page.rgba[i] < 60 &&
          page.rgba[i + 1] < 60 &&
          page.rgba[i + 2] < 60;
    }

    for (final LayoutRect mark in ReadableChart.marks) {
      expect(dark(mark.left + 4, mark.top + 4), isTrue);
      expect(dark(mark.right - 4, mark.bottom - 4), isTrue);
      expect(
        dark(mark.left + mark.width / 2, mark.top + mark.height / 2),
        isTrue,
      );
    }
    // Reserved paper is white: row gaps, column gaps, the band under the
    // strip, and the quiet zone of every mark.
    for (final LayoutRect paper in ReadableChart.reservedPaper) {
      for (final double fx in <double>[0.1, 0.5, 0.9]) {
        for (final double fy in <double>[0.2, 0.5, 0.8]) {
          expect(
            dark(paper.left + fx * paper.width, paper.top + fy * paper.height),
            isFalse,
            reason: '$paper at $fx,$fy',
          );
        }
      }
    }
    for (final LayoutRect zone in ReadableChart.markQuietZones) {
      expect(dark(zone.left + 2, zone.top + 2), isFalse);
      expect(dark(zone.right - 2, zone.bottom - 2), isFalse);
    }
    // The strip has dark cells: the sync bits `1 0` are in cells 0 and 1.
    final LayoutRect first = ReadableChart.stripCellRect(0);
    final LayoutRect second = ReadableChart.stripCellRect(1);
    expect(dark(first.left + 12, first.top + 12), isTrue);
    expect(dark(second.left + 12, second.top + 12), isFalse);
  });

  testWidgets('a painted page photographed at an angle reads back to the '
      'markers it was printed for', (tester) async {
    final List<String> palette = fixturePalette;
    final ChartPhoto shot = (await tester.runAsync(() async {
      final PagePixels page = await decodeToPixels(
        await renderReadableChartPage(_spec(fixtureManifest), 0),
      );
      return photographChart(
        paintChartBoxes(page, <int, String>{
          for (int i = 0; i < 36; i++) i: palette[i],
        }),
        degrees: 8,
        tilt: 0.04,
        cast: const <double>[1.04, 1, 0.94],
        vignetting: 0.2,
        shadow: 0.12,
        noise: 1.5,
      );
    }))!;
    final ChartPageOutcome outcome = readChartPage(
      photo: shot.photo,
      corners: screenOrder(shot.marks),
      setId: fixtureSetId,
      catalog: fixtureCatalog(),
      manifests: <ChartManifest>[fixtureManifest],
    );
    expect(outcome, isA<ChartPageRead>());
    final ChartPageRead read = outcome as ChartPageRead;
    expect(read.pageIndex, 0);
    expect(read.manifest.id, fixtureManifest.id);
    int ready = 0;
    for (final ChartBoxReading box in read.boxes) {
      expect(box.ref.code, 'C${box.index + 1}');
      expect(box.marker?.code, box.ref.code);
      if (box.status == ChartBoxStatus.ready) ready++;
      expect(box.hex, isNotNull);
      expect(
        deltaEHex(box.hex!, palette[box.index]),
        lessThan(6),
        reason: 'box ${box.index}: ${box.hex} vs ${palette[box.index]}',
      );
    }
    expect(ready, greaterThanOrEqualTo(30));
  });

  testWidgets('sharing the chart gives the pages their names and subject', (
    tester,
  ) async {
    final FakeShareSink sink = FakeShareSink();
    await tester.runAsync(
      () => shareReadableChart(sink, _spec(fixtureManifest)),
    );
    expect(sink.shared.single.map((i) => i.name).toList(), <String>[
      'ink-lab-studio-40-chart-1-of-2.png',
      'ink-lab-studio-40-chart-2-of-2.png',
    ]);
    expect(sink.subjects.single, 'Studio 40 · Swatch chart');
  });
}
