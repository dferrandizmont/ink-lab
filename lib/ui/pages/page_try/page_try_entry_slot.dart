import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import 'page_try_entry_card.dart';

/// The place of [PageTryEntryCard] on the Swatches tab: the card with the room
/// under it, which folds away (a short fade and a size change, none when the
/// platform asks for no animation) when the user closes the card and comes
/// back when they undo it.
///
/// The card and its room are one block, so when it goes the grid under it
/// moves up by exactly that block and by nothing else.
class PageTryEntrySlot extends StatelessWidget {
  const PageTryEntrySlot({
    super.key,
    required this.hidden,
    required this.onOpen,
    required this.onClose,
  });

  /// The user closed the card.
  final bool hidden;

  /// Opens "Try on a page".
  final VoidCallback onOpen;

  /// Closes the card.
  final VoidCallback onClose;

  /// Key of the slot.
  static const Key slotKey = Key('page-try-entry-slot');

  /// Closes the card for good and says where the feature is: a notice with
  /// the path, and an Undo that shows the card again.
  static void close(BuildContext context, AppScope scope) {
    final AppLocalizations t = context.l10n;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    unawaited(scope.settings.setPageTryEntryHidden(true));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: InkMotion.undoSnack,
          persist: false,
          content: Text(t.pageTryEntryHiddenNotice(settingsPath(t))),
          action: SnackBarAction(
            label: t.pageTryUndo,
            onPressed: () =>
                unawaited(scope.settings.setPageTryEntryHidden(false)),
          ),
        ),
      );
  }

  /// Where "Try on a page" lives, as the screens are called in [t]: the
  /// Settings screen, then the row.
  static String settingsPath(AppLocalizations t) =>
      '${t.settingsTitle} › ${t.pageTryTitle}';

  @override
  Widget build(BuildContext context) {
    final Widget card = Padding(
      padding: const EdgeInsets.fromLTRB(
        InkSpacing.pageMargin,
        0,
        InkSpacing.pageMargin,
        InkSpacing.block,
      ),
      child: PageTryEntryCard(onPressed: onOpen, onClose: onClose),
    );
    const Widget gone = SizedBox(width: double.infinity);
    final Duration duration = InkMotion.accessible(
      context,
      InkMotion.crossFade,
    );
    // No animation asked for: no animated widget either (a size animation
    // of zero length is not allowed to lay itself out).
    if (duration == Duration.zero) {
      return KeyedSubtree(key: slotKey, child: hidden ? gone : card);
    }
    return AnimatedCrossFade(
      key: slotKey,
      duration: duration,
      sizeCurve: InkMotion.crossFadeCurve,
      crossFadeState: hidden
          ? CrossFadeState.showSecond
          : CrossFadeState.showFirst,
      firstChild: card,
      secondChild: gone,
    );
  }
}
