import 'dart:typed_data';

import 'package:flutter/painting.dart';

import '../../core/chart_reading/chart_manifest.dart';
import '../../core/chart_reading/chart_page_code.dart';
import '../../core/chart_reading/readable_chart_layout.dart';
import '../../core/layout_rect.dart';
import '../../core/swatch_chart_layout.dart';
import 'chart_strip_renderer.dart';
import 'image_painting.dart';
import 'opaque_image_encoder.dart';
import 'share_sink.dart';
import 'swatch_chart_renderer.dart';

/// What a readable chart says (spec §7.1): the set, the texts of its header
/// and the boxes of every page. The geometry is [ReadableChart]; the page code
/// strip of each page names [manifest] and its page.
final class ReadableChartSpec {
  const ReadableChartSpec({
    required this.setName,
    required this.title,
    required this.pageLabel,
    required this.entries,
    required this.manifest,
  });

  /// The set name, big, in the header.
  final String setName;

  /// "Swatch chart", under the name.
  final String title;

  /// "Page 2 of 3".
  final String Function(int page, int count) pageLabel;

  /// The boxes of the whole chart, in print order (see
  /// `readableChartEntries`); `manifest.pages` is the same list in pages.
  final List<ReadableChartEntry> entries;

  /// What was frozen when the chart was shared or saved.
  final ChartManifest manifest;

  int get pageCount => manifest.pageCount;

  SwatchChartSpec get _swatchSpec => SwatchChartSpec(
    brand: setName,
    title: title,
    pageLabel: pageLabel,
    markers: <ChartMarker>[
      for (final ReadableChartEntry e in entries)
        ChartMarker(code: e.code, name: e.name, hex: ''),
    ],
    layout: ReadableChart.grid,
  );
}

/// Renders every page of [spec] as an A4 portrait PNG at 300 dpi.
Future<List<Uint8List>> renderReadableChart(
  ReadableChartSpec spec, {
  bool Function()? wanted,
}) => _renderPages(spec, <int>[
  for (int page = 0; page < spec.pageCount; page++) page,
], wanted);

/// Renders page [pageIndex] (0-based) of the chart.
Future<Uint8List> renderReadableChartPage(
  ReadableChartSpec spec,
  int pageIndex,
) async => (await _renderPages(spec, <int>[pageIndex], null)).single;

Future<List<Uint8List>> _renderPages(
  ReadableChartSpec spec,
  List<int> pages,
  bool Function()? wanted,
) => renderChartPages(
  pages: pages,
  width: ReadableChart.pageWidth.round(),
  height: ReadableChart.pageHeight.round(),
  paint: (Canvas canvas, int index) =>
      paintReadableChartPage(canvas, spec, index),
  format: OpaqueFormat.png,
  wanted: wanted,
);

/// Paints page [pageIndex] (0-based) on [canvas], 2480 x 3508: the usual
/// swatch chart page, the four registration marks and the page code strip.
void paintReadableChartPage(
  Canvas canvas,
  ReadableChartSpec spec,
  int pageIndex,
) {
  final SwatchChartSpec swatch = spec._swatchSpec;
  final List<SwatchChartPage> pages = swatch.pages;
  RangeError.checkValidIndex(pageIndex, pages, 'pageIndex');
  paintSwatchChartPage(
    canvas,
    swatch,
    pages[pageIndex],
    footer: ReadableChart.footerText,
  );
  paintChartRegistration(canvas, PageCode(spec.manifest.id, pageIndex));
}

/// Draws the four registration marks and the strip of [code]: solid black,
/// square, with nothing else printed in their quiet zones.
void paintChartRegistration(Canvas canvas, PageCode code) {
  final Paint black = Paint()
    ..color = const Color(0xFF000000)
    ..isAntiAlias = false;
  for (final LayoutRect mark in ReadableChart.marks) {
    canvas.drawRect(mark.rect, black);
  }
  final List<bool> bits = encodePageCode(code);
  for (int i = 0; i < bits.length; i++) {
    if (bits[i]) canvas.drawRect(ReadableChart.stripCellRect(i).rect, black);
  }
}

/// Renders the chart and hands every page to the share sheet at once, so the
/// user can print or save the whole chart.
Future<void> shareReadableChart(
  ShareSink sink,
  ReadableChartSpec spec, {
  bool Function()? wanted,
}) async {
  final List<Uint8List> pages;
  try {
    pages = await renderReadableChart(spec, wanted: wanted);
  } on ChartExportCancelled {
    return;
  }
  final String slug = _slug(spec.setName);
  final List<ShareImage> images = <ShareImage>[
    for (int i = 0; i < pages.length; i++)
      ShareImage(
        bytes: pages[i],
        name: 'ink-lab-$slug-chart-${i + 1}-of-${pages.length}.png',
      ),
  ];
  if (wanted != null && !wanted()) return;
  await sink.shareImages(images, subject: '${spec.setName} · ${spec.title}');
}

String _slug(String text) {
  final String slug = text
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return slug.isEmpty ? 'set' : slug;
}
