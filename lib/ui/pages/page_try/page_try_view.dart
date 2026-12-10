import 'package:flutter/foundation.dart';

import '../../../core/color_vision.dart';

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
  final Uint8List out = Uint8List(rgba.length);
  final Map<int, int> seen = <int, int>{};
  for (var i = 0; i < rgba.length; i += 4) {
    final int source =
        0xff000000 | rgba[i] << 16 | rgba[i + 1] << 8 | rgba[i + 2];
    final int result = seen[source] ??= ColorVision.simulateInt(source, type);
    out[i] = result >> 16 & 255;
    out[i + 1] = result >> 8 & 255;
    out[i + 2] = result & 255;
    out[i + 3] = rgba[i + 3];
  }
  return out;
}
