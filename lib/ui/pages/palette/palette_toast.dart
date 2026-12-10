import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../theme/tokens.dart';

/// A notice of the Palette page ("Palette changed", "Variation applied"…).
///
/// It floats over the page like the floating snack bar of the theme, but it
/// belongs to the page: it is laid out inside the page on every layout, so a
/// turn of the phone can never leave it off screen.
class PaletteToast {
  const PaletteToast({
    required this.id,
    required this.noticeKey,
    required this.message,
    required this.bottom,
    required this.onDismiss,
    this.onUndo,
  });

  /// Tells one notice from the next, even when both say the same.
  final int id;

  /// The key of the bar, which says what the notice is about.
  final String noticeKey;

  final String Function(AppLocalizations) message;

  /// How far over the bottom of the page the notice would like to sit, in
  /// logical pixels. Each layout keeps it inside the page.
  final double bottom;

  /// Called when the user swipes the notice away, as with a snack bar.
  final VoidCallback onDismiss;

  /// Brings back what the action changed; `null` when it cannot be undone.
  final VoidCallback? onUndo;
}

/// Draws the [toast] over the whole area of its parent [Stack], with the
/// entry and exit of a snack bar. Without a toast it is empty and takes no
/// part in hit testing.
class PaletteToastLayer extends StatefulWidget {
  const PaletteToastLayer({
    super.key,
    required this.toast,
    this.visible = true,
  });

  final PaletteToast? toast;

  /// Whether the page is on screen. A page that is not takes its notice away
  /// at once, without the exit, so it is not there when the page comes back.
  final bool visible;

  @override
  State<PaletteToastLayer> createState() => _PaletteToastLayerState();
}

class _PaletteToastLayerState extends State<PaletteToastLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  // What is drawn: the toast, and the one that just left while it fades out.
  PaletteToast? _shown;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((AnimationStatus status) {
      if (status == AnimationStatus.dismissed &&
          widget.toast == null &&
          _shown != null &&
          mounted) {
        setState(() => _shown = null);
      }
    });
    if (widget.toast != null) {
      _shown = widget.toast;
      WidgetsBinding.instance.addPostFrameCallback((_) => _enter());
    }
  }

  @override
  void didUpdateWidget(PaletteToastLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final PaletteToast? next = widget.toast;
    if (!widget.visible) {
      _shown = null;
      _controller.value = 0;
    } else if (next == null) {
      if (_shown != null) _leave();
    } else if (next.id != _shown?.id) {
      _shown = next;
      _enter();
    } else {
      _shown = next;
    }
  }

  void _enter() {
    if (!mounted) return;
    _controller.duration = InkMotion.accessible(
      context,
      const Duration(milliseconds: 250),
    );
    _controller.forward(from: 0);
  }

  void _leave() {
    _controller.reverseDuration = InkMotion.accessible(
      context,
      const Duration(milliseconds: 150),
    );
    _controller.reverse();
  }

  void _dismiss(PaletteToast toast) {
    toast.onDismiss();
    if (mounted) setState(() => _shown = null);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final PaletteToast? toast = _shown;
    if (toast == null) return const Positioned.fill(child: SizedBox.shrink());
    final EdgeInsets padding = MediaQuery.paddingOf(context);
    return Positioned.fill(
      child: IgnorePointer(
        // Leaving: nothing to press any more.
        ignoring: widget.toast == null,
        child: CustomSingleChildLayout(
          delegate: _PaletteToastLayout(
            bottom: toast.bottom,
            floor: padding.bottom,
            left: InkSpacing.pageMargin + padding.left,
            right: InkSpacing.pageMargin + padding.right,
          ),
          child: AnimatedBuilder(
            animation: _controller,
            // Only a fade: a notice that moves while it comes and goes could
            // leave the area the layout keeps it in.
            builder: (BuildContext context, Widget? child) => Opacity(
              opacity: Curves.easeOut.transform(_controller.value),
              child: child,
            ),
            // Swiped down, it goes, as a snack bar does.
            child: Dismissible(
              key: ValueKey<int>(toast.id),
              direction: widget.toast == null
                  ? DismissDirection.none
                  : DismissDirection.down,
              onDismissed: (DismissDirection _) => _dismiss(toast),
              child: PaletteToastBar(
                key: ValueKey<String>(toast.noticeKey),
                toast: toast,
                // The same for a screen reader, which cannot swipe it.
                onDismiss: () => _dismiss(toast),
                // Leaving, it can no longer be used by touch, key or reader.
                enabled: widget.toast != null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Puts the notice at the height it asks for, but always inside the area it
/// is given and above the bottom safe area, whatever its real height is.
class _PaletteToastLayout extends SingleChildLayoutDelegate {
  const _PaletteToastLayout({
    required this.bottom,
    required this.floor,
    required this.left,
    required this.right,
  });

  final double bottom, floor, left, right;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final double width = math.max(0, constraints.maxWidth - left - right);
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: constraints.maxHeight,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final double highest = math.max(0, size.height - childSize.height);
    final double above = math.min(math.max(bottom, floor), highest);
    return Offset(left, size.height - childSize.height - above);
  }

  @override
  bool shouldRelayout(_PaletteToastLayout old) =>
      old.bottom != bottom ||
      old.floor != floor ||
      old.left != left ||
      old.right != right;
}

/// The look of the floating snack bar of the theme, with the message and, for
/// an action that can be undone, the Undo button.
class PaletteToastBar extends StatelessWidget {
  const PaletteToastBar({
    super.key,
    required this.toast,
    this.onDismiss,
    this.enabled = true,
  });

  final PaletteToast toast;

  /// What a screen reader's "dismiss" does; the change is kept.
  final VoidCallback? onDismiss;

  /// Whether Undo and dismiss work; not while the notice fades out.
  final bool enabled;

  static const EdgeInsetsDirectional _textPadding =
      EdgeInsetsDirectional.symmetric(
        horizontal: InkSpacing.cardH,
        vertical: 14,
      );

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final SnackBarThemeData snackTheme = SnackBarTheme.of(context);
    final VoidCallback? onUndo = toast.onUndo;
    final Text text = Text(toast.message(context.l10n));
    return Semantics(
      container: true,
      liveRegion: true,
      onDismiss: enabled ? onDismiss : null,
      child: Material(
        color: snackTheme.backgroundColor ?? theme.colorScheme.inverseSurface,
        elevation: snackTheme.elevation ?? 6,
        shape: snackTheme.shape,
        clipBehavior: Clip.hardEdge,
        child: DefaultTextStyle(
          style:
              snackTheme.contentTextStyle ??
              theme.textTheme.bodyMedium ??
              const TextStyle(),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Expanded(
                  child: Padding(
                    padding: onUndo == null
                        ? _textPadding
                        // The button sets the height, as in a snack bar.
                        : const EdgeInsetsDirectional.only(
                            start: InkSpacing.cardH,
                          ),
                    child: text,
                  ),
                ),
                if (onUndo != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      end: InkSpacing.s4,
                    ),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: InkColors.of(context).pale,
                        shape: const RoundedRectangleBorder(
                          borderRadius: InkRadii.controlRadius,
                        ),
                      ),
                      onPressed: enabled ? onUndo : null,
                      child: Text(context.l10n.paletteUndoButton),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
