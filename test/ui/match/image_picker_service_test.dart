import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';

const _uuid = '8e4a0604-e258-4b78-8544-1cbc21cb02cf';
const _shareUuid = 'cb67fc0d-d71b-4ef7-a8b3-83d993d84055';
const _cameraFile = '${_uuid}123456789.jpg';
const _manifestName = '.ink_lab_photo_picker';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory cache;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('photo-picker-test');
    cache = await Directory('${root.path}/cache').create();
  });
  tearDown(() => root.delete(recursive: true));

  PhotoPickerCache cleaner({bool android = true}) =>
      PhotoPickerCache(directories: () async => [cache], android: android);

  test(
    'Android requests native resizing and returns the plugin bytes unchanged',
    () async {
      final Uint8List png = image.encodePng(
        image.Image(width: 10, height: 5, numChannels: 4)
          ..clear(image.ColorRgba8(17, 89, 203, 255)),
      );
      final File original = await File('${root.path}/IMG.png')
          .writeAsBytes(png);
      final Directory shares = await Directory('${cache.path}/$_shareUuid')
          .create();
      final File shared = await _photo(shares, 'shared.jpg');
      final File unrelated = await _photo(cache, 'scaled_existing.jpg');
      final Directory gallery = Directory('${cache.path}/$_uuid');
      final File scaled = File('${cache.path}/scaled_IMG.png');
      final File manifest = File('${cache.path}/$_manifestName');
      final picker = _Picker(() async {
        expect(await manifest.exists(), isTrue);
        await gallery.create();
        await original.copy('${gallery.path}/IMG.png');
        await scaled.writeAsBytes(png);
        return XFile(scaled.path);
      });
      final service = PlatformImagePickerService.limited(
        picker: picker,
        cache: cleaner(),
        maxSide: 10,
      );

      final result = await service.pick(PhotoSource.gallery) as PhotoPicked;
      expect(result.bytes, png);
      expect(picker.options, (10.0, 10.0, 85));
      expect(await scaled.exists(), isFalse);
      expect(await gallery.exists(), isFalse);
      expect(await manifest.exists(), isFalse);
      expect(await original.readAsBytes(), png);
      expect(await shared.readAsBytes(), [1, 2, 3]);
      expect(await unrelated.readAsBytes(), [1, 2, 3]);
    },
  );

  test('cancelling the Android camera removes its unreturned file', () async {
    final File photo = File('${cache.path}/$_cameraFile');
    final service = PlatformImagePickerService.limited(
      picker: _Picker(() async {
        await photo.create();
        return null;
      }),
      cache: cleaner(),
    );
    expect(await service.pick(PhotoSource.camera), isA<PhotoPickCancelled>());
    expect(await photo.exists(), isFalse);
    expect(await cache.list().toList(), isEmpty);
  });

  test('a failed Android gallery copy removes the partial directory', () async {
    final Directory gallery = Directory('${cache.path}/$_uuid');
    final service = PlatformImagePickerService.limited(
      picker: _Picker(() async {
        await gallery.create();
        await _photo(gallery, 'partial.jpg');
        throw PlatformException(code: 'no_valid_image_uri');
      }),
      cache: cleaner(),
    );
    expect(await service.pick(PhotoSource.gallery), isA<PhotoPickFailed>());
    expect(await gallery.exists(), isFalse);
    expect(await cache.list().toList(), isEmpty);
  });

  test('iOS cleans up even when the returned file cannot be read', () async {
    final File temp = File('${cache.path}/picked.jpg');
    final File original = await _photo(root, 'image_picker_photo.jpg');
    final service = PlatformImagePickerService.limited(
      picker: _Picker(() async {
        await temp.writeAsBytes([1, 2, 3]);
        return _UnreadableFile(temp.path);
      }),
      cache: cleaner(android: false),
    );
    expect(await service.pick(PhotoSource.gallery), isA<PhotoPickFailed>());
    expect(await temp.exists(), isFalse);

    final direct = PlatformImagePickerService.limited(
      picker: _Picker(() async => XFile(original.path)),
      cache: cleaner(android: false),
    );
    expect(await direct.pick(PhotoSource.gallery), isA<PhotoPicked>());
    expect(await original.readAsBytes(), [1, 2, 3]);
  });

  test('startup sweeps an interrupted pick by name, snapshot and modification time', () async {
    final Directory shares = await Directory('${cache.path}/$_shareUuid')
        .create();
    final File shared = await _photo(shares, 'IMG.jpg');
    final opened = Completer<void>();
    final finishPick = Completer<void>();
    final service = PlatformImagePickerService.limited(
      picker: _Picker(() async {
        opened.complete();
        await finishPick.future;
        return null;
      }),
      cache: cleaner(),
    );
    final Future<PhotoPickResult> interrupted = service.pick(
      PhotoSource.gallery,
    );
    await opened.future;
    try {
      // Leave time for a strictly newer filesystem modification timestamp.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final Directory gallery = await Directory('${cache.path}/$_uuid')
          .create();
      await _photo(gallery, 'IMG.jpg');
      final List<File> pluginFiles = [
        await _photo(cache, 'scaled_IMG.jpg'),
        await _photo(cache, 'image_picker.jpg'),
        await _photo(cache, _cameraFile),
      ];
      final File backdated = await _photo(cache, 'scaled_old.jpg');
      await backdated.setLastModified(DateTime.utc(2000));
      final File unrelated = await _photo(cache, 'unrelated.jpg');
      final File newShare = await _photo(shares, 'new_share.jpg');

      // A new cache instance only has the window recorded before pickImage.
      await cleaner().removeCopies();
      expect(await gallery.exists(), isFalse);
      for (final File file in pluginFiles) {
        expect(await file.exists(), isFalse);
      }
      for (final File file in [backdated, unrelated, shared, newShare]) {
        expect(await file.readAsBytes(), [1, 2, 3]);
      }
      expect(await File('${cache.path}/$_manifestName').exists(), isFalse);
    } finally {
      finishPick.complete();
      expect(await interrupted, isA<PhotoPickCancelled>());
    }
  });

  test(
    'two successes using the same output path read their own bytes',
    () async {
      final PhotoPickerCache cacheOwner = cleaner();
      final File file = File('${cache.path}/scaled_IMG.jpg');
      final reading = Completer<void>();
      final continueReading = Completer<void>();
      bool secondStarted = false;
      final first = PlatformImagePickerService.limited(
        picker: _Picker(() async {
          await file.writeAsBytes([1, 2, 3]);
          return _PendingFile(file.path, reading, continueReading);
        }),
        cache: cacheOwner,
      );
      final second = PlatformImagePickerService.limited(
        picker: _Picker(() async {
          secondStarted = true;
          await file.writeAsBytes([4, 5, 6]);
          return XFile(file.path);
        }),
        cache: cacheOwner,
      );

      final Future<PhotoPickResult> inFlight = first.pick(PhotoSource.camera);
      await reading.future;
      final Future<PhotoPickResult> next = second.pick(PhotoSource.camera);
      try {
        expect(await file.readAsBytes(), [1, 2, 3]);
        expect(secondStarted, isFalse);
      } finally {
        continueReading.complete();
      }
      expect((await inFlight as PhotoPicked).bytes, [1, 2, 3]);
      expect((await next as PhotoPicked).bytes, [4, 5, 6]);
      expect(await file.exists(), isFalse);
    },
  );

  group('pickOriginals (QR images)', () {
    test('the gallery returns several originals, unscaled, read one at a '
        'time, and every copy is removed afterwards', () async {
      final List<File> copies = <File>[
        for (int i = 0; i < 3; i++) File('${cache.path}/image_picker_$i.png'),
      ];
      // The plugin copies the picked images while the window is open.
      final _Picker picker = _Picker(() async => null)
        ..many = () async => <XFile>[
          for (int i = 0; i < copies.length; i++)
            XFile((await copies[i].writeAsBytes(<int>[i, i, i])).path),
        ];
      final PlatformImagePickerService service =
          PlatformImagePickerService.limited(picker: picker, cache: cleaner());
      final List<String> read = <String>[];
      final OriginalsPickResult result = await service.pickOriginals(
        PhotoSource.gallery,
        limit: 16,
        onImage: (OriginalImage image, int index, int count) async {
          // The copy still exists while it is read.
          expect(await copies[index].exists(), isTrue);
          expect(image.length, 3);
          final Uint8List bytes = await image.read();
          read.add('${bytes.join(',')} $index/$count');
        },
      );
      expect(result, isA<OriginalsRead>());
      expect((result as OriginalsRead).count, 3);
      expect(read, <String>['0,0,0 0/3', '1,1,1 1/3', '2,2,2 2/3']);
      // No size and no quality: the picker hands the original over.
      expect(picker.manyOptions, (null, null, null, 16));
      for (final File copy in copies) {
        expect(await copy.exists(), isFalse);
      }
    });

    test(
      'the camera returns its photo unscaled; a cancel reads nothing',
      () async {
        final File photo = File('${cache.path}/$_cameraFile');
        final _Picker picker = _Picker(
          () async => XFile((await photo.writeAsBytes(<int>[9])).path),
        );
        final PlatformImagePickerService service =
            PlatformImagePickerService.limited(
              picker: picker,
              cache: cleaner(),
            );
        int reads = 0;
        final OriginalsPickResult result = await service.pickOriginals(
          PhotoSource.camera,
          onImage: (OriginalImage image, int index, int count) async => reads++,
        );
        expect(result, isA<OriginalsRead>());
        expect(reads, 1);
        // The camera photo is capped; it is not re-encoded at a lower quality.
        expect(picker.options, (4096.0, 4096.0, null));
        expect(await photo.exists(), isFalse);

        final PlatformImagePickerService cancelled =
            PlatformImagePickerService.limited(
              picker: _Picker(() async => null),
              cache: cleaner(),
            );
        expect(
          await cancelled.pickOriginals(
            PhotoSource.camera,
            onImage: (OriginalImage image, int index, int count) async =>
                reads++,
          ),
          isA<OriginalsCancelled>(),
        );
        expect(reads, 1);
      },
    );

    test('a refused permission and a failure are told apart', () async {
      final PlatformImagePickerService denied =
          PlatformImagePickerService.limited(
            picker: _Picker(
              () async => throw PlatformException(code: 'camera_access_denied'),
            ),
            cache: cleaner(),
          );
      expect(
        await denied.pickOriginals(
          PhotoSource.camera,
          onImage: (OriginalImage image, int index, int count) async {},
        ),
        isA<OriginalsDenied>(),
      );
      final PlatformImagePickerService broken =
          PlatformImagePickerService.limited(
            picker: _Picker(() async => throw StateError('gone')),
            cache: cleaner(),
          );
      expect(
        await broken.pickOriginals(
          PhotoSource.camera,
          onImage: (OriginalImage image, int index, int count) async {},
        ),
        isA<OriginalsFailed>(),
      );
    });
  });
}

Future<File> _photo(Directory directory, String name) =>
    File('${directory.path}/$name').writeAsBytes([1, 2, 3]);

class _Picker extends ImagePicker {
  _Picker(this.answer);

  final Future<XFile?> Function() answer;
  (double?, double?, int?)? options;
  Future<List<XFile>> Function()? many;
  (double?, double?, int?, int?)? manyOptions;

  @override
  Future<List<XFile>> pickMultiImage({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) {
    manyOptions = (maxWidth, maxHeight, imageQuality, limit);
    return many!();
  }

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) {
    options = (maxWidth, maxHeight, imageQuality);
    return answer();
  }
}

class _UnreadableFile extends XFile {
  _UnreadableFile(super.path);

  @override
  Future<Uint8List> readAsBytes() async => throw StateError('read failed');
}

class _PendingFile extends XFile {
  _PendingFile(super.path, this.reading, this.continueReading);

  final Completer<void> reading;
  final Completer<void> continueReading;

  @override
  Future<Uint8List> readAsBytes() async {
    reading.complete();
    await continueReading.future;
    return super.readAsBytes();
  }
}
