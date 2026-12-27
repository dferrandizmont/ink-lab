import 'dart:typed_data';
import 'dart:ui' show Rect;

import '../../core/palette_card_layout.dart';
import 'chart_strip_renderer.dart';
import 'compact_chart_renderer.dart';
import 'diary_entry_card_layout.dart';
import 'diary_entry_renderer.dart';
import 'palette_card_renderer.dart';
import 'share_sink.dart';
import 'swatch_chart_renderer.dart';

/// Renders [data] as a PNG and opens the share sheet with it.
Future<void> sharePaletteCard(ShareSink sink, PaletteCardData data) async {
  final Uint8List bytes = await renderPaletteCard(data);
  await sink.shareImages(<ShareImage>[
    ShareImage(bytes: bytes, name: 'ink-lab-palette.png'),
  ], subject: data.title);
}

/// Renders the diary entry [data] as a PNG and opens the share sheet with it.
Future<void> shareDiaryEntryCard(
  ShareSink sink,
  DiaryEntryCardData data,
) async {
  final Uint8List bytes = await renderDiaryEntryCard(data);
  await sink.shareImages(<ShareImage>[
    ShareImage(bytes: bytes, name: 'ink-lab-diary.png'),
  ], subject: data.title);
}

/// Renders every page of [spec] and opens the share sheet with all of them at
/// once, so the user can print or save the whole chart.
///
/// [wanted] is checked while rendering and just before sharing, so leaving
/// the screen cancels preparation and suppresses the share sheet.
/// [onReady] runs as the pages are handed to the sheet: the future itself only
/// ends when the sheet closes. [origin] is asked then for the pressed button.
Future<void> shareSwatchChart(
  ShareSink sink,
  SwatchChartSpec spec, {
  bool Function()? wanted,
  void Function()? onReady,
  Rect? Function()? origin,
}) async {
  final List<Uint8List> pages;
  try {
    pages = await renderSwatchChart(spec, wanted: wanted);
  } on ChartExportCancelled {
    return;
  }
  final String brand = _slug(spec.brand);
  final List<ShareImage> images = <ShareImage>[
    for (int i = 0; i < pages.length; i++)
      ShareImage(
        bytes: pages[i],
        name: 'ink-lab-$brand-chart-${i + 1}-of-${pages.length}.png',
      ),
  ];
  if (wanted != null && !wanted()) return;
  onReady?.call();
  await sink.shareImages(
    images,
    subject: '${spec.brand} · ${spec.title}',
    origin: origin?.call(),
  );
}

/// Renders the one-sheet chart as a PDF of the chosen paper and opens the
/// share sheet with it, to print or save.
/// [wanted], [onReady] and [origin] as in [shareSwatchChart].
Future<void> shareCompactChart(
  ShareSink sink,
  CompactChartSpec spec, {
  bool Function()? wanted,
  void Function()? onReady,
  Rect? Function()? origin,
}) async {
  final Uint8List pdf;
  try {
    pdf = await renderCompactChartPdf(spec, wanted: wanted);
  } on ChartExportCancelled {
    return;
  }
  if (wanted != null && !wanted()) return;
  onReady?.call();
  await sink.shareFile(
    pdf,
    name:
        'ink-lab-${_slug(spec.fileSlugSource)}'
        '-sheet-${spec.chart.paper.id}.pdf',
    mimeType: 'application/pdf',
    subject: '${spec.title} · ${spec.subtitle}',
    origin: origin?.call(),
  );
}

String _slug(String text) {
  final String slug = text
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return slug.isEmpty ? 'markers' : slug;
}
