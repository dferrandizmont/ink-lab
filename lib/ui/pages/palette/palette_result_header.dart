import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_overflow_menu.dart';

/// The row that titles a result ("Combinations (5)") with the AI badge (when
/// the result came from the AI), the visible way to "Try on a page" and the
/// "⋯" of its secondary actions.
///
/// The row is as high and as wide in every language and with or without the AI
/// badge: the title takes one line (scaled down, never cut or wrapped), the
/// badge is cut with an ellipsis and the "Try" button has a fixed width.
class PaletteResultHeader extends StatelessWidget {
  const PaletteResultHeader({
    super.key,
    required this.title,
    required this.menuItems,
    required this.onTryOnPage,
    this.aiLabel,
  });

  final String title;

  /// The badge text of an AI result ("Model · 3 of 4 colours"), or `null`.
  final String? aiLabel;

  /// The secondary actions behind the "⋯".
  final List<InkMenuItem> menuItems;

  /// Opens "Try on a page" with the palette on screen.
  final VoidCallback onTryOnPage;

  /// Text size from which the button keeps only its icon: the title and the
  /// AI badge need the room.
  static const double iconOnlyFromScale = 1.15;

  /// Width of the "Try" button with its label: it does not follow the words,
  /// so neither the language nor the result moves the title beside it.
  static const double tryButtonWidth = 104;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final String? label = aiLabel;
    return Row(
      children: <Widget>[
        Expanded(
          child: Semantics(
            header: true,
            // One line, scaled down rather than cut or wrapped, so a long
            // language with the AI badge never makes the row taller.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                title,
                maxLines: 1,
                style: AppTypography.section.copyWith(color: ink.fg),
              ),
            ),
          ),
        ),
        if (label != null)
          Flexible(
            child: Padding(
              padding: const EdgeInsets.only(left: InkSpacing.s8),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: ink.pale,
                  borderRadius: BorderRadius.circular(InkRadii.xs),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: InkSpacing.s8,
                    vertical: InkSpacing.s2,
                  ),
                  child: Tooltip(
                    message: label,
                    excludeFromSemantics: true,
                    child: Text(
                      label,
                      key: const ValueKey<String>('palette-ai-badge'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.secondary.copyWith(
                        color: ink.action,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        _tryButton(context),
        InkOverflowMenu(
          key: const ValueKey<String>('palette-overflow'),
          items: menuItems,
        ),
      ],
    );
  }

  /// "Try" with the image icon, or the icon alone at large text sizes. Both
  /// are 44 high, like the "⋯" next to them, so the row never changes height.
  Widget _tryButton(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final double scale =
        MediaQuery.textScalerOf(context).scale(AppTypography.button.fontSize!) /
        AppTypography.button.fontSize!;
    if (scale > iconOnlyFromScale) {
      return InkIconButton(
        key: const ValueKey<String>('palette-try-page'),
        icon: InkIcons.image,
        tooltip: t.pageTryTitle,
        onPressed: onTryOnPage,
      );
    }
    return SizedBox(
      width: tryButtonWidth,
      child: Tooltip(
        message: t.pageTryTitle,
        child: InkButton.text(
          key: const ValueKey<String>('palette-try-page'),
          label: t.pageTryEntryButton,
          icon: InkIcons.image,
          expand: true,
          onPressed: onTryOnPage,
        ),
      ),
    );
  }
}
