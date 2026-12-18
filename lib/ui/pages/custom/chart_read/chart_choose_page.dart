import 'package:flutter/material.dart';

import '../../../../core/chart_reading/chart_manifest.dart';
import '../../../../core/chart_reading/chart_reader.dart';
import '../../../../l10n/l10n.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/ink_button.dart';
import '../../../widgets/ink_sheet.dart';
import '../../../widgets/section_card.dart';

// "Choose page" (spec §4.7): when the strip cannot be read, or the chart was
// not printed from this phone, the person says which page of which print this
// is. A list of this set's prints and their pages, then the full code list of
// the page in print order, to check against the labels on the paper.

/// Asks for the page: a sheet of [manifests] (newest first) and their pages,
/// then a confirmation with the page's codes. `null` when the person leaves.
Future<ChartPageChoice?> chooseChartPage(
  BuildContext context, {
  required List<ChartManifest> manifests,
}) async {
  while (true) {
    final ChartPageChoice? pick = await showInkSheet<ChartPageChoice>(
      context: context,
      builder: (BuildContext sheetContext) =>
          _PrintsSheet(manifests: manifests),
    );
    if (pick == null || !context.mounted) return null;
    final bool? confirmed = await showInkSheet<bool>(
      context: context,
      builder: (BuildContext sheetContext) => _CodesSheet(choice: pick),
    );
    if (confirmed ?? false) return pick;
    if (confirmed == null || !context.mounted) return null;
  }
}

class _PrintsSheet extends StatelessWidget {
  const _PrintsSheet({required this.manifests});

  final List<ChartManifest> manifests;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final MaterialLocalizations material = MaterialLocalizations.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: Column(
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
                l10n.chartReadChoosePage,
                style: AppTypography.sheetTitle.copyWith(color: ink.fg),
              ),
            ),
          ),
          const SizedBox(height: InkSpacing.block),
          if (manifests.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: InkSpacing.block),
              child: Text(
                l10n.chartReadNoPrints,
                key: const ValueKey<String>('chart-choose-empty'),
                style: AppTypography.secondary.copyWith(color: ink.fg2),
              ),
            )
          else
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: <Widget>[
                  for (final ChartManifest m in manifests) ...<Widget>[
                    InkGroupHead(
                      l10n.chartReadPrinted(
                        material.formatMediumDate(
                          DateTime.fromMillisecondsSinceEpoch(
                            m.createdAtEpochMs,
                          ),
                        ),
                        l10n.collectionChartPages(m.pageCount),
                      ),
                    ),
                    InkListCard(
                      children: <Widget>[
                        for (int p = 0; p < m.pageCount; p++)
                          InkListRow(
                            key: ValueKey<String>('chart-choose-${m.id}-$p'),
                            label: l10n.chartReadFound(p + 1, m.pageCount),
                            subtitle:
                                '${m.pages[p].first.code} – ${m.pages[p].last.code}',
                            chevron: true,
                            onTap: () => Navigator.of(
                              context,
                            ).pop<ChartPageChoice>((manifest: m, pageIndex: p)),
                          ),
                      ],
                    ),
                    const SizedBox(height: InkSpacing.block),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _CodesSheet extends StatelessWidget {
  const _CodesSheet({required this.choice});

  final ChartPageChoice choice;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final List<ChartBoxRef> boxes = choice.manifest.pages[choice.pageIndex];
    final int rows = (boxes.length + 3) ~/ 4;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: Column(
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
                l10n.chartReadFound(
                  choice.pageIndex + 1,
                  choice.manifest.pageCount,
                ),
                style: AppTypography.sheetTitle.copyWith(color: ink.fg),
              ),
            ),
          ),
          const SizedBox(height: InkSpacing.group),
          Text(
            l10n.chartReadConfirmCodes,
            style: AppTypography.secondary.copyWith(color: ink.fg2),
          ),
          const SizedBox(height: InkSpacing.s12),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                key: const ValueKey<String>('chart-choose-codes'),
                children: <Widget>[
                  // Four to a row, in print order, like the page.
                  for (int r = 0; r < rows; r++)
                    Row(
                      children: <Widget>[
                        for (int c = 0; c < 4; c++)
                          Expanded(
                            child: Container(
                              height: 36,
                              alignment: AlignmentDirectional.centerStart,
                              padding: const EdgeInsets.symmetric(
                                horizontal: InkSpacing.s8,
                              ),
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: ink.line,
                                  width: InkGeometry.border,
                                ),
                              ),
                              child: r * 4 + c < boxes.length
                                  ? FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment:
                                          AlignmentDirectional.centerStart,
                                      child: Text(
                                        boxes[r * 4 + c].code,
                                        maxLines: 1,
                                        style: AppTypography.data.copyWith(
                                          color: ink.fg,
                                        ),
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: InkSpacing.block),
          InkButton(
            key: const ValueKey<String>('chart-choose-confirm'),
            label: l10n.chartReadAsThisPage,
            expand: true,
            maxLines: null,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
  }
}
