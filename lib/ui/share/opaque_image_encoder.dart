import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// Encodes opaque RGBA pixels as an RGB PNG on a background isolate.
Future<Uint8List> encodeOpaquePng(Uint8List rgba, int width, int height) async {
  final TransferableTypedData pixels = TransferableTypedData.fromList(
    <Uint8List>[rgba],
  );
  final TransferableTypedData result = await Isolate.run(
    () => TransferableTypedData.fromList(<Uint8List>[
      _png(pixels.materialize().asUint8List(), width, height),
    ]),
  );
  return result.materialize().asUint8List();
}

/// Compresses opaque RGBA pixels as the RGB stream used by a PDF image.
Future<Uint8List> compressOpaqueRgb(
  Uint8List rgba,
  int width,
  int height,
) async {
  final TransferableTypedData pixels = TransferableTypedData.fromList(
    <Uint8List>[rgba],
  );
  final TransferableTypedData result = await Isolate.run(() {
    final Uint8List input = pixels.materialize().asUint8List();
    if (width <= 0 || height <= 0 || input.length != width * height * 4) {
      throw ArgumentError('Invalid image dimensions');
    }
    final Uint8List rgb = Uint8List(width * height * 3);
    for (int i = 0, j = 0; i < input.length; i += 4, j += 3) {
      rgb[j] = input[i];
      rgb[j + 1] = input[i + 1];
      rgb[j + 2] = input[i + 2];
    }
    return TransferableTypedData.fromList(<Uint8List>[
      Uint8List.fromList(ZLibCodec().encode(rgb)),
    ]);
  });
  return result.materialize().asUint8List();
}

Uint8List _png(Uint8List rgba, int width, int height) {
  if (width <= 0 || height <= 0 || rgba.length != width * height * 4) {
    throw ArgumentError('Invalid image dimensions');
  }
  // PNG Up filter exploits the large repeated white areas of a chart.
  final Uint8List filtered = Uint8List((width * 3 + 1) * height);
  int dst = 0;
  for (int y = 0; y < height; y++) {
    filtered[dst++] = 2;
    for (int x = 0; x < width; x++) {
      final int i = (y * width + x) * 4;
      for (int c = 0; c < 3; c++) {
        filtered[dst++] =
            (rgba[i + c] - (y == 0 ? 0 : rgba[i + c - width * 4])) & 255;
      }
    }
  }
  final BytesBuilder out = BytesBuilder(copy: false)
    ..add(<int>[137, 80, 78, 71, 13, 10, 26, 10]);
  void chunk(String type, List<int> data) {
    final Uint8List name = Uint8List.fromList(ascii.encode(type));
    final ByteData length = ByteData(4)..setUint32(0, data.length);
    out.add(length.buffer.asUint8List());
    out.add(name);
    out.add(data);
    int crc = 0xffffffff;
    for (final int b in name.followedBy(data)) {
      crc ^= b;
      for (int bit = 0; bit < 8; bit++) {
        crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
      }
    }
    final ByteData checksum = ByteData(4)..setUint32(0, crc ^ 0xffffffff);
    out.add(checksum.buffer.asUint8List());
  }

  final ByteData header = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  chunk('IHDR', header.buffer.asUint8List());
  chunk('IDAT', ZLibCodec().encode(filtered));
  chunk('IEND', <int>[]);
  return out.takeBytes();
}
