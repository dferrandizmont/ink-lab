import 'package:flutter/material.dart';

import '../icons/ink_icons.dart';
import '../theme/app_typography.dart';
import '../theme/tokens.dart';

/// Button variants of design G (spec §4 "Buttons"). All are 8-radius
/// rectangles (small radius family), 44 high.
enum InkButtonVariant {
  /// `action` fill, `onAction` text.
  primary,

  /// Transparent with a 1 px `strong` border, `fg` text.
  secondary,

  /// Secondary drawn 36 high inside a 44 hit area, padding 0 14.
  smallSecondary,

  /// No fill or border, `action` text, padding 0 12.
  text,
}

/// A design G button: label in `button` type with an optional 16 icon
/// (leading, gap 8) and an optional trailing `caps` tag in `fg2` (used by
/// "Suggest with AI · OFF").
class InkButton extends StatelessWidget {
  const InkButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = InkButtonVariant.primary,
    this.icon,
    this.trailingIcon,
    this.tag,
    this.expand = false,
    this.loading = false,
    this.maxLines = 1,
  });

  const InkButton.secondary({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.trailingIcon,
    this.tag,
    this.expand = false,
    this.loading = false,
    this.maxLines = 1,
  }) : variant = InkButtonVariant.secondary;

  const InkButton.text({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.trailingIcon,
    this.tag,
    this.expand = false,
    this.loading = false,
    this.maxLines = 1,
  }) : variant = InkButtonVariant.text;

  final String label;

  /// Allow action labels in narrow empty states to wrap at large text sizes.
  final int? maxLines;
  final VoidCallback? onPressed;
  final InkButtonVariant variant;
  final InkIcons? icon;
  final InkIcons? trailingIcon;

  /// Trailing `caps` tag in `fg2`, e.g. "OFF".
  final String? tag;

  /// Stretches to the available width.
  final bool expand;

  /// Shows a spinner in place of the icon and disables the button.
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final bool small = variant == InkButtonVariant.smallSecondary;
    final double hPad = switch (variant) {
      InkButtonVariant.primary || InkButtonVariant.secondary => 16,
      InkButtonVariant.smallSecondary => 14,
      InkButtonVariant.text => 12,
    };
    final VoidCallback? effectiveOnPressed = loading ? null : onPressed;
    final List<Widget> children = <Widget>[
      if (loading) ...<Widget>[
        const SizedBox.square(
          dimension: InkGeometry.smallIcon,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 8),
      ] else if (icon != null) ...<Widget>[
        InkIcon(icon!, size: InkGeometry.smallIcon),
        const SizedBox(width: 8),
      ],
      Flexible(
        child: Text(
          label,
          maxLines: maxLines,
          softWrap: maxLines != 1,
          textAlign: maxLines == 1 ? TextAlign.start : TextAlign.center,
        ),
      ),
      if (tag != null) ...<Widget>[
        const SizedBox(width: 8),
        Text(
          AppTypography.caps(tag!),
          style: AppTypography.capsStyle.copyWith(color: ink.fg2),
        ),
      ],
      if (trailingIcon != null) ...<Widget>[
        const SizedBox(width: 8),
        InkIcon(trailingIcon!, size: InkGeometry.smallIcon),
      ],
    ];
    final Widget content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: children,
    );
    final ButtonStyle sizing = ButtonStyle(
      padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(horizontal: hPad),
      ),
      minimumSize: WidgetStatePropertyAll<Size>(
        Size(InkGeometry.target, small ? InkGeometry.chipHeight : 44),
      ),
      tapTargetSize: MaterialTapTargetSize.padded,
    );

    final Widget button = switch (variant) {
      InkButtonVariant.primary => FilledButton(
        onPressed: effectiveOnPressed,
        style: sizing,
        child: content,
      ),
      InkButtonVariant.secondary ||
      InkButtonVariant.smallSecondary => OutlinedButton(
        onPressed: effectiveOnPressed,
        style: sizing,
        child: content,
      ),
      InkButtonVariant.text => TextButton(
        onPressed: effectiveOnPressed,
        style: sizing,
        child: content,
      ),
    };
    return expand ? SizedBox(width: double.infinity, child: button) : button;
  }
}

/// A 44×44 icon button with the control radius: 1 px `strong` border when [outlined]
/// (favourite), borderless otherwise (sheet close, icon 20).
class InkIconButton extends StatelessWidget {
  const InkIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.outlined = false,
    this.selected = false,
    this.filledWhenSelected = true,
    this.paleWhenSelected = false,
    this.iconSize,
    this.color,
    this.scale = 1,
  });

  final InkIcons icon;
  final VoidCallback? onPressed;
  final String tooltip;
  final bool outlined;

  /// Grows the button and its glyph (1 is the usual 44 dp), for a screen that
  /// follows the text size so a small icon does not stand beside huge words.
  final double scale;

  /// Toggle state (e.g. favourite); fills the glyph when
  /// [filledWhenSelected].
  final bool selected;
  final bool filledWhenSelected;

  /// A `pale` square behind the glyph while [selected], for a toggle whose
  /// outline glyph says nothing by itself.
  final bool paleWhenSelected;
  final double? iconSize;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final Color fg = color ?? ink.fg;
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      isSelected: selected,
      style: IconButton.styleFrom(
        foregroundColor: fg,
        backgroundColor: selected && paleWhenSelected ? ink.pale : null,
        fixedSize: Size.square(InkGeometry.target * scale),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: InkRadii.controlRadius,
          side: outlined ? BorderSide(color: ink.strong) : BorderSide.none,
        ),
      ),
      icon: InkIcon(
        icon,
        size: (iconSize ?? (outlined ? 18 : InkGeometry.mediumIcon)) * scale,
        color: fg,
        filled: selected && filledWhenSelected,
      ),
    );
  }
}
