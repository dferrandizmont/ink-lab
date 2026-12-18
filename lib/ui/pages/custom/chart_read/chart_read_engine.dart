import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../../../../core/chart_reading/chart_manifest.dart';
import '../../../../core/chart_reading/chart_reader.dart';
import '../../../../core/chart_reading/mark_snap.dart';
import '../../../../core/line_art/page_warp.dart';
import '../../../../core/model/custom_marker.dart';

export '../../../../core/chart_reading/mark_snap.dart' show ChartStart;

/// Everything [ChartReadEngine.read] needs, all plain data so it can cross to
/// an isolate.
final class ChartReadRequest {
  const ChartReadRequest({
    required this.photo,
    required this.corners,
    required this.setId,
    required this.catalog,
    required this.manifests,
    this.chosenPage,
  });

  /// The decoded photo (the pixels the corners refer to).
  final PagePixels photo;

  /// The four mark centres in source pixels, clockwise from the handle at the
  /// top left of the screen.
  final PageQuad corners;
  final String setId;
  final CustomCatalog catalog;
  final List<ChartManifest> manifests;
  final ChartPageChoice? chosenPage;
}

/// The heavy parts of reading a chart (spec §7: "runs in an isolate").
///
/// The page takes it as a seam, so a test can run the real reader on a
/// synthetic photo without a second isolate.
abstract interface class ChartReadEngine {
  /// Where the handles start (spec §7.4): paper evidence, snapped to the
  /// registration marks when they are found.
  Future<ChartStart> findStart(PagePixels photo);

  /// Moves [handles] onto the marks next to them, or says it cannot.
  Future<MarkSnap> snap(PagePixels photo, PageQuad handles);

  /// Reads a page (see `readChartPage`). Throws [ArgumentError] when the
  /// corners are not a convex quad.
  Future<ChartPageOutcome> read(ChartReadRequest request);
}

/// The real engine: each call runs in its own isolate (inline on the web).
final class IsolateChartReadEngine implements ChartReadEngine {
  const IsolateChartReadEngine();

  @override
  Future<ChartStart> findStart(PagePixels photo) =>
      _run(_findStartOf, _Packed(photo));

  @override
  Future<MarkSnap> snap(PagePixels photo, PageQuad handles) =>
      _run(_snapOf, (pixels: _Packed(photo), handles: handles));

  @override
  Future<ChartPageOutcome> read(ChartReadRequest request) => _run(_readOf, (
    pixels: _Packed(request.photo),
    corners: request.corners,
    setId: request.setId,
    catalog: request.catalog,
    manifests: request.manifests,
    chosen: request.chosenPage,
  ));

  static Future<R> _run<A, R>(R Function(A) task, A argument) async {
    if (kIsWeb) return task(argument);
    return compute(task, argument);
  }
}

/// The engine that works in the calling isolate: for tests, and for callers
/// that already are in a background isolate.
final class DirectChartReadEngine implements ChartReadEngine {
  const DirectChartReadEngine();

  @override
  Future<ChartStart> findStart(PagePixels photo) async =>
      _findStartOf(_Packed(photo));

  @override
  Future<MarkSnap> snap(PagePixels photo, PageQuad handles) async =>
      _snapOf((pixels: _Packed(photo), handles: handles));

  @override
  Future<ChartPageOutcome> read(ChartReadRequest request) async => _readOf((
    pixels: _Packed(request.photo),
    corners: request.corners,
    setId: request.setId,
    catalog: request.catalog,
    manifests: request.manifests,
    chosen: request.chosenPage,
  ));
}

/// A photo that moves to an isolate (a transferable copy of its pixels).
final class _Packed {
  _Packed(PagePixels photo)
    : rgba = TransferableTypedData.fromList(<Uint8List>[photo.rgba]),
      width = photo.width,
      height = photo.height;

  final TransferableTypedData rgba;
  final int width, height;

  PagePixels unpack() =>
      (rgba: rgba.materialize().asUint8List(), width: width, height: height);
}

ChartStart _findStartOf(_Packed packed) => findChartStart(packed.unpack());

MarkSnap _snapOf(({_Packed pixels, PageQuad handles}) job) =>
    snapToMarks(job.pixels.unpack(), job.handles);

ChartPageOutcome _readOf(
  ({
    _Packed pixels,
    PageQuad corners,
    String setId,
    CustomCatalog catalog,
    List<ChartManifest> manifests,
    ChartPageChoice? chosen,
  })
  job,
) => readChartPage(
  photo: job.pixels.unpack(),
  corners: job.corners,
  setId: job.setId,
  catalog: job.catalog,
  manifests: job.manifests,
  chosenPage: job.chosen,
);
