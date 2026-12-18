import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/chart_manifest.dart';
import 'package:ink_lab/core/chart_reading/chart_page_code.dart';
import 'package:ink_lab/core/chart_reading/chart_photo.dart';
import 'package:ink_lab/core/chart_reading/chart_reader.dart';
import 'package:ink_lab/core/chart_reading/mark_snap.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/chart_reading/white_field.dart';
import 'package:ink_lab/core/layout_rect.dart';
import 'package:ink_lab/core/line_art/page_quad.dart';
import 'package:ink_lab/core/line_art/page_warp.dart';
import 'package:ink_lab/core/model/custom_marker.dart';

import 'chart_fixtures.dart';
import 'synthetic_chart.dart';

/// A full first page painted with [fixturePalette].
SyntheticPage _paintedPage({
  Map<int, BoxPaint> overrides = const <int, BoxPaint>{},
  PageCode? code,
  bool strip = true,
  PageCode? upsideDownCode,
}) => SyntheticPage(
  code: strip ? code ?? PageCode(fixtureManifest.id, 0) : null,
  upsideDownCode: upsideDownCode,
  boxes: <int, BoxPaint>{
    for (int i = 0; i < 36; i++) i: SolidPaint(fixturePalette[i]),
    ...overrides,
  },
);

ChartPageOutcome _read(
  PagePixels photo,
  PageQuad corners, {
  CustomCatalog? catalog,
  List<ChartManifest>? manifests,
  ChartPageChoice? chosenPage,
}) => readChartPage(
  photo: photo,
  corners: corners,
  setId: fixtureSetId,
  catalog: catalog ?? fixtureCatalog(),
  manifests: manifests ?? <ChartManifest>[fixtureManifest, otherSetManifest],
  chosenPage: chosenPage,
);

ChartPageRead _expectRead(ChartPageOutcome outcome) {
  expect(outcome, isA<ChartPageRead>());
  return outcome as ChartPageRead;
}

void _expectPaletteBack(
  ChartPageRead read, {
  double tolerance = 3,
  Set<int> skip = const <int>{},
}) {
  for (final ChartBoxReading box in read.boxes) {
    if (skip.contains(box.index)) continue;
    expect(box.status, ChartBoxStatus.ready, reason: 'box ${box.index}');
    expect(box.useByDefault, isTrue, reason: 'box ${box.index}');
    expect(
      deltaEHex(box.hex!, fixturePalette[box.index]),
      lessThan(tolerance),
      reason: 'box ${box.index}: ${box.hex} vs ${fixturePalette[box.index]}',
    );
  }
}

/// A flat page filling a portrait photo, read with the exact mark centres.
({PagePixels photo, PageQuad corners}) _flat(
  SyntheticPage page, {
  int width = 1200,
  int height = 1600,
  double fill = 0.95,
  double offsetX = 0,
  ChartLight? light,
  double level = 0.8,
  int blurRadius = 0,
}) {
  final PageQuad placed = placePage(
    width: width,
    height: height,
    fill: fill,
    offsetX: offsetX,
  );
  return (
    photo: SyntheticCamera(
      width: width,
      height: height,
      pageCorners: placed,
      light: light,
      level: level,
      blurRadius: blurRadius,
    ).shoot(page),
    corners: screenOrder(marksInPhoto(placed)),
  );
}

/// Light that is [factor] over [rect] grown by [grow] chart pixels, rising
/// to 1 over a further 20 pixels.
ChartLight _shadowOver(LayoutRect rect, double grow, double factor) =>
    (double x, double y, Float64List out) {
      final double dx = math.max(
        0,
        math.max(rect.left - grow - x, x - rect.right - grow),
      );
      final double dy = math.max(
        0,
        math.max(rect.top - grow - y, y - rect.bottom - grow),
      );
      final double t = (math.max(dx, dy) / 20).clamp(0.0, 1.0);
      out[0] = out[1] = out[2] = factor + (1 - factor) * t;
    };

LayoutRect _box(int i) => ReadableChart.slots[i].box;

void main() {
  group('round trip on synthetic photos', () {
    test('a flat page facing the camera reads every colour back', () {
      final shot = _flat(_paintedPage());
      final ChartPageRead read = _expectRead(_read(shot.photo, shot.corners));
      expect(read.manifest, fixtureManifest);
      expect(read.pageIndex, 0);
      expect(read.quarterTurns, 0);
      expect(read.chosenByHand, isFalse);
      expect(read.veryBright, isFalse);
      expect(read.boxes, hasLength(36));
      expect(read.whiteField.tooDark, isFalse);
      for (final ChartBoxReading box in read.boxes) {
        expect(box.ref, fixtureManifest.pages[0][box.index]);
        expect(box.marker!.uid, fixtureUid(box.index));
      }
      _expectPaletteBack(read);
    });

    for (final double degrees in <double>[15, 30, 45]) {
      test('a page turned by $degrees° reads back', () {
        final PageQuad placed = placePage(
          width: 1600,
          height: 1600,
          degrees: degrees,
          fill: 0.97,
        );
        final PagePixels photo = SyntheticCamera(
          width: 1600,
          height: 1600,
          pageCorners: placed,
          noise: 1.5,
        ).shoot(_paintedPage());
        _expectPaletteBack(
          _expectRead(_read(photo, screenOrder(marksInPhoto(placed)))),
        );
      });
    }

    test('perspective (top edge 18 % narrower) and a slight turn', () {
      final PageQuad placed = placePage(
        width: 1200,
        height: 1600,
        degrees: 6,
        fill: 0.95,
        tilt: 0.18,
      );
      final PagePixels photo = SyntheticCamera(
        width: 1200,
        height: 1600,
        pageCorners: placed,
      ).shoot(_paintedPage());
      _expectPaletteBack(
        _expectRead(_read(photo, screenOrder(marksInPhoto(placed)))),
      );
    });

    for (final int quarter in <int>[1, 2, 3]) {
      test('a page turned ${quarter * 90}° finds its orientation', () {
        final bool landscape = quarter.isOdd;
        final int width = landscape ? 1600 : 1200;
        final int height = landscape ? 1200 : 1600;
        final PageQuad placed = placePage(
          width: width,
          height: height,
          degrees: quarter * 90.0 + 4,
          fill: 0.95,
        );
        final PagePixels photo = SyntheticCamera(
          width: width,
          height: height,
          pageCorners: placed,
        ).shoot(_paintedPage());
        final PageQuad marks = marksInPhoto(placed);
        final PageQuad screen = screenOrder(marks);
        final ChartPageRead read = _expectRead(_read(photo, screen));
        expect(screen[read.quarterTurns], marks[0]);
        _expectPaletteBack(read);
      });
    }

    test('warm cast, vignetting and noise are corrected by the paper', () {
      final PageQuad placed = placePage(width: 1200, height: 1600, fill: 0.95);
      final PagePixels photo = SyntheticCamera(
        width: 1200,
        height: 1600,
        pageCorners: placed,
        cast: const <double>[1, 0.82, 0.58],
        vignetting: 0.4,
        noise: 2,
      ).shoot(_paintedPage());
      final ChartPageRead read = _expectRead(
        _read(photo, screenOrder(marksInPhoto(placed))),
      );
      expect(read.whiteField.model, WhiteFieldModel.quadratic);
      _expectPaletteBack(read);
    });

    test('a soft shadow across the page is corrected', () {
      final shot = _flat(
        _paintedPage(),
        light: (double x, double y, Float64List out) {
          out[0] = out[1] = out[2] = 1 - 0.45 * x / ReadableChart.pageWidth;
        },
      );
      _expectPaletteBack(_expectRead(_read(shot.photo, shot.corners)));
    });

    test('snapped corners from the paper read the same', () {
      final PageQuad placed = placePage(
        width: 1200,
        height: 1600,
        degrees: 8,
        fill: 0.95,
      );
      final PagePixels photo = SyntheticCamera(
        width: 1200,
        height: 1600,
        pageCorners: placed,
        noise: 1,
      ).shoot(_paintedPage());
      final PageQuad start = chartStartQuad(
        (
          quad: screenOrder(placed),
          appliedQuad: screenOrder(placed),
          evidence: PageQuadEvidence.paper,
        ),
        1200,
        1600,
      );
      final MarkSnap snap = snapToMarks(photo, start);
      expect(snap.snapped, isTrue);
      final PageQuad truth = screenOrder(marksInPhoto(placed));
      for (int i = 0; i < 4; i++) {
        expect(snap.quad![i].distanceTo(truth[i]), lessThan(1));
      }
      _expectPaletteBack(_expectRead(_read(photo, snap.quad!)));
    });
  });

  group('box statuses', () {
    const String veryLight = 'f2efe6';

    test('the very light test colour is 3 to 8 ΔE from white', () {
      final double d = deltaEHex(veryLight, 'ffffff');
      expect(d, inInclusiveRange(3.5, 7.5));
    });

    test('empty, very light, half painted and smudged boxes', () {
      final shot = _flat(
        _paintedPage(
          overrides: <int, BoxPaint>{
            1: const SolidPaint(veryLight), // marker 1 has a colour
            2: const SolidPaint(veryLight),
            3: const HalfPaint('2050a0'),
            4: const SmudgePaint(),
          },
        )..boxes.remove(0),
      );
      final ChartPageRead read = _expectRead(
        _read(shot.photo, shot.corners, catalog: fixtureCatalog(colored: {1})),
      );
      final List<ChartBoxReading> b = read.boxes;
      expect(b[0].status, ChartBoxStatus.empty);
      expect(b[0].useByDefault, isFalse);
      expect(b[1].status, ChartBoxStatus.check);
      expect(b[1].reason, ChartBoxReason.veryLight);
      expect(b[1].useByDefault, isFalse, reason: 'marker already coloured');
      expect(b[2].reason, ChartBoxReason.veryLight);
      expect(b[2].useByDefault, isTrue, reason: 'marker without colour');
      expect(deltaEHex(b[2].hex!, veryLight), lessThan(3));
      expect(b[3].status, ChartBoxStatus.check);
      expect(b[3].reason, ChartBoxReason.uneven);
      expect(b[3].useByDefault, isFalse);
      expect(b[4].status, ChartBoxStatus.check);
      expect(b[4].reason, ChartBoxReason.uneven);
      expect(b[4].deltaE, lessThan(boxEmptyDeltaE));
      expect(b[4].spread, greaterThanOrEqualTo(boxEmptySpread));
      _expectPaletteBack(read, skip: <int>{0, 1, 2, 3, 4});
    });

    test('a local shadow over a box is flagged, far boxes are not', () {
      final LayoutRect box = _box(13);
      final shot = _flat(_paintedPage(), light: _shadowOver(box, 30, 0.5));
      final ChartPageRead read = _expectRead(_read(shot.photo, shot.corners));
      expect(read.boxes[13].status, ChartBoxStatus.check);
      expect(read.boxes[13].reason, ChartBoxReason.shadow);
      expect(read.boxes[13].useByDefault, isFalse);
      _expectPaletteBack(
        read,
        skip: <int>{
          for (final ChartBoxReading b in read.boxes)
            if (b.reason == ChartBoxReason.shadow) b.index,
        },
      );
      expect(read.boxes[0].status, ChartBoxStatus.ready);
      expect(read.boxes[35].status, ChartBoxStatus.ready);
    });

    test('clipped boxes are too bright, before empty and shadow', () {
      final LayoutRect light = _box(20), empty = _box(30);
      final shot = _flat(
        _paintedPage(overrides: <int, BoxPaint>{20: const SolidPaint('f8e890')})
          ..boxes.remove(30),
        light: (double x, double y, Float64List out) {
          final bool hot =
              (x >= light.left &&
                  x <= light.right &&
                  y >= light.top &&
                  y <= light.bottom) ||
              (x >= empty.left &&
                  x <= empty.right &&
                  y >= empty.top &&
                  y <= empty.bottom);
          out[0] = out[1] = out[2] = hot ? 1.7 : 1;
        },
      );
      final ChartPageRead read = _expectRead(_read(shot.photo, shot.corners));
      for (final int i in <int>[20, 30]) {
        expect(read.boxes[i].status, ChartBoxStatus.check, reason: '$i');
        expect(read.boxes[i].reason, ChartBoxReason.tooBright, reason: '$i');
        expect(read.boxes[i].useByDefault, isFalse);
      }
    });

    test('very bright paper is noted', () {
      final shot = _flat(_paintedPage(), level: 1.25);
      final ChartPageRead read = _expectRead(_read(shot.photo, shot.corners));
      expect(read.veryBright, isTrue);
    });

    test('boxes resolve by uid: rename keeps, delete or re-create drops', () {
      final shot = _flat(_paintedPage());
      final ChartPageRead read = _expectRead(
        _read(
          shot.photo,
          shot.corners,
          catalog: fixtureCatalog(
            renamed: <int, String>{6: 'X6'},
            deleted: <int>{5},
            recreated: <int>{7},
          ),
        ),
      );
      expect(read.boxes[6].status, ChartBoxStatus.ready);
      expect(read.boxes[6].marker!.code, 'X6');
      expect(read.boxes[6].ref.code, 'C7');
      for (final int i in <int>[5, 7]) {
        expect(read.boxes[i].status, ChartBoxStatus.noLongerInSet);
        expect(read.boxes[i].marker, isNull);
        expect(read.boxes[i].useByDefault, isFalse);
      }
      _expectPaletteBack(read, skip: <int>{5, 7});
    });

    test('a deleted marker under a hot spot is still "No longer in set"', () {
      final LayoutRect box = _box(9);
      final shot = _flat(
        _paintedPage(),
        light: (double x, double y, Float64List out) {
          final bool hot =
              x >= box.left &&
              x <= box.right &&
              y >= box.top &&
              y <= box.bottom;
          out[0] = out[1] = out[2] = hot ? 1.8 : 1;
        },
      );
      final ChartPageRead read = _expectRead(
        _read(shot.photo, shot.corners, catalog: fixtureCatalog(deleted: {9})),
      );
      expect(read.boxes[9].status, ChartBoxStatus.noLongerInSet);
    });

    test('boxes outside the photo, chosen page, lower white model', () {
      // The right side of the page (marks, strip and last column) is cut.
      final PageQuad placed = placePage(
        width: 1200,
        height: 1600,
        fill: 0.95,
        offsetX: 260,
      );
      final PagePixels photo = SyntheticCamera(
        width: 1200,
        height: 1600,
        pageCorners: placed,
      ).shoot(_paintedPage());
      final PageQuad corners = marksInPhoto(placed);
      expect(corners[1].x, greaterThan(1199));
      expect(
        _read(photo, corners),
        isA<ChartPageUnreadable>(),
        reason: 'the strip is cut',
      );
      final ChartPageRead read = _expectRead(
        _read(
          photo,
          corners,
          catalog: fixtureCatalog(deleted: {3}),
          chosenPage: (manifest: fixtureManifest, pageIndex: 0),
        ),
      );
      expect(read.chosenByHand, isTrue);
      for (final ChartBoxReading box in read.boxes) {
        final math.Point<double> far = read.mapping.chartToPhoto(
          _box(box.index).right,
          _box(box.index).top,
        );
        if (box.index % 4 == 3) {
          // Not in photo wins over "No longer in set" (box 3).
          expect(box.status, ChartBoxStatus.notInPhoto, reason: '${box.index}');
          expect(box.hex, isNull);
        } else if (far.x < 1199) {
          expect(box.status, ChartBoxStatus.ready, reason: '${box.index}');
        }
      }
      expect(
        read.whiteField.inliers.length,
        lessThan(ReadableChart.paperPoints.length),
      );
    });
  });

  group('page outcomes', () {
    test('a page of another set says so', () {
      final shot = _flat(_paintedPage(code: PageCode(otherSetManifest.id, 0)));
      final ChartPageOutcome outcome = _read(shot.photo, shot.corners);
      expect(outcome, isA<ChartPageOfOtherSet>());
      expect((outcome as ChartPageOfOtherSet).manifest, otherSetManifest);
    });

    test('a valid strip from another phone is an unknown print', () {
      final shot = _flat(_paintedPage(code: PageCode('ffffffffff00', 0)));
      final ChartPageOutcome outcome = _read(shot.photo, shot.corners);
      expect(outcome, isA<ChartPageUnknownPrint>());
      expect(
        (outcome as ChartPageUnknownPrint).code,
        PageCode('ffffffffff00', 0),
      );
    });

    test('no strip is unreadable; a page index past the count too', () {
      final shot = _flat(_paintedPage(strip: false));
      expect(_read(shot.photo, shot.corners), isA<ChartPageUnreadable>());
      final shot2 = _flat(_paintedPage(code: PageCode(fixtureManifest.id, 2)));
      expect(_read(shot2.photo, shot2.corners), isA<ChartPageUnreadable>());
    });

    test('two orientations that both name a page are unreadable', () {
      final shot = _flat(
        _paintedPage(upsideDownCode: PageCode(fixtureManifest.id, 1)),
      );
      expect(_read(shot.photo, shot.corners), isA<ChartPageUnreadable>());
      // Without the second manifest's page the upside-down one is refused.
      final shot2 = _flat(
        _paintedPage(upsideDownCode: PageCode(fixtureManifest.id, 3)),
      );
      expect(_read(shot2.photo, shot2.corners), isA<ChartPageRead>());
    });

    test('a page chosen by hand skips the strip and keeps the corners', () {
      final shot = _flat(
        SyntheticPage(
          boxes: <int, BoxPaint>{
            for (int i = 0; i < 4; i++) i: SolidPaint(fixturePalette[i]),
          },
          boxCount: 4,
        ),
      );
      final ChartPageRead read = _expectRead(
        _read(
          shot.photo,
          shot.corners,
          chosenPage: (manifest: fixtureManifest, pageIndex: 1),
        ),
      );
      expect(read.chosenByHand, isTrue);
      expect(read.pageIndex, 1);
      expect(read.boxes, hasLength(4));
      expect(read.boxes.map((b) => b.ref.code), <String>[
        'C37',
        'C38',
        'C39',
        'C40',
      ]);
      _expectPaletteBack(read);
      expect(
        () => _read(
          shot.photo,
          shot.corners,
          chosenPage: (manifest: fixtureManifest, pageIndex: 2),
        ),
        throwsRangeError,
      );
    });

    test('a dark photo is refused', () {
      final shot = _flat(_paintedPage(), level: 0.18);
      final ChartPageOutcome outcome = _read(shot.photo, shot.corners);
      expect(outcome, isA<ChartPhotoRefused>());
      expect((outcome as ChartPhotoRefused).problem, ChartPhotoProblem.tooDark);
    });

    test('a blurry photo is refused, a slightly soft one is read', () {
      final blurry = _flat(_paintedPage(), blurRadius: 5);
      final ChartPageOutcome outcome = _read(blurry.photo, blurry.corners);
      expect(outcome, isA<ChartPhotoRefused>());
      expect((outcome as ChartPhotoRefused).problem, ChartPhotoProblem.blurry);
      final soft = _flat(_paintedPage(), blurRadius: 1);
      _expectPaletteBack(_expectRead(_read(soft.photo, soft.corners)));
    });

    test('marks under 24 px are too far away', () {
      final shot = _flat(_paintedPage(), fill: 0.5);
      final ChartPageOutcome outcome = _read(shot.photo, shot.corners);
      expect(outcome, isA<ChartPhotoRefused>());
      expect(
        (outcome as ChartPhotoRefused).problem,
        ChartPhotoProblem.tooFarAway,
      );
    });

    test('corners that are not a convex quad are refused', () {
      final shot = _flat(_paintedPage());
      final PageQuad crossed = <math.Point<double>>[
        shot.corners[0],
        shot.corners[2],
        shot.corners[1],
        shot.corners[3],
      ];
      expect(() => _read(shot.photo, crossed), throwsArgumentError);
    });
  });

  group('re-reading one box', () {
    test('a tap inside the box reads its colour', () {
      final PageQuad placed = placePage(
        width: 1600,
        height: 1200,
        degrees: 92,
        fill: 0.95,
      );
      final PagePixels photo = SyntheticCamera(
        width: 1600,
        height: 1200,
        pageCorners: placed,
        cast: const <double>[1, 0.9, 0.7],
      ).shoot(_paintedPage());
      final ChartPageRead read = _expectRead(
        _read(photo, screenOrder(marksInPhoto(placed))),
      );
      final LayoutRect box = _box(17);
      final math.Point<double> centre = read.mapping.chartToPhoto(
        box.left + box.width / 2,
        box.top + box.height / 2,
      );
      final ChartReread again = read.reread(photo, 17, centre);
      expect(again, isA<ChartRereadColour>());
      expect(
        deltaEHex((again as ChartRereadColour).hex, fixturePalette[17]),
        lessThan(3),
      );
    });

    test('a tap outside the box, or too near its edge, changes nothing', () {
      final shot = _flat(_paintedPage());
      final ChartPageRead read = _expectRead(_read(shot.photo, shot.corners));
      final LayoutRect box = _box(5);
      final math.Point<double> outside = read.mapping.chartToPhoto(
        box.right + 18,
        box.top + box.height / 2,
      );
      expect(read.reread(shot.photo, 5, outside), isA<ChartRereadOutsideBox>());
      final math.Point<double> edge = read.mapping.chartToPhoto(
        box.left + 4,
        box.top + 4,
      );
      expect(read.reread(shot.photo, 5, edge), isA<ChartRereadOutsideBox>());
      expect(() => read.reread(shot.photo, 36, outside), throwsRangeError);
    });
  });

  group('performance', () {
    /// Snaps from the paper and reads [runs] times; first and best times.
    String timed(int width, int height, {int runs = 3}) {
      final PageQuad placed = placePage(
        width: width,
        height: height,
        degrees: 7,
        fill: 0.9,
        tilt: 0.06,
      );
      final PagePixels photo = SyntheticCamera(
        width: width,
        height: height,
        pageCorners: placed,
        noise: 1.5,
      ).shoot(_paintedPage());
      final PageQuad start = chartStartQuad(
        (
          quad: screenOrder(placed),
          appliedQuad: screenOrder(placed),
          evidence: PageQuadEvidence.paper,
        ),
        width,
        height,
      );
      final List<int> snaps = <int>[], reads = <int>[];
      for (int run = 0; run < runs; run++) {
        final Stopwatch watch = Stopwatch()..start();
        final MarkSnap snap = snapToMarks(photo, start);
        snaps.add(watch.elapsedMicroseconds);
        expect(snap.snapped, isTrue);
        watch.reset();
        final ChartPageRead read = _expectRead(_read(photo, snap.quad!));
        reads.add(watch.elapsedMicroseconds);
        _expectPaletteBack(read);
      }
      String ms(int us) => (us / 1000).toStringAsFixed(1);
      return '${width}x$height: snap ${ms(snaps.first)} ms '
          '(best ${ms(snaps.reduce(math.min))}), read ${ms(reads.first)} ms '
          '(best ${ms(reads.reduce(math.min))})';
    }

    test('snaps and reads a 12 MP page and a 1600 px page', () {
      final String large = timed(3000, 4000);
      final String small = timed(1200, 1600);
      // ignore: avoid_print
      print('chart reading, JIT test VM: $large; $small');
    });
  });

  test('LinearPhoto refuses a buffer of the wrong size', () {
    expect(
      () => LinearPhoto((rgba: Uint8List(10), width: 2, height: 2)),
      throwsArgumentError,
    );
  });

  group('review round 1', () {
    test('a local white needing a gain over 4 refuses the page (M1)', () {
      final shot = _flat(
        SyntheticPage(code: PageCode(fixtureManifest.id, 0)),
        light: (double x, double y, Float64List out) {
          out[0] = out[1] = 1;
          out[2] = 0.15 + 0.85 * x / ReadableChart.pageWidth;
        },
      );
      final ChartPageOutcome outcome = _read(shot.photo, shot.corners);
      expect(outcome, isA<ChartPhotoRefused>());
      expect((outcome as ChartPhotoRefused).problem, ChartPhotoProblem.tooDark);
      // A milder cast is corrected and empty boxes stay empty.
      final mild = _flat(
        SyntheticPage(code: PageCode(fixtureManifest.id, 0)),
        light: (double x, double y, Float64List out) {
          out[0] = out[1] = 1;
          out[2] = 0.5 + 0.5 * x / ReadableChart.pageWidth;
        },
      );
      final ChartPageRead read = _expectRead(_read(mild.photo, mild.corners));
      for (final ChartBoxReading box in read.boxes) {
        expect(box.status, ChartBoxStatus.empty, reason: '${box.index}');
      }
    });

    for (final int quarter in <int>[0, 1, 2, 3]) {
      test('a blurred page is refused turned ${quarter * 90}° (M2)', () {
        final bool landscape = quarter.isOdd;
        final int width = landscape ? 1600 : 1200;
        final int height = landscape ? 1200 : 1600;
        final PageQuad placed = placePage(
          width: width,
          height: height,
          degrees: quarter * 90.0 + 3,
          fill: 0.95,
        );
        final PagePixels photo = SyntheticCamera(
          width: width,
          height: height,
          pageCorners: placed,
          blurRadius: 4,
        ).shoot(_paintedPage());
        final ChartPageOutcome outcome = _read(
          photo,
          screenOrder(marksInPhoto(placed)),
        );
        expect(outcome, isA<ChartPhotoRefused>());
        expect(
          (outcome as ChartPhotoRefused).problem,
          ChartPhotoProblem.blurry,
        );
      });
    }

    test('a page of another set chosen by hand says so (M3)', () {
      final shot = _flat(_paintedPage(strip: false));
      final ChartPageOutcome outcome = _read(
        shot.photo,
        shot.corners,
        chosenPage: (manifest: otherSetManifest, pageIndex: 0),
      );
      expect(outcome, isA<ChartPageOfOtherSet>());
      expect((outcome as ChartPageOfOtherSet).manifest, otherSetManifest);
    });

    test('shade on half of R\'s edges does not refuse the page (M4)', () {
      final shot = _flat(
        _paintedPage(),
        light: (double x, double y, Float64List out) {
          final bool shaded = x < 165 || y > 3364 || (y < 165 && x < 420);
          out[0] = out[1] = out[2] = shaded ? 0.3 : 1;
        },
      );
      final ChartPageRead read = _expectRead(_read(shot.photo, shot.corners));
      expect(read.whiteField.tooDark, isFalse);
    });

    test('a dark photo whose strip cannot be read is too dark (M4)', () {
      final shot = _flat(_paintedPage(strip: false), level: 0.18);
      final ChartPageOutcome outcome = _read(shot.photo, shot.corners);
      expect(outcome, isA<ChartPhotoRefused>());
      expect((outcome as ChartPhotoRefused).problem, ChartPhotoProblem.tooDark);
    });

    test('a re-read reaches a zone corner the grid misses (S4)', () {
      final shot = _flat(_paintedPage());
      final ChartPageRead read = _expectRead(_read(shot.photo, shot.corners));
      final LayoutRect zone = ReadableChart.sampleZone(_box(5));
      final math.Point<double> corner = read.mapping.chartToPhoto(
        zone.left,
        zone.top,
      );
      final math.Point<double> tap = math.Point<double>(
        corner.x - 16,
        corner.y - 6,
      );
      final ChartReread again = read.reread(shot.photo, 5, tap);
      expect(again, isA<ChartRereadColour>());
      expect(
        deltaEHex((again as ChartRereadColour).hex, fixturePalette[5]),
        lessThan(3),
      );
    });

    test('shadow wins over very light and uneven (S5)', () {
      final LayoutRect box = _box(13);
      for (final BoxPaint paint in <BoxPaint>[
        const SolidPaint('f2efe6'),
        const HalfPaint('2050a0'),
      ]) {
        final shot = _flat(
          _paintedPage(overrides: <int, BoxPaint>{13: paint}),
          light: _shadowOver(box, 30, 0.5),
        );
        final ChartPageRead read = _expectRead(_read(shot.photo, shot.corners));
        expect(read.boxes[13].reason, ChartBoxReason.shadow, reason: '$paint');
      }
    });

    test('save page 1, restart, then page 2 reads itself (S5)', () {
      final shot = _flat(_paintedPage());
      final ChartPageRead first = _expectRead(_read(shot.photo, shot.corners));
      expect(first.pageIndex, 0);
      // Saving page 1 colours its markers; one marker of page 2 is renamed;
      // the manifest comes back from storage.
      final CustomCatalog saved = fixtureCatalog(
        colored: <int>{for (int i = 0; i < 36; i++) i},
        renamed: <int, String>{37: 'Z38'},
      );
      final ChartManifest stored = ChartManifest.fromJson(
        jsonDecode(jsonEncode(fixtureManifest.toJson()))
            as Map<String, dynamic>,
      );
      final second = _flat(
        SyntheticPage(
          code: PageCode(fixtureManifest.id, 1),
          boxes: <int, BoxPaint>{
            for (int i = 0; i < 4; i++) i: SolidPaint(fixturePalette[i + 10]),
          },
          boxCount: 4,
        ),
      );
      final ChartPageRead read = _expectRead(
        _read(
          second.photo,
          second.corners,
          catalog: saved,
          manifests: <ChartManifest>[stored, otherSetManifest],
        ),
      );
      expect(read.pageIndex, 1);
      expect(read.chosenByHand, isFalse);
      expect(read.boxes.map((b) => b.ref.code), <String>[
        'C37',
        'C38',
        'C39',
        'C40',
      ]);
      expect(read.boxes[1].marker!.code, 'Z38');
      for (final ChartBoxReading box in read.boxes) {
        expect(box.status, ChartBoxStatus.ready);
        expect(
          deltaEHex(box.hex!, fixturePalette[box.index + 10]),
          lessThan(3),
        );
      }
    });

    test('a cluttered background does not mislead the snap (S6)', () {
      final PageQuad placed = placePage(
        width: 1200,
        height: 1600,
        degrees: 5,
        fill: 0.9,
      );
      final PagePixels photo = SyntheticCamera(
        width: 1200,
        height: 1600,
        pageCorners: placed,
        checker: 7,
        noise: 1,
      ).shoot(_paintedPage());
      final PageQuad start = chartStartQuad(
        (
          quad: screenOrder(placed),
          appliedQuad: screenOrder(placed),
          evidence: PageQuadEvidence.paper,
        ),
        1200,
        1600,
      );
      final Stopwatch watch = Stopwatch()..start();
      final MarkSnap snap = snapToMarks(photo, start);
      final int us = watch.elapsedMicroseconds;
      expect(snap.snapped, isTrue);
      final PageQuad truth = screenOrder(marksInPhoto(placed));
      for (int i = 0; i < 4; i++) {
        expect(snap.quad![i].distanceTo(truth[i]), lessThan(1));
      }
      _expectPaletteBack(_expectRead(_read(photo, snap.quad!)));
      // ignore: avoid_print
      print('cluttered 1600 px snap: ${(us / 1000).toStringAsFixed(1)} ms');
    });
  });
}
