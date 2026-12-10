import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/line_art/line_art.dart';

typedef _SyntheticPhoto = ({
  String name,
  int width,
  int height,
  Uint8List rgba,
});

_SyntheticPhoto _photo(
  String name,
  int width,
  int height,
  (int, int, int) Function(int x, int y) rgb,
) {
  final rgba = Uint8List(width * height * 4);
  for (var y = 0, i = 0; y < height; y++) {
    for (var x = 0; x < width; x++, i += 4) {
      final (r, g, b) = rgb(x, y);
      rgba[i] = r;
      rgba[i + 1] = g;
      rgba[i + 2] = b;
      rgba[i + 3] = 255;
    }
  }
  return (name: name, width: width, height: height, rgba: rgba);
}

List<_SyntheticPhoto> _syntheticPhotos() => [
  _photo('papel cálido', 96, 64, (x, y) {
    final paper = 255 - x;
    final inside = x >= 16 && x < 64 && y >= 12 && y < 52;
    final stroke =
        inside &&
        (x < 19 || x >= 61 || y >= 49 || (y < 15 && (x < 39 || x >= 42)));
    if (stroke) return (20, 15, 9);
    if (x == 75 && y == 21) return (148, 138, 116);
    return (paper, paper - 10, paper - 32);
  }),
  _photo('sombra dura', 180, 140, (x, y) {
    final inside = x >= 65 && x < 115 && y >= 55 && y < 100;
    final stroke = inside && (x < 68 || x >= 112 || y < 58 || y >= 97);
    if (stroke) return (17, 17, 17);
    final paper = x >= 14 && x < 166 && y >= 12 && y < 128 ? 100 : 230;
    return (paper, paper, paper);
  }),
  _photo('negros sólidos y diagonal', 128, 80, (x, y) {
    if (y >= 20 && y < 60) {
      if (x >= 16 && x < 56) return (50, 50, 50);
      if (x >= 72 && x < 112) return (60, 60, 60);
    }
    if (x == y) return (0, 0, 0);
    if (x >= 112 && x < 115 && y >= 70 && y < 73) return (0, 0, 0);
    final paper = 230 - 40 * x ~/ 127;
    return (paper, paper, paper);
  }),
];

/// CRC-32 of the mask/grayscale bytes or the serialized labels.
int _crc32(Uint8List bytes) {
  var crc = 0xffffffff;
  for (final byte in bytes) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc >>> 1) ^ (crc.isOdd ? 0xedb88320 : 0);
    }
  }
  return crc ^ 0xffffffff;
}

/// CRC-32 with every label encoded as four little-endian bytes.
int _labelCrc32(Int32List labels) {
  final bytes = ByteData(labels.length * 4);
  for (var i = 0; i < labels.length; i++) {
    bytes.setInt32(i * 4, labels[i], Endian.little);
  }
  return _crc32(bytes.buffer.asUint8List());
}

void main() {
  // Captured with tool/ink_probe/line_art.dart before the extraction.
  // Columns are mask, gray and labels at k=0, 1, 2 and 3.
  const expected = [
    [0xcc039a91, 0xa2c6d825, 0x0e1f04cc, 0x0e1f04cc, 0x954964b5, 0x954964b5],
    [0x7b5eca1f, 0x7bac4341, 0xa4b59a3a, 0xa4b59a3a, 0xa4b59a3a, 0xa4b59a3a],
    [0x30e78fe6, 0xef1e6af8, 0x7fe29abe, 0x7fe29abe, 0x7fe29abe, 0x7fe29abe],
  ];
  for (final (index, photo) in _syntheticPhotos().indexed) {
    test('conserva los CRC-32 de la fase 0 en ${photo.name}', () {
      final lines = cleanLineArt(photo.rgba, photo.width, photo.height);
      final actual = [
        _crc32(lines.ink),
        _crc32(lines.gray),
        for (var k = 0; k <= 3; k++)
          _labelCrc32(
            buildZones(lines.ink, photo.width, photo.height, k: k).labels,
          ),
      ];
      expect(actual, expected[index]);
    });
  }
}
