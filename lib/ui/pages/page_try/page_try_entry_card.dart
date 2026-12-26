import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/ink_button.dart';
import 'page_try_metrics.dart';

/// The featured entry of "Try on a page" on the Swatches tab: a card with the
/// feature's name, one short line about it and its button.
///
/// The card has the same height in every language and in every state, so
/// nothing under it moves: the title takes one line (scaled down, never cut)
/// and the hint two beside the button; when the page is narrow or the text is
/// large the button goes under the text and the room for the hint is three
/// lines. The room is reserved from the text size, not
/// from the words, so a long language never makes the card taller.
///
/// The title line ends with a close button (a 48 dp target in the corner of
/// the card): the card is one title line taller than the button, so the target
/// is never over the button or the hint.
class PageTryEntryCard extends StatelessWidget {
  const PageTryEntryCard({
    super.key,
    required this.onPressed,
    required this.onClose,
  });

  /// Opens the page with the user's own markers.
  final VoidCallback onPressed;

  /// The user closed the card: it does not come back by itself.
  final VoidCallback onClose;

  /// Key of the card.
  static const Key cardKey = Key('page-try-entry-card');

  /// Key of the button inside the card.
  static const Key buttonKey = Key('page-try-entry-button');

  /// Key of the close button inside the card.
  static const Key closeKey = Key('page-try-entry-close');

  /// Below this card width the button goes under the text.
  static const double stackBelowWidth = 340;

  /// Text scale from which the button goes under the text.
  static const double stackFromScale = 1.15;

  /// Whether a card [width] wide draws the button under the text at the
  /// user's text size.
  static bool stacked(BuildContext context, double width) =>
      width < stackBelowWidth ||
      MediaQuery.textScalerOf(context)
                  .scale(AppTypography.secondary.fontSize!) /
              AppTypography.secondary.fontSize! >
          stackFromScale;

  /// Lines reserved for the hint, beside the button and under the text.
  static const int hintLinesBeside = 2, hintLinesStacked = 3;

  /// From this card width (a tablet), a stacked card keeps only the lines
  /// the longest of the six hints takes: three would leave a hole.
  static const double measureFromWidth = 440;

  /// The most lines the hint takes in [width] in any language, so the height
  /// is the same in all of them.
  static int _longestHint(
    BuildContext context,
    TextStyle style,
    double width,
  ) => <int>[
    for (final Locale locale in AppLocalizations.supportedLocales)
      pageTryLineCount(
        context,
        lookupAppLocalizations(locale).pageTryEntryHint,
        style,
        width,
      ),
  ].reduce(math.max).clamp(1, hintLinesStacked);

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations t = context.l10n;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool stack = stacked(context, constraints.maxWidth);
        final TextStyle titleStyle = AppTypography.section;
        final TextStyle hintStyle = AppTypography.secondary.copyWith(
          color: ink.fg2,
        );
        // The title line: one line, scaled down rather than cut (like the
        // page titles), then the close button. The line is as high as the
        // button's 48 dp target, or as the title when that is higher.
        final double headerHeight = math.max(
          InkGeometry.androidTarget,
          InkSpacing.s12 + pageTryLinesHeight(context, titleStyle),
        );
        final Widget header = SizedBox(
          height: headerHeight,
          child: Row(
            children: <Widget>[
              const SizedBox(width: InkSpacing.s14),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(t.pageTryEntryTitle, style: titleStyle),
                  ),
                ),
              ),
              IconButton(
                key: closeKey,
                onPressed: onClose,
                tooltip: t.pageTryEntryClose,
                style: IconButton.styleFrom(
                  foregroundColor: ink.fg2,
                  fixedSize: const Size.square(InkGeometry.androidTarget),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: const RoundedRectangleBorder(
                    borderRadius: InkRadii.controlRadius,
                  ),
                ),
                icon: InkIcon(
                  InkIcons.x,
                  size: InkGeometry.mediumIcon,
                  color: ink.fg2,
                ),
              ),
            ],
          ),
        );
        final int hintLines = !stack
            ? hintLinesBeside
            : constraints.maxWidth < measureFromWidth
            ? hintLinesStacked
            : _longestHint(
                context,
                hintStyle,
                constraints.maxWidth -
                    2 * (InkSpacing.s14 + InkGeometry.border),
              );
        final Widget hint = SizedBox(
          height: pageTryLinesHeight(context, hintStyle, lines: hintLines),
          child: Text(
            t.pageTryEntryHint,
            style: hintStyle,
            maxLines: hintLines,
            overflow: TextOverflow.ellipsis,
          ),
        );
        // Secondary: the Swatches tab keeps its one primary for the detail.
        final Widget button = InkButton(
          key: buttonKey,
          variant: InkButtonVariant.secondary,
          label: t.pageTryEntryButton,
          icon: InkIcons.image,
          expand: stack,
          onPressed: onPressed,
        );
        return Container(
          key: cardKey,
          width: double.infinity,
          decoration: BoxDecoration(
            color: ink.surface,
            border: Border.all(color: ink.line, width: InkGeometry.border),
            borderRadius: InkRadii.cardRadius,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              header,
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  InkSpacing.s14,
                  0,
                  InkSpacing.s14,
                  InkSpacing.s12,
                ),
                child: stack
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          hint,
                          const SizedBox(height: InkSpacing.s12),
                          button,
                        ],
                      )
                    : Row(
                        children: <Widget>[
                          Expanded(child: hint),
                          const SizedBox(width: InkSpacing.s12),
                          button,
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
