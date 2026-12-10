import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/line_art/page_warp.dart';
import 'page_try_canvas.dart' show pageTryCanvasWhite;

export '../../../core/line_art/page_warp.dart' show pageTryMaxSide;

@immutable
final class PageTryCrop {
  const PageTryCrop({this.quarterTurns = 0, this.corners = fullPhoto});

  static const fullPhoto = [
    Offset.zero,
    Offset(1, 0),
    Offset(1, 1),
    Offset(0, 1),
  ];

  /// Clockwise quarter turns, 0 to 3.
  final int quarterTurns;

  /// TL, TR, BR and BL, normalized to the turned photo.
  final List<Offset> corners;

  double get radians => quarterTurns * math.pi / 2;

  Size boundsOf(Size photo) => quarterTurns.isOdd ? photo.flipped : photo;

  /// Keeps the selected region in the corresponding orientation.
  PageTryCrop turned(int delta) {
    final turns = delta % 4;
    final rotated = [
      for (var i = 0; i < 4; i++)
        switch (corners[(i - turns) % 4]) {
          final p when turns == 1 => Offset(1 - p.dy, p.dx),
          final p when turns == 2 => Offset(1 - p.dx, 1 - p.dy),
          final p when turns == 3 => Offset(p.dy, 1 - p.dx),
          final p => p,
        },
    ];
    return PageTryCrop(
      quarterTurns: (quarterTurns + turns) % 4,
      corners: List.unmodifiable(rotated),
    );
  }
}

/// The page that [crop] makes from [photo], as opaque RGBA8888 bytes.
Future<PagePixels> renderPageTryCrop(
  ui.Image photo,
  PageTryCrop crop, {
  int maxSide = pageTryMaxSide,
}) async {
  if (maxSide < 1) throw ArgumentError.value(maxSide, 'maxSide');
  final width = photo.width;
  final height = photo.height;
  if (!listEquals(crop.corners, PageTryCrop.fullPhoto)) {
    // Map the turned coordinates back to the source so there is only one
    // resampling pass. rawRgba is premultiplied and composites onto white.
    final quad = [
      for (final p in crop.corners)
        switch (crop.quarterTurns) {
          1 => math.Point(p.dy * (width - 1), (1 - p.dx) * (height - 1)),
          2 => math.Point((1 - p.dx) * (width - 1), (1 - p.dy) * (height - 1)),
          3 => math.Point((1 - p.dy) * (width - 1), p.dx * (height - 1)),
          _ => math.Point(p.dx * (width - 1), p.dy * (height - 1)),
        },
    ];
    final rgba = await _readRgba(photo);
    if (kIsWeb) return _warpOpaque(rgba, width, height, quad, maxSide);
    return compute(_warpTransferred, (
      rgba: TransferableTypedData.fromList([rgba]),
      width: width,
      height: height,
      quad: quad,
      maxSide: maxSide,
    ));
  }

  // Preserve the exact pixel path for an uncut photo, including quarter turns.
  final bounds = crop.boundsOf(Size(width.toDouble(), height.toDouble()));
  final scale = math.min(
    1.0,
    math.min(maxSide, pageTryMaxSide) / bounds.longestSide,
  );
  final outWidth = math.max(1, (bounds.width * scale).round());
  final outHeight = math.max(1, (bounds.height * scale).round());
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawRect(
      Rect.fromLTWH(0, 0, outWidth.toDouble(), outHeight.toDouble()),
      Paint()..color = pageTryCanvasWhite,
    )
    ..scale(scale)
    ..translate(bounds.width / 2, bounds.height / 2)
    ..rotate(crop.radians)
    ..translate(-width / 2, -height / 2)
    ..drawImage(
      photo,
      Offset.zero,
      Paint()
        ..filterQuality = scale == 1 ? FilterQuality.none : FilterQuality.high
        ..isAntiAlias = scale != 1,
    );
  final picture = recorder.endRecording();
  final ui.Image image;
  try {
    image = await picture.toImage(outWidth, outHeight);
  } finally {
    picture.dispose();
  }
  try {
    return (rgba: await _readRgba(image), width: outWidth, height: outHeight);
  } finally {
    image.dispose();
  }
}

Future<Uint8List> _readRgba(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null) throw StateError('The page has no readable pixels.');
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

// Native compute moves the worker's result to the UI isolate on exit.
PagePixels _warpTransferred(
  ({
    TransferableTypedData rgba,
    int width,
    int height,
    PageQuad quad,
    int maxSide,
  })
  input,
) => _warpOpaque(
  input.rgba.materialize().asUint8List(),
  input.width,
  input.height,
  input.quad,
  input.maxSide,
);

PagePixels _warpOpaque(
  Uint8List rgba,
  int width,
  int height,
  PageQuad quad,
  int maxSide,
) {
  final result = warpPageQuad(rgba, width, height, quad, maxSide: maxSide);
  for (var i = 0; i < result.rgba.length; i += 4) {
    final white = 255 - result.rgba[i + 3];
    if (white == 0) continue;
    result.rgba[i] += white;
    result.rgba[i + 1] += white;
    result.rgba[i + 2] += white;
    result.rgba[i + 3] = 255;
  }
  return result;
}
