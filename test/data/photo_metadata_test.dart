import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ink_lab/data/artwork_photo_store.dart';
import 'package:ink_lab/data/photo_metadata.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';

import '../support/photo_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  late DirectoryArtworkPhotoStore photos;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('ink_lab_photo_metadata');
    photos = DirectoryArtworkPhotoStore(() => folder);
  });
  tearDown(() => folder.delete(recursive: true));

  Future<Uint8List> saveAndRead(Uint8List original) async {
    final String name = await photos.save(original);
    return File.fromUri(folder.uri.resolve(name)).readAsBytes();
  }

  test('disk JPEG loses EXIF, GPS, XMP and its trailer without re-encoding', () async {
    final Uint8List plain = sampleJpeg();
    final Uint8List tagged = jpegWithExif(plain);
    final original = Uint8List.fromList([
      ...tagged.take(tagged.length - 2),
      // Metadata can also appear after a scan rather than before the first one.
      ...jpegSegment(
        0xe1,
        'http://ns.adobe.com/xap/1.0/\x00 GPSLatitude'.codeUnits,
      ),
      ...tagged.skip(tagged.length - 2),
      ...'Exif\x00\x00 GPS trailer'.codeUnits,
    ]);
    expect(img.decodeJpg(original)!.exif.gpsIfd[0x02]?.toInt(), 40);

    final Uint8List stored = await saveAndRead(original);
    expect(stored, plain);
    expect(String.fromCharCodes(stored), isNot(contains('Exif')));
    expect(img.decodeJpg(stored)!.exif.gpsIfd[0x02], isNull);
  });

  test('stray bytes before a JPEG marker are dropped, not kept', () async {
    // Windows decodes such a file, Android and Linux do not: the clean copy
    // must be well formed so that every codec reads it.
    final Uint8List plain = sampleJpeg();
    final original = Uint8List.fromList([
      ...plain.take(2),
      0x7f,
      ...jpegSegment(0xfe, 'GPS'.codeUnits),
      0x00,
      ...plain.skip(2),
    ]);

    final Uint8List stored = await stripPhotoMetadata(original);
    expect(stored, plain);
  });

  test('JPEG only keeps allowlisted markers', () async {
    final Uint8List plain = sampleJpeg();
    final Uint8List tagged = Uint8List.fromList([
      ...plain.take(2),
      for (final marker in [0xc8, 0xde, 0xdf, 0xf0, 0xfd, 0xfe])
        ...jpegSegment(marker, 'GPS'.codeUnits),
      ...plain.skip(2),
    ]);
    expect(await saveAndRead(tagged), plain);
  });

  for (final int orientation in [2, 6]) {
    test('disk JPEG preserves display orientation $orientation', () async {
      final Uint8List plain = img.encodeJpg(_twoColors());
      final Uint8List original = jpegWithExif(plain, orientation: orientation);
      final Uint8List stored = await saveAndRead(original);
      final int app1 = stored.indexOf(0xe1) - 1;
      expect(app1, 20); // Immediately after the encoder's JFIF APP0.
      final ByteData exif = ByteData.sublistView(stored, app1, app1 + 36);
      expect(exif.getUint16(2), 34); // EXIF identifier plus a 26-byte TIFF.
      expect(exif.getUint16(18), 1); // One IFD0 entry.
      expect(exif.getUint16(20), 0x0112); // Orientation.
      expect(exif.getUint16(28), orientation);
      expect(exif.getUint32(32), 0); // No next IFD.
      expect([...stored.take(app1), ...stored.skip(app1 + 36)], plain);
      expect(await stripPhotoMetadata(stored), stored);

      final SampledImage sampled = await decodePhoto(stored);
      final int width = sampled.width;
      final int height = sampled.height;
      expect((width, height), orientation == 6 ? (16, 32) : (32, 16));
      final int topLeft = sampled.pixelAt(3, 3);
      final int bottomRight = sampled.pixelAt(width - 4, height - 4);
      if (orientation == 6) {
        expect((topLeft >> 16) & 0xff, greaterThan(230));
        expect(bottomRight & 0xff, greaterThan(230));
      } else {
        expect(topLeft & 0xff, greaterThan(230));
        expect((bottomRight >> 16) & 0xff, greaterThan(230));
      }
    });
  }

  testWidgets('Image.memory and Image.file honor the minimal JPEG EXIF', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final Uint8List stored = await saveAndRead(
        jpegWithExif(img.encodeJpg(_twoColors()), orientation: 6),
      );
      final File file = folder.listSync().whereType<File>().single;
      for (final Image widget in [Image.memory(stored), Image.file(file)]) {
        final stream = widget.image.resolve(ImageConfiguration.empty);
        final result = Completer<(int, int)>();
        final listener = ImageStreamListener((info, _) {
          result.complete((info.image.width, info.image.height));
          info.dispose();
        }, onError: (error, stack) => result.completeError(error, stack));
        stream.addListener(listener);
        try {
          expect(await result.future, (16, 32));
        } finally {
          stream.removeListener(listener);
        }
      }
    });
  });

  test(
    'restore cleans incoming photos and rollback preserves prior bytes',
    () async {
      const String name = 'legacy.jpg';
      final Uint8List legacy = jpegWithExif(sampleJpeg());
      await File.fromUri(folder.uri.resolve(name)).writeAsBytes(legacy);
      final undo = await captureAttachmentRollback(photos, name);
      final Uint8List plain = sampleJpeg(1);
      await photos.restore(name, jpegWithExif(plain));
      expect(await photos.read(name), plain);
      await undo!();
      expect(await photos.read(name), legacy);
    },
  );

  test('very large declared dimensions are refused before decoding', () async {
    final Uint8List jpeg = sampleJpeg();
    final int sof = jpeg.indexOf(0xc0) - 1;
    expect(jpeg[sof], 0xff);
    ByteData.sublistView(jpeg)
      ..setUint16(sof + 5, 8000)
      ..setUint16(sof + 7, 8000);
    final png = img.encodePng(_twoColors());
    ByteData.sublistView(png)
      ..setUint32(16, 8000)
      ..setUint32(20, 8000);
    final webp = img.encodeWebP(_twoColors());
    expect(String.fromCharCodes(webp, 12, 16), 'VP8L');
    ByteData.sublistView(webp)
        .setUint32(21, 7999 | (7999 << 14), Endian.little);
    final dimensions = ByteData(12)
      ..setUint32(4, 8000)
      ..setUint32(8, 8000);
    final heif = Uint8List.fromList([
      ..._box('ftyp', 'heic\x00\x00\x00\x00heic'.codeUnits),
      ..._box('meta', [
        0,
        0,
        0,
        0,
        ..._box(
          'iprp',
          _box('ipco', _box('ispe', Uint8List.sublistView(dimensions))),
        ),
      ]),
    ]);
    for (final bytes in [
      jpeg,
      Uint8List.sublistView(jpeg, 0, jpeg.length - 2),
      png,
      webp,
      heif,
    ]) {
      await expectLater(
        stripPhotoMetadata(bytes),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            'The photo is too large to decode',
          ),
        ),
      );
    }
  });

  test('disk PNG bakes eXIf orientation and strips eXIf and text', () async {
    final Uint8List original = _pngWithOrientation(_twoColors());
    expect(String.fromCharCodes(original), contains('GPS'));
    final Uint8List stored = await saveAndRead(original);
    final img.Image upright = img.decodeJpg(stored)!;
    expect((upright.width, upright.height), (16, 32));
    expect(upright.getPixel(3, 3).r, greaterThan(230));
    expect(upright.getPixel(12, 28).b, greaterThan(230));
    expect(upright.exif, isEmpty);
  });

  test('rotating a transparent PNG preserves alpha', () async {
    final pixels = _twoColors().convert(numChannels: 4);
    pixels.getPixel(0, 0).a = 0;
    final Uint8List stored = await saveAndRead(_pngWithOrientation(pixels));
    final img.Image upright = img.decodePng(stored)!;
    expect((upright.width, upright.height), (16, 32));
    expect(upright.getPixel(15, 0).a, 0);
    expect(upright.getPixel(3, 3).r, 255);
    expect(String.fromCharCodes(stored), isNot(contains('eXIf')));
    expect(upright.textData, isNull);
  });

  test('disk WebP loses EXIF with its pixels intact', () async {
    final img.Image pixels = _twoColors()..exif = samplePhotoExif(1);
    final Uint8List original = img.encodeWebP(pixels);
    expect(String.fromCharCodes(original), contains('EXIF'));

    final Uint8List stored = await saveAndRead(original);
    expect(String.fromCharCodes(stored), isNot(contains('EXIF')));
    expect(
      img.decodeWebP(stored)!.getBytes(),
      img.decodeWebP(original)!.getBytes(),
    );
  });
}

List<int> _box(String type, List<int> data) => [
  ...(ByteData(4)..setUint32(0, data.length + 8)).buffer.asUint8List(),
  ...type.codeUnits,
  ...data,
];

Uint8List _pngWithOrientation(img.Image pixels) {
  pixels.textData = {'GPS': 'sample'};
  final Uint8List png = img.encodePng(pixels);
  final tiff = img.OutputBuffer();
  samplePhotoExif(6).write(tiff);
  final body = Uint8List.fromList([...'eXIf'.codeUnits, ...tiff.getBytes()]);
  return Uint8List.fromList([
    ...png.take(33), // PNG signature and IHDR.
    ...(ByteData(4)..setUint32(0, body.length - 4)).buffer.asUint8List(),
    ...body,
    ...(ByteData(4)..setUint32(0, getCrc32(body))).buffer.asUint8List(),
    ...png.skip(33),
  ]);
}

img.Image _twoColors() {
  final image = img.Image(width: 32, height: 16);
  for (final pixel in image) {
    pixel.setRgb(pixel.x < 16 ? 255 : 0, 0, pixel.x < 16 ? 0 : 255);
  }
  return image;
}
