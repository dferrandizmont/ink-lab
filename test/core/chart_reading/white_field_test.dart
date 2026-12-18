import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/chart_reading/white_field.dart';
import 'package:ink_lab/core/layout_rect.dart';

/// Normalised coordinates of chart pixel ([x], [y]) over R.
(double, double) _n(double x, double y) =>
    (2 * (x - 132) / 2216 - 1, 2 * (y - 132) / 3244 - 1);

/// A smooth white: brighter at the top left, warmer on the right.
List<double> _truth(double x, double y) {
  final (double nx, double ny) = _n(x, y);
  final double base =
      0.7 -
      0.08 * nx -
      0.05 * ny -
      0.06 * nx * nx +
      0.03 * nx * ny -
      0.04 * ny * ny;
  return <double>[base, base * 0.9, base * 0.75 - 0.02 * nx];
}

WhiteSample _sample(ChartPoint p, [double factor = 1]) {
  final List<double> w = _truth(p.x, p.y);
  return WhiteSample(p.x, p.y, w[0] * factor, w[1] * factor, w[2] * factor);
}

/// The chart point at normalised ([nx], [ny]).
ChartPoint _at(double nx, double ny) =>
    ChartPoint(132 + (nx + 1) / 2 * 2216, 132 + (ny + 1) / 2 * 3244);

void _expectFits(WhiteField field, {double tolerance = 1e-9}) {
  final Float64List w = Float64List(3);
  for (final slot in ReadableChart.slots) {
    final double x = slot.box.left + slot.box.width / 2;
    final double y = slot.box.top + slot.box.height / 2;
    field.whiteAt(x, y, w);
    final List<double> truth = _truth(x, y);
    for (int c = 0; c < 3; c++) {
      expect(w[c], closeTo(truth[c], tolerance), reason: '$c at $x, $y');
    }
  }
}

void main() {
  test('the paper points give the quadratic and recover it exactly', () {
    final WhiteField field = WhiteField.fit(<WhiteSample>[
      for (final ChartPoint p in ReadableChart.paperPoints) _sample(p),
    ]);
    expect(field.model, WhiteFieldModel.quadratic);
    expect(field.inliers, hasLength(ReadableChart.paperPoints.length));
    _expectFits(field);
    expect(field.tooDark, isFalse);
  });

  test('fewer than four points in a quadrant gives the plane', () {
    final List<WhiteSample> samples = <WhiteSample>[
      for (final ChartPoint p in ReadableChart.paperPoints)
        if (_n(p.x, p.y).$2 < 0 || _n(p.x, p.y).$1 < 0) _sample(p),
      _sample(_at(0.5, 0.5)),
      _sample(_at(0.6, 0.7)),
      _sample(_at(0.7, 0.2)),
    ];
    expect(whiteModelForCoverage(samples), WhiteFieldModel.plane);
    expect(WhiteField.fit(samples).model, WhiteFieldModel.plane);
  });

  test('few or bunched points give a constant (the median)', () {
    final List<WhiteSample> bunched = <WhiteSample>[
      for (int i = 0; i < 10; i++) _sample(_at(-0.5 + 0.01 * i, -0.5)),
    ];
    final WhiteField field = WhiteField.fit(bunched);
    expect(field.model, WhiteFieldModel.constant);
    final Float64List w = Float64List(3);
    field.whiteAt(2000, 3000, w);
    expect(w[0], closeTo(field.medianChannels[0], 1e-12));
    final WhiteField one = WhiteField.fit(<WhiteSample>[
      const WhiteSample(500, 500, 0.6, 0.6, 0.6),
    ]);
    expect(one.model, WhiteFieldModel.constant);
    one.whiteAt(0, 0, w);
    expect(w, <double>[0.6, 0.6, 0.6]);
  });

  test('a singular quadratic falls back to the plane', () {
    // Every quadrant is covered, but y² is constant on two lines: the
    // normal matrix of the quadratic is singular.
    final List<WhiteSample> samples = <WhiteSample>[
      for (int i = 0; i < 10; i++) ...<WhiteSample>[
        _sample(_at(-0.9 + 0.2 * i, -0.6)),
        _sample(_at(-0.9 + 0.2 * i, 0.6)),
      ],
    ];
    expect(whiteModelForCoverage(samples), WhiteFieldModel.quadratic);
    expect(WhiteField.fit(samples).model, WhiteFieldModel.plane);
  });

  test('a singular plane (points on one line) falls back to a constant', () {
    final List<WhiteSample> diagonal = <WhiteSample>[
      for (int i = 0; i < 9; i++) _sample(_at(-0.8 + 0.2 * i, -0.8 + 0.2 * i)),
    ];
    expect(whiteModelForCoverage(diagonal), WhiteFieldModel.plane);
    expect(WhiteField.fit(diagonal).model, WhiteFieldModel.constant);
  });

  test('outliers (a shadow, ink spilt into a gap) are dropped', () {
    final List<WhiteSample> samples = <WhiteSample>[
      for (final ChartPoint p in ReadableChart.paperPoints) _sample(p),
    ];
    for (final int i in <int>[3, 4, 30, 31, 32, 60]) {
      final WhiteSample s = samples[i];
      samples[i] = WhiteSample(
        s.x,
        s.y,
        s.red * 0.5,
        s.green * 0.5,
        s.blue * 0.3,
      );
    }
    final WhiteField field = WhiteField.fit(samples);
    expect(field.model, WhiteFieldModel.quadratic);
    expect(field.inliers.length, lessThanOrEqualTo(samples.length - 6));
    for (final int i in <int>[3, 4, 30, 31, 32, 60]) {
      expect(field.inliers.contains(samples[i]), isFalse);
    }
    _expectFits(field, tolerance: 0.003);
  });

  test('coverage is checked again after each outlier pass', () {
    // Three quadrants are well covered; the fourth has exactly four points,
    // two of them in a light shadow (kept by the shade filter, dropped by
    // the outlier passes). Once those go, the quadratic is no longer
    // allowed.
    final List<WhiteSample> samples = <WhiteSample>[
      for (final ChartPoint p in ReadableChart.paperPoints)
        if (_n(p.x, p.y).$1 < 0 || _n(p.x, p.y).$2 < 0) _sample(p),
      _sample(_at(0.3, 0.3)),
      _sample(_at(0.8, 0.6)),
      _sample(_at(0.5, 0.9), 0.75),
      _sample(_at(0.9, 0.2), 0.75),
    ];
    expect(whiteModelForCoverage(samples), WhiteFieldModel.quadratic);
    final WhiteField field = WhiteField.fit(samples);
    expect(field.model, WhiteFieldModel.plane);
    expect(field.inliers.length, lessThan(samples.length));
  });

  test('predictions are never below 0.05', () {
    final WhiteField field = WhiteField.fit(<WhiteSample>[
      for (final ChartPoint p in ReadableChart.paperPoints)
        WhiteSample(p.x, p.y, 0.3 + 0.25 * _n(p.x, p.y).$1, 0.5, 0.5),
    ]);
    final Float64List w = Float64List(3);
    field.whiteAt(-6000, 1000, w);
    expect(w[0], whiteMinPrediction);
    expect(w[1], closeTo(0.5, 1e-9));
  });

  test('too dark: low luminance or a channel needing a gain over 4', () {
    WhiteField flat(double r, double g, double b) =>
        WhiteField.fit(<WhiteSample>[
          for (final ChartPoint p in ReadableChart.paperPoints)
            WhiteSample(p.x, p.y, r, g, b),
        ]);
    expect(flat(0.2, 0.2, 0.2).tooDark, isTrue);
    expect(flat(0.8, 0.8, 0.2).tooDark, isTrue);
    expect(flat(0.3, 0.3, 0.3).tooDark, isFalse);
    expect(flat(0.8, 0.8, 0.26).tooDark, isFalse);
  });

  test('no samples is an error', () {
    expect(() => WhiteField.fit(const <WhiteSample>[]), throwsArgumentError);
  });

  test('a singular quadratic without spread falls to a constant (S1)', () {
    // Four tight quadrants with only two distinct x: the quadratic is
    // singular (x² is constant) and the x spread is too small for a plane.
    final List<WhiteSample> samples = <WhiteSample>[
      for (final double nx in <double>[-0.04, 0.04])
        for (final double ny in <double>[
          -0.5,
          -0.45,
          -0.4,
          -0.35,
          0.35,
          0.4,
          0.45,
          0.5,
        ])
          _sample(_at(nx, ny)),
    ];
    expect(whiteModelForCoverage(samples), WhiteFieldModel.quadratic);
    expect(WhiteField.fit(samples).model, WhiteFieldModel.constant);
  });

  test('deep shade is set aside before fitting (M4)', () {
    // A third of the samples (R's left and bottom edges) in deep shade.
    final List<WhiteSample> samples = <WhiteSample>[
      for (final ChartPoint p in ReadableChart.paperPoints)
        _sample(p, p.x < 165 || p.y > 3364 ? 0.3 : 1),
    ];
    final WhiteField field = WhiteField.fit(samples);
    expect(field.model, WhiteFieldModel.quadratic);
    _expectFits(field, tolerance: 1e-9);
  });

  test('the lowest local white of a rectangle (M1)', () {
    final WhiteField field = WhiteField.fit(<WhiteSample>[
      for (final ChartPoint p in ReadableChart.paperPoints)
        WhiteSample(p.x, p.y, 0.7, 0.7, 0.35 + 0.25 * _n(p.x, p.y).$1),
    ]);
    expect(field.tooDark, isFalse, reason: 'the medians are fine');
    final LayoutRect left = ReadableChart.slots.first.box;
    final LayoutRect right = ReadableChart.slots[3].box;
    expect(field.needsTooMuchGain(left), isTrue);
    expect(field.needsTooMuchGain(right), isFalse);
  });
}
