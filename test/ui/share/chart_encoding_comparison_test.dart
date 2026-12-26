import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/swatch_chart_layout.dart';
import 'package:ink_lab/ui/share/image_painting.dart';
import 'package:ink_lab/ui/share/swatch_chart_renderer.dart';

import '../../support/l10n.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('358 marker chart matches the original PNG pixels and reports sizes', () async {
    await loadAppFonts();
    final List<dynamic> data = jsonDecode(
      await File('assets/data/copic_colors.json').readAsString(),
    ) as List<dynamic>;
    final SwatchChartSpec spec = SwatchChartSpec(
      brand: 'Copic',
      title: 'Swatch chart',
      pageLabel: (int n, int total) => 'Page $n of $total',
      markers: <ChartMarker>[
        for (final Map<String, dynamic> row
            in data.cast<Map<String, dynamic>>())
          ChartMarker(
            code: row['code'] as String,
            name: row['name'] as String,
            hex: row['hex'] as String,
          ),
      ],
    );
    expect(spec.markers.length, 358);
    int before = 0, after = 0, maxPaintMs = 0;
    for (final SwatchChartPage page in spec.pages) {
      final Stopwatch paintTime = Stopwatch();
      final Uint8List original = await renderPng(
        width: 2480,
        height: 3508,
        paint: (Canvas canvas) {
          paintTime.start();
          paintSwatchChartPage(canvas, spec, page);
          paintTime.stop();
        },
      );
      if (paintTime.elapsedMilliseconds > maxPaintMs) {
        maxPaintMs = paintTime.elapsedMilliseconds;
      }
      final Uint8List encoded = await renderSwatchChartPage(spec, page);
      before += original.length;
      after += encoded.length;
      final ui.Codec oldCodec = await ui.instantiateImageCodec(original);
      final ui.Codec newCodec = await ui.instantiateImageCodec(encoded);
      final ui.Image oldImage = (await oldCodec.getNextFrame()).image;
      final ui.Image newImage = (await newCodec.getNextFrame()).image;
      final Uint8List oldPixels = Uint8List.sublistView(
        (await oldImage.toByteData())!,
      );
      final Uint8List newPixels = Uint8List.sublistView(
        (await newImage.toByteData())!,
      );
      expect(newPixels, oldPixels);
      expect(encoded.length, lessThanOrEqualTo(original.length * 1.25));
      oldImage.dispose();
      newImage.dispose();
      oldCodec.dispose();
      newCodec.dispose();
    }
    // The test runner records sizes and desktop paint time for the report.
    // ignore: avoid_print
    print(
      '358 markers: original=$before bytes, new=$after bytes, max paint=${maxPaintMs}ms',
    );
  }, timeout: const Timeout(Duration(minutes: 5)));
}
