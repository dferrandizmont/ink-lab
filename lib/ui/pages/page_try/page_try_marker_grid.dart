import '../../../l10n/l10n.dart';
import '../../widgets/brand_label.dart';

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../../../core/models.dart';
import '../../theme/app_typography.dart';
import '../../theme/text_size.dart';
import '../../theme/tokens.dart';

/// The padding around the swatch and the code of a cell of the marker grid.
const double markerCellPadding = InkSpacing.s2;

/// The space between the cells of the marker grid, on both axes.
const double markerGridSpacing = InkSpacing.s8;

/// What decides the cells of the marker grid among the markers listed: the
/// widest word of any code and, with mixed brands, the longest code of each
/// brand. Equal inputs give the same grid, so scrolling does not measure again.
@immutable
class MarkerGridInputs {
  const MarkerGridInputs({
    required this.mixed,
    required this.widest,
    required this.longestOfBrand,
  });

  factory MarkerGridInputs.of(
    Iterable<MarkerColor> markers, {
    required bool mixed,
  }) {
    var widest = '';
    final Map<String, String> longestOfBrand = <String, String>{};
    for (final MarkerColor marker in markers) {
      final String code = marker.newCode;
      if (code.length > widest.length) {
        for (final String word in code.split(' ')) {
          if (word.length > widest.length) widest = word;
        }
      }
      if (mixed) {
        final String? known = longestOfBrand[marker.brandId];
        if (known == null || code.length > known.length) {
          longestOfBrand[marker.brandId] = code;
        }
      }
    }
    return MarkerGridInputs(
      mixed: mixed,
      widest: widest,
      longestOfBrand: longestOfBrand,
    );
  }

  final bool mixed;
  final String widest;
  final Map<String, String> longestOfBrand;

  @override
  bool operator ==(Object other) =>
      other is MarkerGridInputs &&
      other.mixed == mixed &&
      other.widest == widest &&
      mapEquals(other.longestOfBrand, longestOfBrand);

  @override
  int get hashCode => Object.hash(
    mixed,
    widest,
    Object.hashAllUnordered(
      longestOfBrand.entries.map(
        (MapEntry<String, String> e) => e.key.hashCode ^ e.value.hashCode,
      ),
    ),
  );
}

/// How the code of a cell is drawn: everything of the real [Text] that
/// changes the size of its paragraph, so the grid measures what is shown.
@immutable
class MarkerGridText {
  const MarkerGridText({
    required this.style,
    required this.scaler,
    required this.direction,
    required this.locale,
    required this.heightBehavior,
    required this.widthBasis,
  });

  /// The text settings of a [Text] drawn in [context] with the code style.
  factory MarkerGridText.of(BuildContext context) {
    final DefaultTextStyle defaults = DefaultTextStyle.of(context);
    TextStyle style = defaults.style.merge(AppTypography.data);
    if (MediaQuery.boldTextOf(context)) {
      style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    return MarkerGridText(
      style: style,
      scaler: MediaQuery.textScalerOf(context),
      direction: Directionality.of(context),
      locale: Localizations.maybeLocaleOf(context),
      heightBehavior:
          defaults.textHeightBehavior ??
          DefaultTextHeightBehavior.maybeOf(context),
      widthBasis: defaults.textWidthBasis,
    );
  }

  final TextStyle style;
  final TextScaler scaler;
  final TextDirection direction;
  final Locale? locale;
  final TextHeightBehavior? heightBehavior;
  final TextWidthBasis widthBasis;

  /// A paragraph of [text] laid out as the code of a cell is.
  TextPainter paragraph(String text) => TextPainter(
    text: TextSpan(text: text, style: style),
    textAlign: TextAlign.center,
    textDirection: direction,
    textScaler: scaler,
    locale: locale,
    textHeightBehavior: heightBehavior,
    textWidthBasis: widthBasis,
  );

  @override
  bool operator ==(Object other) =>
      other is MarkerGridText &&
      other.style == style &&
      other.scaler == scaler &&
      other.direction == direction &&
      other.locale == locale &&
      other.heightBehavior == heightBehavior &&
      other.widthBasis == widthBasis;

  @override
  int get hashCode =>
      Object.hash(style, scaler, direction, locale, heightBehavior, widthBasis);
}

/// How many columns the marker grid has and how tall its cells are.
@immutable
class MarkerGridLayout {
  const MarkerGridLayout({
    required this.delegate,
    required this.adaptive,
    required this.columns,
    required this.cellHeight,
  });

  final SliverGridDelegate delegate;

  /// Whether the grid is the one of large text, which measures its cells; the
  /// usual one has the cells it always had, and the code may end in an
  /// ellipsis.
  final bool adaptive;
  final int columns;
  final double cellHeight;
}

/// Remembers the last [MarkerGridLayout], which only changes with the room,
/// the markers or the text, not with the scroll position.
class MarkerGridCache {
  Object? _key;
  MarkerGridLayout? _layout;

  MarkerGridLayout of({
    required double crossAxisExtent,
    required MarkerGridInputs inputs,
    required MarkerGridText text,
  }) {
    final Object key = (crossAxisExtent, inputs, text);
    if (_key != key || _layout == null) {
      _layout = markerGridLayout(
        crossAxisExtent: crossAxisExtent,
        inputs: inputs,
        text: text,
      );
      _key = key;
    }
    return _layout!;
  }
}

/// The grid of markers of the colour sheet, for a row [crossAxisExtent] wide.
///
/// At the usual text size this is the grid the sheet always had: cells at
/// most [InkGeometry.pickerCellMaxWidth] wide, one line of code (two when
/// brands are mixed: the brand, then the code), the code ending in an
/// ellipsis if it does not fit. With larger text the code must still be read
/// whole, so the grid gets fewer, wider columns until the widest word fits a
/// cell, and each cell is as tall as its code laid out at that width.
MarkerGridLayout markerGridLayout({
  required double crossAxisExtent,
  required MarkerGridInputs inputs,
  required MarkerGridText text,
}) {
  const double spacing = markerGridSpacing;
  final TextStyle style = AppTypography.data;
  final TextScaler scaler = text.scaler;
  // The swatch, the padding of the cell, the gap above the code and a little
  // room: what is not the code.
  const double around =
      InkGeometry.pickerSwatch +
      2 * markerCellPadding +
      2 * InkSpacing.s4 +
      InkSpacing.s8;

  if (!inkLargeText(scaler)) {
    final double height =
        around +
        scaler.scale(style.fontSize!) * style.height! * (inputs.mixed ? 2 : 1);
    return MarkerGridLayout(
      delegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: InkGeometry.pickerCellMaxWidth,
        mainAxisExtent: height,
        mainAxisSpacing: spacing,
        crossAxisSpacing: spacing,
      ),
      adaptive: false,
      columns: math.max(
        1,
        (crossAxisExtent / (InkGeometry.pickerCellMaxWidth + spacing)).ceil(),
      ),
      cellHeight: height,
    );
  }

  final int usual = math.max(
    1,
    (crossAxisExtent / (InkGeometry.pickerCellMaxWidth + spacing)).ceil(),
  );
  final Map<String, String> brandLabels = <String, String>{
    for (final String id in inputs.longestOfBrand.keys)
      id: brandLabel(
        lookupAppLocalizations(text.locale ?? const Locale('en')),
        MarkerBrand.fromId(id),
      ),
  };
  final Set<String> words = <String>{
    if (inputs.widest.isNotEmpty) inputs.widest,
    for (final String label in brandLabels.values)
      ...label.split(' ').where((String w) => w.isNotEmpty),
  };

  var widest = 0.0;
  for (final String word in words) {
    final TextPainter painter = text.paragraph(word)..layout();
    widest = math.max(widest, painter.width);
    painter.dispose();
  }
  final double needed = widest + 2 * markerCellPadding + 1;
  final int fit = ((crossAxisExtent + spacing) / (needed + spacing)).floor();
  final int columns = math.min(usual, math.max(1, fit));
  final double cellWidth =
      (crossAxisExtent - spacing * (columns - 1)) / columns;
  final double textWidth = math.max(0, cellWidth - 2 * markerCellPadding);

  // The tallest code laid out at the width it will have: the brand and the
  // code of each brand's longest, or the widest code alone. Mixed cells keep
  // room for two lines, as they always had.
  double paragraphHeight(String value) {
    final TextPainter painter = text.paragraph(value)
      ..layout(maxWidth: textWidth);
    final double height = painter.height;
    painter.dispose();
    return height;
  }

  var codeHeight = 0.0;
  if (inputs.mixed) {
    for (final MapEntry<String, String> e in inputs.longestOfBrand.entries) {
      codeHeight = math.max(
        codeHeight,
        paragraphHeight('${brandLabels[e.key]} ${e.value}'),
      );
    }
    codeHeight = math.max(codeHeight, 2 * paragraphHeight('Xy'));
  } else {
    codeHeight = math.max(
      paragraphHeight(inputs.widest.isEmpty ? 'Xy' : inputs.widest),
      paragraphHeight('Xy'),
    );
  }
  final double height = around + codeHeight;
  return MarkerGridLayout(
    delegate: SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      mainAxisExtent: height,
      mainAxisSpacing: spacing,
      crossAxisSpacing: spacing,
    ),
    adaptive: true,
    columns: columns,
    cellHeight: height,
  );
}
