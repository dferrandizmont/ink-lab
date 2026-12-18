import 'package:flutter/material.dart';

import '../../../../core/chart_reading/chart_manifest.dart';
import '../../../../core/chart_reading/readable_chart_layout.dart';
import '../../../../l10n/l10n.dart';
import '../../../share/readable_chart_renderer.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/tokens.dart';
import '../../page_try/page_try_metrics.dart';

// Pieces shared by the screens that print and read a chart (spec §4.7).

/// The height of [lines] lines of `secondary`, at the text size in force: a
/// notice slot that is never smaller or larger than what it may hold.
double chartNoticeHeight(BuildContext context, {int lines = 2}) =>
    pageTryLinesHeight(context, AppTypography.secondary, lines: lines);

/// Lines the longest of [texts] takes in [width], at least [atLeast] and at
/// most [atMost]: the size of a notice slot that holds any of them.
int chartNoticeLines(
  BuildContext context,
  Iterable<String> texts,
  double width, {
  int atLeast = 2,
  int atMost = 4,
}) {
  int lines = atLeast;
  for (final String text in texts) {
    final int count = pageTryLineCount(
      context,
      text,
      AppTypography.secondary,
      width,
    );
    if (count > lines) lines = count;
  }
  return lines > atMost ? atMost : lines;
}

/// The preview of a printed page: its width, and the height that keeps the
/// proportion of the paper.
const double chartPreviewWidth = 104;
double get chartPreviewHeight =>
    chartPreviewWidth * ReadableChart.pageHeight / ReadableChart.pageWidth;

/// A numbered line of instructions: a mono number in a hairline circle, the
/// text beside it.
class ChartStepLine extends StatelessWidget {
  const ChartStepLine({super.key, required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return Semantics(
      container: true,
      label: '$number. $text',
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: ink.strong),
            ),
            child: Text(
              '$number',
              style: AppTypography.data.copyWith(color: ink.fg),
            ),
          ),
          const SizedBox(width: InkSpacing.s12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                text,
                style: AppTypography.secondary.copyWith(color: ink.fg),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Page 1 of the chart as it will print, small: the four registration marks,
/// the page code, the boxes. The same painter that makes the images, scaled
/// to fit, so what is seen is what is printed.
class ChartPagePreview extends StatelessWidget {
  const ChartPagePreview({
    super.key,
    required this.spec,
    this.pageIndex = 0,
    this.width = chartPreviewWidth,
  });

  final ReadableChartSpec spec;
  final int pageIndex;
  final double width;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final double height =
        width * ReadableChart.pageHeight / ReadableChart.pageWidth;
    return Semantics(
      image: true,
      label: context.l10n.chartReadPreviewSemantics(spec.setName),
      excludeSemantics: true,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(InkRadii.sm),
          border: Border.all(color: ink.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _PreviewPainter(spec, pageIndex),
            size: Size(width, height),
          ),
        ),
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter(this.spec, this.pageIndex);

  final ReadableChartSpec spec;
  final int pageIndex;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / ReadableChart.pageWidth);
    paintReadableChartPage(canvas, spec, pageIndex);
  }

  @override
  bool shouldRepaint(_PreviewPainter old) =>
      old.spec != spec || old.pageIndex != pageIndex;
}

/// A manifest id for a preview: never stored, never read back.
const String chartPreviewManifestId = '000000000000';

/// The manifest that stands for the chart in a preview.
ChartManifest previewManifest(
  String setId,
  ChartPrintMode mode,
  List<ReadableChartEntry> entries,
) => ChartManifest.print(
  id: chartPreviewManifestId,
  setId: setId,
  createdAtEpochMs: 0,
  mode: mode,
  entries: entries,
);
