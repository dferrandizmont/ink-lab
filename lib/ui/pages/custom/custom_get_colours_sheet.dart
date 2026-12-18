import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/section_card.dart';

/// The three ways to give colours to the markers of a set (spec §4.6).
enum CustomColourMethod {
  /// Print a chart, paint it, photograph its pages (the most accurate).
  chart,

  /// Tap each swatch in a photo of a maker's chart or of painted swatches.
  photo,

  /// Type a hex or photograph one swatch (the marker editor).
  one,
}

/// "Get colours": a sheet with the three methods, each with a line saying
/// what it is for. `null` when the person leaves.
Future<CustomColourMethod?> showCustomGetColoursSheet(BuildContext context) =>
    showInkSheet<CustomColourMethod>(
      context: context,
      whenGone: true,
      builder: (BuildContext sheetContext) {
        final AppLocalizations l10n = sheetContext.l10n;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(
                right: InkSpacing.sheetCloseClearance,
              ),
              child: Semantics(
                header: true,
                child: Text(
                  l10n.customGetColours,
                  style: AppTypography.sheetTitle.copyWith(
                    color: InkColors.of(sheetContext).fg,
                  ),
                ),
              ),
            ),
            const SizedBox(height: InkSpacing.block),
            InkListCard(
              children: <Widget>[
                InkListRow(
                  key: const ValueKey<String>('custom-method-chart'),
                  leading: InkIcons.grid,
                  label: l10n.customMethodChart,
                  subtitle: l10n.customMethodChartHint,
                  chevron: true,
                  onTap: () =>
                      Navigator.of(sheetContext).pop(CustomColourMethod.chart),
                ),
                InkListRow(
                  key: const ValueKey<String>('custom-method-photo'),
                  leading: InkIcons.crosshair,
                  label: l10n.customMethodPhoto,
                  subtitle: l10n.customMethodPhotoHint,
                  chevron: true,
                  onTap: () =>
                      Navigator.of(sheetContext).pop(CustomColourMethod.photo),
                ),
                InkListRow(
                  key: const ValueKey<String>('custom-method-one'),
                  leading: InkIcons.edit3,
                  label: l10n.customMethodOne,
                  subtitle: l10n.customMethodOneHint,
                  chevron: true,
                  onTap: () =>
                      Navigator.of(sheetContext).pop(CustomColourMethod.one),
                ),
              ],
            ),
          ],
        );
      },
    );
