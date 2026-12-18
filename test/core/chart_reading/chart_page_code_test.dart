import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/chart_manifest.dart';
import 'package:ink_lab/core/chart_reading/chart_page_code.dart';
import 'package:ink_lab/core/chart_reading/chart_photo.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/line_art/page_warp.dart';

import 'dart:typed_data';

import 'chart_fixtures.dart';
import 'synthetic_chart.dart';

String _randomId(math.Random random) =>
    <String>[for (int i = 0; i < 12; i++) random.nextInt(16).toRadixString(16)]
        .join();

/// Every error burst of length 1 to 16 (first and last cells flipped, any
/// pattern between) starting at a position in [starts] is refused.
int _checkBursts(List<bool> strip, Iterable<int> starts) {
  final List<bool> bits = List<bool>.of(strip);
  int checked = 0;
  for (final int start in starts) {
    for (int length = 1; length <= 16 && start + length <= 72; length++) {
      final int inner = length <= 2 ? 0 : length - 2;
      for (int pattern = 0; pattern < (1 << inner); pattern++) {
        final List<int> flips = <int>[
          start,
          if (length > 1) start + length - 1,
          for (int k = 0; k < inner; k++)
            if ((pattern >> k) & 1 == 1) start + 1 + k,
        ];
        for (final int f in flips) {
          bits[f] = !bits[f];
        }
        if (decodePageCode(bits) != null) {
          fail('burst at $start, length $length, pattern $pattern accepted');
        }
        for (final int f in flips) {
          bits[f] = !bits[f];
        }
        checked++;
      }
    }
  }
  return checked;
}

void main() {
  test('CRC-16/IBM-3740 check value: "123456789" gives 29B1', () {
    expect(crc16(ascii.encode('123456789')), 0x29B1);
    expect(crc16(const <int>[]), 0xFFFF);
  });

  test('layout of the 72 bits', () {
    final List<bool> bits = encodePageCode(PageCode('800000000001', 31));
    expect(bits, hasLength(72));
    expect(bits[0], isTrue, reason: 'sync 1');
    expect(bits[1], isFalse, reason: 'sync 0');
    expect(bits[2], isTrue, reason: 'id MSB');
    expect(bits.sublist(3, 49).every((b) => !b), isTrue);
    expect(bits[49], isTrue, reason: 'id LSB');
    expect(bits.sublist(50, 55), everyElement(isTrue), reason: 'page 31');
    expect(bits[55], isFalse, reason: 'reserved');
  });

  test('round trip for random 48-bit ids and every page index', () {
    final math.Random random = math.Random(180);
    for (int n = 0; n < 200; n++) {
      final String id = _randomId(random);
      for (int page = 0; page < 32; page++) {
        final PageCode code = PageCode(id, page);
        expect(decodePageCode(encodePageCode(code)), code);
      }
    }
    for (final String id in <String>['000000000000', 'ffffffffffff']) {
      expect(decodePageCode(encodePageCode(PageCode(id, 0))), PageCode(id, 0));
    }
  });

  test('bad ids and page indexes are refused when encoding', () {
    expect(() => PageCode('abc', 0), throwsArgumentError);
    expect(() => PageCode('ABCDEF012345', 0), throwsArgumentError);
    expect(() => PageCode('abcdef012345', 32), throwsRangeError);
    expect(() => PageCode('abcdef012345', -1), throwsRangeError);
  });

  test('all-white, all-black and wrong-length strips fail', () {
    expect(decodePageCode(List<bool>.filled(72, false)), isNull);
    expect(decodePageCode(List<bool>.filled(72, true)), isNull);
    final List<bool> good = encodePageCode(PageCode('a1b2c3d4e5f6', 3));
    expect(decodePageCode(good.sublist(0, 71)), isNull);
    expect(decodePageCode(<bool>[...good, false]), isNull);
  });

  test('a set reserved bit fails even with a matching CRC', () {
    final List<bool> bits = List<bool>.of(
      encodePageCode(PageCode('a1b2c3d4e5f6', 3)),
    );
    bits[55] = true;
    // Recompute the CRC so only the reserved bit is wrong.
    final List<int> bytes = <int>[
      for (int b = 0; b < 7; b++)
        <int>[for (int i = 0; i < 8; i++) bits[b * 8 + i] ? 1 : 0]
            .fold(0, (int a, int bit) => a << 1 | bit),
    ];
    final int crc = crc16(bytes);
    for (int i = 0; i < 16; i++) {
      bits[56 + i] = (crc >> (15 - i)) & 1 == 1;
    }
    expect(decodePageCode(bits), isNull);
  });

  test('every single-cell error is detected', () {
    final math.Random random = math.Random(9);
    for (int n = 0; n < 50; n++) {
      final List<bool> bits = List<bool>.of(
        encodePageCode(PageCode(_randomId(random), random.nextInt(32))),
      );
      for (int i = 0; i < 72; i++) {
        bits[i] = !bits[i];
        expect(decodePageCode(bits), isNull, reason: 'cell $i');
        bits[i] = !bits[i];
      }
    }
  });

  test('exhaustive: every burst of up to 16 cells, at every start', () {
    for (final PageCode code in <PageCode>[
      PageCode('a1b2c3d4e5f6', 0),
      PageCode('000000000001', 31),
    ]) {
      final int checked = _checkBursts(
        encodePageCode(code),
        Iterable<int>.generate(72),
      );
      expect(checked, greaterThan(1800000));
    }
  });

  test('exhaustive at the message/CRC boundary for random strips', () {
    final math.Random random = math.Random(29);
    for (int n = 0; n < 12; n++) {
      // Starts 41 to 55 cover every burst that crosses cell 55/56.
      _checkBursts(
        encodePageCode(PageCode(_randomId(random), random.nextInt(32))),
        Iterable<int>.generate(15, (int i) => 41 + i),
      );
    }
  });

  group('choosing among the four orientations', () {
    final List<ChartManifest> stored = <ChartManifest>[
      fixtureManifest,
      otherSetManifest,
    ];
    final PageCode page0 = PageCode(fixtureManifest.id, 0);
    final PageCode page1 = PageCode(fixtureManifest.id, 1);

    test('exactly one order naming a stored page is found', () {
      for (int turn = 0; turn < 4; turn++) {
        final List<PageCode?> byTurn = List<PageCode?>.filled(4, null);
        byTurn[turn] = page1;
        final PageCodeOutcome outcome = choosePageCode(byTurn, stored);
        expect(outcome, isA<PageCodeFound>());
        final PageCodeFound found = outcome as PageCodeFound;
        expect(found.quarterTurns, turn);
        expect(found.pageIndex, 1);
        expect(found.manifest, fixtureManifest);
      }
    });

    test('two passing orders are unreadable', () {
      expect(
        choosePageCode(<PageCode?>[page0, null, page1, null], stored),
        isA<PageCodeUnreadable>(),
      );
      expect(
        choosePageCode(<PageCode?>[page0, null, page0, null], stored),
        isA<PageCodeUnreadable>(),
      );
    });

    test('an unknown id is an unknown print; with company, unreadable', () {
      final PageCode foreign = PageCode('123456789abc', 0);
      final PageCodeOutcome outcome = choosePageCode(<PageCode?>[
        null,
        foreign,
        null,
        null,
      ], stored);
      expect(outcome, isA<PageCodeUnknown>());
      expect((outcome as PageCodeUnknown).code, foreign);
      expect(
        choosePageCode(<PageCode?>[foreign, foreign, null, null], stored),
        isA<PageCodeUnreadable>(),
      );
      expect(
        choosePageCode(<PageCode?>[foreign, null, page0, null], stored),
        isA<PageCodeFound>(),
        reason: 'only one order names a stored page',
      );
    });

    test('a page index at or past the page count is refused', () {
      expect(
        choosePageCode(<PageCode?>[
          PageCode(fixtureManifest.id, 2),
          null,
          null,
          null,
        ], stored),
        isA<PageCodeUnreadable>(),
      );
      expect(
        choosePageCode(<PageCode?>[
          PageCode(otherSetManifest.id, 1),
          null,
          null,
          null,
        ], stored),
        isA<PageCodeUnreadable>(),
      );
    });

    test('nothing valid is unreadable; another set is still found', () {
      expect(
        choosePageCode(List<PageCode?>.filled(4, null), stored),
        isA<PageCodeUnreadable>(),
      );
      final PageCodeOutcome other = choosePageCode(<PageCode?>[
        null,
        null,
        null,
        PageCode(otherSetManifest.id, 0),
      ], stored);
      expect((other as PageCodeFound).manifest.setId, otherSetId);
    });

    test('a wrong orientation rarely passes: 2⁻¹⁹ per order', () {
      // A random 72-bit pattern passes sync, reserved bit and CRC with
      // probability 2^-19; check none of 200,000 random strips does so
      // more than a handful of times.
      final math.Random random = math.Random(4);
      int passed = 0;
      for (int n = 0; n < 200000; n++) {
        if (decodePageCode(<bool>[
              for (int i = 0; i < 72; i++) random.nextBool(),
            ]) !=
            null) {
          passed++;
        }
      }
      expect(passed, lessThan(5));
    });
  });

  test('fixed wire vector: a1b2c3d4e5f6, page 3 (S5)', () {
    const String wire = 'A86CB0F5397D862ADE';
    final List<bool> bits = <bool>[
      for (int i = 0; i < wire.length; i += 2)
        for (int b = 7; b >= 0; b--)
          (int.parse(wire.substring(i, i + 2), radix: 16) >> b) & 1 == 1,
    ];
    expect(decodePageCode(bits), PageCode('a1b2c3d4e5f6', 3));
    expect(encodePageCode(PageCode('a1b2c3d4e5f6', 3)), bits);
  });

  test('the strip white is the true median: split light (S2)', () {
    final PageQuad placed = placePage(width: 1200, height: 1600, fill: 0.95);
    final double middle =
        ReadableChart.strip.left + ReadableChart.strip.width / 2;
    final PagePixels photo = SyntheticCamera(
      width: 1200,
      height: 1600,
      pageCorners: placed,
      light: (double x, double y, Float64List out) {
        out[0] = out[1] = out[2] = x > middle && y > 3230 ? 0.6 : 1;
      },
    ).shoot(SyntheticPage(code: PageCode('a1b2c3d4e5f6', 3)));
    final List<bool>? bits = readStripBits(
      LinearPhoto(photo),
      ChartMapping(marksInPhoto(placed)),
    );
    expect(bits, isNotNull);
    expect(decodePageCode(bits!), PageCode('a1b2c3d4e5f6', 3));
  });

  test('cell thresholds: below 0.35 black, above 0.70 white (S2)', () {
    expect(classifyStripCell(0.3499, 1), isTrue);
    expect(classifyStripCell(0.35, 1), isNull);
    expect(classifyStripCell(0.5, 1), isNull);
    expect(classifyStripCell(0.70, 1), isNull);
    expect(classifyStripCell(0.7001, 1), isFalse);
    expect(classifyStripCell(0.2, 0.5), isNull);
    expect(classifyStripCell(0.17, 0.5), isTrue);
  });
}
