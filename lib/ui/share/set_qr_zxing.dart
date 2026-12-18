import 'dart:typed_data';

import 'package:flutter_zxing/core.dart';

import '../../core/set_sharing/qr_image.dart';

/// The QR engine of the app: zxing-cpp through `flutter_zxing` (spec §8.7,
/// phase 8a). It runs on the device, in the package's own background isolate;
/// nothing is sent anywhere.
const QrImageWriter systemQrWriter = ZxingQrWriter();

/// The import's reader: [RetryingQrImageReader] over zxing-cpp.
const QrImageReader systemQrReader = RetryingQrImageReader(ZxingQrScanner());

/// Writes a card's QR code at level M in the smallest version that holds it.
/// The Base45 text of a part is all QR-alphanumeric, so the encoder packs it
/// in alphanumeric mode.
final class ZxingQrWriter implements QrImageWriter {
  const ZxingQrWriter();

  @override
  Future<QrMatrix> encode(String text) async {
    final BarcodeSymbol symbol;
    try {
      symbol = await const BarcodeWriter(
        BarcodeFormat.qrCode,
        errorCorrection: ErrorCorrection.medium,
      ).encode(text);
    } on BarcodeWriteException {
      // Bigger than version 40 at level M.
      throw const QrCapacityException(41);
    }
    if (symbol.width != symbol.height) {
      throw StateError('A QR code is square: ${symbol.width}×${symbol.height}');
    }
    final QrMatrix matrix = QrMatrix(symbol.width, symbol.modules);
    if (matrix.version > setQrMaxVersion) {
      throw QrCapacityException(matrix.version);
    }
    return matrix;
  }
}

/// One search of zxing-cpp over an image, every QR code in it at once. The
/// engine decodes PNG and JPEG itself, to grey levels, at their full size.
final class ZxingQrScanner implements QrPassScanner {
  const ZxingQrScanner();

  @override
  Future<QrPassResult> scan(Uint8List encodedImage, QrReadPass pass) async {
    final BarcodeReader reader = BarcodeReader(
      formats: const <BarcodeFormat>{BarcodeFormat.qrCode},
      options: ReaderOptions(
        binarizer: pass == QrReadPass.global
            ? Binarizer.globalHistogram
            : Binarizer.localAverage,
        tryDenoise: pass == QrReadPass.denoise,
        // Symbols found but not decoded tell the reader to try again.
        returnErrors: true,
      ),
    );
    final List<Barcode> found;
    try {
      found = await reader.readAll(encodedImage);
    } on ImageDecodeException catch (error) {
      throw QrImageUnreadable('$error');
    }
    return QrPassResult(<String>[
      for (final Barcode barcode in found)
        if (barcode.isValid && barcode.text.isNotEmpty) barcode.text,
    ], unread: found.where((Barcode barcode) => !barcode.isValid).length);
  }
}
