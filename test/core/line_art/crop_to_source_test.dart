import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/chart_photo.dart';
import 'package:ink_lab/core/line_art/page_warp.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_crop.dart';

typedef _P = math.Point<double>;

void _close(_P a, _P b, {double within = 1e-9}) {
  expect(a.x, closeTo(b.x, within));
  expect(a.y, closeTo(b.y, within));
}

void main() {
  // A non-square photo, so a turn that swaps the axes would show.
  const int width = 400, height = 300;

  test('full-photo corners land on the source corners for each turn', () {
    const List<_P> full = <_P>[_P(0, 0), _P(1, 0), _P(1, 1), _P(0, 1)];
    const List<_P> source = <_P>[
      _P(0, 0),
      _P(399, 0),
      _P(399, 299),
      _P(0, 299),
    ];
    for (int turns = 0; turns < 4; turns++) {
      final PageQuad quad = cropToSourceQuad(full, turns, width, height);
      // The turned view's top left is the source corner `turns` steps
      // counter-clockwise: turning the photo clockwise brings its bottom
      // left to the top left.
      for (int i = 0; i < 4; i++) {
        _close(quad[i], source[(i - turns) % 4]);
      }
      expect(isConvexPageQuad(quad), isTrue);
    }
  });

  test('a perspective crop stays a convex, clockwise quad', () {
    const List<_P> crop = <_P>[
      _P(0.2, 0.1),
      _P(0.85, 0.15),
      _P(0.95, 0.9),
      _P(0.05, 0.8),
    ];
    for (int turns = 0; turns < 4; turns++) {
      expect(
        isConvexPageQuad(cropToSourceQuad(crop, turns, width, height)),
        isTrue,
      );
    }
  });

  test('taps round trip between the turned view and the source', () {
    final math.Random random = math.Random(5);
    for (int turns = 0; turns < 4; turns++) {
      for (int n = 0; n < 50; n++) {
        final _P tap = _P(random.nextDouble(), random.nextDouble());
        final _P source = turnedToSource(tap, turns, width, height);
        expect(source.x, inInclusiveRange(0, width - 1));
        expect(source.y, inInclusiveRange(0, height - 1));
        _close(sourceToTurned(source, turns, width, height), tap);
      }
    }
  });

  test('chart → photo → turned view → photo → chart is the identity', () {
    const List<_P> crop = <_P>[
      _P(0.12, 0.08),
      _P(0.9, 0.12),
      _P(0.86, 0.93),
      _P(0.1, 0.88),
    ];
    for (int turns = 0; turns < 4; turns++) {
      final ChartMapping mapping = ChartMapping(
        cropToSourceQuad(crop, turns, width, height),
      );
      for (final _P chart in const <_P>[_P(454, 505), _P(2000, 3100)]) {
        final _P photo = mapping.chartToPhoto(chart.x, chart.y);
        final _P shown = sourceToTurned(photo, turns, width, height);
        final _P back = turnedToSource(shown, turns, width, height);
        _close(mapping.photoToChart(back.x, back.y), chart, within: 1e-6);
      }
    }
  });

  test('turning a crop in Try on a page keeps the same source quad', () {
    const PageTryCrop crop = PageTryCrop(
      corners: <Offset>[
        Offset(0.2, 0.1),
        Offset(0.85, 0.15),
        Offset(0.95, 0.9),
        Offset(0.05, 0.8),
      ],
    );
    PageQuad source(PageTryCrop c) => cropToSourceQuad(
      <_P>[for (final Offset o in c.corners) _P(o.dx, o.dy)],
      c.quarterTurns,
      width,
      height,
    );
    final PageQuad original = source(crop);
    for (int delta = 1; delta < 4; delta++) {
      final PageQuad turned = source(crop.turned(delta));
      // The same corners, with another one first.
      for (int i = 0; i < 4; i++) {
        _close(turned[i], turnQuad(original, 4 - delta)[i], within: 1e-9);
      }
    }
  });
}
