import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/set_sharing/base45.dart';
import 'package:ink_lab/core/set_sharing/qr_image.dart';
import 'package:ink_lab/core/set_sharing/set_card_plan.dart';
import 'package:ink_lab/core/set_sharing/set_qr_payload.dart';
import 'package:ink_lab/core/set_sharing/shared_set.dart';
import 'package:ink_lab/ui/share/set_card_renderer.dart';
import 'package:ink_lab/ui/share/set_qr_zxing.dart';

/// The real engine (zxing-cpp, built for this computer by the package's
/// hook): the writer's capacity, the card's geometry and a round trip.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  SetCardSpec spec(SharedSet set) => SetCardSpec(
    name: set.name,
    markers: '${set.markers.length} markers',
    cardLabel: (int card, int total) => 'Card $card of $total',
    footer: 'Import in Ink Lab: Custom markers › My sets › Import a set',
    colours: <String>[
      for (final SharedMarker marker in set.markers)
        if (marker.hex case final String hex) hex,
    ],
  );

  SharedSet randomSet(int count, int seed) {
    final Random random = Random(seed);
    String word() => String.fromCharCodes(<int>[
      for (int i = 0; i < 4 + random.nextInt(8); i++) 97 + random.nextInt(26),
    ]);
    return SharedSet(
      name: 'Random box $seed',
      markers: <SharedMarker>[
        for (int i = 0; i < count; i++)
          SharedMarker(
            code: 'R$i',
            name: '${word()} ${word()}',
            hex: random.nextInt(0x1000000).toRadixString(16).padLeft(6, '0'),
          ),
      ],
    );
  }

  test('the largest part is a version-30 symbol at 7 px a module', () async {
    final Random random = Random(7);
    final Uint8List bytes = Uint8List.fromList(<int>[
      for (int i = 0; i < setQrPartBytes; i++) random.nextInt(256),
    ]);
    final String chunk = encodeBase45(bytes);
    final String text = 'ILS1/88/ZZZZZZ/FFFFFFFF/${chunk.length}/$chunk';
    expect(text.length, lessThanOrEqualTo(1994));
    final QrMatrix matrix = await systemQrWriter.encode(text);
    expect(matrix.version, lessThanOrEqualTo(setQrMaxVersion));
    expect(matrix.dimension, lessThanOrEqualTo(137));
    expect(setCardModulePixels(137), 7);
    expect(setCardModulePixels(matrix.dimension), greaterThanOrEqualTo(7));
  });

  test('a text beyond version 30 is refused', () async {
    final String text = List<String>.filled(2300, 'A').join();
    await expectLater(
      systemQrWriter.encode(text),
      throwsA(isA<QrCapacityException>()),
    );
  });

  for (final int count in <int>[40, 260]) {
    test('cards of $count markers read back byte for byte', () async {
      final SharedSet set = randomSet(count, count);
      final SetCardPlan plan = SetCardPlan.of(set, shareId: 'TEST01');
      final SetQrExport export = plan.export();
      expect(export.fits, isTrue);
      final List<String> read = <String>[];
      for (int i = 0; i < export.parts.length; i++) {
        final QrMatrix matrix = await systemQrWriter.encode(export.parts[i]);
        final Uint8List png = await renderSetCard(
          spec(set),
          matrix,
          card: i + 1,
          total: export.parts.length,
        );
        final ui.Codec codec = await ui.instantiateImageCodec(png);
        final ui.FrameInfo frame = await codec.getNextFrame();
        expect(frame.image.width, setCardWidth);
        expect(frame.image.height, setCardHeight);
        frame.image.dispose();
        codec.dispose();
        read.addAll(await systemQrReader.read(png));
      }
      expect(read, export.parts);
      final SharedSet back = decodeSetQr(read);
      expect(back.name, set.name);
      expect(back.markers.length, count);
      for (int i = 0; i < count; i++) {
        expect(back.markers[i].code, set.markers[i].code);
        expect(back.markers[i].name, set.markers[i].name);
        expect(back.markers[i].hex, set.markers[i].hex);
      }
    });
  }

  test('an image without a QR code reads as nothing', () async {
    final SharedSet set = randomSet(3, 1);
    final Uint8List png = await renderSetCardHeaderOnly(spec(set));
    expect(await systemQrReader.read(png), isEmpty);
  });

  test('a PNG declaring 20,000 × 20,000 px never reaches the engine', () async {
    // Signature, IHDR and an empty IDAT: a few bytes, 400 MP declared.
    final ByteData head = ByteData(33)
      ..setUint32(0, 0x89504E47)
      ..setUint32(4, 0x0D0A1A0A)
      ..setUint32(8, 13)
      ..setUint32(12, 0x49484452)
      ..setUint32(16, 20000)
      ..setUint32(20, 20000)
      ..setUint8(24, 8)
      ..setUint8(25, 0);
    await expectLater(
      systemQrReader.read(head.buffer.asUint8List()),
      throwsA(isA<QrImageTooBig>()),
    );
  });

  test('bytes that are not an image are refused', () async {
    await expectLater(
      systemQrReader.read(Uint8List.fromList(<int>[1, 2, 3, 4, 5])),
      throwsA(isA<QrImageUnreadable>()),
    );
  });
}

/// A card's header over a blank block: an image with no QR code at all.
Future<Uint8List> renderSetCardHeaderOnly(SetCardSpec spec) async {
  final QrMatrix blank = QrMatrix(21, Uint8List(21 * 21));
  return renderSetCard(spec, blank, card: 1, total: 1);
}
