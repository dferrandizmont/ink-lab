// The last page of a chart: a few painted boxes on a mostly blank page
// (QA 1.8.0 F2). Its marks must be found from the photo alone, at any turn
// and under a soft shadow, and a bright photo is never "too dark".
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/chart_manifest.dart';
import 'package:ink_lab/core/chart_reading/chart_page_code.dart';
import 'package:ink_lab/core/chart_reading/chart_reader.dart';
import 'package:ink_lab/core/chart_reading/mark_snap.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/line_art/page_quad.dart';
import 'package:ink_lab/core/line_art/page_warp.dart';

import 'chart_fixtures.dart';
import 'synthetic_chart.dart';

/// A chart of the first [count] fixture markers: 36 boxes, then the rest.
ChartManifest _manifestOf(int count) => ChartManifest.print(
  id: 'f2f2f2f2f2f${count % 10}',
  setId: fixtureSetId,
  createdAtEpochMs: 3000,
  mode: ChartPrintMode.all,
  entries: <ReadableChartEntry>[
    for (int i = 0; i < count; i++)
      ReadableChartEntry(
        code: 'C${i + 1}',
        name: 'Name ${i + 1}',
        uid: fixtureUid(i),
      ),
  ],
);

/// The QA photo's soft shadow over the page's lower left, [strength] deep.
ChartLight _softShadow(double strength) => (double x, double y, Float64List o) {
  final double u = x / ReadableChart.pageWidth;
  final double v = y / ReadableChart.pageHeight;
  final double edge = (0.55 - (u * 0.8 + (1 - v) * 0.6)) * 4;
  final double s = 1 / (1 + math.exp(-edge));
  o[0] = o[1] = o[2] = 1 - strength * s;
};

typedef _Shot = ({
  PagePixels photo,
  PageQuad paper,
  PageQuad truth,
  ChartManifest manifest,
});

/// The last page of a chart of 36 + [boxes] markers, painted, in a bright
/// photo with a warm cast, like the QA photo of F2: 1200 x 1600, or
/// 1600 x 1200 for a page turned on its side.
_Shot _lastPage(int boxes, double degrees, {double shadow = 0}) {
  final ChartManifest manifest = _manifestOf(36 + boxes);
  final bool side = degrees.abs() > 45;
  final int width = side ? 1600 : 1200, height = side ? 1200 : 1600;
  final PageQuad placed = placePage(
    width: width,
    height: height,
    degrees: degrees,
    tilt: 0.04,
    fill: 0.9,
    offsetX: 10,
    offsetY: -5,
  );
  final PagePixels photo =
      SyntheticCamera(
        width: width,
        height: height,
        pageCorners: placed,
        level: 0.95,
        cast: const <double>[1.04, 1.0, 0.94],
        vignetting: 0.2,
        noise: 2,
        light: shadow == 0 ? null : _softShadow(shadow),
      ).shoot(
        SyntheticPage(
          code: PageCode(manifest.id, 1),
          boxCount: boxes,
          boxes: <int, BoxPaint>{
            for (int i = 0; i < boxes; i++) i: SolidPaint(fixturePalette[i]),
          },
        ),
      );
  return (
    photo: photo,
    paper: screenOrder(placed),
    truth: screenOrder(marksInPhoto(placed)),
    manifest: manifest,
  );
}

/// [paper] a little loose (the page finder's quad in F2 was).
PageQuad _loose(PageQuad paper) => <math.Point<double>>[
  paper[0] + const math.Point<double>(-15, -25),
  paper[1] + const math.Point<double>(-15, -25),
  paper[2] + const math.Point<double>(-15, 30),
  paper[3] + const math.Point<double>(-15, 30),
];

/// A loose quad around [paper] reported as fitting the ink.
PageQuadSuggestion _inkSuggestion(PageQuad paper) {
  final PageQuad loose = _loose(paper);
  return (quad: loose, appliedQuad: loose, evidence: PageQuadEvidence.ink);
}

void _expectOnMarks(PageQuad quad, PageQuad truth, {double within = 1.5}) {
  for (int i = 0; i < 4; i++) {
    expect(
      quad[i].distanceTo(truth[i]),
      lessThan(within),
      reason: 'corner $i: ${quad[i]} vs ${truth[i]}',
    );
  }
}

ChartPageOutcome _read(_Shot shot, PageQuad corners) => readChartPage(
  photo: shot.photo,
  corners: corners,
  setId: fixtureSetId,
  catalog: fixtureCatalog(),
  manifests: <ChartManifest>[shot.manifest],
);

void main() {
  group('the last page finds its marks and reads back', () {
    for (final int boxes in const <int>[1, 4, 8]) {
      for (final double degrees in const <double>[0, 4, -4, 92]) {
        for (final double shadow in const <double>[0, 0.12]) {
          final String light = shadow == 0 ? '' : ', soft shadow';
          test('$boxes boxes at $degrees°$light', () {
            final _Shot shot = _lastPage(boxes, degrees, shadow: shadow);
            final ChartStart start = findChartStart(shot.photo);
            expect(start.snapped, isTrue);
            _expectOnMarks(start.quad, shot.truth);
            final ChartPageOutcome outcome = _read(shot, start.quad);
            expect(outcome, isA<ChartPageRead>());
            final ChartPageRead read = outcome as ChartPageRead;
            expect(read.pageIndex, 1);
            expect(read.boxes, hasLength(boxes));
            for (final ChartBoxReading box in read.boxes) {
              expect(box.hex, isNotNull, reason: 'box ${box.index}');
              expect(
                deltaEHex(box.hex!, fixturePalette[box.index]),
                lessThan(4),
                reason: 'box ${box.index}: ${box.hex}',
              );
            }
          });
        }
      }
    }
  });

  test('a paper quad reported as ink still snaps (F2)', () {
    // The mostly blank page gives the page finder no ink to fit, so it
    // reports a quad around the paper as "ink": 1 % inside it is ~5 % of the
    // page away from the marks, outside the 5 % search window.
    final _Shot shot = _lastPage(4, -3);
    final PageQuadSuggestion suggestion = _inkSuggestion(shot.paper);
    final PageQuad first = chartStartQuad(suggestion, 1200, 1600);
    expect(snapToMarks(shot.photo, first).snapped, isFalse);
    final MarkSnap? snap = chartStartCandidates(suggestion, 1200, 1600)
        .map((PageQuad q) => snapToMarks(shot.photo, q))
        .where((MarkSnap s) => s.snapped)
        .firstOrNull;
    expect(snap, isNotNull);
    _expectOnMarks(snap!.quad!, shot.truth);
  });

  group('corners off the marks on a bright page', () {
    test('are unreadable, not too dark', () {
      final _Shot shot = _lastPage(4, -3, shadow: 0.12);
      // Handles left on the paper's corners, or just outside them as in
      // F2: R's edges fall on the paper's edge or off it.
      expect(_read(shot, shot.paper), isA<ChartPageUnreadable>());
      expect(
        _read(shot, chartStartQuad(_inkSuggestion(shot.paper), 1200, 1600)),
        isA<ChartPageUnreadable>(),
      );
    });

    test('a dark photo is still too dark', () {
      final ChartManifest manifest = _manifestOf(40);
      final PageQuad placed = placePage(
        width: 1200,
        height: 1600,
        degrees: -3,
        fill: 0.9,
      );
      final PagePixels photo = SyntheticCamera(
        width: 1200,
        height: 1600,
        pageCorners: placed,
        level: 0.18,
      ).shoot(SyntheticPage(code: PageCode(manifest.id, 1), boxCount: 4));
      final ChartPageOutcome outcome = readChartPage(
        photo: photo,
        corners: screenOrder(placed),
        setId: fixtureSetId,
        catalog: fixtureCatalog(),
        manifests: <ChartManifest>[manifest],
      );
      expect(outcome, isA<ChartPhotoRefused>());
      expect((outcome as ChartPhotoRefused).problem, ChartPhotoProblem.tooDark);
    });
  });
}
