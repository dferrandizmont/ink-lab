import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/share/opaque_image_encoder.dart';
import 'package:ink_lab/ui/share/image_pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('PNG decodes every opaque pixel and reports isolate errors', () async {
    const int width = 71, height = 37;
    final Uint8List rgba = Uint8List(width * height * 4);
    for (int i = 0; i < width * height; i++) {
      rgba[i * 4] = (i * 13) & 255;
      rgba[i * 4 + 1] = (i * 7) & 255;
      rgba[i * 4 + 2] = (i * 31) & 255;
      rgba[i * 4 + 3] = 255;
    }
    final Uint8List png = await encodeOpaquePng(rgba, width, height);
    final ui.Codec codec = await ui.instantiateImageCodec(png);
    final ui.Image image = (await codec.getNextFrame()).image;
    expect(image.width, width);
    expect(image.height, height);
    final ByteData pixels = (await image.toByteData())!;
    expect(Uint8List.sublistView(pixels), rgba);
    image.dispose();
    codec.dispose();
    await expectLater(
      encodeOpaquePng(Uint8List(1), width, height),
      throwsArgumentError,
    );
  });
  test('PDF stream retains all RGB bytes', () async {
    final Uint8List rgba = Uint8List.fromList(<int>[
      1,
      2,
      3,
      255,
      4,
      5,
      6,
      255,
    ]);
    final Uint8List compressed = await compressOpaqueRgb(rgba, 2, 1);
    expect(ZLibCodec().decode(compressed), <int>[1, 2, 3, 4, 5, 6]);
    await expectLater(compressOpaqueRgb(rgba, 3, 1), throwsArgumentError);
  });
  test('PDF image stream decodes to the painted pixels', () async {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(recorder);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 2, 1),
      ui.Paint()..color = const ui.Color(0xff123456),
    );
    final ui.Picture picture = recorder.endRecording();
    final ui.Image image = await picture.toImage(2, 1);
    final ImagePdf pdf = ImagePdf(title: 'Test');
    await pdf.addPage(image, width: 10, height: 10);
    final Uint8List bytes = pdf.build();
    final String text = latin1.decode(bytes);
    final int imageStart = text.indexOf('/Subtype /Image');
    final int streamStart = text.indexOf('stream\n', imageStart) + 7;
    final Match lengthMatch = RegExp(r'/Length (\d+)')
        .firstMatch(text.substring(imageStart, streamStart))!;
    final int length = int.parse(lengthMatch.group(1)!);
    expect(
      ZLibCodec().decode(bytes.sublist(streamStart, streamStart + length)),
      <int>[0x12, 0x34, 0x56, 0x12, 0x34, 0x56],
    );
    image.dispose();
    picture.dispose();
  });
}
