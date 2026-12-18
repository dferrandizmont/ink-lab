import 'dart:typed_data';

import 'image_size.dart';

/// The largest encoded image the import reads: well above a phone screenshot
/// (a 1440 × 3200 PNG is a few MB) or a camera photo, far below what would
/// strain the phone's memory.
const int setQrMaxImageBytes = 40 * 1024 * 1024;

/// The most pixels an image the import reads may declare: 24 MP (a
/// 1440 × 3200 screenshot is 4.6 MP, a set card 1.5 MP, a long scrolling
/// screenshot 1080 × 20,000 is 21.6 MP). Decoding is refused above it, so a
/// small file that declares a huge image (a decompression bomb) never
/// reaches the decoder.
const int setQrMaxImagePixels = 24000000;

/// The largest QR version a set card may use (spec §8.5, R2-Q4): 137 modules,
/// 7 px each in the card's 1,015 px block with the quiet zone.
const int setQrMaxVersion = 30;

/// Modules across a QR symbol of [version], without the quiet zone.
int qrDimensionOf(int version) => 17 + 4 * version;

/// One QR symbol as a square of modules, without the quiet zone.
final class QrMatrix {
  QrMatrix(this.dimension, this.modules) {
    if (dimension < 21 || (dimension - 17) % 4 != 0) {
      throw ArgumentError.value(dimension, 'dimension', 'Not a QR size');
    }
    if (modules.length != dimension * dimension) {
      throw ArgumentError.value(modules.length, 'modules', 'Wrong length');
    }
  }

  /// Modules across.
  final int dimension;

  /// One byte per module, row by row: non-zero is dark.
  final Uint8List modules;

  /// The QR version, 1–40.
  int get version => (dimension - 17) ~/ 4;

  bool isDark(int x, int y) => modules[y * dimension + x] != 0;
}

/// Turns the text of one card into a QR symbol at level M, in the smallest
/// version that holds it. Throws [QrCapacityException] when it needs more than
/// [setQrMaxVersion].
abstract interface class QrImageWriter {
  Future<QrMatrix> encode(String text);
}

/// The text does not fit a set card's QR code.
final class QrCapacityException implements Exception {
  const QrCapacityException(this.version);

  /// The version the text needed.
  final int version;

  @override
  String toString() => 'QrCapacityException(version $version)';
}

/// Reads the QR codes in one encoded image (PNG, JPEG…), however many there
/// are: their texts, each once, in the order they were found. An image without
/// any is an empty list. Throws [QrImageUnreadable] when the bytes are not an
/// image the reader can open.
abstract interface class QrImageReader {
  Future<List<String>> read(Uint8List encodedImage);
}

/// The bytes are not an image the reader can open.
class QrImageUnreadable implements Exception {
  const QrImageUnreadable([this.message = '']);

  final String message;

  @override
  String toString() => 'QrImageUnreadable($message)';
}

/// The image is over [setQrMaxImageBytes] or declares more than
/// [setQrMaxImagePixels]: it is refused before it is decoded.
final class QrImageTooBig extends QrImageUnreadable {
  const QrImageTooBig([super.message]);

  @override
  String toString() => 'QrImageTooBig($message)';
}

/// Checks [encodedImage] against the import's budget from its header alone:
/// throws [QrImageTooBig] above it and [QrImageUnreadable] when the header
/// says nothing readable.
void checkQrImageBudget(Uint8List encodedImage) {
  if (encodedImage.length > setQrMaxImageBytes) {
    throw QrImageTooBig('${encodedImage.length} bytes');
  }
  final ({int width, int height})? size = encodedImageSize(encodedImage);
  if (size == null || size.width <= 0 || size.height <= 0) {
    throw const QrImageUnreadable('not a PNG, JPEG, GIF, BMP, WebP or HEIF');
  }
  if (size.width * size.height > setQrMaxImagePixels) {
    throw QrImageTooBig('${size.width} × ${size.height}');
  }
}

/// How one search of an image turns it into black and white (spec §8.6).
enum QrReadPass {
  /// A threshold from each pixel's neighbourhood: uneven light, photos.
  local,

  /// One threshold from the histogram: dark-mode screenshots, flat cards.
  global,

  /// The local threshold on a cleaned-up copy: soft, blurred or worn codes.
  denoise,
}

/// What one pass found: the texts it decoded and how many symbols it saw but
/// could not decode.
final class QrPassResult {
  const QrPassResult(this.texts, {this.unread = 0});

  final List<String> texts;
  final int unread;
}

/// One pass of a QR engine over an encoded image; light and dark codes alike.
/// Throws [QrImageUnreadable] like [QrImageReader.read].
abstract interface class QrPassScanner {
  Future<QrPassResult> scan(Uint8List encodedImage, QrReadPass pass);
}

/// The reader of the import (spec §8.6): the local threshold first; the
/// global one, then the cleaned-up copy, only while nothing was found or a
/// pass saw a symbol it could not decode. Every symbol in the image is read
/// in each pass, so several cards in one screenshot or collage come in
/// together. Texts are kept once each, in the order found. Images over the
/// budget ([checkQrImageBudget]) are refused before any pass.
final class RetryingQrImageReader implements QrImageReader {
  const RetryingQrImageReader(this._scanner);

  final QrPassScanner _scanner;

  @override
  Future<List<String>> read(Uint8List encodedImage) async {
    checkQrImageBudget(encodedImage);
    final Set<String> texts = <String>{};
    for (final QrReadPass pass in QrReadPass.values) {
      final QrPassResult result = await _scanner.scan(encodedImage, pass);
      texts.addAll(result.texts);
      if (texts.isNotEmpty && result.unread == 0) break;
    }
    return texts.toList(growable: false);
  }
}
