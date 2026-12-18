import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/model/custom_marker.dart';
import '../../../data/custom_marker_service.dart';
import '../../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import 'custom_widgets.dart';

// Deleting custom markers and sets (spec §4.9): the dialog says what the
// delete reaches, the notice that follows offers Undo, and Undo lasts as long
// as the notice.

/// A destructive confirmation: [body] lines under [title], and a "Delete"
/// button in the error colour. Answers `true` only when it is confirmed.
Future<bool> _confirmDelete(
  BuildContext context, {
  required String title,
  required List<String> body,
}) async {
  final InkColors ink = InkColors.of(context);
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (int i = 0; i < body.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: InkSpacing.group),
            Text(body[i]),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(dialogContext.l10n.settingsCancel),
        ),
        FilledButton(
          key: const ValueKey<String>('custom-delete-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: ink.error,
            foregroundColor: ink.bg,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(dialogContext.l10n.customDeleteConfirm),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Deletes the marker [code] after asking, naming what uses it, and offers
/// Undo. Answers whether it was deleted.
Future<bool> deleteCustomMarker(
  BuildContext context,
  AppScope scope,
  String code,
) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  final AppLocalizations l10n = context.l10n;
  final CustomUsage usage = await scope.customService.usageOf(<String>[code]);
  if (!context.mounted) return false;
  final String? uses = customUsesText(l10n, usage);
  final bool ok = await _confirmDelete(
    context,
    title: l10n.customDeleteMarkerTitle(code),
    body: <String>[l10n.customDeleteMarkerBody, ?uses],
  );
  if (!ok) return false;
  try {
    final CustomDeleteResult result = await scope.customService.deleteMarkers(
      <String>{code},
    );
    _showUndo(messenger, scope, l10n, l10n.customDeleted(code), result.undo);
    return true;
  } on CustomMarkerOperationException {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l10n.customOperationFailed)));
    return false;
  }
}

/// Takes the marker [code] out of the set [setId] (it stays in its other
/// sets) and offers Undo.
Future<bool> removeCustomMarkerFromSet(
  BuildContext context,
  AppScope scope, {
  required String setId,
  required String code,
}) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  final AppLocalizations l10n = context.l10n;
  try {
    final CustomDeleteResult result = await scope.customService.removeFromSet(
      setId,
      <String>{code},
    );
    _showUndo(
      messenger,
      scope,
      l10n,
      l10n.customRemovedFromSet(code),
      result.undo,
    );
    return true;
  } on CustomMarkerOperationException catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            e.failure == CustomMarkerFailure.lastSet
                ? l10n.customErrorLastSet
                : l10n.customOperationFailed,
          ),
        ),
      );
    return false;
  }
}

/// Deletes the set [setId] after asking: how many of its markers leave the
/// collection, how many stay because another set holds them, and what uses
/// the ones that leave. Offers Undo.
Future<bool> deleteCustomSet(
  BuildContext context,
  AppScope scope,
  String setId,
) async {
  final CustomCatalog catalog = scope.customRepository.snapshot;
  final CustomMarkerSet? set = catalog.setById(setId);
  if (set == null) return false;
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  final AppLocalizations l10n = context.l10n;
  final Set<String> elsewhere = <String>{
    for (final CustomMarkerSet other in catalog.sets)
      if (other.id != setId) ...other.codes,
  };
  final List<String> leaving = <String>[
    for (final String code in set.codes)
      if (!elsewhere.contains(code)) code,
  ];
  final int staying = set.codes.length - leaving.length;
  final CustomUsage usage = await scope.customService.usageOf(leaving);
  if (!context.mounted) return false;
  final String? uses = customUsesText(l10n, usage);
  final bool ok = await _confirmDelete(
    context,
    title: l10n.customDeleteSetTitle(set.name),
    body: <String>[
      l10n.customDeleteSetBody(leaving.length),
      if (staying > 0) l10n.customDeleteShared(staying),
      ?uses,
    ],
  );
  if (!ok) return false;
  try {
    final CustomDeleteResult result = await scope.customService.deleteSet(
      setId,
    );
    _showUndo(
      messenger,
      scope,
      l10n,
      l10n.customDeleted(set.name),
      result.undo,
    );
    return true;
  } on CustomMarkerOperationException {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l10n.customOperationFailed)));
    return false;
  }
}

void _showUndo(
  ScaffoldMessengerState messenger,
  AppScope scope,
  AppLocalizations l10n,
  String message,
  CustomUndo undo,
) => showCustomUndoNotice(
  messenger,
  scope.customService,
  message: message,
  undoLabel: l10n.paletteUndoButton,
  undo: undo,
);
