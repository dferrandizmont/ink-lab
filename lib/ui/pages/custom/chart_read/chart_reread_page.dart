import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../../core/chart_reading/chart_reader.dart';
import '../../../../l10n/l10n.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/ink_adaptive.dart';
import '../../../widgets/color_swatch_tile.dart';
import '../../match/color_sampling.dart';
import '../../match/photo_sampling.dart';
import '../custom_widgets.dart';
import 'chart_photo_painter.dart';
import 'chart_review.dart';
import 'chart_review_view.dart';
import 'chart_widgets.dart';

/// Reads one box again (spec §4.7 step 5, §7.7): the photo at full size, the
/// box outlined, the loupe while the finger is down. The colour is read
/// **inside the box only**, from where the finger lifts, and the row becomes
/// Ready. A tap outside the box changes nothing.
///
/// Pops `true` when the row changed.
class ChartRereadPage extends StatefulWidget {
  const ChartRereadPage({
    super.key,
    required this.review,
    required this.index,
    required this.bytes,
    required this.image,
    required this.quarterTurns,
  });

  final ChartReview review;

  /// The box, 0 to 35.
  final int index;

  /// The encoded photo, as picked (what is painted).
  final Uint8List bytes;

  /// The decoded pixels the page was read from (what is sampled).
  final SampledImage image;

  /// The turns the photo was set upright by when the corners were placed.
  final int quarterTurns;

  /// Key of the photo area.
  static const Key photoKey = Key('chart-reread-photo');

  static Future<bool?> open(
    BuildContext context, {
    required ChartReview review,
    required int index,
    required Uint8List bytes,
    required SampledImage image,
    required int quarterTurns,
  }) => pushCustomPage<bool>(
    context,
    ChartRereadPage(
      review: review,
      index: index,
      bytes: bytes,
      image: image,
      quarterTurns: quarterTurns,
    ),
  );

  @override
  State<ChartRereadPage> createState() => _ChartRereadPageState();
}

class _ChartRereadPageState extends State<ChartRereadPage> {
  Offset? _pick;
  Color? _preview;
  bool _outside = false;

  ChartReviewRow get _row => widget.review.rows[widget.index];

  /// The pixel of the decoded photo at [fraction].
  math.Point<double> _pixel(Offset fraction) => math.Point<double>(
    fraction.dx * (widget.image.width - 1),
    fraction.dy * (widget.image.height - 1),
  );

  /// Shows what a read at [fraction] would give, on the reticle.
  void _previewAt(Offset fraction) {
    final ChartReread result = widget.review.page.reread(
      widget.review.photo,
      widget.index,
      _pixel(fraction),
    );
    setState(() {
      _pick = fraction;
      switch (result) {
        case ChartRereadColour(:final String hex):
          _preview = swatchColor(hex);
          _outside = false;
        case ChartRereadOutsideBox():
          _preview = null;
      }
    });
  }

  void _commit(Offset fraction) {
    final ChartReread result = widget.review.rereadBox(
      widget.index,
      _pixel(fraction),
    );
    switch (result) {
      case ChartRereadColour():
        Navigator.of(context).pop(true);
      case ChartRereadOutsideBox():
        setState(() {
          _pick = fraction;
          _preview = null;
          _outside = true;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final ChartReviewRow row = _row;
    final bool wide = InkLayout.isSplit(MediaQuery.sizeOf(context));
    final Widget photo = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size size = constraints.biggest;
        final double aspect = widget.image.aspectRatio;
        final Rect fitted = containRect(
          size,
          widget.quarterTurns.isOdd ? 1 / aspect : aspect,
        );
        final ChartBoxOutline outline = chartBoxOutlines(
          widget.review,
          widget.quarterTurns,
          selected: widget.index,
        )[widget.index];
        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            PhotoSampleCanvas(
              key: ChartRereadPage.photoKey,
              bytes: widget.bytes,
              image: widget.image,
              quarterTurns: widget.quarterTurns,
              samplingRadiusFraction: rereadRadiusFraction,
              pick: _pick,
              sampleColor: _preview,
              onPoint: _previewAt,
              onCommit: _commit,
            ),
            // The box, over the photo and under no touch.
            IgnorePointer(
              child: CustomPaint(
                key: const ValueKey<String>('chart-reread-outline'),
                painter: _BoxOutlinePainter(
                  fitted: fitted,
                  corners: outline.corners,
                  colour: Colors.white,
                ),
              ),
            ),
          ],
        );
      },
    );
    final Widget info = Padding(
      padding: const EdgeInsets.all(InkSpacing.gutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              ChartReadSwatch(row: row),
              const SizedBox(width: InkSpacing.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      row.code,
                      style: AppTypography.code.copyWith(color: ink.fg),
                    ),
                    if (row.hex != null)
                      Text(
                        displayHex(row.hex!),
                        style: AppTypography.data.copyWith(color: ink.fg2),
                      ),
                  ],
                ),
              ),
              ChartStatusTag(row: row, width: chartStatusSlotWidth(context)),
            ],
          ),
          const SizedBox(height: InkSpacing.s12),
          // Two lines, the hint or the reason nothing changed.
          SizedBox(
            height: chartNoticeHeight(context),
            child: Text(
              _outside
                  ? l10n.chartReadTapBox(row.code)
                  : l10n.chartReadRereadHint,
              key: const ValueKey<String>('chart-reread-hint'),
              style: AppTypography.secondary.copyWith(
                color: _outside ? ink.error : ink.fg2,
              ),
            ),
          ),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(title: CustomBarTitle(row.code)),
      body: SafeArea(
        top: false,
        child: wide
            ? Row(
                children: <Widget>[
                  Expanded(child: photo),
                  SizedBox(width: InkGeometry.sidePanel, child: info),
                ],
              )
            : Column(
                children: <Widget>[
                  Expanded(child: photo),
                  info,
                ],
              ),
      ),
    );
  }
}

class _BoxOutlinePainter extends CustomPainter {
  const _BoxOutlinePainter({
    required this.fitted,
    required this.corners,
    required this.colour,
  });

  final Rect fitted;
  final List<Offset> corners;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    if (fitted.isEmpty) return;
    final Path path = Path()
      ..addPolygon(<Offset>[
        for (final Offset c in corners)
          fitted.topLeft + Offset(c.dx * fitted.width, c.dy * fitted.height),
      ], true);
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = colour
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_BoxOutlinePainter old) =>
      fitted != old.fitted || colour != old.colour || corners != old.corners;
}
