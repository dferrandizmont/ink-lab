import 'package:flutter/foundation.dart';

import '../../../core/color_vision.dart';
import '../../../core/line_art/tile_color_vision.dart';

/// How the painted page is looked at: as it is, in greys (the value view) or
/// as a dichromat sees it. Both are explicit switches the user turns on; the
/// page never starts in one of them and never keeps one when it is left.
@immutable
final class PageTryView {
  const PageTryView({this.values = false, this.vision});

  /// The page as the markers are.
  static const PageTryView normal = PageTryView();

  /// The greys view: only the lightness of each colour is left.
  final bool values;

  /// The colour vision simulated, or `null`.
  final ColorVisionType? vision;

  /// Whether the pixels of the page differ from the markers' colours.
  bool get active => values || vision != null;

  /// The simulation that applies, or `null` when the view is [normal].
  ColorVisionType? get simulation =>
      values ? ColorVisionType.achromatopsia : vision;

  /// The greys view on or off; turning it on turns the other one off.
  PageTryView withValues(bool on) =>
      on ? const PageTryView(values: true) : PageTryView(vision: vision);

  /// A colour vision (or none); choosing one turns the greys view off.
  PageTryView withVision(ColorVisionType? type) =>
      PageTryView(values: type == null && values, vision: type);

  @override
  bool operator ==(Object other) =>
      other is PageTryView && other.values == values && other.vision == vision;

  @override
  int get hashCode => Object.hash(values, vision);
}

/// [rgba] seen through [view]: a copy with every pixel simulated, or [rgba]
/// itself for the normal view. Only the simulation's own maths is used
/// (`ColorVision`), the same as the Palette's colour vision preview.
Uint8List applyPageTryView(Uint8List rgba, PageTryView view) {
  final ColorVisionType? type = view.simulation;
  if (type == null) return rgba;
  final out = Uint8List.fromList(rgba);
  simulateTileRgba(out, type);
  return out;
}
