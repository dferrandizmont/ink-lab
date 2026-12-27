import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'opaque_image_encoder.dart';

/// Every strip draws the page's picture again and waits for the GPU: short
/// strips are much slower. 512 rows of an A4 page at 300 dpi are 5 MB.
const int chartStripRows = 512;
const int chartStripGuardRows = 4;

final class ChartExportCancelled implements Exception {
  const ChartExportCancelled();
}

void checkChartWanted(bool Function()? wanted) {
  if (wanted != null && !wanted()) throw const ChartExportCancelled();
}

/// Encodes every page with one worker, keeping only the compressed results.
Future<List<Uint8List>> renderChartPages<T>({
  required List<T> pages,
  required int width,
  required int height,
  required void Function(ui.Canvas, T) paint,
  required OpaqueFormat format,
  bool Function()? wanted,
  int stripHeight = chartStripRows,
  int guardRows = chartStripGuardRows,
  Future<OpaqueEncoderSession> Function()? startEncoderForTesting,
}) async {
  checkChartWanted(wanted);
  if (pages.isEmpty) return <Uint8List>[];
  final OpaqueEncoderSession encoder =
      await (startEncoderForTesting?.call() ?? startOpaqueEncoder());
  final List<Uint8List> output = <Uint8List>[];
  try {
    for (final T page in pages) {
      if (output.isNotEmpty) await Future<void>.delayed(Duration.zero);
      output.add(
        await renderChartStrips(
          width: width,
          height: height,
          paint: (ui.Canvas canvas) => paint(canvas, page),
          encoder: encoder,
          format: format,
          wanted: wanted,
          stripHeight: stripHeight,
          guardRows: guardRows,
        ),
      );
    }
  } finally {
    await encoder.close();
  }
  checkChartWanted(wanted);
  return output;
}

/// Records one page and rasterises guarded slices of it at the original scale.
/// The next slice is drawn while the worker compresses the one before, so at
/// most two are in memory.
Future<Uint8List> renderChartStrips({
  required int width,
  required int height,
  required void Function(ui.Canvas) paint,
  required OpaqueEncoderSession encoder,
  required OpaqueFormat format,
  bool Function()? wanted,
  int stripHeight = chartStripRows,
  int guardRows = chartStripGuardRows,
  Future<ByteData?> Function(ui.Image)? readbackForTesting,
}) async {
  checkChartWanted(wanted);
  if (width <= 0 || height <= 0 || stripHeight <= 0 || guardRows < 0) {
    throw ArgumentError('Invalid chart raster dimensions.');
  }

  try {
    await encoder.beginPage(width: width, height: height, format: format);
    checkChartWanted(wanted);
    final ui.Picture page = _record(width, height, paint);
    try {
      final int stride = width * 4;
      Future<void>? encoding;
      for (int y = 0; y < height; y += stripHeight) {
        checkChartWanted(wanted);
        final int end = math.min(y + stripHeight, height);
        final int top = math.max(0, y - guardRows);
        final int bottom = math.min(end + guardRows, height);
        final ByteData? raw = await _rasterStrip(
          page,
          width,
          top,
          bottom - top,
          wanted,
          readbackForTesting,
        );
        checkChartWanted(wanted);
        if (raw == null) throw StateError('The chart strip could not be read.');
        await encoding;
        checkChartWanted(wanted);
        // Its error is reported by the await before the next strip; ignore()
        // only covers leaving for another reason first.
        encoding = encoder.addStrip(
          firstRow: y,
          rows: end - y,
          rgba: Uint8List.sublistView(
            raw,
            (y - top) * stride,
            (end - top) * stride,
          ),
        )..ignore();
      }
      await encoding;
      checkChartWanted(wanted);
      final Uint8List result = await encoder.finishPage();
      checkChartWanted(wanted);
      return result;
    } finally {
      page.dispose();
    }
  } catch (_) {
    await encoder.abort();
    rethrow;
  }
}

Future<ByteData?> _rasterStrip(
  ui.Picture page,
  int width,
  int top,
  int height,
  bool Function()? wanted,
  Future<ByteData?> Function(ui.Image)? readback,
) async {
  final ui.Picture strip = _record(width, height, (ui.Canvas canvas) {
    canvas.clipRect(_bounds(width, height), doAntiAlias: false);
    canvas.translate(0, -top.toDouble());
    canvas.drawPicture(page);
  });
  ui.Image? image;
  try {
    image = await strip.toImage(width, height);
    checkChartWanted(wanted);
    return await (readback == null
        ? image.toByteData(format: ui.ImageByteFormat.rawRgba)
        : readback(image));
  } finally {
    image?.dispose();
    strip.dispose();
  }
}

ui.Rect _bounds(int width, int height) =>
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());

ui.Picture _record(int width, int height, void Function(ui.Canvas) paint) {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  try {
    paint(ui.Canvas(recorder, _bounds(width, height)));
  } catch (_) {
    recorder.endRecording().dispose();
    rethrow;
  }
  return recorder.endRecording();
}
