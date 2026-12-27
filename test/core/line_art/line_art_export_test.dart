import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:ink_lab/core/color_vision.dart';
import 'package:ink_lab/core/line_art/line_art_engine.dart';
import 'package:ink_lab/core/line_art/tile_color_vision.dart';

Future<LineArtEngine> _painted(int width, int height) async {
  final rgba = Uint8List(width * height * 4);
  for (var y = 0, i = 0; y < height; y++) {
    for (var x = 0; x < width; x++, i += 4) {
      final shade = (x - width ~/ 2).abs() <= 2 ? 40 : 245 + y % 8;
      rgba.setAll(i, [shade, shade, shade, 255]);
    }
  }
  final engine = await LineArtEngine.start();
  addTearDown(engine.dispose);
  await engine.preview(rgba, width, height);
  await engine.commit();
  await engine.tap(width ~/ 4, height ~/ 2, 0xffff0000);
  await engine.tap(width * 3 ~/ 4, height ~/ 2, 0xff00ff01);
  return engine;
}

// The previous export path restored a snapshot and assembled a full RGBA
// buffer from ordinary tiles before passing it to the PNG encoder.
Future<Uint8List> _legacyPng(LineArtSnapshot snapshot) async {
  final engine = await LineArtEngine.restore(snapshot);
  try {
    final rgba = Uint8List(snapshot.width * snapshot.height * 4);
    for (final tile in await engine.tiles(engine.page!.tiles)) {
      final rowBytes = tile.width * 4;
      for (var y = 0; y < tile.height; y++) {
        final top = tile.coordinates.y * tileSize;
        final left = tile.coordinates.x * tileSize;
        final start = ((top + y) * snapshot.width + left) * 4;
        rgba.setRange(start, start + rowBytes, tile.rgba, y * rowBytes);
      }
    }
    return image.encodePng(
      image.Image.fromBytes(
        width: snapshot.width,
        height: snapshot.height,
        bytes: rgba.buffer,
        numChannels: 4,
      ),
    );
  } finally {
    await engine.dispose();
  }
}

// The old canvas upload loop used one cache per tile and copied alpha.
Uint8List _legacyView(Uint8List rgba, ColorVisionType type) {
  final out = Uint8List.fromList(rgba);
  final seen = <int, int>{};
  for (var i = 0; i < rgba.length; i += 4) {
    final rgb = 0xff000000 | rgba[i] << 16 | rgba[i + 1] << 8 | rgba[i + 2];
    final result = seen[rgb] ??= ColorVision.simulateInt(rgb, type);
    out[i] = result >> 16 & 255;
    out[i + 1] = result >> 8 & 255;
    out[i + 2] = result & 255;
  }
  return out;
}

void main() {
  test('simulation matches the old filter at channel boundaries', () {
    final source = Uint8List.fromList([
      0,
      0,
      0,
      0,
      255,
      255,
      255,
      255,
      255,
      0,
      0,
      51,
      0,
      255,
      1,
      128,
      254,
      1,
      255,
      200,
    ]);
    for (final type in ColorVisionType.values) {
      final tile = Uint8List.fromList(source);
      simulateTileRgba(tile, type);
      expect(tile, _legacyView(source, type));
    }
  });

  test(
    'running export matches the former exporter across partial tiles',
    () async {
      final engine = await _painted(301, 271);
      final page = engine.page!;
      final zone = (await engine.resolveZone(point: (x: 40, y: 80)))!;
      final snapshot = await engine.snapshot();
      final expected = await _legacyPng(snapshot);
      for (final highlight in [
        null,
        {zone},
      ]) {
        final ordinary = await engine.tiles(
          page.tiles,
          highlightedZones: highlight,
        );
        for (final type in ColorVisionType.values) {
          final simulated = await engine.tiles(
            page.tiles,
            highlightedZones: highlight,
            simulation: type,
          );
          for (var i = 0; i < simulated.length; i++) {
            expect(simulated[i].rgba, _legacyView(ordinary[i].rgba, type));
          }
        }
      }
      final starts = LineArtEngine.debugStartCount;
      final share = await engine.exportPng(includeSnapshot: false);
      final save = await engine.exportPng(includeSnapshot: true);
      expect(share.png, expected);
      expect(save.png, expected);
      expect(share.revision, snapshot.paintState['revision']);
      expect(save.revision, share.revision);
      expect(share.snapshot, isNull);
      expect(save.snapshot!.toBytes(), snapshot.toBytes());
      expect(LineArtEngine.debugStartCount, starts);
    },
  );

  test('desktop benchmark', () async {
    final starts = LineArtEngine.debugStartCount;
    final engine = await _painted(1600, 1600);
    final page = engine.page!;
    var transferred = 0;
    var mismatches = 0;
    final viewTime = Stopwatch()..start();
    for (final coordinates in page.tiles) {
      final normal = (await engine.tiles([coordinates])).single.rgba;
      for (final type in ColorVisionType.values) {
        final simulated = (await engine.tiles([
          coordinates,
        ], simulation: type)).single.rgba;
        transferred += simulated.length;
        final expected = _legacyView(normal, type);
        for (var i = 0; i < expected.length; i++) {
          if (simulated[i] != expected[i]) mismatches++;
        }
      }
    }
    viewTime.stop();
    final exportTime = Stopwatch()..start();
    final exported = await engine.exportPng(includeSnapshot: true);
    exportTime.stop();
    final engineStarts = LineArtEngine.debugStartCount - starts;
    // ignore: avoid_print
    print(
      'P09 1600×1600: $engineStarts engine start, $transferred simulated '
      'tile bytes, ${exported.png.length} PNG bytes, '
      '${exported.snapshot!.toBytes().length} snapshot bytes, '
      '${viewTime.elapsedMilliseconds} ms for views and comparison, '
      '${exportTime.elapsedMilliseconds} ms for export, $mismatches mismatches',
    );
    expect(engineStarts, 1);
    expect(mismatches, 0);
  }, skip: !const bool.fromEnvironment('PAGE_TRY_BENCHMARK'));
}
