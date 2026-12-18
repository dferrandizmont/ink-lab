import 'package:flutter/material.dart';

import '../../../../l10n/l10n.dart';

// The two questions every way of reading colours asks before it saves or
// leaves (spec §4.7): shared by reading a printed chart and by tapping a photo.

/// "N colours will replace ones you already have." `true` replaces, `false`
/// keeps the colours the markers have, `null` (dismissed) saves nothing.
Future<bool?> askChartReplace(BuildContext context, int count) {
  final AppLocalizations l10n = context.l10n;
  return showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) => AlertDialog(
      key: const ValueKey<String>('chart-replace-dialog'),
      scrollable: true,
      title: Text(l10n.chartReadReplaceTitle(count)),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('chart-replace-keep'),
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.chartReadKeepMine),
        ),
        FilledButton(
          key: const ValueKey<String>('chart-replace-confirm'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.chartReadReplace),
        ),
      ],
    ),
  );
}

/// "Discard these colours?" `true` when the person agrees to lose them.
Future<bool> confirmChartDiscard(BuildContext context) async {
  final AppLocalizations l10n = context.l10n;
  final bool? discard = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) => AlertDialog(
      key: const ValueKey<String>('chart-discard-dialog'),
      scrollable: true,
      title: Text(l10n.chartReadDiscardTitle),
      content: Text(l10n.chartReadLeaveTitle),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('chart-discard-stay'),
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.settingsCancel),
        ),
        FilledButton(
          key: const ValueKey<String>('chart-discard-confirm'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.chartReadDiscard),
        ),
      ],
    ),
  );
  return discard ?? false;
}
