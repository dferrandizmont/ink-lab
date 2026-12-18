import 'dart:math' as math;
import 'dart:typed_data';

import '../color_utils.dart';
import '../layout_rect.dart';
import '../line_art/page_warp.dart';
import '../model/custom_marker.dart';
import '../white_balance.dart';
import 'chart_manifest.dart';
import 'chart_page_code.dart';
import 'chart_photo.dart';
import 'mark_snap.dart';
import 'readable_chart_layout.dart';
import 'white_field.dart';

/// A sample with any linear channel at or above this is clipped.
const double chartClippedChannel = 0.98;

/// Paper clipped on more than this fraction of samples: "very bright".
const double chartBrightPaperFraction = 0.20;

/// A box with at least this fraction of clipped points: Too bright.
const double boxMaxClippedFraction = 0.30;

/// Fraction of the lightest and of the darkest points left out of a box's
/// colour.
const double boxTrimFraction = 0.15;

/// ΔE76 to the paper below which a box looks blank.
const double boxEmptyDeltaE = 3;

/// Spread (P90 − P10 of L*/100) below which a blank-looking box is empty.
const double boxEmptySpread = 0.08;

/// ΔE76 to the paper below which a box is very light.
const double boxVeryLightDeltaE = 8;

/// Spread above which a box is uneven.
const double boxUnevenSpread = 0.18;

/// A box with more than [boxNearPaperFraction] of its points within
/// [boxNearPaperDeltaE] of the paper is uneven (half painted).
const double boxNearPaperDeltaE = 6, boxNearPaperFraction = 0.40;

/// A box whose fitted white differs by more than this fraction from the
/// median of its four nearest paper samples is in a shadow.
const double boxShadowDifference = 0.10;

/// Radius of a re-read, as a fraction of the photo's short side.
const double rereadRadiusFraction = 0.015;

/// What a box of a read page holds.
enum ChartBoxStatus {
  /// Read and trusted: ticked by default.
  ready,

  /// Read, but see [ChartBoxReading.reason] before using it.
  check,

  /// Nothing painted.
  empty,

  /// Part of the box is outside the photo.
  notInPhoto,

  /// The marker printed on it was deleted (or deleted and re-created).
  noLongerInSet,
}

/// Why a box needs checking.
enum ChartBoxReason { tooBright, uneven, shadow, veryLight }

/// Why a photo cannot be read at all.
enum ChartPhotoProblem {
  /// "The photo is too dark to read. Take it again in daylight."
  tooDark,

  /// "The photo is blurry. Hold still and take it again."
  blurry,

  /// "Too far away. Move closer so the page fills the photo."
  tooFarAway,
}

/// One box of a read page.
final class ChartBoxReading {
  const ChartBoxReading({
    required this.index,
    required this.ref,
    required this.marker,
    required this.hex,
    required this.status,
    required this.reason,
    required this.spread,
    required this.deltaE,
    required this.useByDefault,
  });

  /// Position on the page, 0 to 35, in print order.
  final int index;

  /// The code printed on the box and the uid it is bound to.
  final ChartBoxRef ref;

  /// The marker the box resolves to now (by uid), or `null` when it is no
  /// longer in the set.
  final CustomMarker? marker;

  /// The colour read (`rrggbb`, lower case), corrected by the paper white;
  /// `null` when the box is not in the photo.
  final String? hex;

  final ChartBoxStatus status;

  /// Set for [ChartBoxStatus.check].
  final ChartBoxReason? reason;

  /// P90 − P10 of L*/100 over the box's points.
  final double spread;

  /// ΔE76 between the colour and the paper.
  final double deltaE;

  /// Whether the box's "use" checkbox starts ticked.
  final bool useByDefault;
}

/// A page chosen by hand when its strip cannot be read: the orientation
/// then comes from the corners as they are.
typedef ChartPageChoice = ({ChartManifest manifest, int pageIndex});

/// The outcome of reading a photographed page.
sealed class ChartPageOutcome {
  const ChartPageOutcome();
}

/// The page was found and its boxes read.
final class ChartPageRead extends ChartPageOutcome {
  const ChartPageRead({
    required this.manifest,
    required this.pageIndex,
    required this.quarterTurns,
    required this.chosenByHand,
    required this.boxes,
    required this.veryBright,
    required this.mapping,
    required this.whiteField,
  });

  final ChartManifest manifest;
  final int pageIndex;

  /// Which corner of the quad turned out to be the page's top left.
  final int quarterTurns;

  /// "Page chosen by hand".
  final bool chosenByHand;
  final List<ChartBoxReading> boxes;

  /// "The photo is very bright": much of the paper is clipped.
  final bool veryBright;

  /// Chart ↔ photo, with the page upright.
  final ChartMapping mapping;
  final WhiteField whiteField;

  /// Reads box [boxIndex] again around the source pixel [tap] (spec §7.7):
  /// the points of a disc of [rereadRadiusFraction] of the short side that
  /// fall in the box's sample zone, corrected like the automatic read.
  ChartReread reread(PagePixels photo, int boxIndex, math.Point<double> tap) {
    RangeError.checkValidIndex(boxIndex, boxes, 'boxIndex');
    final LinearPhoto image = LinearPhoto(photo);
    final LayoutRect box = ReadableChart.slots[boxIndex].box;
    final math.Point<double> at = mapping.photoToChart(tap.x, tap.y);
    if (!_inside(box, at)) return const ChartRereadOutsideBox();
    final LayoutRect zone = ReadableChart.sampleZone(box);
    final double radius =
        rereadRadiusFraction * math.min(image.width, image.height);
    const int steps = 11;
    final List<_Point3> points = <_Point3>[];
    final Float64List rgb = Float64List(3);
    final Float64List white = Float64List(3);
    for (int j = 0; j < steps; j++) {
      for (int i = 0; i < steps; i++) {
        final double dx = (2 * i / (steps - 1) - 1) * radius;
        final double dy = (2 * j / (steps - 1) - 1) * radius;
        if (dx * dx + dy * dy > radius * radius) continue;
        final double x = tap.x + dx, y = tap.y + dy;
        if (!image.contains(x, y)) continue;
        final math.Point<double> c = mapping.photoToChart(x, y);
        if (!_inside(zone, c)) continue;
        image.sampleInto(x, y, rgb);
        whiteField.whiteAt(c.x, c.y, white);
        points.add(_corrected(rgb, white));
      }
    }
    if (points.isEmpty) {
      // The grid can miss a thin overlap: take the zone's point nearest the
      // tap, when it is inside the disc.
      final math.Point<double>? near = _nearestInZone(zone, tap, radius);
      if (near == null || !image.contains(near.x, near.y)) {
        return const ChartRereadOutsideBox();
      }
      final math.Point<double> c = mapping.photoToChart(near.x, near.y);
      image.sampleInto(near.x, near.y, rgb);
      whiteField.whiteAt(
        c.x.clamp(zone.left, zone.right),
        c.y.clamp(zone.top, zone.bottom),
        white,
      );
      points.add(_corrected(rgb, white));
    }
    return ChartRereadColour(_hexOf(_robustColour(points)));
  }

  /// The point of [zone]'s outline in the photo nearest [tap], or `null`
  /// when it is farther than [radius].
  math.Point<double>? _nearestInZone(
    LayoutRect zone,
    math.Point<double> tap,
    double radius,
  ) {
    final List<math.Point<double>> quad = <math.Point<double>>[
      mapping.chartToPhoto(zone.left, zone.top),
      mapping.chartToPhoto(zone.right, zone.top),
      mapping.chartToPhoto(zone.right, zone.bottom),
      mapping.chartToPhoto(zone.left, zone.bottom),
    ];
    math.Point<double>? best;
    double bestDistance = radius;
    for (int i = 0; i < 4; i++) {
      final math.Point<double> a = quad[i], b = quad[(i + 1) % 4];
      final math.Point<double> ab = b - a;
      final double length2 = ab.x * ab.x + ab.y * ab.y;
      final double t = length2 == 0
          ? 0
          : (((tap.x - a.x) * ab.x + (tap.y - a.y) * ab.y) / length2).clamp(
              0.0,
              1.0,
            );
      final math.Point<double> p = math.Point<double>(
        a.x + t * ab.x,
        a.y + t * ab.y,
      );
      final double d = p.distanceTo(tap);
      if (d <= bestDistance) {
        bestDistance = d;
        best = p;
      }
    }
    return best;
  }
}

/// The page belongs to another set: "This page belongs to '{set}'."
final class ChartPageOfOtherSet extends ChartPageOutcome {
  const ChartPageOfOtherSet({required this.manifest, required this.pageIndex});

  final ChartManifest manifest;
  final int pageIndex;
}

/// A valid strip from a chart this phone does not know: "This chart was not
/// printed from this phone, or it is too old."
final class ChartPageUnknownPrint extends ChartPageOutcome {
  const ChartPageUnknownPrint(this.code);

  final PageCode code;
}

/// "This page cannot be read. Check the corners, or choose the page."
final class ChartPageUnreadable extends ChartPageOutcome {
  const ChartPageUnreadable();
}

/// The photo itself cannot be read.
final class ChartPhotoRefused extends ChartPageOutcome {
  const ChartPhotoRefused(this.problem);

  final ChartPhotoProblem problem;
}

/// The outcome of re-reading one box.
sealed class ChartReread {
  const ChartReread();
}

/// The colour read around the tap.
final class ChartRereadColour extends ChartReread {
  const ChartRereadColour(this.hex);

  /// `rrggbb`, lower case.
  final String hex;
}

/// "Tap inside the box of {code}." Nothing changes.
final class ChartRereadOutsideBox extends ChartReread {
  const ChartRereadOutsideBox();
}

/// Reads the page photographed in [photo] whose marks are at [corners].
///
/// Coordinate contract (spec §7.3): [corners] are source pixels of the
/// decoded [photo], clockwise from the handle at the top left of the screen.
/// The crop screen holds its handles normalised to the photo as shown
/// (turned by its quarter turns); `cropToSourceQuad` (`page_warp.dart`)
/// turns them into these corners, and taps on the shown photo reach source
/// pixels through `turnedToSource` before [ChartPageRead.reread].
///
/// The strip names the manifest and the page among [manifests] and fixes the
/// orientation; with [chosenPage] the strip is skipped and the corners are
/// taken as they are. Either way a page of another set than [setId] gives
/// [ChartPageOfOtherSet]. Blur is measured with the page upright; the paper
/// white decides darkness, including a local gain above 4 under any box.
/// When the strip cannot be read, a dark or blurred photo is named as such.
/// Boxes resolve by uid against [catalog]. Pure Dart: run it in an isolate.
/// Throws [ArgumentError] when the corners are not a convex quad and
/// [RangeError] when [chosenPage] has no such page.
ChartPageOutcome readChartPage({
  required PagePixels photo,
  required PageQuad corners,
  required String setId,
  required CustomCatalog catalog,
  required Iterable<ChartManifest> manifests,
  ChartPageChoice? chosenPage,
}) {
  if (!isConvexPageQuad(corners)) {
    throw ArgumentError('Expected a convex quad.');
  }
  if (chosenPage != null) {
    RangeError.checkValueInInterval(
      chosenPage.pageIndex,
      0,
      chosenPage.manifest.pageCount - 1,
      'chosenPage.pageIndex',
    );
  }
  final LinearPhoto image = LinearPhoto(photo);
  final ChartMapping mapping = ChartMapping(corners);
  final Float64List rgb = Float64List(3);

  // Marks too small to read the strip.
  for (final LayoutRect mark in ReadableChart.marks) {
    final double side = math.sqrt(
      mapping.photoArea(mark.left, mark.top, mark.right, mark.bottom),
    );
    if (side < markMinSide) {
      return const ChartPhotoRefused(ChartPhotoProblem.tooFarAway);
    }
  }

  final ChartManifest manifest;
  final int pageIndex;
  final int turns;
  if (chosenPage != null) {
    if (chosenPage.manifest.setId != setId) {
      return ChartPageOfOtherSet(
        manifest: chosenPage.manifest,
        pageIndex: chosenPage.pageIndex,
      );
    }
    manifest = chosenPage.manifest;
    pageIndex = chosenPage.pageIndex;
    turns = 0;
  } else {
    switch (readPageCode(image, corners, manifests)) {
      case PageCodeFound(
        manifest: final ChartManifest found,
        pageIndex: final int page,
        quarterTurns: final int quarterTurns,
      ):
        if (found.setId != setId) {
          return ChartPageOfOtherSet(manifest: found, pageIndex: page);
        }
        manifest = found;
        pageIndex = page;
        turns = quarterTurns;
      case PageCodeUnknown(:final PageCode code):
        return ChartPageUnknownPrint(code);
      case PageCodeUnreadable():
        return _whyUnreadable(image, mapping);
    }
  }

  final ChartMapping upright = mapping.turned(turns);
  final double? edgeWidth = markEdgeWidth(image, upright);
  if (edgeWidth != null && edgeWidth > markMaxEdgeWidth) {
    return const ChartPhotoRefused(ChartPhotoProblem.blurry);
  }
  final List<WhiteSample> samples = <WhiteSample>[];
  int clipped = 0;
  for (final ChartPoint p in ReadableChart.paperPoints) {
    if (!upright.average3x3(image, p.x, p.y, ReadableChart.sampleStep, rgb)) {
      continue;
    }
    samples.add(WhiteSample(p.x, p.y, rgb[0], rgb[1], rgb[2]));
    if (_isClipped(rgb)) clipped++;
  }
  if (samples.isEmpty) return const ChartPageUnreadable();
  final WhiteField field = WhiteField.fit(samples);
  final List<ChartBoxRef> refs = manifest.pages[pageIndex];
  if (field.tooDark ||
      Iterable<int>.generate(refs.length).any(
        (int i) => field.needsTooMuchGain(
          ReadableChart.sampleZone(ReadableChart.slots[i].box),
        ),
      )) {
    return const ChartPhotoRefused(ChartPhotoProblem.tooDark);
  }

  final CustomMarkerSet? set = catalog.setById(manifest.setId);
  final Map<String, CustomMarker> byUid = <String, CustomMarker>{
    if (set != null)
      for (final String code in set.codes)
        if (catalog.markers[code] case final CustomMarker m) m.uid: m,
  };
  return ChartPageRead(
    manifest: manifest,
    pageIndex: pageIndex,
    quarterTurns: turns,
    chosenByHand: chosenPage != null,
    veryBright: clipped > chartBrightPaperFraction * samples.length,
    mapping: upright,
    whiteField: field,
    boxes: List<ChartBoxReading>.unmodifiable(<ChartBoxReading>[
      for (int i = 0; i < refs.length; i++)
        _readBox(
          image,
          upright,
          field,
          samples,
          i,
          refs[i],
          byUid[refs[i].uid],
        ),
    ]),
  );
}

/// Lightness, among the points inside the corners, that counts as the
/// paper: most of a page is paper, even a full one.
const double chartInsidePaperPercentile = 0.75;

/// Why a strip could not be read, when the photo explains it: paper too
/// dark on R's edges (the same points whatever the orientation) and inside
/// the corners, or marks too blurred; otherwise the page is simply
/// unreadable.
///
/// R's edges alone are not enough: with the corners off the marks (left on
/// the paper's corners when the marks were not found) they fall on the
/// background around the page, and a bright photo would be called dark
/// (QA 1.8.0 F2).
ChartPageOutcome _whyUnreadable(LinearPhoto image, ChartMapping mapping) {
  final Float64List rgb = Float64List(3);
  final List<double> edge = <double>[
    for (final ChartPoint p in ReadableChart.edgePoints)
      if (mapping.average3x3(image, p.x, p.y, ReadableChart.sampleStep, rgb))
        linearLuminance(rgb[0], rgb[1], rgb[2]),
  ];
  if (edge.isNotEmpty &&
      _median(edge) < WhiteBalance.minReferenceLuminance &&
      _paperInside(image, mapping) < WhiteBalance.minReferenceLuminance) {
    return const ChartPhotoRefused(ChartPhotoProblem.tooDark);
  }
  final double? width = markEdgeWidthAnyTurn(image, mapping);
  if (width != null && width > markMaxEdgeWidth) {
    return const ChartPhotoRefused(ChartPhotoProblem.blurry);
  }
  return const ChartPageUnreadable();
}

/// The [chartInsidePaperPercentile] of the linear luminance on a 24 x 32
/// grid over R, or 0 when no point is in the photo.
double _paperInside(LinearPhoto image, ChartMapping mapping) {
  const int across = 24, down = 32;
  final List<double> values = <double>[];
  for (int j = 0; j < down; j++) {
    for (int i = 0; i < across; i++) {
      final math.Point<double> p = mapping.chartToPhoto(
        ReadableChart.refLeft + (i + 0.5) / across * ReadableChart.refWidth,
        ReadableChart.refTop + (j + 0.5) / down * ReadableChart.refHeight,
      );
      if (image.contains(p.x, p.y)) values.add(image.luminanceAt(p.x, p.y));
    }
  }
  if (values.isEmpty) return 0;
  values.sort();
  return _percentile(values, chartInsidePaperPercentile);
}

typedef _Point3 = ({double r, double g, double b});

ChartBoxReading _readBox(
  LinearPhoto image,
  ChartMapping mapping,
  WhiteField field,
  List<WhiteSample> paper,
  int index,
  ChartBoxRef ref,
  CustomMarker? marker,
) {
  final LayoutRect box = ReadableChart.slots[index].box;
  ChartBoxReading result(
    ChartBoxStatus status, {
    String? hex,
    ChartBoxReason? reason,
    double spread = 0,
    double deltaE = 0,
    bool use = false,
  }) => ChartBoxReading(
    index: index,
    ref: ref,
    marker: marker,
    hex: hex,
    status: status,
    reason: reason,
    spread: spread,
    deltaE: deltaE,
    useByDefault: use,
  );

  final List<ChartPoint> chartPoints = ReadableChart.boxSamplePoints(box);
  final List<math.Point<double>> photoPoints = <math.Point<double>>[
    for (final ChartPoint p in chartPoints) mapping.chartToPhoto(p.x, p.y),
  ];
  if (photoPoints.any((p) => !image.contains(p.x, p.y))) {
    return result(ChartBoxStatus.notInPhoto);
  }

  final Float64List rgb = Float64List(3);
  final Float64List white = Float64List(3);
  final List<_Point3> points = <_Point3>[];
  int clipped = 0;
  for (int i = 0; i < chartPoints.length; i++) {
    image.sampleInto(photoPoints[i].x, photoPoints[i].y, rgb);
    if (_isClipped(rgb)) clipped++;
    field.whiteAt(chartPoints[i].x, chartPoints[i].y, white);
    points.add(_corrected(rgb, white));
  }
  final _Point3 colour = _robustColour(points);
  final String hex = _hexOf(colour);
  final LabColor lab = linearRgbToLab(colour.r, colour.g, colour.b);
  final LabColor paperLab = linearRgbToLab(1, 1, 1);
  final double deltaE = deltaE76(lab, paperLab);
  final List<LabColor> labs = <LabColor>[
    for (final _Point3 p in points) linearRgbToLab(p.r, p.g, p.b),
  ];
  final List<double> lightness = <double>[
    for (final LabColor l in labs) l.l / 100,
  ]..sort();
  final double spread =
      _percentile(lightness, 0.9) - _percentile(lightness, 0.1);
  final int nearPaper = labs
      .where((LabColor l) => deltaE76(l, paperLab) < boxNearPaperDeltaE)
      .length;

  ChartBoxReading check(ChartBoxReason reason, {bool use = false}) => result(
    ChartBoxStatus.check,
    hex: hex,
    reason: reason,
    spread: spread,
    deltaE: deltaE,
    use: use,
  );

  if (marker == null) {
    return result(
      ChartBoxStatus.noLongerInSet,
      hex: hex,
      spread: spread,
      deltaE: deltaE,
    );
  }
  if (clipped >= boxMaxClippedFraction * points.length) {
    return check(ChartBoxReason.tooBright);
  }
  if (deltaE < boxEmptyDeltaE) {
    return spread < boxEmptySpread
        ? result(ChartBoxStatus.empty, hex: hex, spread: spread, deltaE: deltaE)
        : check(ChartBoxReason.uneven);
  }
  if (_inShadow(field, paper, box)) return check(ChartBoxReason.shadow);
  if (deltaE < boxVeryLightDeltaE) {
    return check(ChartBoxReason.veryLight, use: !marker.hasColor);
  }
  if (spread > boxUnevenSpread ||
      nearPaper > boxNearPaperFraction * points.length) {
    return check(ChartBoxReason.uneven);
  }
  return result(
    ChartBoxStatus.ready,
    hex: hex,
    spread: spread,
    deltaE: deltaE,
    use: true,
  );
}

/// Whether the fitted white at [box]'s centre differs by more than
/// [boxShadowDifference] from the median of its four nearest paper samples.
bool _inShadow(WhiteField field, List<WhiteSample> paper, LayoutRect box) {
  final double cx = box.left + box.width / 2;
  final double cy = box.top + box.height / 2;
  final List<WhiteSample> nearest = List<WhiteSample>.of(paper)
    ..sort((WhiteSample a, WhiteSample b) {
      final double da = (a.x - cx) * (a.x - cx) + (a.y - cy) * (a.y - cy);
      final double db = (b.x - cx) * (b.x - cx) + (b.y - cy) * (b.y - cy);
      return da.compareTo(db);
    });
  final double local = _median(<double>[
    for (final WhiteSample s in nearest.take(4)) s.luminance,
  ]);
  final double fitted = field.luminanceAt(cx, cy);
  return (fitted - local).abs() > boxShadowDifference * fitted;
}

bool _isClipped(List<double> rgb) =>
    rgb[0] >= chartClippedChannel ||
    rgb[1] >= chartClippedChannel ||
    rgb[2] >= chartClippedChannel;

bool _inside(LayoutRect rect, math.Point<double> p) =>
    p.x >= rect.left &&
    p.x <= rect.right &&
    p.y >= rect.top &&
    p.y <= rect.bottom;

/// [rgb] divided by the local [white], gains clamped as [WhiteBalance],
/// each channel clamped to 0–1.
_Point3 _corrected(List<double> rgb, List<double> white) {
  double channel(double value, double paper) =>
      (value * (1 / paper).clamp(WhiteBalance.minGain, WhiteBalance.maxGain))
          .clamp(0.0, 1.0);
  return (
    r: channel(rgb[0], white[0]),
    g: channel(rgb[1], white[1]),
    b: channel(rgb[2], white[2]),
  );
}

/// Mean of [points] without the lightest and darkest [boxTrimFraction].
_Point3 _robustColour(List<_Point3> points) {
  final List<_Point3> sorted = List<_Point3>.of(points)
    ..sort(
      (_Point3 a, _Point3 b) => linearLuminance(
        a.r,
        a.g,
        a.b,
      ).compareTo(linearLuminance(b.r, b.g, b.b)),
    );
  final int drop = (boxTrimFraction * sorted.length).floor();
  final Iterable<_Point3> kept = sorted.length > 2 * drop
      ? sorted.sublist(drop, sorted.length - drop)
      : sorted;
  double r = 0, g = 0, b = 0;
  for (final _Point3 p in kept) {
    r += p.r;
    g += p.g;
    b += p.b;
  }
  final int n = kept.length;
  return (r: r / n, g: g / n, b: b / n);
}

String _hexOf(_Point3 linear) {
  int byte(double channel) =>
      (encodeSrgbChannel(channel.clamp(0.0, 1.0)) * 255).round().clamp(0, 255);
  final int value =
      (byte(linear.r) << 16) | (byte(linear.g) << 8) | byte(linear.b);
  return value.toRadixString(16).padLeft(6, '0');
}

double _percentile(List<double> sorted, double p) =>
    sorted[(p * (sorted.length - 1)).round()];

double _median(List<double> values) {
  final List<double> sorted = List<double>.of(values)..sort();
  final int mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2;
}
