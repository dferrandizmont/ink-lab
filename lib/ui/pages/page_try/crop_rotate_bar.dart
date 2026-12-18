import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/tokens.dart';
import '../../widgets/ink_button.dart';
import 'page_try_metrics.dart' show pageTryControlScale;

/// The two buttons that turn a photo a quarter turn, with room for more
/// controls after them ("Reset" in Try on a page). It wraps rather than
/// squeezing a label at large text.
///
/// Shared by Try on a page and by reading a printed chart: both turn the photo
/// upright before the corners are placed.
class CropRotateBar extends StatelessWidget {
  const CropRotateBar({
    super.key,
    required this.onTurnLeft,
    required this.onTurnRight,
    this.leftKey = const ValueKey<String>('crop-turn-left'),
    this.rightKey = const ValueKey<String>('crop-turn-right'),
    this.trailing = const <Widget>[],
  });

  /// `null` disables both buttons' turn in that direction.
  final VoidCallback? onTurnLeft, onTurnRight;
  final Key leftKey, rightKey;

  /// Controls after the two buttons, in the same row.
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final double scale = pageTryControlScale(context);
    return Wrap(
      spacing: InkSpacing.s8,
      runSpacing: InkSpacing.s8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        InkIconButton(
          key: leftKey,
          icon: InkIcons.rotateCcw,
          tooltip: t.pageTryRotateLeft,
          outlined: true,
          scale: scale,
          onPressed: onTurnLeft,
        ),
        InkIconButton(
          key: rightKey,
          icon: InkIcons.rotateCw,
          tooltip: t.pageTryRotateRight,
          outlined: true,
          scale: scale,
          onPressed: onTurnRight,
        ),
        ...trailing,
      ],
    );
  }
}
