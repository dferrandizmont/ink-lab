import '../../../l10n/l10n.dart';
import '../../widgets/brand_label.dart';

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/models.dart';
import '../../theme/app_typography.dart';

/// The height of [lines] lines of [style] at the text size the user chose.
///
/// "Try on a page" reserves the room of its worst case (a name on two lines, a
/// notice on two lines) so that nothing moves when the words change: between
/// states, between segments and between languages.
double pageTryLinesHeight(
  BuildContext context,
  TextStyle style, {
  int lines = 1,
}) {
  final TextScaler scaler = MediaQuery.textScalerOf(context);
  return lines * scaler.scale(style.fontSize!) * style.height!;
}

/// Measurements made while the user drags a handle or a slider are the same
/// frame after frame: they are kept, keyed by everything they depend on.
final Map<Object, double> _measures = <Object, double>{};

double _measured(Object key, double Function() measure) {
  if (_measures.length > 512) _measures.clear();
  return _measures[key] ??= measure();
}

/// The style the text really has: [style] on top of the ambient one, and bold
/// when the user asked for bold text, as [Text] does.
TextStyle _effective(BuildContext context, TextStyle style) {
  final TextStyle effective = DefaultTextStyle.of(context).style.merge(style);
  return MediaQuery.boldTextOf(context)
      ? effective.merge(const TextStyle(fontWeight: FontWeight.bold))
      : effective;
}

TextPainter _painter(
  BuildContext context,
  String text,
  TextStyle style, {
  int? maxLines,
}) => TextPainter(
  text: TextSpan(text: text, style: _effective(context, style)),
  textDirection: Directionality.of(context),
  textScaler: MediaQuery.textScalerOf(context),
  locale: Localizations.maybeLocaleOf(context),
  maxLines: maxLines,
);

/// Everything besides the words and the style that a measurement depends on:
/// how the text scales (read at the sizes the page sets text in, so two
/// scalers that agree at one size and not at another are told apart), the
/// direction, the language and the bold-text setting. Use it in the key of
/// anything measured and kept.
Object pageTryMeasureScope(BuildContext context) {
  final TextScaler scaler = MediaQuery.textScalerOf(context);
  return (
    <double>[
      for (final double size in const <double>[12, 14, 16, 18, 20, 24, 56, 96])
        scaler.scale(size),
    ].join(','),
    Directionality.of(context),
    Localizations.maybeLocaleOf(context),
    MediaQuery.boldTextOf(context),
  );
}

/// What a measurement depends on: [pageTryMeasureScope] and the style.
Object _scope(BuildContext context, TextStyle style) =>
    (_effective(context, style), pageTryMeasureScope(context));

/// The width of [text] on one line, at the text size the user chose.
double pageTryTextWidth(BuildContext context, String text, TextStyle style) =>
    _measured(('width', text, _scope(context, style)), () {
      final TextPainter painter = _painter(context, text, style, maxLines: 1)
        ..layout();
      final double width = painter.width;
      painter.dispose();
      return width;
    });

/// The width of the longest word of [text]: the least a label that wraps at
/// spaces needs so that no word is ever broken in two.
double pageTryLongestWord(BuildContext context, String text, TextStyle style) {
  double widest = 0;
  for (final String word in text.split(RegExp(r'\s+'))) {
    if (word.isEmpty) continue;
    widest = math.max(widest, pageTryTextWidth(context, word, style));
  }
  return widest;
}

/// How many lines [text] takes in [width] (at least one), at the text size
/// the user chose.
int pageTryLineCount(
  BuildContext context,
  String text,
  TextStyle style,
  double width,
) => _measured(('lines', text, width, _scope(context, style)), () {
  final TextPainter painter = _painter(context, text, style)
    ..layout(maxWidth: math.max(1, width));
  final int lines = math.max(1, painter.computeLineMetrics().length);
  painter.dispose();
  return lines.toDouble();
}).toInt();

/// How much larger than normal the text is (1 at the usual size).
double pageTryTextScale(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(14) / 14;

/// The factor by which the small controls (icon buttons) grow with the text,
/// so they do not stay tiny beside large words; never more than 1.6.
double pageTryControlScale(BuildContext context) =>
    pageTryTextScale(context).clamp(1.0, 1.6);

/// The height of the label of [marker] in the dock at [width]: its code, then
/// its brand and name, each wrapped between words (what [PageTryColorDock]
/// shows).
double pageTryMarkerLabelHeight(
  BuildContext context,
  MarkerColor marker,
  NameDisplayMode mode,
  double width,
) {
  final String code = marker.displayCode(mode);
  final String brand = brandShortLabel(
    context.l10n,
    MarkerBrand.fromId(marker.brandId),
  );
  final String name = marker.displayName(mode);
  return _measured(
    ('label', code, brand, name, width, _scope(context, AppTypography.code)),
    () {
      final TextPainter codePainter = _painter(
        context,
        code,
        AppTypography.code,
      )..layout(maxWidth: math.max(1, width));
      final TextPainter namePainter = TextPainter(
        text: TextSpan(
          children: <InlineSpan>[
            TextSpan(
              text: brand,
              style: _effective(context, AppTypography.data),
            ),
            TextSpan(
              text: '  $name',
              style: _effective(context, AppTypography.secondary),
            ),
          ],
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
      )..layout(maxWidth: math.max(1, width));
      final double height = codePainter.height + namePainter.height;
      codePainter.dispose();
      namePainter.dispose();
      return height;
    },
  );
}
