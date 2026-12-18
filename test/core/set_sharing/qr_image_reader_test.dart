import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/set_sharing/image_size.dart';
import 'package:ink_lab/core/set_sharing/qr_image.dart';
import 'package:ink_lab/core/set_sharing/set_card_plan.dart';
import 'package:ink_lab/core/set_sharing/set_qr_payload.dart';
import 'package:ink_lab/core/set_sharing/shared_set.dart';

/// A scanner that answers each pass from a script and records the passes.
final class _ScriptedScanner implements QrPassScanner {
  _ScriptedScanner(this.script);

  final Map<QrReadPass, QrPassResult> script;
  final List<QrReadPass> passes = <QrReadPass>[];

  @override
  Future<QrPassResult> scan(Uint8List encodedImage, QrReadPass pass) async {
    passes.add(pass);
    return script[pass] ?? const QrPassResult(<String>[]);
  }
}

final Uint8List _image = _png(4, 4);

SharedSet _set(int count, {bool names = true}) => SharedSet(
  name: 'Studio',
  markers: <SharedMarker>[
    for (int i = 0; i < count; i++)
      SharedMarker(
        code: 'C$i',
        name: names ? 'A rather long marker name number $i' : '',
        hex: (i * 2654435761 % 0x1000000).toRadixString(16).padLeft(6, '0'),
      ),
  ],
);

/// The first 33 bytes of a PNG: signature and IHDR, declaring [w] × [h].
Uint8List _png(int w, int h) {
  final ByteData data = ByteData(33);
  const List<int> head = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  for (int i = 0; i < head.length; i++) {
    data.setUint8(i, head[i]);
  }
  data.setUint32(8, 13);
  for (final (int i, int c) in 'IHDR'.codeUnits.indexed) {
    data.setUint8(12 + i, c);
  }
  data
    ..setUint32(16, w)
    ..setUint32(20, h)
    ..setUint8(24, 8)
    ..setUint8(25, 6);
  return data.buffer.asUint8List();
}

Uint8List _bytes(List<int> head, int length) =>
    Uint8List(length)..setRange(0, head.length, head);

void main() {
  group('encodedImageSize', () {
    test('reads PNG, JPEG, GIF, BMP, WebP and HEIF headers', () {
      expect(encodedImageSize(_png(1440, 3200)), (width: 1440, height: 3200));
      // JPEG: SOI, an APP0 segment, then SOF2 (progressive) 1350 × 1080.
      expect(
        encodedImageSize(
          Uint8List.fromList(<int>[
            0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00, //
            0xFF, 0xC2, 0x00, 0x11, 0x08, 0x05, 0x46, 0x04, 0x38, 0x03,
          ]),
        ),
        (width: 1080, height: 1350),
      );
      expect(
        encodedImageSize(
          _bytes(<int>[
            0x47,
            0x49,
            0x46,
            0x38,
            0x39,
            0x61,
            0x38,
            0x04,
            0x46,
            0x05,
          ], 13),
        ),
        (width: 1080, height: 1350),
      );
      final ByteData bmp = ByteData(26)
        ..setUint8(0, 0x42)
        ..setUint8(1, 0x4D)
        ..setInt32(18, 1080, Endian.little)
        ..setInt32(22, -1350, Endian.little);
      expect(encodedImageSize(bmp.buffer.asUint8List()), (
        width: 1080,
        height: 1350,
      ));
      List<int> riff(String kind) => <int>[
        ...'RIFF'.codeUnits,
        0,
        0,
        0,
        0,
        ...'WEBP'.codeUnits,
        ...kind.codeUnits,
      ];
      final Uint8List vp8 = _bytes(riff('VP8 '), 30);
      ByteData.sublistView(vp8)
        ..setUint16(26, 1080, Endian.little)
        ..setUint16(28, 1350, Endian.little);
      expect(encodedImageSize(vp8), (width: 1080, height: 1350));
      final Uint8List vp8l = _bytes(riff('VP8L'), 30);
      ByteData.sublistView(vp8l)
          .setUint32(21, (1080 - 1) | ((1350 - 1) << 14), Endian.little);
      expect(encodedImageSize(vp8l), (width: 1080, height: 1350));
      final Uint8List vp8x = _bytes(riff('VP8X'), 30)
        ..setRange(24, 30, <int>[0x37, 0x04, 0x00, 0x45, 0x05, 0x00]);
      expect(encodedImageSize(vp8x), (width: 1080, height: 1350));
      // HEIF: ftyp, a thumbnail's ispe and the image's; the largest counts.
      final Uint8List heif = _bytes(<int>[
        0,
        0,
        0,
        24,
        ...'ftypheic'.codeUnits,
      ], 80);
      void ispe(int at, int w, int h) {
        heif.setRange(at, at + 4, 'ispe'.codeUnits);
        ByteData.sublistView(heif)
          ..setUint32(at + 8, w)
          ..setUint32(at + 12, h);
      }

      ispe(24, 320, 240);
      ispe(48, 4032, 3024);
      expect(encodedImageSize(heif), (width: 4032, height: 3024));
    });

    test('says nothing for other bytes or a header cut short', () {
      expect(encodedImageSize(Uint8List.fromList(<int>[1, 2, 3])), isNull);
      expect(encodedImageSize(_png(10, 10).sublist(0, 20)), isNull);
      expect(
        encodedImageSize(Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xDA])),
        isNull,
      );
    });
  });

  group('checkQrImageBudget', () {
    test('screenshots and cards pass at their size', () {
      checkQrImageBudget(_png(1440, 3200));
      checkQrImageBudget(_png(1080, 1350));
      checkQrImageBudget(_png(1080, 20000));
      checkQrImageBudget(_png(4096, 4096));
    });

    test('too many pixels, or too many bytes, are refused', () {
      expect(
        () => checkQrImageBudget(_png(6000, 4001)),
        throwsA(isA<QrImageTooBig>()),
      );
      expect(
        () => checkQrImageBudget(_png(65535, 65535)),
        throwsA(isA<QrImageTooBig>()),
      );
      final Uint8List huge = Uint8List(setQrMaxImageBytes + 1)
        ..setRange(0, 33, _png(100, 100));
      expect(() => checkQrImageBudget(huge), throwsA(isA<QrImageTooBig>()));
      expect(
        () => checkQrImageBudget(Uint8List.fromList(<int>[0, 1, 2])),
        throwsA(
          isA<QrImageUnreadable>().having(
            (QrImageUnreadable e) => e is QrImageTooBig,
            'too big',
            isFalse,
          ),
        ),
      );
    });
  });

  group('RetryingQrImageReader', () {
    test('stops after the first pass that reads everything it saw', () async {
      final _ScriptedScanner scanner = _ScriptedScanner(
        <QrReadPass, QrPassResult>{
          QrReadPass.local: const QrPassResult(<String>['A', 'B']),
        },
      );
      expect(await RetryingQrImageReader(scanner).read(_image), <String>[
        'A',
        'B',
      ]);
      expect(scanner.passes, <QrReadPass>[QrReadPass.local]);
    });

    test('tries the global threshold, then the cleaned copy, while nothing '
        'is found', () async {
      final _ScriptedScanner scanner = _ScriptedScanner(
        <QrReadPass, QrPassResult>{
          QrReadPass.denoise: const QrPassResult(<String>['late']),
        },
      );
      expect(await RetryingQrImageReader(scanner).read(_image), <String>[
        'late',
      ]);
      expect(scanner.passes, QrReadPass.values);
    });

    test('a symbol seen but not decoded asks for the next pass, and the '
        'texts of every pass are kept once each', () async {
      final _ScriptedScanner scanner = _ScriptedScanner(
        <QrReadPass, QrPassResult>{
          QrReadPass.local: const QrPassResult(<String>['A'], unread: 1),
          QrReadPass.global: const QrPassResult(<String>['B', 'A']),
        },
      );
      expect(await RetryingQrImageReader(scanner).read(_image), <String>[
        'A',
        'B',
      ]);
      expect(scanner.passes, <QrReadPass>[QrReadPass.local, QrReadPass.global]);
    });

    test('an image with no code is empty after every pass', () async {
      final _ScriptedScanner scanner = _ScriptedScanner(
        <QrReadPass, QrPassResult>{},
      );
      expect(await RetryingQrImageReader(scanner).read(_image), isEmpty);
      expect(scanner.passes, QrReadPass.values);
    });

    test('bytes that are not an image are refused before any pass', () async {
      final _ScriptedScanner scanner = _ScriptedScanner(
        <QrReadPass, QrPassResult>{},
      );
      await expectLater(
        RetryingQrImageReader(scanner).read(Uint8List.fromList(<int>[1, 2])),
        throwsA(isA<QrImageUnreadable>()),
      );
      expect(scanner.passes, isEmpty);
    });

    test('an image over the budget is refused before any pass', () async {
      final _ScriptedScanner scanner = _ScriptedScanner(
        <QrReadPass, QrPassResult>{},
      );
      // A few bytes that declare 10,000 × 10,000 pixels: a decompression bomb.
      await expectLater(
        RetryingQrImageReader(scanner).read(_png(10000, 10000)),
        throwsA(isA<QrImageTooBig>()),
      );
      expect(scanner.passes, isEmpty);
    });
  });

  group('QrMatrix', () {
    test('knows its version and refuses impossible sizes', () {
      expect(QrMatrix(137, Uint8List(137 * 137)).version, 30);
      expect(qrDimensionOf(30), 137);
      expect(() => QrMatrix(22, Uint8List(22 * 22)), throwsArgumentError);
      expect(() => QrMatrix(21, Uint8List(10)), throwsArgumentError);
    });
  });

  group('SetCardPlan', () {
    test('a small set keeps its names and offers nothing else', () {
      final SetCardPlan plan = SetCardPlan.of(_set(20), shareId: 'AAAAAA');
      expect(plan.fits, isTrue);
      expect(plan.canLeaveOutNames, isFalse);
      expect(plan.namesLeftOut, isFalse);
      expect(plan.export(leaveOutNames: true), same(plan.named));
    });

    test('leaving names out is offered when it saves cards', () {
      final SetCardPlan plan = SetCardPlan.of(_set(220), shareId: 'AAAAAA');
      expect(plan.named.cardCount, greaterThan(plan.nameless.cardCount));
      expect(plan.canLeaveOutNames, isTrue);
      expect(plan.export(), same(plan.named));
      expect(plan.export(leaveOutNames: true), same(plan.nameless));
      // One share id for both variants; their CRCs differ.
      final SetQrGroupKey named = decodeSetQrPart(plan.named.parts[0]).group;
      final SetQrGroupKey nameless = decodeSetQrPart(plan.nameless.parts[0])
          .group;
      expect(named.shareId, nameless.shareId);
      expect(named.crc32, isNot(nameless.crc32));
    });

    test('without a share id both variants still share a fresh one', () {
      final SetCardPlan plan = SetCardPlan.of(_set(220));
      expect(
        decodeSetQrPart(plan.named.parts[0]).group.shareId,
        decodeSetQrPart(plan.nameless.parts[0]).group.shareId,
      );
    });

    test('only the nameless cards fit: they are used, names left out', () {
      int seed = 1;
      String word() {
        final StringBuffer buffer = StringBuffer();
        for (int i = 0; i < 40; i++) {
          seed = (seed * 1103515245 + 12345) & 0x7fffffff;
          buffer.writeCharCode(97 + seed % 26);
        }
        return buffer.toString();
      }

      final SharedSet set = SharedSet(
        name: 'Big',
        markers: <SharedMarker>[
          for (int i = 0; i < 500; i++)
            SharedMarker(code: 'B$i', name: word(), hex: 'a0b0c0'),
        ],
      );
      final SetCardPlan plan = SetCardPlan.of(set, shareId: 'AAAAAA');
      expect(plan.named.fits, isFalse);
      expect(plan.named.parts, isEmpty);
      expect(plan.namesLeftOut, isTrue);
      expect(plan.canLeaveOutNames, isFalse);
      expect(plan.fits, isTrue);
      expect(plan.export(), same(plan.nameless));
      expect(
        decodeSetQr(plan.nameless.parts).markers
            .every((SharedMarker m) => m.name.isEmpty),
        isTrue,
      );
    });

    test('a set without names offers no switch', () {
      final SetCardPlan plan = SetCardPlan.of(
        _set(220, names: false),
        shareId: 'AAAAAA',
      );
      expect(plan.canLeaveOutNames, isFalse);
    });
  });
}
