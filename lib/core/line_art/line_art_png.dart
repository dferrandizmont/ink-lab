import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as image;

import 'tile_renderer.dart';

const int pageTryMaxPngBytes = 2000000;

/// Assembles a lazy sequence of rendered tiles in the encoder's RGBA buffer.
Uint8List encodeLineArtPng(int width, int height, Iterable<RgbaTile> tiles) {
  final original = image.Image(width: width, height: height, numChannels: 4);
  final rgba = original.toUint8List();
  for (final tile in tiles) {
    final left = tile.coordinates.x * tileSize;
    final top = tile.coordinates.y * tileSize;
    final rowBytes = tile.width * 4;
    for (var y = 0; y < tile.height; y++) {
      final start = (top + y) * original.rowStride + left * 4;
      rgba.setRange(start, start + rowBytes, tile.rgba, y * rowBytes);
    }
  }
  return encodePageTryPngImage(original);
}

/// Encodes without quantization, shrinking only if the PNG exceeds the cap.
Uint8List encodePageTryPngImage(image.Image original) {
  var page = original;
  var iteration = 0;
  for (;;) {
    final Uint8List bytes = image.encodePng(page);
    if (bytes.length <= pageTryMaxPngBytes) return bytes;
    final double scale = math.pow(0.8, ++iteration).toDouble();
    page = image.copyResize(
      original,
      width: math.max(1, (original.width * scale).floor()),
      height: math.max(1, (original.height * scale).floor()),
      interpolation: image.Interpolation.average,
    );
  }
}
