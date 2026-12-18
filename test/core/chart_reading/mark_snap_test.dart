import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/chart_page_code.dart';
import 'package:ink_lab/core/chart_reading/chart_photo.dart';
import 'package:ink_lab/core/chart_reading/mark_snap.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/line_art/page_quad.dart';
import 'package:ink_lab/core/line_art/page_warp.dart';

import 'chart_fixtures.dart';
import 'synthetic_chart.dart';

/// Whether the point ([x], [y]), relative to a shape's centre and already
/// turned into the shape's frame, is inside a shape of [side].
typedef _Shape = bool Function(double x, double y, double side);

bool _square(double x, double y, double s) =>
    x.abs() <= s / 2 && y.abs() <= s / 2;

bool _disc(double x, double y, double s) => x * x + y * y <= s * s / 4;

bool _nearSquare(double x, double y, double s) =>
    x.abs() <= s / 2 * 1.07 && y.abs() <= s / 2 / 1.07;

bool _rounded(double x, double y, double s) {
  final double r = 0.3 * s, h = s / 2;
  final double dx = math.max(0, x.abs() - (h - r));
  final double dy = math.max(0, y.abs() - (h - r));
  return x.abs() <= h && y.abs() <= h && dx * dx + dy * dy <= r * r;
}

bool _ragged(double x, double y, double s) {
  final double angle = math.atan2(y, x);
  final double r = s / 2 * (1 + 0.22 * math.sin(5 * angle));
  return x * x + y * y <= r * r;
}

/// Mark centres at the corners of R for marks of [side] px, inside a photo
/// with a margin of 2.5 sides.
({int width, int height, PageQuad centres}) _frame(double side) {
  final double w = side * ReadableChart.refWidth / ReadableChart.markSide;
  final double h = side * ReadableChart.refHeight / ReadableChart.markSide;
  final double m = 2.5 * side + 20;
  return (
    width: (w + 2 * m).ceil(),
    height: (h + 2 * m).ceil(),
    centres: <math.Point<double>>[
      math.Point<double>(m, m),
      math.Point<double>(m + w, m),
      math.Point<double>(m + w, m + h),
      math.Point<double>(m, m + h),
    ],
  );
}

/// A white photo with one shape at each centre; [sides] overrides the side
/// per corner, [extra] paints more dark pixels.
PagePixels _draw({
  required int width,
  required int height,
  required PageQuad centres,
  required double side,
  double degrees = 0,
  _Shape shape = _square,
  bool antiAliased = false,
  List<double>? sides,
  bool Function(int x, int y)? extra,
}) {
  final Uint8List rgba = Uint8List(width * height * 4)
    ..fillRange(0, width * height * 4, 235);
  final double a = degrees * math.pi / 180;
  final double c = math.cos(a), s = math.sin(a);
  final int samples = antiAliased ? 4 : 1;
  for (int k = 0; k < 4; k++) {
    final double size = sides?[k] ?? side;
    final math.Point<double> centre = centres[k];
    final int reach = (size * 0.9).ceil() + 2;
    for (int y = centre.y.floor() - reach; y <= centre.y.ceil() + reach; y++) {
      for (
        int x = centre.x.floor() - reach;
        x <= centre.x.ceil() + reach;
        x++
      ) {
        if (x < 0 || y < 0 || x >= width || y >= height) continue;
        int inside = 0;
        for (int j = 0; j < samples; j++) {
          for (int i = 0; i < samples; i++) {
            final double px = x + (i + 0.5) / samples - 0.5 - centre.x;
            final double py = y + (j + 0.5) / samples - 0.5 - centre.y;
            if (shape(px * c + py * s, -px * s + py * c, size)) inside++;
          }
        }
        final int value = 235 - (225 * inside / (samples * samples)).round();
        final int p = (y * width + x) * 4;
        rgba[p] = rgba[p + 1] = rgba[p + 2] = value;
      }
    }
  }
  if (extra != null) {
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        if (extra(x, y)) {
          final int p = (y * width + x) * 4;
          rgba[p] = rgba[p + 1] = rgba[p + 2] = 15;
        }
      }
    }
  }
  for (int i = 3; i < rgba.length; i += 4) {
    rgba[i] = 255;
  }
  return (rgba: rgba, width: width, height: height);
}

/// The centres moved off by a fraction of the side, as a person's handles.
PageQuad _handles(PageQuad centres, double side) => <math.Point<double>>[
  for (final math.Point<double> p in centres)
    math.Point<double>(p.x + 0.4 * side, p.y - 0.3 * side),
];

void _expectSnapped(MarkSnap snap, PageQuad truth, {double within = 0.75}) {
  expect(snap.snapped, isTrue);
  expect(snap.tooFarAway, isFalse);
  for (int i = 0; i < 4; i++) {
    expect(snap.quad![i].distanceTo(truth[i]), lessThan(within), reason: '$i');
  }
}

void main() {
  group('squares at every rotation and size', () {
    // 26 px: a 24 px mark thresholded at half the paper may lose a row.
    for (final double side in <double>[26, 40, 60]) {
      for (final double degrees in <double>[0, 15, 30, 45]) {
        for (final bool antiAliased in <bool>[false, true]) {
          final String kind = antiAliased ? 'smooth' : 'rasterised';
          test('$kind $side px square at $degrees°', () {
            final frame = _frame(side);
            final PagePixels photo = _draw(
              width: frame.width,
              height: frame.height,
              centres: frame.centres,
              side: side,
              degrees: degrees,
              antiAliased: antiAliased,
            );
            _expectSnapped(
              snapToMarks(photo, _handles(frame.centres, side)),
              frame.centres,
            );
          });
        }
      }
    }

    test('a near square (aspect 1.15) still snaps', () {
      final frame = _frame(40);
      for (final double degrees in <double>[0, 15, 30, 45]) {
        final PagePixels photo = _draw(
          width: frame.width,
          height: frame.height,
          centres: frame.centres,
          side: 40,
          degrees: degrees,
          shape: _nearSquare,
        );
        _expectSnapped(
          snapToMarks(photo, _handles(frame.centres, 40)),
          frame.centres,
        );
      }
    });
  });

  group('shapes that are not marks', () {
    for (final (String name, _Shape shape) in <(String, _Shape)>[
      ('disc', _disc),
      ('rounded square', _rounded),
      ('ragged blob', _ragged),
    ]) {
      for (final double degrees in <double>[0, 15, 30, 45]) {
        test('a $name at $degrees° does not snap', () {
          final frame = _frame(40);
          final PagePixels photo = _draw(
            width: frame.width,
            height: frame.height,
            centres: frame.centres,
            side: 40,
            degrees: degrees,
            shape: shape,
            antiAliased: true,
          );
          final MarkSnap snap = snapToMarks(photo, _handles(frame.centres, 40));
          expect(snap.snapped, isFalse);
          expect(snap.tooFarAway, isFalse);
        });
      }
    }

    test('a mark merged with a dark line does not snap', () {
      final frame = _frame(40);
      final math.Point<double> c = frame.centres[2];
      final PagePixels photo = _draw(
        width: frame.width,
        height: frame.height,
        centres: frame.centres,
        side: 40,
        extra: (int x, int y) => (y - c.y).abs() < 4 && x > c.x,
      );
      expect(snapToMarks(photo, _handles(frame.centres, 40)).snapped, isFalse);
    });

    test('two marks merged into one blob do not snap', () {
      final frame = _frame(40);
      final math.Point<double> c = frame.centres[0];
      final PagePixels photo = _draw(
        width: frame.width,
        height: frame.height,
        centres: frame.centres,
        side: 40,
        extra: (int x, int y) =>
            x >= c.x + 15 && x <= c.x + 60 && (y - c.y).abs() <= 20,
      );
      expect(snapToMarks(photo, _handles(frame.centres, 40)).snapped, isFalse);
    });
  });

  group('the four marks together', () {
    test('marks under 24 px are too far away', () {
      final frame = _frame(20);
      final PagePixels photo = _draw(
        width: frame.width,
        height: frame.height,
        centres: frame.centres,
        side: 20,
      );
      final MarkSnap snap = snapToMarks(photo, _handles(frame.centres, 20));
      expect(snap.snapped, isFalse);
      expect(snap.tooFarAway, isTrue);
    });

    test('marks of very different sizes are discarded', () {
      final frame = _frame(40);
      final PagePixels photo = _draw(
        width: frame.width,
        height: frame.height,
        centres: frame.centres,
        side: 40,
        sides: <double>[60, 40, 40, 30],
      );
      expect(snapToMarks(photo, _handles(frame.centres, 40)).snapped, isFalse);
      final PagePixels alike = _draw(
        width: frame.width,
        height: frame.height,
        centres: frame.centres,
        side: 40,
        sides: <double>[46, 40, 40, 36],
      );
      expect(snapToMarks(alike, _handles(frame.centres, 40)).snapped, isTrue);
    });

    test('a missing mark leaves every handle where it is', () {
      final frame = _frame(40);
      final PagePixels photo = _draw(
        width: frame.width,
        height: frame.height,
        centres: <math.Point<double>>[
          ...frame.centres.take(3),
          const math.Point<double>(-500, -500),
        ],
        side: 40,
      );
      expect(snapToMarks(photo, _handles(frame.centres, 40)).snapped, isFalse);
    });

    test('the nearest mark wins when two are in the window', () {
      final frame = _frame(40);
      final math.Point<double> c = frame.centres[0];
      final PagePixels photo = _draw(
        width: frame.width,
        height: frame.height,
        centres: frame.centres,
        side: 40,
        extra: (int x, int y) =>
            (x - (c.x + 70)).abs() <= 20 && (y - (c.y + 70)).abs() <= 20,
      );
      final PageQuad handles = <math.Point<double>>[
        math.Point<double>(c.x + 5, c.y + 5),
        ...frame.centres.skip(1),
      ];
      _expectSnapped(snapToMarks(photo, handles), frame.centres);
    });

    test('a concave quad of handles does not snap', () {
      final frame = _frame(40);
      final PagePixels photo = _draw(
        width: frame.width,
        height: frame.height,
        centres: frame.centres,
        side: 40,
      );
      final PageQuad bad = <math.Point<double>>[
        frame.centres[0],
        frame.centres[2],
        frame.centres[1],
        frame.centres[3],
      ];
      expect(snapToMarks(photo, bad).snapped, isFalse);
    });
  });

  group('start positions on a photographed page', () {
    final PageQuad placed = placePage(
      width: 1200,
      height: 1600,
      degrees: 4,
      fill: 0.93,
    );
    final PagePixels photo = SyntheticCamera(
      width: 1200,
      height: 1600,
      pageCorners: placed,
      noise: 2,
    ).shoot(SyntheticPage(code: PageCode(fixtureManifest.id, 0)));
    final PageQuad truth = marksInPhoto(placed);

    PageQuad around(double inset) => <math.Point<double>>[
      chartPointInPhoto(placed, inset, inset),
      chartPointInPhoto(placed, ReadableChart.pageWidth - inset, inset),
      chartPointInPhoto(
        placed,
        ReadableChart.pageWidth - inset,
        ReadableChart.pageHeight - inset,
      ),
      chartPointInPhoto(placed, inset, ReadableChart.pageHeight - inset),
    ];

    for (final PageQuadEvidence evidence in PageQuadEvidence.values) {
      test('from ${evidence.name} evidence', () {
        final PageQuad quad = switch (evidence) {
          PageQuadEvidence.paper => placed,
          // One corner clipped by the photo edge.
          PageQuadEvidence.partialPaper => <math.Point<double>>[
            placed[0],
            placed[1],
            math.Point<double>(placed[2].x - 20, placed[2].y - 25),
            placed[3],
          ],
          // The crop fits the outermost ink: the marks' outer edges.
          PageQuadEvidence.ink => around(
            ReadableChart.markInset - ReadableChart.markSide / 2,
          ),
        };
        final PageQuad start = chartStartQuad(
          (quad: quad, appliedQuad: quad, evidence: evidence),
          1200,
          1600,
        );
        _expectSnapped(snapToMarks(photo, start), truth, within: 1);
      });
    }

    test('without a suggestion, 10 % inside the photo', () {
      final PageQuad start = chartStartQuad(null, 1200, 1600);
      expect(start[0].x, closeTo(119.9, 1e-9));
      expect(start[2].y, closeTo(1439.1, 1e-9));
      // Here the marks are too far from those handles: nothing snaps.
      expect(snapToMarks(photo, start).snapped, isFalse);
      // A page whose marks sit about 10 % inside a photo of R's shape.
      final PageQuad filling = placePage(
        width: 1093,
        height: 1600,
        degrees: 1,
        fill: 0.896,
        offsetX: 12,
        offsetY: -15,
      );
      final PagePixels framed = SyntheticCamera(
        width: 1093,
        height: 1600,
        pageCorners: filling,
      ).shoot(SyntheticPage(code: PageCode(fixtureManifest.id, 0)));
      _expectSnapped(
        snapToMarks(framed, chartStartQuad(null, 1093, 1600)),
        marksInPhoto(filling),
        within: 1,
      );
    });

    test('a non-convex suggestion falls back to the photo inset', () {
      final PageQuad crossed = <math.Point<double>>[
        placed[0],
        placed[2],
        placed[1],
        placed[3],
      ];
      expect(
        chartStartQuad(
          (
            quad: crossed,
            appliedQuad: crossed,
            evidence: PageQuadEvidence.paper,
          ),
          1200,
          1600,
        ),
        chartStartQuad(null, 1200, 1600),
      );
    });

    test('mark edges are sharp here and wide when blurred', () {
      final double? sharp = markEdgeWidth(
        LinearPhoto(photo),
        ChartMapping(truth),
      );
      expect(sharp, isNotNull);
      expect(sharp, lessThan(3));
      final PagePixels blurred = SyntheticCamera(
        width: 1200,
        height: 1600,
        pageCorners: placed,
        blurRadius: 6,
      ).shoot(SyntheticPage(code: PageCode(fixtureManifest.id, 0)));
      expect(
        markEdgeWidth(LinearPhoto(blurred), ChartMapping(truth)),
        greaterThan(markMaxEdgeWidth),
      );
    });
  });
}
