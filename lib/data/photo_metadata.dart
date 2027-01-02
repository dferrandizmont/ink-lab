import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

/// Recognizes the HEIF file-type box used by HEIC and related still images.
bool looksLikeHeif(Uint8List bytes) {
  if (bytes.length < 16 || !_startsWith(bytes, 4, 'ftyp')) return false;
  final int end = ByteData.sublistView(bytes).getUint32(0);
  if (end < 16 || end > bytes.length) return false;
  const brands = {'heic', 'heix', 'hevc', 'hevx', 'mif1', 'msf1'};
  for (var offset = 8; offset + 4 <= end; offset += 4) {
    if (offset == 12) continue; // Minor version, between the brands.
    if (brands.contains(String.fromCharCodes(bytes, offset, offset + 4))) {
      return true;
    }
  }
  return false;
}

/// Keeps only image data and the information needed to display it. JPEG, PNG
/// and WebP can keep their compressed pixels. A photo with broken framing
/// can still be recovered if the platform codec can read its pixels.
Future<Uint8List> stripPhotoMetadata(Uint8List bytes) async {
  final bool jpeg = _startsWith(bytes, 0, '\xff\xd8');
  final bool png = _startsWith(bytes, 0, '\x89PNG\r\n\x1a\n');
  final bool webp =
      _startsWith(bytes, 0, 'RIFF') && _startsWith(bytes, 8, 'WEBP');
  if (!(jpeg || png || webp)) {
    final bool heif = looksLikeHeif(bytes);
    if (heif) _checkHeifDimensions(bytes);
    return _processPixels(bytes, reencode: true, opaqueJpeg: heif);
  }
  // Android's platform fallback can begin decoding while it reports the
  // descriptor size. Check compressed headers before calling any codec.
  if (jpeg) {
    _checkJpegDimensions(bytes);
  } else if (png) {
    final data = ByteData.sublistView(bytes);
    if (bytes.length < 33 ||
        data.getUint32(8) != 13 ||
        !_startsWith(bytes, 12, 'IHDR')) {
      throw const FormatException('Invalid PNG dimensions');
    }
    _checkDimensions(data.getUint32(16), data.getUint32(20));
  } else {
    _checkWebPDimensions(bytes);
  }
  try {
    if (jpeg) {
      final (clean, orientation, skipped) = _stripJpeg(bytes);
      // Flutter's codec applies JPEG orientation in widgets and sampling.
      // A file with stray bytes was damaged: decode a frame before keeping it.
      return await _processPixels(
        orientation == 1 ? clean : _withJpegOrientation(clean, orientation),
        decodeFrame: skipped,
      );
    }
    final (clean, orientation) = png ? _stripPng(bytes) : _stripWebP(bytes);
    // The shared codec can ignore eXIf in PNG. Bake the orientation for
    // PNG and WebP to keep it consistent across codecs and platforms.
    return await _processPixels(
      clean,
      reencode: orientation != 1,
      orientation: orientation,
      opaqueJpeg: orientation != 1,
    );
  } on FormatException {
    return _recoverPixels(bytes, jpeg: jpeg, png: png);
  }
}

Future<Uint8List> _recoverPixels(
  Uint8List bytes, {
  required bool jpeg,
  required bool png,
}) async {
  // Repair common framing errors for the decoder. Recovery always emits a
  // new image from decoded pixels, even if the repaired framing is valid.
  if (jpeg) {
    final repaired = _appendTrailer(bytes, '\xff\xd9');
    return _processPixels(repaired, reencode: true, opaqueJpeg: true);
  }
  final Uint8List repaired;
  if (png) {
    repaired = _appendTrailer(bytes, '\x00\x00\x00\x00IEND\xaeB\x60\x82');
  } else {
    repaired = Uint8List.fromList(bytes);
    ByteData.sublistView(repaired)
        .setUint32(4, bytes.length - 8, Endian.little);
  }
  // When the repaired container can be parsed, apply its original orientation
  // explicitly. The platform codecs differ in their use of PNG and WebP EXIF.
  try {
    final (clean, orientation) = png
        ? _stripPng(repaired)
        : _stripWebP(repaired);
    return await _processPixels(
      clean,
      reencode: true,
      orientation: orientation,
      opaqueJpeg: !png || orientation != 1,
    );
  } on FormatException {
    return _processPixels(bytes, reencode: true, opaqueJpeg: !png);
  }
}

Uint8List _appendTrailer(Uint8List bytes, String trailer) {
  if (_startsWith(bytes, bytes.length - trailer.length, trailer)) return bytes;
  return (BytesBuilder(copy: false)
        ..add(bytes)
        ..add(trailer.codeUnits))
      .takeBytes();
}

const _jpegSofMarkers = {
  0xc0,
  0xc1,
  0xc2,
  0xc3,
  0xc5,
  0xc6,
  0xc7,
  0xc9,
  0xca,
  0xcb,
  0xcd,
  0xce,
  0xcf,
};

// SOFn, DHT, DAC, DQT, DRI, SOS and DNL.
const _jpegImageMarkers = {
  ..._jpegSofMarkers,
  0xc4,
  0xcc,
  0xdb,
  0xdd,
  0xda,
  0xdc,
};

(Uint8List, int, bool) _stripJpeg(Uint8List bytes) {
  final out = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(bytes, 0, 2));
  final data = ByteData.sublistView(bytes);
  var orientation = 1;
  var offset = 2;
  var scanStart = 0;
  var inScan = false;
  var sawScan = false;
  var skipped = false;
  while (offset < bytes.length) {
    // Outside a scan, skip stray bytes before the next marker as libjpeg does
    // ("extraneous bytes before marker"). They are not copied, so the clean
    // JPEG is well formed for stricter codecs (Android and Linux reject it).
    final int start = bytes.indexOf(0xff, offset);
    if (start < 0) break;
    if (!inScan && start != offset) skipped = true;
    var code = start + 1;
    while (code < bytes.length && bytes[code] == 0xff) {
      code++;
    }
    if (code == bytes.length) break;
    final int marker = bytes[code];
    if (inScan && (marker == 0 || (marker >= 0xd0 && marker <= 0xd7))) {
      // Byte stuffing and restart markers are part of the compressed scan.
      offset = code + 1;
      continue;
    }
    if (inScan) {
      out.add(Uint8List.sublistView(bytes, scanStart, start));
    }
    if (marker == 0xd9 && sawScan) {
      out.add(Uint8List.sublistView(bytes, start, code + 1));
      return (
        out.length == bytes.length ? bytes : out.takeBytes(),
        orientation,
        skipped,
      );
    }
    if (marker < 0xc0 || (marker >= 0xd0 && marker <= 0xd9)) break;
    if (code + 3 > bytes.length) break;
    final int size = data.getUint16(code + 1);
    final int end = code + 1 + size;
    if (size < 2 || end > bytes.length) break;
    final int payload = code + 3;
    if (marker == 0xe1 &&
        end - payload >= 6 &&
        _startsWith(bytes, payload, 'Exif\x00\x00')) {
      orientation = _exifOrientation(data, payload + 6, end) ?? orientation;
    }
    // Keep color interpretation markers and discard the other APP segments
    // (including XMP, IPTC and secondary images), comments and all trailers.
    if (_jpegImageMarkers.contains(marker) ||
        marker == 0xe0 &&
            size == 16 &&
            _startsWith(bytes, payload, 'JFIF\x00') ||
        marker == 0xe2 &&
            size >= 16 &&
            _startsWith(bytes, payload, 'ICC_PROFILE\x00') ||
        marker == 0xee && size == 14 && _startsWith(bytes, payload, 'Adobe')) {
      out.add(Uint8List.sublistView(bytes, start, end));
    }
    inScan = marker == 0xda;
    sawScan |= inScan;
    if (inScan) scanStart = end;
    offset = end;
  }
  throw const FormatException('The JPEG is incomplete or invalid');
}

Uint8List _withJpegOrientation(Uint8List bytes, int orientation) {
  // Keep the JFIF segment first when present. The new EXIF has a single SHORT
  // in IFD0, no sub-IFDs and no next IFD.
  final int offset = _startsWith(bytes, 2, '\xff\xe0\x00\x10JFIF\x00') ? 20 : 2;
  const String header = '\xff\xe1\x00\x22Exif\x00\x00';
  final tiff = ByteData(26)
    ..setUint16(0, 0x4d4d)
    ..setUint16(2, 42)
    ..setUint32(4, 8)
    ..setUint16(8, 1)
    ..setUint16(10, 0x0112)
    ..setUint16(12, 3)
    ..setUint32(14, 1)
    ..setUint16(18, orientation);
  return (BytesBuilder(copy: false)
        ..add(Uint8List.sublistView(bytes, 0, offset))
        ..add(header.codeUnits)
        ..add(tiff.buffer.asUint8List())
        ..add(Uint8List.sublistView(bytes, offset)))
      .takeBytes();
}

// PNG chunks that describe pixels, color, aspect ratio or animation.
const _pngImageChunks = {
  'IHDR',
  'PLTE',
  'IDAT',
  'IEND',
  'tRNS',
  'cHRM',
  'gAMA',
  'iCCP',
  'sBIT',
  'sRGB',
  'cICP',
  'mDCV',
  'cLLI',
  'bKGD',
  'pHYs',
  'acTL',
  'fcTL',
  'fdAT',
};

(Uint8List, int) _stripPng(Uint8List bytes) {
  final out = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(bytes, 0, 8));
  final data = ByteData.sublistView(bytes);
  var orientation = 1;
  var offset = 8;
  while (offset + 12 <= bytes.length) {
    final int size = data.getUint32(offset);
    final int payload = offset + 8;
    final int end = payload + size + 4;
    if (end > bytes.length) break;
    final String type = String.fromCharCodes(bytes, offset + 4, payload);
    if (type == 'IEND' && size != 0) break;
    if (type == 'eXIf') {
      orientation = _exifOrientation(data, payload, end - 4) ?? orientation;
    }
    if (_pngImageChunks.contains(type)) {
      out.add(Uint8List.sublistView(bytes, offset, end));
    }
    if (type == 'IEND') {
      return (
        out.length == bytes.length ? bytes : out.takeBytes(),
        orientation,
      );
    }
    offset = end;
  }
  throw const FormatException('The PNG is incomplete or invalid');
}

const _webpImageChunks = {
  'VP8 ',
  'VP8L',
  'VP8X',
  'ALPH',
  'ICCP',
  'ANIM',
  'ANMF',
};

(Uint8List, int) _stripWebP(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final int limit = data.getUint32(4, Endian.little) + 8;
  if (limit != bytes.length) throw const FormatException('Invalid WebP size');
  final out = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(bytes, 0, 12));
  var orientation = 1;
  var offset = 12;
  while (offset + 8 <= limit) {
    final int size = data.getUint32(offset + 4, Endian.little);
    final int payload = offset + 8;
    final int end = payload + size + (size.isOdd ? 1 : 0);
    if (end > limit) throw const FormatException('Invalid WebP chunk size');
    final String type = String.fromCharCodes(bytes, offset, offset + 4);
    if (type == 'EXIF') {
      final int tiff = size >= 6 && _startsWith(bytes, payload, 'Exif\x00\x00')
          ? payload + 6
          : payload;
      orientation = _exifOrientation(data, tiff, payload + size) ?? orientation;
    } else if (_webpImageChunks.contains(type)) {
      final chunk = Uint8List.sublistView(bytes, offset, end);
      if (type == 'VP8X' && size == 10) {
        final copy = Uint8List.fromList(chunk);
        copy[8] &= ~0x0c; // EXIF and XMP flags.
        out.add(copy);
      } else {
        out.add(chunk);
      }
    }
    offset = end;
  }
  if (offset != limit) throw const FormatException('Invalid WebP chunks');
  final Uint8List clean = out.takeBytes();
  ByteData.sublistView(clean).setUint32(4, clean.length - 8, Endian.little);
  return (clean, orientation);
}

// Orientation is a SHORT in TIFF IFD0. There is no need to read the GPS IFD,
// thumbnails or any other offsets from the original metadata.
int? _exifOrientation(ByteData data, int start, int end) {
  if (end - start < 8) return null;
  final Endian endian;
  switch (data.getUint16(start)) {
    case 0x4949:
      endian = Endian.little;
    case 0x4d4d:
      endian = Endian.big;
    default:
      return null;
  }
  if (data.getUint16(start + 2, endian) != 42) return null;
  final int ifd = start + data.getUint32(start + 4, endian);
  if (ifd < start + 8 || ifd + 2 > end) return null;
  final int count = data.getUint16(ifd, endian);
  for (
    var i = 0, entry = ifd + 2;
    i < count && entry + 12 <= end;
    i++, entry += 12
  ) {
    if (data.getUint16(entry, endian) != 0x0112 ||
        data.getUint16(entry + 2, endian) != 3 ||
        data.getUint32(entry + 4, endian) != 1) {
      continue;
    }
    final int value = data.getUint16(entry + 8, endian);
    return value >= 1 && value <= 8 ? value : null;
  }
  return null;
}

bool _startsWith(Uint8List bytes, int offset, String signature) {
  if (offset < 0 || offset + signature.length > bytes.length) return false;
  for (var i = 0; i < signature.length; i++) {
    if (bytes[offset + i] != signature.codeUnitAt(i)) return false;
  }
  return true;
}

const int _maxPhotoPixels = 50 * 1000 * 1000;
const int _maxReencodeSide = 4096;

void _checkDimensions(int width, int height) {
  if (width <= 0 || height <= 0 || width > _maxPhotoPixels ~/ height) {
    throw const FormatException('The photo is too large to decode');
  }
}

void _checkJpegDimensions(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  var offset = 2;
  while (offset < bytes.length) {
    final int start = bytes.indexOf(0xff, offset);
    if (start < 0) break;
    var code = start + 1;
    while (code < bytes.length && bytes[code] == 0xff) {
      code++;
    }
    if (code == bytes.length) break;
    final int marker = bytes[code];
    if (marker == 0xda || marker == 0xd9) break;
    if (marker == 0 || marker == 1 || (marker >= 0xd0 && marker <= 0xd8)) {
      offset = code + 1;
      continue;
    }
    if (code + 3 > bytes.length) break;
    final int size = data.getUint16(code + 1);
    offset = code + 1 + size;
    if (size < 2 || offset > bytes.length) break;
    if (_jpegSofMarkers.contains(marker) && size >= 8) {
      _checkDimensions(data.getUint16(code + 6), data.getUint16(code + 4));
      return;
    }
  }
  throw const FormatException('Invalid JPEG dimensions');
}

void _checkWebPDimensions(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  if (!_checkWebPChunks(bytes, data, 12, bytes.length, canvas: true)) {
    throw const FormatException('Invalid WebP dimensions');
  }
}

bool _checkWebPChunks(
  Uint8List bytes,
  ByteData data,
  int offset,
  int limit, {
  required bool canvas,
}) {
  int uint24(int at) => data.getUint16(at, Endian.little) | bytes[at + 2] << 16;
  var found = false;
  while (offset + 8 <= limit) {
    final int size = data.getUint32(offset + 4, Endian.little);
    final int payload = offset + 8;
    final int end = payload + size;
    if (end > limit) break;
    final String type = String.fromCharCodes(bytes, offset, offset + 4);
    if (type == 'VP8X' && size >= 10 && canvas) {
      _checkDimensions(1 + uint24(payload + 4), 1 + uint24(payload + 7));
    } else if (type == 'VP8 ' && size >= 10) {
      _checkDimensions(
        data.getUint16(payload + 6, Endian.little) & 0x3fff,
        data.getUint16(payload + 8, Endian.little) & 0x3fff,
      );
      found = true;
    } else if (type == 'VP8L' && size >= 5) {
      final int dimensions = data.getUint32(payload + 1, Endian.little);
      _checkDimensions(
        1 + (dimensions & 0x3fff),
        1 + ((dimensions >> 14) & 0x3fff),
      );
      found = true;
    } else if (type == 'ANMF' && size >= 16 && canvas) {
      _checkDimensions(1 + uint24(payload + 6), 1 + uint24(payload + 9));
      if (!_checkWebPChunks(bytes, data, payload + 16, end, canvas: false)) {
        throw const FormatException('Invalid WebP frame dimensions');
      }
      found = true;
    }
    offset = end + (size.isOdd ? 1 : 0);
  }
  return found;
}

void _checkHeifDimensions(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  const containers = ['meta', 'iprp', 'ipco', 'ispe'];
  bool checkBoxes(int offset, int limit, int depth) {
    var found = false;
    while (offset + 8 <= limit) {
      final int size32 = data.getUint32(offset);
      final int header = size32 == 1 ? 16 : 8;
      if (offset + header > limit) break;
      final int size = switch (size32) {
        0 => limit - offset,
        1 => data.getUint64(offset + 8),
        _ => size32,
      };
      if (size < header || size > limit - offset) break;
      final int end = offset + size;
      if (_startsWith(bytes, offset + 4, containers[depth])) {
        final int payload = offset + header;
        if (depth == containers.length - 1) {
          if (end - payload < 12) break;
          _checkDimensions(
            data.getUint32(payload + 4),
            data.getUint32(payload + 8),
          );
          found = true;
        } else {
          found |= checkBoxes(payload + (depth == 0 ? 4 : 0), end, depth + 1);
        }
      }
      offset = end;
    }
    return found;
  }

  if (!checkBoxes(0, bytes.length, 0)) {
    throw const FormatException('Invalid HEIF dimensions');
  }
}

Future<Uint8List> _processPixels(
  Uint8List bytes, {
  bool reencode = false,
  int orientation = 1,
  bool opaqueJpeg = false,
  bool decodeFrame = false,
}) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  late final ({TransferableTypedData bytes, int width, int height}) raw;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final int width = descriptor.width;
    final int height = descriptor.height;
    _checkDimensions(width, height);
    if (!reencode && !decodeFrame) return bytes;
    final int longest = math.max(width, height);
    final double scale = math.min(1, _maxReencodeSide / longest);
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (width * scale).round()),
      targetHeight: math.max(1, (height * scale).round()),
    );
    image = (await codec.getNextFrame()).image;
    if (!reencode) return bytes;
    final ByteData? pixels = await image.toByteData(
      format: orientation == 1 && !opaqueJpeg
          ? ui.ImageByteFormat.png
          : ui.ImageByteFormat.rawStraightRgba,
    );
    if (pixels == null) throw const FormatException('The photo has no pixels');
    final Uint8List data = Uint8List.sublistView(pixels);
    if (orientation == 1 && !opaqueJpeg) {
      return data;
    }
    raw = (
      bytes: TransferableTypedData.fromList([data]),
      width: image.width,
      height: image.height,
    );
  } on FormatException {
    rethrow;
  } on Exception {
    throw const FormatException('The photo cannot be decoded');
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
  try {
    return await _encodeInIsolate(
      raw.bytes,
      raw.width,
      raw.height,
      orientation,
      opaqueJpeg,
    );
  } catch (_) {
    // An error of the other isolate arrives as an Error, not an Exception.
    throw const FormatException('The photo pixels could not be encoded');
  }
}

Future<Uint8List> _encodeInIsolate(
  TransferableTypedData pixels,
  int width,
  int height,
  int orientation,
  bool opaqueJpeg,
) => Isolate.run(() {
  final ByteBuffer buffer = pixels.materialize();
  final raw = img.Image.fromBytes(
    width: width,
    height: height,
    bytes: buffer,
    numChannels: 4,
  );
  var upright = raw;
  if (orientation != 1) {
    raw.exif.imageIfd.orientation = orientation;
    upright = img.bakeOrientation(raw)..exif.clear();
  }
  final Uint8List rgba = buffer.asUint8List();
  bool isOpaque = opaqueJpeg;
  for (var i = 3; isOpaque && i < rgba.length; i += 4) {
    isOpaque = rgba[i] == 255;
  }
  return isOpaque
      ? img.encodeJpg(upright, quality: 90, chroma: img.JpegChroma.yuv420)
      : img.encodePng(upright);
});
