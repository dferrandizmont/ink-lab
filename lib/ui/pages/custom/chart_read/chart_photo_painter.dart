import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../../core/chart_reading/readable_chart_layout.dart';
import '../../../../core/layout_rect.dart';
import '../../../../core/line_art/page_warp.dart';
import '../../match/color_sampling.dart' show containRect;
import 'chart_review.dart';

/// The outline of one box over the photo, in fractions of the photo as it is
/// shown (turned).
@immutable
final class ChartBoxOutline {
  const ChartBoxOutline({
    required this.corners,
    required this.ticked,
    required this.needsCheck,
    this.selected = false,
  });

  /// Top left, top right, bottom right and bottom left, 0 to 1.
  final List<Offset> corners;
  final bool ticked, needsCheck, selected;
}

/// The outlines of [rows] over the photo, turned by [quarterTurns].
List<ChartBoxOutline> chartBoxOutlines(
  ChartReview review,
  int quarterTurns, {
  int? selected,
  bool zoneOnly = false,
}) {
  final PagePixels photo = review.photo;
  Offset at(double x, double y) {
    final math.Point<double> p = review.page.mapping.chartToPhoto(x, y);
    final math.Point<double> t = sourceToTurned(
      p,
      quarterTurns,
      photo.width,
      photo.height,
    );
    return Offset(t.x, t.y);
  }

  return <ChartBoxOutline>[
    for (final ChartReviewRow row in review.rows)
      () {
        final LayoutRect box = ReadableChart.slots[row.index].box;
        final LayoutRect r = zoneOnly ? ReadableChart.sampleZone(box) : box;
        return ChartBoxOutline(
          corners: <Offset>[
            at(r.left, r.top),
            at(r.right, r.top),
            at(r.right, r.bottom),
            at(r.left, r.bottom),
          ],
          ticked: row.ticked,
          needsCheck: row.needsCheck,
          selected: row.index == selected,
        );
      }(),
  ];
}

/// Paints the photo turned by [quarterTurns], dimmed, with the boxes of the
/// page outlined: solid when the box is ticked, thin when it is not, heavy
/// with a halo for the selected one.
class ChartPhotoPainter extends CustomPainter {
  const ChartPhotoPainter({
    required this.photo,
    required this.quarterTurns,
    required this.outlines,
    required this.line,
    required this.accent,
    this.dim = 0.5,
  });

  final ui.Image photo;
  final int quarterTurns;
  final List<ChartBoxOutline> outlines;

  /// Colour of the outlines (they sit over a dimmed photo).
  final Color line;

  /// Colour of the selected box.
  final Color accent;

  /// How much black goes over the photo, 0 to 1.
  final double dim;

  /// The rectangle the photo takes inside [size].
  static Rect fittedRect(Size size, ui.Image photo, int quarterTurns) {
    final double aspect = photo.width / photo.height;
    return containRect(size, quarterTurns.isOdd ? 1 / aspect : aspect);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final Rect fitted = fittedRect(size, photo, quarterTurns);
    if (fitted.isEmpty) return;
    canvas.save();
    canvas.clipRect(fitted);
    canvas.translate(fitted.center.dx, fitted.center.dy);
    canvas.rotate(quarterTurns * math.pi / 2);
    final double w = quarterTurns.isOdd ? fitted.height : fitted.width;
    final double h = quarterTurns.isOdd ? fitted.width : fitted.height;
    canvas.drawImageRect(
      photo,
      Rect.fromLTWH(0, 0, photo.width.toDouble(), photo.height.toDouble()),
      Rect.fromCenter(center: Offset.zero, width: w, height: h),
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
    canvas.drawRect(
      fitted,
      Paint()..color = Colors.black.withValues(alpha: dim),
    );
    Offset map(Offset f) =>
        fitted.topLeft + Offset(f.dx * fitted.width, f.dy * fitted.height);
    for (final ChartBoxOutline o in outlines) {
      final Path path = Path()
        ..addPolygon(<Offset>[for (final Offset c in o.corners) map(c)], true);
      if (o.selected) {
        canvas.drawPath(
          path,
          Paint()
            ..color = Colors.black.withValues(alpha: 0.6)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5
            ..strokeJoin = StrokeJoin.round,
        );
        canvas.drawPath(
          path,
          Paint()
            ..color = accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..strokeJoin = StrokeJoin.round,
        );
      } else {
        canvas.drawPath(
          path,
          Paint()
            ..color = line.withValues(alpha: o.ticked ? 0.95 : 0.55)
            ..style = PaintingStyle.stroke
            ..strokeWidth = o.ticked ? 1.6 : 1
            ..strokeJoin = StrokeJoin.round,
        );
      }
    }
  }

  @override
  bool shouldRepaint(ChartPhotoPainter old) =>
      photo != old.photo ||
      quarterTurns != old.quarterTurns ||
      outlines != old.outlines ||
      line != old.line ||
      accent != old.accent ||
      dim != old.dim;
}
