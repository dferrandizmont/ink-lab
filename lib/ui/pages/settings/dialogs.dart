import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';

/// Identifies the visible shell destination for asynchronous notices.
class NoticeTab extends InheritedWidget {
  const NoticeTab({super.key, required this.isVisible, required super.child});
  final bool Function() isVisible;

  @override
  bool updateShouldNotify(NoticeTab oldWidget) => false;
}

/// Captures the route and destination that own a pending notice.
class NoticeTarget {
  NoticeTarget(BuildContext context, {BuildContext? owner})
    : _context = context,
      _owner = owner ?? context,
      _route = ModalRoute.of(context),
      _ownerRoute = ModalRoute.of(owner ?? context),
      _tab = (owner ?? context).dependOnInheritedWidgetOfExactType<NoticeTab>();

  final BuildContext _context;
  final BuildContext _owner;
  final ModalRoute<dynamic>? _route;
  final ModalRoute<dynamic>? _ownerRoute;
  final NoticeTab? _tab;

  bool get isCurrent =>
      _context.mounted &&
      _owner.mounted &&
      (_route?.isCurrent ?? true) &&
      (_ownerRoute == _route || (_ownerRoute?.isActive ?? true)) &&
      (_tab?.isVisible() ?? true);
}

/// Asks the user to confirm a destructive action.
///
/// Returns `true` only when the user confirms; dismissing the dialog counts
/// as a refusal. [cancelLabel] words the refusal when "Cancel" does not fit
/// the question (e.g. "Keep editing").
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  String? cancelLabel,
}) async {
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      // Title and body scroll together when the text is larger than the
      // room: a last line cut with no way to reach it is worse than a scroll.
      scrollable: true,
      title: Text(title),
      content: Text(body),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancelLabel ?? context.l10n.settingsCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Shows a short message at the bottom of the screen.
void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
