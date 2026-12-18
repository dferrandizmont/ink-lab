import 'dart:math' as math;
import 'dart:typed_data';

import '../layout_rect.dart';
import '../white_balance.dart';
import 'chart_photo.dart';
import 'readable_chart_layout.dart';

/// The shape of a fitted paper white field, from the richest to the plainest.
enum WhiteFieldModel {
  /// `a + bx + cy + dx² + exy + fy²` per channel.
  quadratic,

  /// `a + bx + cy` per channel.
  plane,

  /// The median of each channel.
  constant,
}

/// The paper white measured at one point of reserved paper: a 3 x 3 average
/// in linear RGB, at chart pixel ([x], [y]).
final class WhiteSample {
  const WhiteSample(this.x, this.y, this.red, this.green, this.blue);

  final double x, y;
  final double red, green, blue;

  double get luminance => linearLuminance(red, green, blue);

  @override
  String toString() => 'WhiteSample($x, $y: $red, $green, $blue)';
}

/// Points needed in each quadrant of R for the quadratic model.
const int whiteQuadraticPerQuadrant = 4;

/// Points needed, spread over both axes, for the plane model.
const int whitePlaneMinPoints = 6;

/// Spread in normalised units ([-1, 1] over R) the plane needs on each axis.
const double whitePlaneMinSpread = 0.5;

/// A Cholesky pivot below this fraction of the largest diagonal entry means
/// the model is not determined by the points: use the next simpler one.
const double whitePivotTolerance = 1e-9;

/// Outlier passes, each dropping points whose residual from the median
/// residual passes `max(whiteOutlierMads × MAD, whiteOutlierFloor)`.
const int whiteOutlierPasses = 2;
const double whiteOutlierMads = 2.5, whiteOutlierFloor = 0.005;

/// Before fitting, samples darker than this fraction of the 90th percentile
/// of sample luminance are set aside: paper in a shadow is only ever darker
/// than paper in the light, and a coherent shade over a third of the
/// samples is more than the MAD passes can reject (a gradient or vignetting
/// that keeps the darkest paper above half of the brightest is kept).
const double whiteShadeFraction = 0.5;

/// Predictions never go below this, so a gain stays finite.
const double whiteMinPrediction = 0.05;

/// The white of the paper across the page (spec §7.5), fitted per channel
/// in linear RGB over chart coordinates normalised to [-1, 1] across R.
///
/// The model follows the coverage of the points: at least four in each
/// quadrant of R gives the quadratic, at least six spread over both axes the
/// plane, anything else a constant. A system whose Cholesky pivot is too
/// small falls back to the next simpler model (the plane only when the
/// points cover it). Samples in deep shade ([whiteShadeFraction]) are set
/// aside first; two outlier passes follow, and after each one the coverage
/// and conditioning checks run again.
final class WhiteField {
  WhiteField._(this.model, this._coefficients, this.inliers)
    : medianChannels = List<double>.unmodifiable(<double>[
        _median(<double>[for (final WhiteSample s in inliers) s.red]),
        _median(<double>[for (final WhiteSample s in inliers) s.green]),
        _median(<double>[for (final WhiteSample s in inliers) s.blue]),
      ]),
      medianLuminance = _median(<double>[
        for (final WhiteSample s in inliers) s.luminance,
      ]);

  /// Fits [samples]. Throws [ArgumentError] when there are none.
  factory WhiteField.fit(List<WhiteSample> samples) {
    if (samples.isEmpty) throw ArgumentError('No paper samples.');
    final List<double> luminances = <double>[
      for (final WhiteSample s in samples) s.luminance,
    ]..sort();
    final double bright = luminances[(0.9 * (luminances.length - 1)).round()];
    List<WhiteSample> points = <WhiteSample>[
      for (final WhiteSample s in samples)
        if (s.luminance >= whiteShadeFraction * bright) s,
    ];
    _Fit fit = _fitBest(points);
    for (int pass = 0; pass < whiteOutlierPasses; pass++) {
      final List<WhiteSample> kept = _withoutOutliers(points, fit);
      if (kept.isEmpty || kept.length == points.length) break;
      points = kept;
      fit = _fitBest(points);
    }
    return WhiteField._(
      fit.model,
      fit.coefficients,
      List<WhiteSample>.unmodifiable(points),
    );
  }

  final WhiteFieldModel model;

  /// Six coefficients per channel (red, green, blue); unused ones are zero.
  final Float64List _coefficients;

  /// The samples the final model was fitted on.
  final List<WhiteSample> inliers;

  /// Median red, green and blue of [inliers].
  final List<double> medianChannels;

  /// Median luminance of [inliers].
  final double medianLuminance;

  /// Whether the paper is too dark to correct: its median luminance is
  /// below [WhiteBalance.minReferenceLuminance] or a channel would need a
  /// gain above [WhiteBalance.maxGain].
  bool get tooDark =>
      medianLuminance < WhiteBalance.minReferenceLuminance ||
      medianChannels.any((double c) => c * WhiteBalance.maxGain < 1);

  /// Whether some point of [rect] (chart pixels; a 3 x 3 grid over it) has
  /// a fitted channel that would need a gain above [WhiteBalance.maxGain]:
  /// clamping that gain would tint the paper, so the page is refused.
  bool needsTooMuchGain(LayoutRect rect) {
    final Float64List w = Float64List(3);
    for (int j = 0; j <= 2; j++) {
      for (int i = 0; i <= 2; i++) {
        whiteAt(
          rect.left + i * rect.width / 2,
          rect.top + j * rect.height / 2,
          w,
        );
        if (w.any((double c) => c * WhiteBalance.maxGain < 1)) return true;
      }
    }
    return false;
  }

  /// Writes the fitted white at chart pixel ([x], [y]) into [out], each
  /// channel at least [whiteMinPrediction].
  void whiteAt(double x, double y, List<double> out) {
    final double nx = _nx(x), ny = _ny(y);
    final List<double> basis = <double>[1, nx, ny, nx * nx, nx * ny, ny * ny];
    for (int c = 0; c < 3; c++) {
      double sum = 0;
      for (int k = 0; k < 6; k++) {
        sum += _coefficients[c * 6 + k] * basis[k];
      }
      out[c] = math.max(whiteMinPrediction, sum);
    }
  }

  /// Fitted white luminance at chart pixel ([x], [y]).
  double luminanceAt(double x, double y) {
    final Float64List w = Float64List(3);
    whiteAt(x, y, w);
    return linearLuminance(w[0], w[1], w[2]);
  }

  @override
  String toString() =>
      'WhiteField($model, ${inliers.length} points, '
      'median Y ${medianLuminance.toStringAsFixed(3)})';
}

double _nx(double x) =>
    2 * (x - ReadableChart.refLeft) / ReadableChart.refWidth - 1;
double _ny(double y) =>
    2 * (y - ReadableChart.refTop) / ReadableChart.refHeight - 1;

final class _Fit {
  _Fit(this.model, this.coefficients);

  final WhiteFieldModel model;
  final Float64List coefficients;

  double predict(int channel, double nx, double ny) {
    final int o = channel * 6;
    return coefficients[o] +
        coefficients[o + 1] * nx +
        coefficients[o + 2] * ny +
        coefficients[o + 3] * nx * nx +
        coefficients[o + 4] * nx * ny +
        coefficients[o + 5] * ny * ny;
  }
}

/// The richest model the coverage of [points] allows.
WhiteFieldModel whiteModelForCoverage(List<WhiteSample> points) {
  final List<int> quadrants = <int>[0, 0, 0, 0];
  for (final WhiteSample s in points) {
    quadrants[(_nx(s.x) < 0 ? 0 : 1) + (_ny(s.y) < 0 ? 0 : 2)]++;
  }
  if (quadrants.every((int n) => n >= whiteQuadraticPerQuadrant)) {
    return WhiteFieldModel.quadratic;
  }
  return _planeCovered(points)
      ? WhiteFieldModel.plane
      : WhiteFieldModel.constant;
}

bool _planeCovered(List<WhiteSample> points) {
  if (points.length < whitePlaneMinPoints) return false;
  double minX = double.infinity, maxX = -double.infinity;
  double minY = double.infinity, maxY = -double.infinity;
  for (final WhiteSample s in points) {
    final double nx = _nx(s.x), ny = _ny(s.y);
    minX = math.min(minX, nx);
    maxX = math.max(maxX, nx);
    minY = math.min(minY, ny);
    maxY = math.max(maxY, ny);
  }
  return maxX - minX >= whitePlaneMinSpread &&
      maxY - minY >= whitePlaneMinSpread;
}

/// The model the coverage allows, then simpler ones while the system is
/// singular. A quadratic that fails falls to the plane only when the points
/// also cover the plane.
_Fit _fitBest(List<WhiteSample> points) {
  WhiteFieldModel model = whiteModelForCoverage(points);
  while (true) {
    final _Fit? fit = _solve(points, model);
    if (fit != null) return fit;
    model = model == WhiteFieldModel.quadratic && _planeCovered(points)
        ? WhiteFieldModel.plane
        : WhiteFieldModel.constant;
  }
}

_Fit? _solve(List<WhiteSample> points, WhiteFieldModel model) {
  final Float64List coefficients = Float64List(18);
  if (model == WhiteFieldModel.constant) {
    coefficients[0] = _median(<double>[for (final s in points) s.red]);
    coefficients[6] = _median(<double>[for (final s in points) s.green]);
    coefficients[12] = _median(<double>[for (final s in points) s.blue]);
    return _Fit(model, coefficients);
  }
  final int n = model == WhiteFieldModel.quadratic ? 6 : 3;
  final Float64List normal = Float64List(n * n);
  final Float64List rhs = Float64List(n * 3);
  final Float64List basis = Float64List(6);
  for (final WhiteSample s in points) {
    final double nx = _nx(s.x), ny = _ny(s.y);
    basis
      ..[0] = 1
      ..[1] = nx
      ..[2] = ny
      ..[3] = nx * nx
      ..[4] = nx * ny
      ..[5] = ny * ny;
    for (int i = 0; i < n; i++) {
      for (int j = 0; j < n; j++) {
        normal[i * n + j] += basis[i] * basis[j];
      }
      rhs[i] += basis[i] * s.red;
      rhs[n + i] += basis[i] * s.green;
      rhs[2 * n + i] += basis[i] * s.blue;
    }
  }
  // Cholesky: normal = L Lᵀ, refused when a pivot is too small.
  double largest = 0;
  for (int i = 0; i < n; i++) {
    largest = math.max(largest, normal[i * n + i]);
  }
  final Float64List l = Float64List(n * n);
  for (int j = 0; j < n; j++) {
    double pivot = normal[j * n + j];
    for (int k = 0; k < j; k++) {
      pivot -= l[j * n + k] * l[j * n + k];
    }
    if (!(pivot > whitePivotTolerance * largest)) return null;
    final double root = math.sqrt(pivot);
    l[j * n + j] = root;
    for (int i = j + 1; i < n; i++) {
      double sum = normal[i * n + j];
      for (int k = 0; k < j; k++) {
        sum -= l[i * n + k] * l[j * n + k];
      }
      l[i * n + j] = sum / root;
    }
  }
  for (int c = 0; c < 3; c++) {
    final Float64List y = Float64List(n);
    for (int i = 0; i < n; i++) {
      double sum = rhs[c * n + i];
      for (int k = 0; k < i; k++) {
        sum -= l[i * n + k] * y[k];
      }
      y[i] = sum / l[i * n + i];
    }
    for (int i = n - 1; i >= 0; i--) {
      double sum = y[i];
      for (int k = i + 1; k < n; k++) {
        sum -= l[k * n + i] * coefficients[c * 6 + k];
      }
      coefficients[c * 6 + i] = sum / l[i * n + i];
    }
  }
  return _Fit(model, coefficients);
}

List<WhiteSample> _withoutOutliers(List<WhiteSample> points, _Fit fit) {
  final List<List<double>> residuals = <List<double>>[
    for (int c = 0; c < 3; c++)
      <double>[
        for (final WhiteSample s in points)
          <double>[s.red, s.green, s.blue][c] -
              fit.predict(c, _nx(s.x), _ny(s.y)),
      ],
  ];
  final List<double> centre = <double>[];
  final List<double> limit = <double>[];
  for (final List<double> r in residuals) {
    final double median = _median(r);
    final double mad = _median(<double>[
      for (final double v in r) (v - median).abs(),
    ]);
    centre.add(median);
    limit.add(math.max(whiteOutlierMads * mad, whiteOutlierFloor));
  }
  return <WhiteSample>[
    for (int i = 0; i < points.length; i++)
      if (<int>[
        0,
        1,
        2,
      ].every((int c) => (residuals[c][i] - centre[c]).abs() <= limit[c]))
        points[i],
  ];
}

double _median(List<double> values) {
  if (values.isEmpty) return 0;
  final List<double> sorted = List<double>.of(values)..sort();
  final int mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2;
}
