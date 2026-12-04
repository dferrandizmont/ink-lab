import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../icons/ink_icons.dart';
import '../theme/app_typography.dart';
import '../theme/tokens.dart';
import '../../l10n/l10n.dart';

/// The pill search field (spec §4 "Search field"): 48 high, padding 0 16,
/// `surface`, 1 px `strong` (`action` when focused), leading search icon 20
/// in `fg2`, gap 10, `body` input, `fg2` placeholder. A clear button appears
/// while there is text.
class InkSearchField extends StatefulWidget {
  const InkSearchField({
    super.key,
    this.controller,
    this.hintText,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.semanticLabel,
    this.focusNode,
    this.autofocus = false,
    this.textInputAction = TextInputAction.search,
  });

  final TextEditingController? controller;
  final String? hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Called after the clear button empties the field.
  final VoidCallback? onClear;
  final String? semanticLabel;
  final FocusNode? focusNode;
  final bool autofocus;
  final TextInputAction textInputAction;

  /// Shared with the Diary action slot, so switching segments keeps its size.
  static double heightFor(BuildContext context) {
    final double line =
        MediaQuery.textScalerOf(context).scale(AppTypography.body.fontSize!) *
        AppTypography.body.height!;
    final double height = line + 2 * InkSpacing.s12;
    return height > InkGeometry.fieldHeight ? height : InkGeometry.fieldHeight;
  }

  @override
  State<InkSearchField> createState() => _InkSearchFieldState();
}

class _InkSearchFieldState extends State<InkSearchField> {
  TextEditingController? _own;

  TextEditingController get _controller =>
      widget.controller ?? (_own ??= TextEditingController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  void _clear() {
    _controller.clear();
    widget.onChanged?.call('');
    widget.onClear?.call();
  }

  /// The style of the placeholder at a size that keeps it whole on one line:
  /// the text size of the field, or smaller when the words would not fit
  /// beside the search icon (a large text size, a narrow field), but never
  /// below [_minHintShare] of it. `null` when it fits as it is.
  TextStyle? _hintStyle(BuildContext context, double fieldWidth) {
    final String? hint = widget.hintText;
    if (hint == null || hint.isEmpty) return null;
    final double room = fieldWidth - _prefixWidth - _hintSlack;
    final double nominal = AppTypography.body.fontSize!;
    double widthAt(double share) {
      final TextPainter painter = TextPainter(
        text: TextSpan(
          text: hint,
          style: AppTypography.body.copyWith(fontSize: nominal * share),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final double width = painter.width;
      painter.dispose();
      return width;
    }

    // Never smaller than about 11 lp as drawn (the system's text size counted):
    // below that the placeholder is not worth reading, and the words are cut
    // with an ellipsis instead.
    final double drawnNominal = MediaQuery.textScalerOf(context).scale(nominal);
    final double floor = math.min(
      1,
      math.max(_minHintShare, _minHintDrawn / math.max(1, drawnNominal)),
    );
    double share = 1;
    // A few rounds: a text scaler that is not linear (iOS Dynamic Type) makes
    // a smaller size shrink less than the ratio of the widths says.
    for (int round = 0; round < 8; round++) {
      final double width = widthAt(share);
      if (width <= room || width <= 0) break;
      share = math.max(floor, share * room / width * 0.99);
      if (share == floor) break;
    }
    if (share == 1) return null;
    return TextStyle(fontSize: nominal * share);
  }

  /// The width of the search icon and the space around it.
  static const double _prefixWidth = 46;

  /// What the field keeps free beside the search icon for the placeholder (the
  /// decorator takes a few dp of its own, and a text scaler that is not
  /// linear measures a smaller size a little differently).
  static const double _hintSlack = 14;

  /// The smallest size, as drawn, the placeholder shrinks to.
  static const double _minHintDrawn = 11;

  /// The smallest share of the text size the placeholder shrinks to.
  static const double _minHintShare = 0.6;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: InkRadii.inputRadius,
      borderSide: BorderSide(color: color),
    );
    return Semantics(
      label: widget.semanticLabel,
      child: SizedBox(
        height: InkSearchField.heightFor(context),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints box) =>
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _controller,
                builder: (BuildContext context, TextEditingValue value, _) {
                  return TextField(
                    controller: _controller,
                    focusNode: widget.focusNode,
                    autofocus: widget.autofocus,
                    onChanged: widget.onChanged,
                    onSubmitted: widget.onSubmitted,
                    textInputAction: widget.textInputAction,
                    style: AppTypography.body.copyWith(color: ink.fg),
                    textAlignVertical: TextAlignVertical.center,
                    decoration: InputDecoration(
                      hintText: widget.hintText,
                      hintStyle: _hintStyle(context, box.maxWidth),
                      filled: true,
                      fillColor: ink.surface,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                      prefixIcon: Padding(
                        padding: const EdgeInsets.only(left: 16, right: 10),
                        child: InkIcon(
                          InkIcons.search,
                          size: InkGeometry.mediumIcon,
                          color: ink.fg2,
                        ),
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: _prefixWidth,
                        minHeight: 20,
                      ),
                      suffixIcon: value.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: context.l10n.commonClearSearch,
                              onPressed: _clear,
                              icon: InkIcon(
                                InkIcons.x,
                                size: InkGeometry.mediumIcon,
                                color: ink.fg2,
                              ),
                            ),
                      border: border(ink.strong),
                      enabledBorder: border(ink.strong),
                      focusedBorder: border(ink.action),
                    ),
                  );
                },
              ),
        ),
      ),
    );
  }
}
