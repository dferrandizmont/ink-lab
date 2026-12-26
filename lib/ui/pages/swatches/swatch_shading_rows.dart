import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/models.dart';
import '../../../core/shading_set.dart';
import '../../../l10n/l10n.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand_label.dart';
import '../../widgets/color_swatch_tile.dart';
import 'swatch_marker_row.dart';

/// The order the rows are shown in.
const List<ShadowTemperature> _rows = <ShadowTemperature>[
  ShadowTemperature.warm,
  ShadowTemperature.neutral,
  ShadowTemperature.cool,
];

/// The height of one shadow swatch; its code sits under it.
const double _blockHeight = InkGeometry.androidTarget;

/// The warm, neutral and cool shadows of a marker, one row each, with the
/// markers the user owns: up to [ShadingRules.maxOptions] swatches from the
/// lightest to the darkest.
///
/// The block is as high in every state (loading, full, partly empty, empty),
/// so nothing below it moves: a free place is a dashed outline, an empty row
/// says so in the room of its swatches, and when the three are empty one
/// sentence takes the room of all of them.
class SwatchShadingRows extends StatefulWidget {
  const SwatchShadingRows({
    super.key,
    required this.marker,
    required this.owned,
    required this.onSelect,
  });

  final MarkerColor marker;

  /// The markers the user owns and can use, of every brand.
  final Future<List<MarkerColor>> owned;

  /// Called when a shadow is tapped.
  final ValueChanged<MarkerColor> onSelect;

  @override
  State<SwatchShadingRows> createState() => _SwatchShadingRowsState();
}

class _SwatchShadingRowsState extends State<SwatchShadingRows>
    with AutomaticKeepAliveClientMixin {
  late Future<ShadingSet> _result = _compute();

  /// Scrolling the sheet must not throw the result away and measure again.
  @override
  bool get wantKeepAlive => true;

  Future<ShadingSet> _compute() {
    final MarkerColor marker = widget.marker;
    return widget.owned.then(
      (List<MarkerColor> owned) => findShadingSet(marker, owned),
      onError: (Object _) => ShadingSet(base: marker),
    );
  }

  @override
  void didUpdateWidget(SwatchShadingRows oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.owned, widget.owned) ||
        oldWidget.marker.colorId != widget.marker.colorId ||
        oldWidget.marker.hex != widget.marker.hex) {
      _result = _compute();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    return Column(
      key: const ValueKey<String>('swatch-shading'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: InkSpacing.s8,
          children: <Widget>[
            Semantics(
              header: true,
              label: l10n.swatchShadingTitle,
              excludeSemantics: true,
              child: Text(
                AppTypography.caps(l10n.swatchShadingTitle),
                style: AppTypography.capsStyle.copyWith(color: ink.fg2),
              ),
            ),
            // Every swatch says the order, so this is for the eyes only.
            ExcludeSemantics(
              child: Text(
                l10n.swatchShadingOrder,
                style: AppTypography.data.copyWith(color: ink.fg2),
              ),
            ),
          ],
        ),
        const SizedBox(height: InkSpacing.s8),
        FutureBuilder<ShadingSet>(
          future: _result,
          builder: (BuildContext context, AsyncSnapshot<ShadingSet> snapshot) {
            final ShadingSet? data = snapshot.data;
            // Right after another marker was picked the builder still holds
            // the shadows of the one before.
            final bool current =
                data != null &&
                data.base.colorId == widget.marker.colorId &&
                data.base.hex == widget.marker.hex;
            return LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) =>
                  _buildRows(
                    context,
                    constraints.maxWidth,
                    current ? data : null,
                  ),
            );
          },
        ),
      ],
    );
  }

  String _temperatureLabel(AppLocalizations l10n, ShadowTemperature t) =>
      switch (t) {
        ShadowTemperature.warm => l10n.swatchShadingWarm,
        ShadowTemperature.neutral => l10n.swatchShadingNeutral,
        ShadowTemperature.cool => l10n.swatchShadingCool,
      };

  /// The three rows in [width]; [set] is `null` while it is being worked out.
  Widget _buildRows(BuildContext context, double width, ShadingSet? set) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final TextStyle labelStyle = AppTypography.capsStyle.copyWith(
      color: ink.fg2,
    );
    // The label column is as wide as the longest of the three.
    double labelWidth = 0;
    for (final ShadowTemperature t in _rows) {
      final TextPainter painter = TextPainter(
        text: TextSpan(
          text: AppTypography.caps(_temperatureLabel(l10n, t)),
          style: labelStyle,
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      labelWidth = math.max(labelWidth, painter.width.ceilToDouble());
      painter.dispose();
    }
    final double cellsWidth = math.max(0, width - labelWidth - InkSpacing.s8);
    // One height for every row: a swatch with its code, or the "none" text if
    // that ever needs more.
    final double rowHeight = math.max(
      _blockHeight +
          InkSpacing.s2 +
          swatchLinesHeight(context, AppTypography.code, 1),
      swatchTextHeight(
            context,
            l10n.swatchShadingRowNone,
            AppTypography.secondary,
            math.max(0, cellsWidth - 2 * InkSpacing.s8),
          ) +
          2 * InkSpacing.s4,
    );

    final bool allEmpty = set != null && set.isEmpty;
    final Widget rows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final ShadowTemperature temperature in _rows)
          Container(
            key: ValueKey<String>('swatch-shading-${temperature.name}'),
            padding: const EdgeInsets.symmetric(vertical: InkSpacing.s8),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: ink.line)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // The swatches and the "none" box name the temperature.
                ExcludeSemantics(
                  child: SizedBox(
                    width: labelWidth,
                    height: _blockHeight,
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        AppTypography.caps(
                          _temperatureLabel(l10n, temperature),
                        ),
                        maxLines: 1,
                        softWrap: false,
                        style: labelStyle,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: InkSpacing.s8),
                Expanded(
                  child: SizedBox(
                    height: rowHeight,
                    child: _buildCells(context, temperature, set),
                  ),
                ),
              ],
            ),
          ),
      ],
    );

    // The rows stay in the tree, unseen, to hold the room of the sentence.
    return Stack(
      children: <Widget>[
        Visibility(
          visible: !allEmpty,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: rows,
        ),
        if (allEmpty)
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: InkSpacing.s8),
              child: _EmptyBox(
                key: const ValueKey<String>('swatch-shading-none'),
                text: l10n.swatchShadingNone,
              ),
            ),
          ),
      ],
    );
  }

  /// The swatches of one row, or its "none" box.
  Widget _buildCells(
    BuildContext context,
    ShadowTemperature temperature,
    ShadingSet? set,
  ) {
    final AppLocalizations l10n = context.l10n;
    final List<ShadowOption> options =
        set?.forTemperature(temperature) ?? const <ShadowOption>[];
    final String label = _temperatureLabel(l10n, temperature);
    if (set != null && options.isEmpty) {
      return Semantics(
        container: true,
        label: '$label, ${l10n.swatchShadingRowNone}',
        excludeSemantics: true,
        child: _EmptyBox(
          key: ValueKey<String>('swatch-shading-${temperature.name}-none'),
          text: l10n.swatchShadingRowNone,
        ),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (int i = 0; i < ShadingRules.maxOptions; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: InkSpacing.s8),
          Expanded(
            child: i < options.length
                ? _ShadeCell(
                    key: ValueKey<String>(
                      'swatch-shading-${temperature.name}-$i',
                    ),
                    color: options[i].color,
                    marker: widget.marker,
                    semanticLabel: l10n.swatchShadingSemantics(
                      label,
                      options[i].color.newCode,
                      swatchNameLine(
                        options[i].color,
                        widget.marker,
                        l10n: l10n,
                      ),
                      i + 1,
                      options.length,
                    ),
                    onSelect: widget.onSelect,
                  )
                : _FreeCell(loading: set == null),
          ),
        ],
      ],
    );
  }
}

/// One shadow: its colour, with the brand written on it when it is not the one
/// of the marker on screen, and its code under it.
class _ShadeCell extends StatelessWidget {
  const _ShadeCell({
    super.key,
    required this.color,
    required this.marker,
    required this.semanticLabel,
    required this.onSelect,
  });

  final MarkerColor color;
  final MarkerColor marker;
  final String semanticLabel;
  final ValueChanged<MarkerColor> onSelect;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final bool otherBrand = color.brandId != marker.brandId;
    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      label: semanticLabel,
      onTap: () => onSelect(color),
      child: InkWell(
        onTap: () => onSelect(color),
        borderRadius: InkRadii.cellRadius,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SwatchBlock(
              hex: color.hex,
              height: _blockHeight,
              radius: InkRadii.cell,
              own: color.hasOwnColor,
              // A code alone is ambiguous across brands. The brand goes on
              // the colour so the row is as high with it as without.
              child: otherBrand
                  ? Padding(
                      padding: const EdgeInsets.all(InkSpacing.s4),
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            brandShortLabel(
                              context.l10n,
                              MarkerBrand.fromId(color.brandId),
                            ),
                            style: AppTypography.caption.copyWith(
                              color: swatchContentColor(color.hex),
                            ),
                          ),
                        ),
                      ),
                    )
                  : null,
            ),
            const SizedBox(height: InkSpacing.s2),
            _CodeLine(color.newCode, ink.fg),
          ],
        ),
      ),
    );
  }
}

/// A place with no shadow: a dashed outline, or a plain one while the shadows
/// are being worked out.
class _FreeCell extends StatelessWidget {
  const _FreeCell({required this.loading});

  final bool loading;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return ExcludeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            height: _blockHeight,
            child: loading
                ? DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: InkRadii.cellRadius,
                      border: Border.all(color: ink.line),
                    ),
                  )
                : CustomPaint(painter: _DashedOutline(ink.strong)),
          ),
          const SizedBox(height: InkSpacing.s2),
          if (!loading) _CodeLine('—', ink.fg2),
        ],
      ),
    );
  }
}

/// One line of code under a swatch, shrunk rather than cut when a long code
/// (a custom marker's) does not fit.
class _CodeLine extends StatelessWidget {
  const _CodeLine(this.code, this.color);

  final String code;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: swatchLinesHeight(context, AppTypography.code, 1),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(code, style: AppTypography.code.copyWith(color: color)),
    ),
  );
}

/// A dashed box with a sentence in it, filling the room it is given.
class _EmptyBox extends StatelessWidget {
  const _EmptyBox({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return CustomPaint(
      painter: _DashedOutline(ink.strong),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: InkSpacing.s8),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: AppTypography.secondary.copyWith(color: ink.fg2),
          ),
        ),
      ),
    );
  }
}

/// The dashed rounded outline of a free place.
class _DashedOutline extends CustomPainter {
  const _DashedOutline(this.color);

  final Color color;

  static const double _dash = 4, _gap = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = InkGeometry.border;
    final Path outline = Path()
      ..addRRect(
        InkRadii.cellRadius.toRRect(
          (Offset.zero & size).deflate(InkGeometry.border / 2),
        ),
      );
    for (final metric in outline.computeMetrics()) {
      for (double at = 0; at < metric.length; at += _dash + _gap) {
        canvas.drawPath(metric.extractPath(at, at + _dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedOutline oldDelegate) => oldDelegate.color != color;
}
