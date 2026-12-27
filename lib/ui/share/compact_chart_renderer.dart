import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart';

import '../../core/compact_chart_layout.dart';
import '../../core/layout_rect.dart';
import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../theme/app_typography.dart';
import '../theme/tokens.dart';
import '../widgets/brand_label.dart';
import '../widgets/color_swatch_tile.dart' show swatchColor;
import 'chart_strip_renderer.dart';
import 'image_painting.dart';
import 'image_pdf.dart';
import 'opaque_image_encoder.dart';
import 'palette_card_renderer.dart' show shareFooterText;

/// Everything the one-sheet chart says, already localised.
final class CompactChartSpec {
  const CompactChartSpec({
    required this.chart,
    required this.title,
    required this.subtitle,
    required this.familyName,
    required this.spareNote,
    required this.pageLabel,
    required this.fileSlugSource,
    this.legend = const <({CompactMark mark, String label})>[],
    this.noMarkLabel,
    this.showCatalogueColour = false,
  });

  final CompactChart chart;

  /// "My markers", big, in the header.
  final String title;

  /// "538 colours · Ohuhu and Arrtx", beside the title.
  final String subtitle;
  final String Function(CompactFamily family) familyName;

  /// "Cells without a code are for the ones you add."
  final String spareNote;

  /// "Page 2 of 3", only printed when there are several pages.
  final String Function(int page, int count) pageLabel;

  /// What the file is named after: the brand, or "collection".
  final String fileSlugSource;

  /// The marked brands, in the order of the chart.
  final List<({CompactMark mark, String label})> legend;

  /// "no mark: Ohuhu"; `null` with a single brand (no legend).
  final String? noMarkLabel;

  /// Draws a thin strip with the catalogue colour in each cell.
  final bool showCatalogueColour;
}

/// The words of [chart] in the language of [l10n].
CompactChartSpec compactChartSpec(
  AppLocalizations l10n,
  CompactChart chart, {
  bool showCatalogueColour = false,
}) {
  final List<CompactBrand> brands = chart.brands;
  final String colours = l10n.chartSheetColours(chart.markerCount);
  final String who = switch (brands.length) {
    0 => '',
    1 => brandLabel(l10n, brands.first.brand),
    2 => l10n.chartSheetBrandPair(
      brandShortLabel(l10n, brands[0].brand),
      brandShortLabel(l10n, brands[1].brand),
    ),
    _ => l10n.collectionBrandsCount(brands.length),
  };
  return CompactChartSpec(
    chart: chart,
    title: l10n.chartSheetTitle,
    subtitle: who.isEmpty ? colours : '$colours · $who',
    familyName: l10n.compactFamilyLabel,
    spareNote: l10n.chartSheetSpare,
    pageLabel: l10n.chartImagePage,
    fileSlugSource: brands.length == 1
        ? brandLabel(l10n, brands.single.brand)
        : 'collection',
    legend: <({CompactMark mark, String label})>[
      for (final CompactBrand brand in brands)
        if (brand.mark != null)
          (mark: brand.mark!, label: brandShortLabel(l10n, brand.brand)),
    ],
    noMarkLabel: brands.length < 2
        ? null
        : l10n.chartSheetNoMark(brandShortLabel(l10n, brands.first.brand)),
    showCatalogueColour: showCatalogueColour,
  );
}

/// The image of one page: A4 landscape at 300 dpi. A3 stays at 4096 px wide
/// (about 250 dpi), a common largest texture side of phone GPUs.
({int width, int height}) compactChartPixels(CompactPaper paper) =>
    switch (paper) {
      CompactPaper.a4 => (width: 3508, height: 2480),
      CompactPaper.a3 => (width: 4096, height: 2896),
    };

// On A4, the fractional outlines need a wider guard for identical coverage
// at the seams. The full-page comparison also exercises uneven strip heights.
@visibleForTesting
int compactChartGuardRows(CompactPaper paper) =>
    paper == CompactPaper.a4 ? 12 : chartStripGuardRows;

/// Renders [spec] as one PDF, a page of the real paper size per sheet.
Future<Uint8List> renderCompactChartPdf(
  CompactChartSpec spec, {
  bool Function()? wanted,
}) async {
  final CompactPaper paper = spec.chart.paper;
  final size = compactChartPixels(paper);
  final List<Uint8List> pages = await renderChartPages(
    pages: spec.chart.pages,
    width: size.width,
    height: size.height,
    paint: (Canvas canvas, CompactPage page) =>
        paintCompactChartPage(canvas, spec, page),
    format: OpaqueFormat.pdfRgb,
    wanted: wanted,
    guardRows: compactChartGuardRows(paper),
  );
  final ImagePdf pdf = ImagePdf(title: '${spec.title} · ${spec.subtitle}');
  for (final Uint8List page in pages) {
    pdf.addCompressedPage(
      width: paper.width,
      height: paper.height,
      columns: size.width,
      rows: size.height,
      data: page,
    );
  }
  checkChartWanted(wanted);
  return pdf.build();
}

/// Full-raster reference for the compact painter in tests.
@visibleForTesting
Future<Uint8List> renderCompactChartPage(
  CompactChartSpec spec,
  CompactPage page,
) {
  final ({int width, int height}) size = compactChartPixels(spec.chart.paper);
  return renderPng(
    width: size.width,
    height: size.height,
    paint: (Canvas canvas) => paintCompactChartPage(canvas, spec, page),
  );
}

/// Paints one compact page at its paper's export resolution.
void paintCompactChartPage(
  Canvas canvas,
  CompactChartSpec spec,
  CompactPage page,
) {
  final CompactPaper paper = spec.chart.paper;
  _Painter(
    canvas,
    spec,
    compactChartPixels(paper).width / paper.width,
  ).paint(page);
}

/// One entry of the legend where it goes, in millimetres. [mark] is `null`
/// for the "no mark" text.
typedef CompactLegendItem = ({
  CompactMark? mark,
  String text,
  double left,
  double width,
  double baseline,
});

/// An entry being set in a line: [gap] is the room before it.
typedef _LegendEntry = ({
  CompactMark? mark,
  String text,
  double width,
  double gap,
});

/// The legend of the header, right aligned to [right] in as many lines as it
/// needs (the first choice is one line at 2.8 mm), with its type size.
({double size, List<CompactLegendItem> items}) layoutCompactLegend(
  CompactChartSpec spec, {
  required double left,
  required double right,
}) {
  final String? noMark = spec.noMarkLabel;
  if (noMark == null) return (size: 0, items: const <CompactLegendItem>[]);
  final double room = right - left;

  // (type size, lines) in the order of preference.
  const List<(double, int)> choices = <(double, int)>[
    (2.8, 1),
    (2.8, 2),
    (2.5, 2),
    (2.8, 3),
    (2.5, 3),
    (2.2, 3),
    (2, 3),
  ];
  for (int c = 0; c <= choices.length; c++) {
    // Past the last choice the type keeps shrinking until three lines do.
    final (double size, int maxLines) = c < choices.length
        ? choices[c]
        : (2 * room / (room + 40), 3);
    // Shapes set the brands apart; the "no mark" text follows them as words.
    final double gap = size * 1.1;
    final double wordGap = size * 0.3;
    double widthOf(CompactMark? mark, String text) =>
        _textWidth(text, _legendStyle(size * 10)) / 10 +
        (mark == null ? 0 : size * _legendMark + wordGap);
    final List<List<_LegendEntry>> lines = <List<_LegendEntry>>[
      <_LegendEntry>[],
    ];
    double used = 0;
    for (final (CompactMark? mark, String text) in <(CompactMark?, String)>[
      for (final ({CompactMark mark, String label}) e in spec.legend)
        (e.mark, e.label),
      (null, noMark),
    ]) {
      String shown = mark == null && used > 0 ? '· $text' : text;
      double width = widthOf(mark, shown);
      double before = used == 0 ? 0 : (mark == null ? wordGap : gap);
      if (used > 0 && used + before + width > room) {
        lines.add(<_LegendEntry>[]);
        used = 0;
        before = 0;
        shown = text;
        width = widthOf(mark, shown);
      }
      lines.last.add((mark: mark, text: shown, width: width, gap: before));
      used += before + width;
    }
    double lengthOf(List<_LegendEntry> line) => line.fold<double>(
      0,
      (double sum, _LegendEntry e) => sum + e.gap + e.width,
    );
    final bool fits =
        lines.length <= maxLines &&
        lines.every((List<_LegendEntry> line) => lengthOf(line) <= room);
    if (!fits && c < choices.length) continue;
    // One line sits on the title's baseline; more grow around it, clear of
    // the top margin and of the family names below.
    final List<double> baselines = switch (lines.length) {
      1 => const <double>[_titleBaseline],
      2 => const <double>[_titleBaseline, 18.8],
      _ => <double>[for (int i = 0; i < lines.length; i++) 12.2 + i * 3.4],
    };
    final List<CompactLegendItem> items = <CompactLegendItem>[];
    for (int i = 0; i < lines.length; i++) {
      double x = right - lengthOf(lines[i]);
      for (final _LegendEntry entry in lines[i]) {
        x += entry.gap;
        items.add((
          mark: entry.mark,
          text: entry.text,
          left: x,
          width: entry.width,
          baseline: baselines[i],
        ));
        x += entry.width;
      }
    }
    return (size: size, items: items);
  }
  throw StateError('unreachable');
}

/// Width of the legend's shape, per unit of type size.
const double _legendMark = 0.64;

const double _titleBaseline = 15;

/// The dark grey outline of a cell, 0.18 mm; a spare one is dashed.
const double _outline = 0.18;

/// The shape in a cell's label, in millimetres.
const double _labelMark = 1.1;

TextStyle _weight(TextStyle style, int weight) => style.copyWith(
  fontWeight: FontWeight.values[weight ~/ 100 - 1],
  fontVariations: <FontVariation>[FontVariation('wght', weight.toDouble())],
);

TextStyle _legendStyle(double size) => sizedStyle(
  _weight(AppTypography.secondary, 400),
  size,
  InkColors.light.fg2,
);

double _textWidth(String text, TextStyle style) {
  final TextPainter painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: TextScaler.noScaling,
    maxLines: 1,
  )..layout();
  final double width = painter.width;
  painter.dispose();
  return width;
}

/// Draws one page; every method takes millimetres.
class _Painter {
  _Painter(this.canvas, this.spec, this.scale);

  final Canvas canvas;
  final CompactChartSpec spec;

  /// Pixels per millimetre.
  final double scale;

  static const InkColors ink = InkColors.light;

  void paint(CompactPage page) {
    final CompactPaper paper = spec.chart.paper;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, paper.width * scale, paper.height * scale),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    _header();
    for (final CompactBlock block in page.blocks) {
      _text(
        spec.familyName(block.family),
        _weight(AppTypography.title, 700),
        3.3,
        ink.fg,
        x: block.name.left,
        baseline: block.name.top + 3,
        maxWidth: block.name.width,
      );
      for (final CompactCell cell in block.cells) {
        _cell(cell);
      }
    }
    _footer(page);
  }

  void _header() {
    const double left = CompactGeometry.margin;
    final double right = spec.chart.paper.width - CompactGeometry.margin;
    final double titleWidth = _text(
      spec.title,
      _weight(AppTypography.title, 800),
      6,
      ink.fg,
      x: left,
      baseline: _titleBaseline,
      maxWidth: (right - left) * 0.3,
    );
    final double subtitleLeft = left + titleWidth + 4.5;
    final double subtitleWidth = _text(
      spec.subtitle,
      _weight(AppTypography.secondary, 400),
      3.1,
      ink.fg2,
      x: subtitleLeft,
      baseline: _titleBaseline,
      maxWidth: (right - left) * 0.35,
    );
    final ({double size, List<CompactLegendItem> items}) legend =
        layoutCompactLegend(
          spec,
          left: subtitleLeft + subtitleWidth + 6,
          right: right,
        );
    for (final CompactLegendItem item in legend.items) {
      final CompactMark? mark = item.mark;
      double x = item.left;
      if (mark != null) {
        final double side = legend.size * _legendMark;
        _mark(mark, x + side / 2, item.baseline - side / 2, side);
        x += side + legend.size * 0.3;
      }
      _text(
        item.text,
        _weight(AppTypography.secondary, 400),
        legend.size,
        ink.fg2,
        x: x,
        baseline: item.baseline,
      );
    }
  }

  void _cell(CompactCell cell) {
    final LayoutRect box = cell.box;
    final RRect outline = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        box.left * scale,
        box.top * scale,
        box.width * scale,
        box.height * scale,
      ),
      Radius.circular(0.7 * scale),
    );
    final Paint line = Paint()
      ..color = ink.strong
      ..style = PaintingStyle.stroke
      ..strokeWidth = _outline * scale;
    final MarkerColor? marker = cell.marker;
    if (marker == null) {
      _dashed(Path()..addRRect(outline), line);
      return;
    }
    if (spec.showCatalogueColour) {
      final double height = math.max(0.8, box.height * 0.16);
      drawSwatch(
        canvas,
        Rect.fromLTWH(
          (box.left + 0.45) * scale,
          (box.bottom - 0.45 - height) * scale,
          (box.width - 0.9) * scale,
          height * scale,
        ),
        swatchColor(marker.hex),
        border: 0.1 * scale,
      );
    }
    canvas.drawRRect(outline, line);
    final double baseline = cell.label.bottom - 0.85;
    _text(
      cell.code,
      _weight(AppTypography.code, 600),
      cell.codeSize,
      ink.fg,
      x: cell.label.left + cell.label.width / 2,
      baseline: baseline,
      align: TextAlign.center,
    );
    final CompactMark? mark = cell.mark;
    if (mark != null) {
      _mark(
        mark,
        cell.label.right - 0.6,
        baseline - _labelMark / 2,
        _labelMark,
      );
    }
  }

  void _footer(CompactPage page) {
    final CompactPaper paper = spec.chart.paper;
    final double baseline = paper.height - 5;
    final double right = paper.width - CompactGeometry.margin;
    final double brandWidth = _text(
      shareFooterText,
      _weight(AppTypography.title, 700),
      3,
      ink.fg,
      x: CompactGeometry.margin,
      baseline: baseline,
    );
    double used = CompactGeometry.margin + brandWidth;
    if (spec.chart.pages.length > 1) {
      used +=
          4 +
          _text(
            spec.pageLabel(page.number, spec.chart.pages.length),
            _weight(AppTypography.secondary, 400),
            2.6,
            ink.fg2,
            x: used + 4,
            baseline: baseline,
          );
    }
    if (page.hasSpare) {
      _text(
        spec.spareNote,
        _weight(AppTypography.secondary, 400),
        2.6,
        ink.fg2,
        x: right,
        baseline: baseline,
        align: TextAlign.right,
        maxWidth: right - used - 6,
      );
    }
  }

  /// One line of [text] of [size] mm sitting on [baseline], shrunk (never cut)
  /// to [maxWidth]. [x] is its left edge, centre or right edge after [align].
  /// Returns its width.
  double _text(
    String text,
    TextStyle base,
    double size,
    Color color, {
    required double x,
    required double baseline,
    double? maxWidth,
    TextAlign align = TextAlign.left,
  }) {
    TextStyle style = sizedStyle(base, size * scale, color);
    double width = _textWidth(text, style);
    if (maxWidth != null && width > maxWidth * scale) {
      style = sizedStyle(
        base,
        size * scale * maxWidth * scale / width * 0.99,
        color,
      );
      width = _textWidth(text, style);
    }
    final TextPainter painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
      maxLines: 1,
    )..layout();
    final double ascent = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    final double height = painter.height;
    painter.dispose();
    final double left = switch (align) {
      TextAlign.center => x * scale - width / 2,
      TextAlign.right => x * scale - width,
      _ => x * scale,
    };
    drawFitted(
      canvas,
      text,
      style,
      // A hair wider than the text, so rounding never shrinks it again.
      LayoutRect(left, baseline * scale - ascent, width + 1, height),
      centerVertically: false,
    );
    return width / scale;
  }

  /// A brand shape of [side] mm centred on ([x], [y]).
  void _mark(CompactMark mark, double x, double y, double side) =>
      drawCompactMark(
        canvas,
        mark,
        Offset(x * scale, y * scale),
        side * scale,
        ink.fg,
      );

  void _dashed(Path path, Paint paint) {
    final double dash = 0.7 * scale;
    final double gap = 0.6 * scale;
    for (final metric in path.computeMetrics()) {
      for (double at = 0; at < metric.length; at += dash + gap) {
        canvas.drawPath(metric.extractPath(at, at + dash), paint);
      }
    }
  }
}

/// Draws the brand shape [mark] in a square of [side] px around [centre].
void drawCompactMark(
  Canvas canvas,
  CompactMark mark,
  Offset centre,
  double side,
  Color color,
) {
  final double r = side / 2;
  final Paint fill = Paint()..color = color;
  Paint stroke(double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = side * width;
  Path polygon(List<Offset> points) =>
      Path()
        ..addPolygon(<Offset>[for (final Offset p in points) centre + p], true);
  Path triangle(double r) =>
      polygon(<Offset>[Offset(-r, r), Offset(r, r), Offset(0, -r)]);
  Path down(double r) =>
      polygon(<Offset>[Offset(-r, -r), Offset(r, -r), Offset(0, r)]);
  Path diamond(double r) => polygon(<Offset>[
    Offset(0, -r),
    Offset(r, 0),
    Offset(0, r),
    Offset(-r, 0),
  ]);
  Path corner(double r) =>
      polygon(<Offset>[Offset(-r, -r), Offset(r, r), Offset(-r, r)]);
  Rect square(double r) => Rect.fromCircle(center: centre, radius: r);
  void line(Offset from, Offset to, double width) =>
      canvas.drawLine(centre + from, centre + to, stroke(width));

  switch (mark) {
    case CompactMark.triangle:
      canvas.drawPath(triangle(r), fill);
    case CompactMark.square:
      canvas.drawRect(square(r * 0.85), fill);
    case CompactMark.circle:
      canvas.drawCircle(centre, r * 0.95, fill);
    case CompactMark.diamond:
      canvas.drawPath(diamond(r * 1.1), fill);
    case CompactMark.triangleOutline:
      canvas.drawPath(triangle(r * 0.85), stroke(0.15));
    case CompactMark.squareOutline:
      canvas.drawRect(square(r * 0.75), stroke(0.17));
    case CompactMark.circleOutline:
      canvas.drawCircle(centre, r * 0.82, stroke(0.17));
    case CompactMark.diamondOutline:
      canvas.drawPath(diamond(r * 0.95), stroke(0.16));
    case CompactMark.plus:
      line(Offset(-r, 0), Offset(r, 0), 0.28);
      line(Offset(0, -r), Offset(0, r), 0.28);
    case CompactMark.cross:
      line(Offset(-r, -r) * 0.85, Offset(r, r) * 0.85, 0.28);
      line(Offset(-r, r) * 0.85, Offset(r, -r) * 0.85, 0.28);
    case CompactMark.triangleDown:
      canvas.drawPath(down(r), fill);
    case CompactMark.triangleDownOutline:
      canvas.drawPath(down(r * 0.85), stroke(0.15));
    case CompactMark.corner:
      canvas.drawPath(corner(r * 0.95), fill);
    case CompactMark.cornerOutline:
      canvas.drawPath(corner(r * 0.82), stroke(0.15));
    case CompactMark.bars:
      line(Offset(-r, -r * 0.5), Offset(r, -r * 0.5), 0.26);
      line(Offset(-r, r * 0.5), Offset(r, r * 0.5), 0.26);
    case CompactMark.target:
      canvas.drawCircle(centre, r * 0.9, stroke(0.13));
      canvas.drawCircle(centre, r * 0.36, fill);
    case CompactMark.asterisk:
      for (int i = 0; i < 3; i++) {
        final double a = math.pi / 2 + i * math.pi / 3;
        final Offset d = Offset(math.cos(a), math.sin(a)) * r;
        line(-d, d, 0.18);
      }
  }
}
