import 'package:flutter/material.dart';

import '../icons/ink_icons.dart';
import '../theme/app_typography.dart';
import '../theme/tokens.dart';
import 'ink_button.dart';

/// Empty and error states (spec §4): centred, max width 300, icon 24 `fg2`,
/// gap 8, `section` headline, gap 4, `secondary` line in `fg2`, gap 16, one
/// secondary button. Errors share the layout; no red fills, no illustrations.
///
/// A screen with more than one action (or custom ones) passes [actions]: they
/// are stacked full width under the text, [InkSpacing.buttonGap] apart, and
/// replace the single action.
///
/// A screen that has something better than an icon to show passes [leading]
/// (Match shows a small example photo): it takes the place of the icon, as wide
/// as the column, and a block gap separates it from the headline.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.title,
    this.message,
    this.icon = InkIcons.search,
    this.leading,
    this.actionLabel,
    this.onAction,
    this.primaryAction = false,
    this.actions = const <Widget>[],
    this.scrollable = false,
    this.maxWidth = 300,
  });

  /// Error variant (alert icon).
  const EmptyState.error({
    super.key,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.primaryAction = false,
    this.actions = const <Widget>[],
    this.scrollable = false,
    this.maxWidth = 300,
  }) : icon = InkIcons.alertCircle,
       leading = null;

  final String title;
  final String? message;
  final InkIcons icon;

  /// Shown instead of [icon], the width of the column.
  final Widget? leading;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// Draws the action as the primary (filled) button.
  final bool primaryAction;

  /// Full-width actions stacked under the text; when not empty they are drawn
  /// instead of [actionLabel] / [onAction].
  final List<Widget> actions;

  /// Enable when this state fills a bounded pane instead of a page scroll view.
  final bool scrollable;

  /// Widest the column gets: 300, unless a page with large text gives it more.
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final Widget content = Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (leading != null) ...<Widget>[
                SizedBox(width: double.infinity, child: leading),
                const SizedBox(height: InkSpacing.block),
              ] else ...<Widget>[
                InkIcon(icon, size: InkGeometry.iconSize, color: ink.fg2),
                const SizedBox(height: 8),
              ],
              Text(
                title,
                textAlign: TextAlign.center,
                style: AppTypography.section.copyWith(color: ink.fg),
              ),
              if (message != null) ...<Widget>[
                const SizedBox(height: 4),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: AppTypography.secondary.copyWith(color: ink.fg2),
                ),
              ],
              if (actions.isNotEmpty) ...<Widget>[
                const SizedBox(height: InkSpacing.block),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (int i = 0; i < actions.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(height: InkSpacing.buttonGap),
                      actions[i],
                    ],
                  ],
                ),
              ] else if (actionLabel != null && onAction != null) ...<Widget>[
                const SizedBox(height: 16),
                if (primaryAction)
                  InkButton(
                    label: actionLabel!,
                    onPressed: onAction,
                    maxLines: null,
                  )
                else
                  InkButton.secondary(
                    label: actionLabel!,
                    onPressed: onAction,
                    maxLines: null,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
    if (!scrollable) return content;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (!constraints.hasBoundedHeight) return content;
        return SingleChildScrollView(
          primary: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: content,
          ),
        );
      },
    );
  }
}
