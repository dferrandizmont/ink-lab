import 'package:flutter/widgets.dart';

/// Where the widget of [context] is on the screen, or `null` when it is not
/// there. The share popover of iPad and Mac points at it.
Rect? globalRectOf(BuildContext? context) {
  final RenderObject? box = context?.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}
