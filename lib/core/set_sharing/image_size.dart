import 'dart:typed_data';

/// The width and height an encoded image declares in its header, read without
/// decoding it: PNG, JPEG, GIF, BMP, WebP and HEIF/AVIF. `null` when the bytes
/// are none of these or the header is cut short.
({int width, int height})? encodedImageSize(Uint8List bytes) {
  final ByteData data = ByteData.sublistView(bytes);
  final int n = bytes.length;
  bool starts(List<int> magic, [int at = 0]) {
    if (n < at + magic.length) return false;
    for (int i = 0; i < magic.length; i++) {
      if (bytes[at + i] != magic[i]) return false;
    }
    return true;
  }

  // PNG: the IHDR chunk comes first.
  if (starts(const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    if (n < 24 || !starts(const <int>[0x49, 0x48, 0x44, 0x52], 12)) {
      return null;
    }
    return (width: data.getUint32(16), height: data.getUint32(20));
  }
  // JPEG: the first start-of-frame segment.
  if (starts(const <int>[0xFF, 0xD8])) return _jpegSize(bytes, data);
  // GIF: the logical screen.
  if (starts(const <int>[0x47, 0x49, 0x46, 0x38])) {
    if (n < 10) return null;
    return (
      width: data.getUint16(6, Endian.little),
      height: data.getUint16(8, Endian.little),
    );
  }
  // BMP: the info header (a negative height is a top-down image).
  if (starts(const <int>[0x42, 0x4D])) {
    if (n < 26) return null;
    return (
      width: data.getInt32(18, Endian.little).abs(),
      height: data.getInt32(22, Endian.little).abs(),
    );
  }
  // WebP: RIFF....WEBP and one of its three chunk kinds.
  if (starts(const <int>[0x52, 0x49, 0x46, 0x46]) &&
      starts(const <int>[0x57, 0x45, 0x42, 0x50], 8)) {
    if (n < 30) return null;
    if (starts(const <int>[0x56, 0x50, 0x38, 0x20], 12)) {
      // VP8 (lossy): 14-bit sizes after the frame tag.
      return (
        width: data.getUint16(26, Endian.little) & 0x3FFF,
        height: data.getUint16(28, Endian.little) & 0x3FFF,
      );
    }
    if (starts(const <int>[0x56, 0x50, 0x38, 0x4C], 12)) {
      // VP8L (lossless): 14-bit sizes minus one, packed.
      final int bits = data.getUint32(21, Endian.little);
      return (width: (bits & 0x3FFF) + 1, height: ((bits >> 14) & 0x3FFF) + 1);
    }
    if (starts(const <int>[0x56, 0x50, 0x38, 0x58], 12)) {
      // VP8X (extended): 24-bit canvas sizes minus one.
      int u24(int at) =>
          bytes[at] | (bytes[at + 1] << 8) | (bytes[at + 2] << 16);
      return (width: u24(24) + 1, height: u24(27) + 1);
    }
    return null;
  }
  // HEIF/AVIF: an `ftyp` box, then the largest `ispe` (image spatial extent)
  // property in the metadata.
  if (starts(const <int>[0x66, 0x74, 0x79, 0x70], 4)) return _heifSize(bytes);
  return null;
}

({int width, int height})? _jpegSize(Uint8List bytes, ByteData data) {
  int at = 2;
  while (at + 4 <= bytes.length) {
    if (bytes[at] != 0xFF) return null;
    int marker = bytes[at + 1];
    // Fill bytes before a marker.
    while (marker == 0xFF && at + 2 < bytes.length) {
      at++;
      marker = bytes[at + 1];
    }
    if (marker == 0xD8 || (marker >= 0xD0 && marker <= 0xD7) || marker == 1) {
      at += 2;
      continue;
    }
    if (marker == 0xD9 || marker == 0xDA) return null; // No frame before data.
    if (at + 4 > bytes.length) return null;
    final int length = data.getUint16(at + 2);
    if (length < 2) return null;
    final bool frame =
        marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (frame) {
      if (at + 9 > bytes.length) return null;
      return (height: data.getUint16(at + 5), width: data.getUint16(at + 7));
    }
    at += 2 + length;
  }
  return null;
}

({int width, int height})? _heifSize(Uint8List bytes) {
  // The metadata sits at the start; a size anywhere in the first 1 MB counts.
  final int end = bytes.length < (1 << 20) ? bytes.length : 1 << 20;
  final ByteData data = ByteData.sublistView(bytes);
  ({int width, int height})? largest;
  for (int i = 4; i + 16 <= end; i++) {
    if (bytes[i] == 0x69 &&
        bytes[i + 1] == 0x73 &&
        bytes[i + 2] == 0x70 &&
        bytes[i + 3] == 0x65) {
      final int width = data.getUint32(i + 8);
      final int height = data.getUint32(i + 12);
      if (largest == null || width * height > largest.width * largest.height) {
        largest = (width: width, height: height);
      }
    }
  }
  return largest;
}
