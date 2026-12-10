import 'dart:typed_data';

import 'package:image/image.dart' as img;

Uint8List sampleJpeg([int seed = 0]) {
  final image = img.Image(width: 8, height: 8);
  img.fill(image, color: img.ColorRgb8((seed * 31) % 256, 90, 150));
  return img.encodeJpg(image);
}

img.ExifData samplePhotoExif(int orientation) => img.ExifData()
  ..imageIfd.orientation = orientation
  ..gpsIfd[0x01] = img.IfdValueAscii('N')
  ..gpsIfd[0x02] = img.IfdValueRational.list([
    for (final int value in [40, 20, 14])
      img.IfdValueRational(value, 1).value.single,
  ]);

Uint8List jpegSegment(int marker, List<int> payload) {
  final int size = payload.length + 2;
  return Uint8List.fromList([0xff, marker, size >> 8, size & 0xff, ...payload]);
}

Uint8List jpegWithExif(Uint8List jpeg, {int orientation = 1}) {
  final tiff = img.OutputBuffer();
  samplePhotoExif(orientation).write(tiff);
  return Uint8List.fromList([
    ...jpeg.take(2),
    ...jpegSegment(0xe1, [...'Exif\x00\x00'.codeUnits, ...tiff.getBytes()]),
    ...jpeg.skip(2),
  ]);
}
