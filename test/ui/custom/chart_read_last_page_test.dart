// QA 1.8.0 F2: page 2 of a 40-marker chart (4 boxes, the rest of the page
// blank), printed on a device and photographed bright, was refused as «too
// dark» and its black squares were not found. The photo is made again here
// exactly as the QA tool made it (`qa/1.8.0/tool/device_chart_photos_test.dart`
// with the device's manifest): rendered page, 2400 x 3200, −3°, soft shadow
// 0.12, warm cast, noise, JPEG 85, decoded at 1600 px like the app.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/chart_manifest.dart';
import 'package:ink_lab/core/chart_reading/chart_reader.dart';
import 'package:ink_lab/core/chart_reading/mark_snap.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/line_art/page_quad.dart';
import 'package:ink_lab/core/line_art/page_warp.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/ui/pages/custom/chart_read/chart_read_engine.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/share/readable_chart_renderer.dart';

import '../../core/chart_reading/chart_fixtures.dart'
    show deltaEHex, fixtureManifest;
import '../../support/chart_photo.dart';
import '../../support/l10n.dart';
import 'chart_read_support.dart';

/// The QA tool's colour for the box at [i] across the chart.
String _hexFor(int i) {
  final double h = (i * 37) % 360;
  final double s = 0.35 + (i % 3) * 0.25;
  final double v = 0.95 - (i % 4) * 0.15;
  return rgbToHex(hsvToRgb(h, s, v)).toLowerCase();
}

void main() {
  testWidgets(
    'a bright, mostly blank last page finds its marks (F2)',
    (tester) async {
      await loadAppFonts();
      final Map<String, dynamic> root =
          jsonDecode(
                File(
                  'test/fixtures/chart_reading/device_chart_40.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final ChartManifest manifest = ChartManifest.fromJson(
        root['manifest'] as Map<String, dynamic>,
      );
      final Map<String, dynamic> names = root['names'] as Map<String, dynamic>;
      final List<ChartBoxRef> all = <ChartBoxRef>[
        for (final List<ChartBoxRef> page in manifest.pages) ...page,
      ];
      final CustomCatalog catalog = CustomCatalog(
        revision: 1,
        sets: <CustomMarkerSet>[
          CustomMarkerSet(
            id: manifest.setId,
            name: root['setName'] as String,
            codes: <String>[for (final ChartBoxRef b in all) b.code],
            createdAtEpochMs: 1,
          ),
        ],
        markers: <String, CustomMarker>{
          for (final ChartBoxRef b in all)
            b.code: CustomMarker(
              uid: b.uid,
              code: b.code,
              name: names[b.code] as String,
              updatedAtEpochMs: 1,
            ),
        },
      );
      expect(manifest.pages, hasLength(2));
      expect(manifest.pages[1], hasLength(4));
      final int first = manifest.pages[0].length;
      final Map<int, String> painted = <int, String>{
        for (int i = 0; i < 4; i++) i: _hexFor(first + i),
      };

      final PagePixels photo = (await tester.runAsync(() async {
        final Uint8List png = await renderReadableChartPage(
          ReadableChartSpec(
            setName: root['setName'] as String,
            title: 'Carta de muestras',
            pageLabel: (int p, int c) => 'Página $p de $c',
            entries: <ReadableChartEntry>[
              for (final ChartBoxRef b in all)
                ReadableChartEntry(
                  code: b.code,
                  name: names[b.code] as String,
                  uid: b.uid,
                ),
            ],
            manifest: manifest,
          ),
          1,
        );
        final ChartPhoto shot = photographChart(
          paintChartBoxes(await decodeToPixels(png), painted),
          width: 2400,
          height: 3200,
          degrees: -3,
          tilt: 0.04,
          fill: 0.9,
          offsetX: 20,
          offsetY: -10,
          level: 0.88,
          cast: const <double>[1.04, 1.0, 0.94],
          vignetting: 0.2,
          shadow: 0.12,
          noise: 2.0,
        );
        final DecodedPhoto decoded = await decodePhotoForCrop(
          encodeJpeg(shot.photo, quality: 85),
          maxDimension: 1600,
        );
        final PagePixels pixels = (
          rgba: decoded.pixels.rgba,
          width: decoded.pixels.width,
          height: decoded.pixels.height,
        );
        decoded.image.dispose();
        return pixels;
      }))!;
      expect(photo.width, 1200);
      expect(photo.height, 1600);

      ChartPageOutcome read(PageQuad corners) => readChartPage(
        photo: photo,
        corners: corners,
        setId: manifest.setId,
        catalog: catalog,
        manifests: <ChartManifest>[manifest],
      );

      // The page finder reports a quad around the paper as ink. Its 1 % inset
      // is too far from the marks; reading there is unreadable, not dark.
      final PageQuadSuggestion? suggestion = suggestPageQuad(
        photo.rgba,
        photo.width,
        photo.height,
      );
      final PageQuad paperCorners = chartStartQuad(
        suggestion,
        photo.width,
        photo.height,
      );
      expect(snapToMarks(photo, paperCorners).snapped, isFalse);
      expect(read(paperCorners), isA<ChartPageUnreadable>());

      final ChartStart start = await const DirectChartReadEngine().findStart(
        photo,
      );
      expect(start.snapped, isTrue);
      final ChartPageOutcome outcome = read(start.quad);
      expect(outcome, isA<ChartPageRead>());
      final ChartPageRead page = outcome as ChartPageRead;
      expect(page.pageIndex, 1);
      expect(page.boxes, hasLength(4));
      for (final ChartBoxReading box in page.boxes) {
        expect(box.status, ChartBoxStatus.ready, reason: box.ref.code);
        expect(
          deltaEHex(box.hex!, painted[box.index]!),
          lessThan(3),
          reason: '${box.ref.code}: ${box.hex} vs ${painted[box.index]}',
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  testWidgets('without the black squares, Read says to place the corners', (
    tester,
  ) async {
    // A bright sheet of blank paper: nothing to snap to, no strip, and the
    // paper is far from dark.
    final Uint8List photo = (await tester.runAsync(() async {
      final int w = ReadableChart.pageWidth.round();
      final int h = ReadableChart.pageHeight.round();
      final Uint8List white = Uint8List(w * h * 4)
        ..fillRange(0, w * h * 4, 240);
      return encodePng(
        photographChart(
          (rgba: white, width: w, height: h),
          degrees: 3,
          level: 0.9,
          noise: 1.2,
        ).photo,
      );
    }))!;
    await pumpChartRead(
      tester,
      picker: pickerOf(photo),
      manifests: <ChartManifest>[fixtureManifest],
    );
    await choosePhoto(tester);
    expect(find.text(l10n.chartReadCornersHint), findsOneWidget);
    await readPage(tester);
    expect(find.text(l10n.chartReadMarksNotFound), findsOneWidget);
    expect(find.text(l10n.chartReadTooDark), findsNothing);
    expect(byKey('chart-read-go'), findsOneWidget);
  });
}
