import 'dart:typed_data';

import 'package:ink_lab/core/line_art/page_warp.dart' show PagePixels;
import 'package:ink_lab/core/color_utils.dart';

import 'chart_photo.dart' show encodePng;

/// A photo of a maker's chart, made for tests: swatches of known colours in a
/// grid on paper (spec §4.8). [colours] fill the grid row by row.
final class MakerChart {
  MakerChart._(this.png, this.width, this.height, this.cols, this.rows);

  final Uint8List png;
  final int width, height, cols, rows;

  static const int swatchSize = 110;

  /// The centre of swatch [i] as a fraction of the photo.
  ({double x, double y}) centre(int i) {
    final int c = i % cols, r = i ~/ cols;
    final double cellW = width / cols, cellH = height / rows;
    return (x: (c + 0.5) * cellW / width, y: (r + 0.5) * cellH / height);
  }

  /// Paper (`rrggbb`) behind the swatches.
  static MakerChart make(
    List<String> colours, {
    int cols = 3,
    String paper = 'f0f0f0',
    int width = 600,
    int height = 400,
  }) {
    final int rows = (colours.length + cols - 1) ~/ cols;
    final Uint8List rgba = Uint8List(width * height * 4);
    final RgbColor p = hexToRgb(paper);
    for (int i = 0; i < width * height; i++) {
      rgba[i * 4] = p.r;
      rgba[i * 4 + 1] = p.g;
      rgba[i * 4 + 2] = p.b;
      rgba[i * 4 + 3] = 255;
    }
    final double cellW = width / cols, cellH = height / rows;
    for (int i = 0; i < colours.length; i++) {
      final RgbColor c = hexToRgb(colours[i]);
      final int cx = ((i % cols + 0.5) * cellW).round();
      final int cy = ((i ~/ cols + 0.5) * cellH).round();
      for (int y = cy - swatchSize ~/ 2; y < cy + swatchSize ~/ 2; y++) {
        for (int x = cx - swatchSize ~/ 2; x < cx + swatchSize ~/ 2; x++) {
          final int k = (y * width + x) * 4;
          rgba[k] = c.r;
          rgba[k + 1] = c.g;
          rgba[k + 2] = c.b;
        }
      }
    }
    final PagePixels pixels = (rgba: rgba, width: width, height: height);
    return MakerChart._(encodePng(pixels), width, height, cols, rows);
  }
}
