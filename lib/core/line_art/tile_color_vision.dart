import 'dart:typed_data';

import '../color_vision.dart';

/// Simulates the RGB channels of a writable RGBA tile, preserving its alpha.
void simulateTileRgba(Uint8List rgba, ColorVisionType type) {
  final seen = <int, int>{};
  for (var i = 0; i < rgba.length; i += 4) {
    final source = 0xff000000 | rgba[i] << 16 | rgba[i + 1] << 8 | rgba[i + 2];
    final result = seen[source] ??= ColorVision.simulateInt(source, type);
    rgba[i] = result >> 16 & 255;
    rgba[i + 1] = result >> 8 & 255;
    rgba[i + 2] = result & 255;
  }
}
