import '../../../core/code_keys.dart';

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/model/custom_marker.dart';
import '../../../l10n/l10n.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_search_field.dart';
import '../../widgets/ink_sheet.dart';
import '../page_try/page_try_metrics.dart';
import 'chart_tap_session.dart';
import 'custom_widgets.dart';

// The dock under the photo of "Tap each swatch" (spec §4.8) and the sheet
// that chooses a code: what comes next, the three ways to change it, and the
// last colour given.

/// The dock: the marker the next tap is for, Skip / Choose code / Undo, and
/// the last assignment. Its height does not depend on what it says, so a tap
/// never moves the photo above it.
class ChartTapDock extends StatelessWidget {
  const ChartTapDock({
    super.key,
    required this.session,
    required this.catalog,
    required this.onSkip,
    required this.onChoose,
    required this.onUndo,
  });

  final ChartTapSession session;
  final CustomCatalog catalog;
  final VoidCallback? onSkip;
  final VoidCallback? onChoose;
  final VoidCallback? onUndo;

  /// The two lines of "Next": the code in `code`, the name in `secondary`.
  static double nextHeight(BuildContext context) => math.max(
    InkGeometry.target,
    pageTryLinesHeight(context, AppTypography.code) +
        pageTryLinesHeight(context, AppTypography.secondary) +
        1,
  );

  /// The line of the last assignment.
  static double lastHeight(BuildContext context) => math.max(
    InkGeometry.swatchInline + InkSpacing.s4,
    pageTryLinesHeight(context, AppTypography.data) + 1,
  );

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final String? code = session.current;
    final CustomMarker? marker = code == null ? null : catalog.markers[code];
    final String? existing = marker?.hex;
    final String? given = code == null ? null : session.pending[code];
    final ({String code, String hex})? last = session.last;
    bool coloured(String c) => catalog.markers[c]?.hasColor ?? false;

    final Widget info;
    if (code == null) {
      info = Tooltip(
        message: l10n.chartTapAllDone,
        child: Text(
          l10n.chartTapAllDone,
          key: const ValueKey<String>('chart-tap-next'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.code.copyWith(color: ink.fg2),
        ),
      );
    } else {
      final String second = <String>[
        if (marker != null && marker.name.isNotEmpty) marker.name,
        if (existing != null) l10n.chartTapReplaces(displayHex(existing)),
      ].join(' · ');
      info = Column(
        key: const ValueKey<String>('chart-tap-next'),
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          _NextLine(code: code),
          Tooltip(
            message: second,
            child: Text(
              second,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.secondary.copyWith(color: ink.fg2),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          height: nextHeight(context),
          child: Row(
            children: <Widget>[
              CustomSwatch(hex: given ?? existing),
              const SizedBox(width: InkSpacing.s12),
              Expanded(child: info),
            ],
          ),
        ),
        const SizedBox(height: InkSpacing.s8),
        _ButtonRow(
          labels: <String>[
            l10n.chartTapSkip,
            l10n.chartTapChoose,
            l10n.paletteUndoButton,
          ],
          children: <Widget>[
            InkButton(
              key: const ValueKey<String>('chart-tap-skip'),
              label: l10n.chartTapSkip,
              variant: InkButtonVariant.smallSecondary,
              onPressed: session.canSkip(coloured) ? onSkip : null,
            ),
            InkButton(
              key: const ValueKey<String>('chart-tap-choose'),
              label: l10n.chartTapChoose,
              variant: InkButtonVariant.smallSecondary,
              onPressed: onChoose,
            ),
            InkButton(
              key: const ValueKey<String>('chart-tap-undo'),
              label: l10n.paletteUndoButton,
              variant: InkButtonVariant.smallSecondary,
              onPressed: session.canUndo ? onUndo : null,
            ),
          ],
        ),
        const SizedBox(height: InkSpacing.s8),
        SizedBox(
          height: lastHeight(context),
          child: last == null
              ? null
              : Row(
                  key: const ValueKey<String>('chart-tap-last'),
                  children: <Widget>[
                    CustomSwatch(
                      hex: last.hex,
                      size: InkGeometry.swatchInline,
                      radius: InkRadii.xs,
                    ),
                    const SizedBox(width: InkSpacing.s8),
                    Expanded(
                      child: Text(
                        l10n.chartTapLast(last.code, displayHex(last.hex)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.data.copyWith(color: ink.fg),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// The three small buttons of the dock. One row when their labels fit, two
/// rows otherwise, with a fixed height either way: nothing a tap does moves
/// the photo above.
class _ButtonRow extends StatelessWidget {
  const _ButtonRow({required this.children, required this.labels});

  final List<Widget> children;
  final List<String> labels;

  double _need(BuildContext context, String label) {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: label, style: AppTypography.button),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final double width = painter.width;
    painter.dispose();
    // The padding of a small button and its border.
    return width + 2 * 14 + 2 * InkGeometry.border;
  }

  @override
  Widget build(BuildContext context) {
    final double total = <double>[
      for (final String l in labels) _need(context, l),
    ].fold(0, (double a, double b) => a + b);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        final bool oneRow =
            total + (children.length - 1) * InkSpacing.s8 <= box.maxWidth;
        final double height = oneRow
            ? InkGeometry.target
            : 2 * InkGeometry.target + InkSpacing.s8;
        return SizedBox(
          height: height,
          child: Wrap(
            spacing: InkSpacing.s8,
            runSpacing: InkSpacing.s8,
            children: children,
          ),
        );
      },
    );
  }
}

/// "Next: 3572" with the code in `code` type, wherever the language puts it.
class _NextLine extends StatelessWidget {
  const _NextLine({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final String text = context.l10n.chartTapNext(code);
    final int at = text.indexOf(code);
    final List<InlineSpan> spans = at < 0
        ? <InlineSpan>[TextSpan(text: text)]
        : <InlineSpan>[
            TextSpan(
              text: text.substring(0, at),
              style: AppTypography.secondary.copyWith(color: ink.fg2),
            ),
            TextSpan(text: code),
            TextSpan(
              text: text.substring(at + code.length),
              style: AppTypography.secondary.copyWith(color: ink.fg2),
            ),
          ];
    return Tooltip(
      message: text,
      child: Text.rich(
        TextSpan(children: spans),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTypography.code.copyWith(color: ink.fg),
      ),
    );
  }
}

/// Asks which marker the next tap is for: a searchable sheet of the set (it
/// can be long, so it is a sheet). `null` when the person leaves.
Future<String?> chooseChartTapCode(
  BuildContext context, {
  required List<CustomMarker> markers,
  required Map<String, String> pending,
  required String? current,
}) => showInkSheet<String>(
  context: context,
  builder: (BuildContext sheetContext) =>
      _CodeSheet(markers: markers, pending: pending, current: current),
);

class _CodeSheet extends StatefulWidget {
  const _CodeSheet({
    required this.markers,
    required this.pending,
    required this.current,
  });

  final List<CustomMarker> markers;
  final Map<String, String> pending;
  final String? current;

  @override
  State<_CodeSheet> createState() => _CodeSheetState();
}

class _CodeSheetState extends State<_CodeSheet> {
  final TextEditingController _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final String q = _query.text.trim().toLowerCase();
    final List<CustomMarker> shown = <CustomMarker>[
      for (final CustomMarker m in widget.markers)
        if (q.isEmpty ||
            codeContainsQuery(m.code, q) ||
            m.name.toLowerCase().contains(q))
          m,
    ];
    // A fixed height, so typing in the search never resizes the sheet.
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(
              right: InkSpacing.sheetCloseClearance,
            ),
            child: Semantics(
              header: true,
              child: Text(
                l10n.chartTapChoose,
                style: AppTypography.sheetTitle.copyWith(color: ink.fg),
              ),
            ),
          ),
          const SizedBox(height: InkSpacing.block),
          InkSearchField(
            key: const ValueKey<String>('chart-tap-search'),
            controller: _query,
            hintText: l10n.pageTrySearch,
            semanticLabel: l10n.pageTrySearch,
            onChanged: (_) => setState(() {}),
            onClear: () => setState(() {}),
          ),
          const SizedBox(height: InkSpacing.group),
          Expanded(
            child: shown.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(InkSpacing.block),
                    child: Text(
                      l10n.chartTapNoMatch,
                      key: const ValueKey<String>('chart-tap-no-match'),
                      textAlign: TextAlign.center,
                      style: AppTypography.secondary.copyWith(color: ink.fg2),
                    ),
                  )
                : ListView.separated(
                    key: const ValueKey<String>('chart-tap-codes'),
                    padding: EdgeInsets.zero,
                    itemCount: shown.length,
                    separatorBuilder: (BuildContext _, int _) =>
                        const Divider(),
                    itemBuilder: (BuildContext context, int i) => _CodeRow(
                      key: ValueKey<String>('chart-tap-code-${shown[i].code}'),
                      marker: shown[i],
                      given: widget.pending[shown[i].code],
                      selected: shown[i].code == widget.current,
                      onTap: () => Navigator.of(context).pop(shown[i].code),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _CodeRow extends StatelessWidget {
  const _CodeRow({
    super.key,
    required this.marker,
    required this.given,
    required this.selected,
    required this.onTap,
  });

  final CustomMarker marker;

  /// The colour given in this visit, not saved yet.
  final String? given;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final String? hex = given ?? marker.hex;
    return Semantics(
      button: true,
      selected: selected,
      label: <String>[
        marker.code,
        if (marker.name.isNotEmpty) marker.name,
        if (hex != null) displayHex(hex) else context.l10n.customNoColour,
      ].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: InkGeometry.thumbLarge),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: InkSpacing.s8),
            child: Row(
              children: <Widget>[
                CustomSwatch(hex: hex),
                const SizedBox(width: InkSpacing.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        marker.code,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.code.copyWith(color: ink.fg),
                      ),
                      if (marker.name.isNotEmpty)
                        Tooltip(
                          message: marker.name,
                          child: Text(
                            marker.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.secondary.copyWith(
                              color: ink.fg2,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: InkSpacing.s8),
                if (hex != null)
                  Text(
                    displayHex(hex),
                    style: AppTypography.data.copyWith(
                      color: given == null ? ink.fg2 : ink.fg,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
