import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/chart_reading/chart_reader.dart';
import '../../../../l10n/l10n.dart';
import '../../../icons/ink_icons.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/color_swatch_tile.dart';
import '../custom_widgets.dart';
import 'chart_review.dart';

// The rows of the review of a read page (spec §4.7 step 5, §7.6): the colour
// that was read next to the one the marker has, the code and name, the status
// in a slot that never changes size, and the tick.

/// The label of the status of [row].
String chartStatusLabel(AppLocalizations l10n, ChartReviewRow row) =>
    switch (row.status) {
      ChartBoxStatus.ready => l10n.chartReadStatusReady,
      ChartBoxStatus.check => switch (row.reason) {
        ChartBoxReason.veryLight => l10n.chartReadStatusLight,
        ChartBoxReason.shadow => l10n.chartReadStatusShadow,
        ChartBoxReason.tooBright => l10n.chartReadStatusTooBright,
        ChartBoxReason.uneven || null => l10n.chartReadStatusUneven,
      },
      ChartBoxStatus.empty => l10n.chartReadStatusEmpty,
      ChartBoxStatus.notInPhoto => l10n.chartReadStatusOutside,
      ChartBoxStatus.noLongerInSet => l10n.chartReadStatusGone,
    };

/// The icon of the status of [row].
InkIcons chartStatusIcon(ChartReviewRow row) => switch (row.status) {
  ChartBoxStatus.ready => InkIcons.check,
  ChartBoxStatus.check => InkIcons.alertCircle,
  ChartBoxStatus.empty => InkIcons.minus,
  ChartBoxStatus.notInPhoto || ChartBoxStatus.noLongerInSet => InkIcons.x,
};

/// The width of the status slot: an icon and two lines of text, the same in
/// every row, language and status, so a status changing (a re-read makes a
/// box ready) moves nothing.
double chartStatusSlotWidth(BuildContext context) =>
    InkGeometry.smallIcon +
    InkSpacing.s4 +
    96 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.3);

/// The icon and label of a status, in one slot of [width].
class ChartStatusTag extends StatelessWidget {
  const ChartStatusTag({super.key, required this.row, required this.width});

  final ChartReviewRow row;
  final double width;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final bool check = row.status == ChartBoxStatus.check;
    final Color colour = check || row.status == ChartBoxStatus.ready
        ? ink.fg
        : ink.fg2;
    return SizedBox(
      width: width,
      child: Row(
        children: <Widget>[
          InkIcon(
            chartStatusIcon(row),
            size: InkGeometry.smallIcon,
            color: colour,
          ),
          const SizedBox(width: InkSpacing.s4),
          Expanded(
            child: Text(
              chartStatusLabel(context.l10n, row),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.secondary.copyWith(color: colour),
            ),
          ),
        ],
      ),
    );
  }
}

/// What was read, as a swatch: the new colour on its own, or split in two
/// halves, the colour the marker has on the left and the new one on the right,
/// when it would replace one. Hatched when nothing was read.
class ChartReadSwatch extends StatelessWidget {
  const ChartReadSwatch({super.key, required this.row});

  final ChartReviewRow row;

  @override
  Widget build(BuildContext context) {
    final String? hex = row.hex;
    final String? old = row.replaces;
    if (hex == null) return const CustomSwatch(hex: null);
    if (old == null) return CustomSwatch(hex: hex);
    final InkColors ink = InkColors.of(context);
    return Semantics(
      label:
          '${context.l10n.chartReadNowOld}: ${displayHex(old)}, '
          '${displayHex(hex)}',
      child: Container(
        key: const ValueKey<String>('chart-read-swatch-split'),
        width: InkGeometry.target,
        height: InkGeometry.target,
        decoration: BoxDecoration(
          borderRadius: InkRadii.controlRadius,
          border: Border.all(color: ink.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          // Both halves fill the swatch's height.
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(child: ColoredBox(color: swatchColor(old))),
            Expanded(child: ColoredBox(color: swatchColor(hex))),
          ],
        ),
      ),
    );
  }
}

/// One box of the page: 64 high, tap to read it again with the loupe, the
/// checkbox to use it or not.
class ChartReviewTile extends StatelessWidget {
  const ChartReviewTile({
    super.key,
    required this.row,
    required this.statusWidth,
    required this.onTap,
    required this.onTick,
    this.selected = false,
  });

  final ChartReviewRow row;
  final double statusWidth;
  final VoidCallback onTap;
  final ValueChanged<bool> onTick;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final String name = row.marker?.name ?? '';
    final String label = chartStatusLabel(context.l10n, row);
    return Semantics(
      container: true,
      checked: row.ticked,
      label: <String>[row.code, if (name.isNotEmpty) name, label].join(', '),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: math.max(64, InkGeometry.target + 2 * InkSpacing.s8),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.only(
                    left: InkSpacing.gutter,
                    top: InkSpacing.s8,
                    bottom: InkSpacing.s8,
                  ),
                  child: Row(
                    children: <Widget>[
                      ChartReadSwatch(row: row),
                      const SizedBox(width: InkSpacing.s12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Tooltip(
                              message: row.code,
                              child: Text(
                                row.code,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.code.copyWith(
                                  color: ink.fg,
                                ),
                              ),
                            ),
                            if (name.isNotEmpty)
                              Tooltip(
                                message: name,
                                child: Text(
                                  name,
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
                      ChartStatusTag(row: row, width: statusWidth),
                    ],
                  ),
                ),
              ),
            ),
            Checkbox(
              key: ValueKey<String>('chart-review-tick-${row.index}'),
              value: row.ticked,
              onChanged: row.canUse
                  ? (bool? value) => onTick(value ?? false)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
