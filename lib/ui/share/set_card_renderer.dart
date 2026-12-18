import 'dart:typed_data';

import 'package:flutter/painting.dart';

import '../../core/layout_rect.dart';
import '../../core/set_sharing/qr_image.dart';
import '../theme/app_typography.dart';
import '../theme/tokens.dart';
import '../widgets/color_swatch_tile.dart' show swatchColor;
import 'image_painting.dart';

/// A set card is 1080 × 1350 px (4:5: no cropping on Instagram's feed,
/// Reddit or Discord). Spec §8.5.
const int setCardWidth = 1080;
const int setCardHeight = 1350;

/// The square under the header that holds the QR code and its quiet zone.
const int setCardQrBlock = 1015;

/// The header above the QR block: name, count, colours, how to import.
const int setCardHeader = setCardHeight - setCardQrBlock;

/// At most this many colours in the card's strip.
const int setCardStripColours = 40;

/// Whole pixels per module for a symbol [dimension] modules across, with a
/// 4-module quiet zone on every side inside the block (7 at version 30).
int setCardModulePixels(int dimension) => setCardQrBlock ~/ (dimension + 8);

/// What a set card says, already localised in the sharer's language.
final class SetCardSpec {
  const SetCardSpec({
    required this.name,
    required this.markers,
    required this.cardLabel,
    required this.footer,
    required this.colours,
  });

  /// The set's name.
  final String name;

  /// "80 markers".
  final String markers;

  /// "Card 1 of 2"; not drawn on a set of one card.
  final String Function(int card, int total) cardLabel;

  /// Where to import it: "Import in Ink Lab: Custom markers › My sets ›…".
  final String footer;

  /// The set's first colours (`rrggbb`), in set order; at most
  /// [setCardStripColours] are drawn. Empty: a hatched strip.
  final List<String> colours;
}

/// Renders card [card] of [total] with its QR [matrix] as a PNG.
Future<Uint8List> renderSetCard(
  SetCardSpec spec,
  QrMatrix matrix, {
  required int card,
  required int total,
}) => renderPng(
  width: setCardWidth,
  height: setCardHeight,
  paint: (Canvas canvas) =>
      paintSetCard(canvas, spec, matrix, card: card, total: total),
);

const double _side = 56;
const double _contentWidth = setCardWidth - 2 * _side;
const double _nameSize = 60;
const double _nameLine = 1.12;
const double _metaHeight = 40;
const double _stripHeight = 44;
const double _footerHeight = 36;
const double _gap = 14;

/// Paints the card: white, always the light palette, so it reads the same in
/// any app and the QR code is black on white whatever the theme.
void paintSetCard(
  Canvas canvas,
  SetCardSpec spec,
  QrMatrix matrix, {
  required int card,
  required int total,
}) {
  const InkColors ink = InkColors.light;
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, setCardWidth + 0.0, setCardHeight + 0.0),
    Paint()..color = const Color(0xFFFFFFFF),
  );

  // The header is one group, centred in its band: the name takes one or two
  // lines, everything under it keeps its size.
  final TextPainter name = _namePainter(spec.name, ink.fg);
  final double groupHeight =
      name.height +
      _gap +
      _metaHeight +
      _gap +
      _stripHeight +
      _gap +
      _footerHeight;
  double y = ((setCardHeader - groupHeight) / 2).clamp(12, double.infinity);
  name.paint(canvas, Offset(_side, y));
  y += name.height + _gap;
  name.dispose();

  final bool several = total > 1;
  drawFitted(
    canvas,
    spec.markers,
    sizedStyle(AppTypography.secondary, 30, ink.fg2),
    LayoutRect(
      _side,
      y,
      several ? _contentWidth * 0.55 : _contentWidth,
      _metaHeight,
    ),
  );
  if (several) {
    drawFitted(
      canvas,
      spec.cardLabel(card, total),
      sizedStyle(AppTypography.code, 30, ink.fg),
      LayoutRect(
        _side + _contentWidth * 0.55,
        y,
        _contentWidth * 0.45,
        _metaHeight,
      ),
      align: TextAlign.right,
    );
  }
  y += _metaHeight + _gap;

  _paintStrip(
    canvas,
    spec.colours.take(setCardStripColours).toList(growable: false),
    Rect.fromLTWH(_side, y, _contentWidth, _stripHeight),
    ink,
  );
  y += _stripHeight + _gap;

  drawFitted(
    canvas,
    spec.footer,
    sizedStyle(AppTypography.secondary, 28, ink.fg2),
    LayoutRect(_side, y, _contentWidth, _footerHeight),
    minScale: 0.75,
  );

  _paintQr(canvas, matrix);
}

/// The name in the title face on at most two lines, a step smaller when two
/// lines are not enough, cut with an ellipsis after that.
TextPainter _namePainter(String text, Color color) {
  TextPainter layout(double size, {bool ellipsis = false}) => TextPainter(
    text: TextSpan(
      text: text,
      style: sizedStyle(
        AppTypography.title,
        size,
        color,
      ).copyWith(height: _nameLine),
    ),
    textDirection: TextDirection.ltr,
    textScaler: TextScaler.noScaling,
    maxLines: 2,
    ellipsis: ellipsis ? '…' : null,
  )..layout(maxWidth: _contentWidth);

  for (final double size in <double>[_nameSize, 52]) {
    final TextPainter painter = layout(size);
    if (!painter.didExceedMaxLines) return painter;
    painter.dispose();
  }
  return layout(46, ellipsis: true);
}

/// The set's colours side by side in one rounded strip with a hairline edge,
/// as the set rows of the app draw them; hatched when none has a colour.
void _paintStrip(
  Canvas canvas,
  List<String> colours,
  Rect rect,
  InkColors ink,
) {
  final RRect shape = RRect.fromRectAndRadius(
    rect,
    const Radius.circular(InkRadii.control * 2),
  );
  canvas.save();
  canvas.clipRRect(shape);
  if (colours.isEmpty) {
    canvas.drawRect(rect, Paint()..color = ink.surface);
    final Paint hatch = Paint()
      ..color = ink.strong.withValues(alpha: InkOpacity.hatch)
      ..strokeWidth = 2;
    for (double x = rect.left - rect.height; x < rect.right; x += 12) {
      canvas.drawLine(
        Offset(x, rect.bottom),
        Offset(x + rect.height, rect.top),
        hatch,
      );
    }
  } else {
    final double width = rect.width / colours.length;
    for (int i = 0; i < colours.length; i++) {
      // Whole segments overlap by a pixel so no seam shows between them.
      canvas.drawRect(
        Rect.fromLTWH(rect.left + i * width, rect.top, width + 1, rect.height),
        Paint()
          ..color = swatchColor(colours[i])
          ..isAntiAlias = false,
      );
    }
  }
  canvas.restore();
  canvas.drawRRect(
    shape.deflate(1),
    Paint()
      ..color = ink.line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2,
  );
}

/// The QR code in the block, black on white, every module a whole number of
/// pixels (no resampling blur), centred with at least four modules of quiet
/// zone on every side.
void _paintQr(Canvas canvas, QrMatrix matrix) {
  final int dimension = matrix.dimension;
  final int module = setCardModulePixels(dimension);
  final int size = dimension * module;
  final int left = (setCardWidth - size) ~/ 2;
  final int top = setCardHeader + (setCardQrBlock - size) ~/ 2;
  final Paint dark = Paint()
    ..color = const Color(0xFF000000)
    ..isAntiAlias = false;
  for (int y = 0; y < dimension; y++) {
    int x = 0;
    while (x < dimension) {
      if (!matrix.isDark(x, y)) {
        x++;
        continue;
      }
      final int start = x;
      while (x < dimension && matrix.isDark(x, y)) {
        x++;
      }
      canvas.drawRect(
        Rect.fromLTWH(
          (left + start * module).toDouble(),
          (top + y * module).toDouble(),
          ((x - start) * module).toDouble(),
          module.toDouble(),
        ),
        dark,
      );
    }
  }
}
