import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Where a photo comes from.
enum PhotoSource {
  /// The device camera.
  camera,

  /// The device photo library.
  gallery,
}

/// The outcome of asking the user for a photo.
sealed class PhotoPickResult {
  const PhotoPickResult();
}

/// The user chose a photo; [bytes] are the encoded file contents.
final class PhotoPicked extends PhotoPickResult {
  const PhotoPicked(this.bytes);

  /// Encoded image bytes, ready for `dart:ui` to decode.
  final Uint8List bytes;
}

/// The user dismissed the camera or the library without choosing.
final class PhotoPickCancelled extends PhotoPickResult {
  const PhotoPickCancelled();
}

/// The app is not allowed to reach the camera or the photo library.
final class PhotoPickDenied extends PhotoPickResult {
  const PhotoPickDenied(this.source);

  /// Which source was refused.
  final PhotoSource source;
}

/// The picker failed for any other reason.
final class PhotoPickFailed extends PhotoPickResult {
  const PhotoPickFailed(this.message);

  /// Diagnostic detail; the page shows its own generic message.
  final String message;
}

/// Seam over the platform photo picker.
///
/// The page depends on this interface only, so tests can hand it a fake instead
/// of opening the camera or the gallery.
abstract interface class ImagePickerService {
  /// Asks the user for a photo from [source].
  Future<PhotoPickResult> pick(PhotoSource source);
}

/// What came of asking for images at their original size.
sealed class OriginalsPickResult {
  const OriginalsPickResult();
}

/// [count] images were handed, one after the other, to the reader.
final class OriginalsRead extends OriginalsPickResult {
  const OriginalsRead(this.count);

  final int count;
}

/// The person dismissed the camera or the library without choosing.
final class OriginalsCancelled extends OriginalsPickResult {
  const OriginalsCancelled();
}

/// The app is not allowed to reach the camera or the photo library.
final class OriginalsDenied extends OriginalsPickResult {
  const OriginalsDenied(this.source);

  final PhotoSource source;
}

/// The picker failed for any other reason.
final class OriginalsFailed extends OriginalsPickResult {
  const OriginalsFailed(this.message);

  final String message;
}

/// One picked image, not read yet: its size on disk first, so a file too big
/// to take is refused before its bytes are loaded.
final class OriginalImage {
  const OriginalImage({required this.length, required this.read});

  /// Bytes on disk.
  final int length;

  /// Loads the encoded bytes.
  final Future<Uint8List> Function() read;
}

/// Reads image [index] of [count].
typedef OriginalImageReader = Future<void> Function(
  OriginalImage image,
  int index,
  int count,
);

/// The camera photo of a card on another screen is capped at this many
/// pixels a side (16.8 MP at most): plenty for a QR code that fills part of
/// the frame, and a 50 MP sensor never reaches the decoder.
const double originalCameraMaxSide = 4096;

/// Seam over the picker for images read as they are: screenshots and photos
/// of QR cards (spec §8.6). No downscaling and no re-encoding from the
/// gallery, so the codes keep every pixel they had.
abstract interface class OriginalImagePicker {
  /// From the gallery, up to [limit] images at once, as they are; from the
  /// camera, one photo of at most [originalCameraMaxSide] px a side.
  /// Each picked image goes to [onImage] one at a time, in order, with its
  /// 0-based index and how many there are, while the picker's private copies
  /// exist; they are deleted afterwards whatever [onImage] does.
  Future<OriginalsPickResult> pickOriginals(
    PhotoSource source, {
    required OriginalImageReader onImage,
    int limit = 16,
  });
}

/// [ImagePickerService] backed by `package:image_picker`.
///
/// Photos are read into memory on the device and never leave it: this service
/// performs no network access.
final class PlatformImagePickerService
    implements ImagePickerService, OriginalImagePicker {
  /// [imageQuality] is the JPEG quality (1 to 100) of what is picked: Match
  /// keeps 100 so colours stay true, the artwork diary lowers it to keep its
  /// private copies small.
  PlatformImagePickerService([ImagePicker? picker, this._imageQuality = 100])
    : _picker = picker ?? ImagePicker(),
      _maxSide = 2048,
      _cache = PhotoPickerCache.platform;

  /// A picker for small private copies, like the photo of a real swatch: the
  /// picture is scaled so that neither side is over [maxSide] pixels and
  /// saved as a JPEG of [imageQuality].
  PlatformImagePickerService.limited({
    ImagePicker? picker,
    this._imageQuality = 85,
    this._maxSide = 1024,
    PhotoPickerCache? cache,
  }) : _picker = picker ?? ImagePicker(),
       _cache = cache ?? PhotoPickerCache.platform;

  final ImagePicker _picker;
  final PhotoPickerCache _cache;
  final int _imageQuality;
  final int _maxSide;

  @override
  Future<PhotoPickResult> pick(PhotoSource source) =>
      _cache._duringPick((remember) => _pick(source, remember));

  Future<PhotoPickResult> _pick(
    PhotoSource source,
    Future<void> Function(String) remember,
  ) async {
    try {
      final XFile? file = await _picker.pickImage(
        source: source == PhotoSource.camera
            ? ImageSource.camera
            : ImageSource.gallery,
        // Cap the captured side at capture time; the decoder downscales again
        // before sampling, so this only keeps the intermediate file sane.
        maxWidth: _maxSide.toDouble(),
        maxHeight: _maxSide.toDouble(),
        imageQuality: _imageQuality,
        // No EXIF is needed, so iOS can use PHPicker without asking for
        // access to the whole photo library.
        requestFullMetadata: false,
      );
      if (file == null) return const PhotoPickCancelled();
      await remember(file.path);
      final Uint8List bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        return const PhotoPickFailed('the selected photo is empty');
      }
      return PhotoPicked(bytes);
    } on PlatformException catch (error) {
      if (_isPermissionError(error.code)) return PhotoPickDenied(source);
      return PhotoPickFailed(error.message ?? error.code);
    } catch (error) {
      return PhotoPickFailed('$error');
    }
  }

  @override
  Future<OriginalsPickResult> pickOriginals(
    PhotoSource source, {
    required OriginalImageReader onImage,
    int limit = 16,
  }) => _cache._duringPick(
    (remember) => _pickOriginals(source, onImage, limit, remember),
  );

  Future<OriginalsPickResult> _pickOriginals(
    PhotoSource source,
    OriginalImageReader onImage,
    int limit,
    Future<void> Function(String) remember,
  ) async {
    try {
      // No size and no quality from the gallery: image_picker then returns
      // the original file (a copy in the app's cache), never a scaled
      // re-encoding. The camera's photo is capped instead.
      final List<XFile> files = source == PhotoSource.camera
          ? <XFile>[
              ?await _picker.pickImage(
                source: ImageSource.camera,
                maxWidth: originalCameraMaxSide,
                maxHeight: originalCameraMaxSide,
                requestFullMetadata: false,
              ),
            ]
          : await _picker.pickMultiImage(
              limit: limit < 2 ? null : limit,
              requestFullMetadata: false,
            );
      if (files.isEmpty) return const OriginalsCancelled();
      for (final XFile file in files) {
        await remember(file.path);
      }
      final List<XFile> taken = files.take(limit).toList(growable: false);
      for (int i = 0; i < taken.length; i++) {
        final XFile file = taken[i];
        await onImage(
          OriginalImage(length: await file.length(), read: file.readAsBytes),
          i,
          taken.length,
        );
      }
      return OriginalsRead(taken.length);
    } on PlatformException catch (error) {
      if (_isPermissionError(error.code)) return OriginalsDenied(source);
      return OriginalsFailed(error.message ?? error.code);
    } catch (error) {
      return OriginalsFailed('$error');
    }
  }

  /// `image_picker` reports a refused permission with a platform-specific code
  /// such as `camera_access_denied` or `photo_access_restricted`.
  static bool _isPermissionError(String code) {
    final String value = code.toLowerCase();
    return value.contains('denied') ||
        value.contains('restricted') ||
        value.contains('permission');
  }
}

/// Owns cleanup for the private copies made by image_picker. All platform
/// pickers share its queue through the platform pick, read and cleanup.
final class PhotoPickerCache {
  PhotoPickerCache({required this._directories, required this._android});

  static final platform = PhotoPickerCache(
    directories: () async => <Directory>[
      if (Platform.isAndroid || Platform.isIOS) await getTemporaryDirectory(),
      // image_picker uses NSTemporaryDirectory; path_provider uses Caches.
      if (Platform.isIOS) Directory.systemTemp,
    ],
    android: Platform.isAndroid,
  );

  final Future<List<Directory>> Function() _directories;
  final bool _android;
  Future<void> _queue = Future<void>.value();

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final Future<T> next = _queue.then((_) => action());
    _queue = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<T> _duringPick<T>(
    Future<T> Function(Future<void> Function(String)) read,
  ) => _enqueue(() async {
    final windows = <_PhotoPickWindow>[];
    await _withCacheDirectories((root) async {
      await _PhotoPickWindow.recover(root, _android);
      final _PhotoPickWindow? window = await _PhotoPickWindow.open(root);
      if (window != null) windows.add(window);
    });
    try {
      return await read((path) async {
        if (path.isEmpty) return;
        final Uri uri = File(path).absolute.uri.normalizePath();
        for (final _PhotoPickWindow window in windows) {
          await window.remember(uri);
        }
      });
    } finally {
      for (final _PhotoPickWindow window in windows) {
        try {
          await window.close(android: _android, recovering: false);
        } on FileSystemException {
          // Cache cleanup is best effort and must not mask the pick result.
        }
      }
    }
  });

  /// Recovers any pick interrupted by a process restart.
  Future<void> removeCopies() => _enqueue(
    () => _withCacheDirectories(
      (root) => _PhotoPickWindow.recover(root, _android),
    ),
  );

  Future<void> _withCacheDirectories(
    Future<void> Function(Directory) action,
  ) async {
    final List<Directory> roots;
    try {
      roots = await _directories();
    } catch (_) {
      // Cache lookup is best effort.
      return;
    }
    for (final Directory root in roots) {
      try {
        if (await FileSystemEntity.type(root.path, followLinks: false) ==
            FileSystemEntityType.directory) {
          await action(Directory.fromUri(root.absolute.uri.normalizePath()));
        }
      } on FileSystemException {
        // One inaccessible cache directory need not block the others.
      }
    }
  }
}

final class _PhotoPickWindow {
  _PhotoPickWindow(this.root, this.manifest, this.openedAt, this.existing);

  static const _manifestName = '.ink_lab_photo_picker';
  static const _uuid =
      '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
  static final _galleryDirectory = RegExp('^$_uuid\$', caseSensitive: false);
  // Android's camera uses File.createTempFile with a UUID prefix.
  static final _cameraFile = RegExp(
    '^$_uuid-?[0-9]+\\.jpg\$',
    caseSensitive: false,
  );

  final Directory root;
  final File manifest;
  final int openedAt;
  final Set<String> existing;

  /// The files the picker returned: one photo, or several originals.
  final Set<Uri> _returned = <Uri>{};

  static Future<_PhotoPickWindow?> open(Directory root) async {
    final File manifest = File.fromUri(root.uri.resolve(_manifestName));
    if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      return null;
    }
    final Set<String> existing = await root
        .list(followLinks: false)
        .map(_name)
        .toSet();
    final int openedAt = DateTime.now().millisecondsSinceEpoch;
    await manifest.writeAsString(
      '${jsonEncode({'openedAt': openedAt, 'existing': existing.toList()})}\n',
      flush: true,
    );
    return _PhotoPickWindow(root, manifest, openedAt, existing);
  }

  Future<void> remember(Uri uri) async {
    if (!uri.toString().startsWith(root.uri.toString())) return;
    _returned.add(uri);
    try {
      if (await FileSystemEntity.type(manifest.path, followLinks: false) ==
          FileSystemEntityType.file) {
        await manifest.writeAsString(
          '${jsonEncode(uri.toString())}\n',
          mode: FileMode.append,
          flush: true,
        );
      }
    } on FileSystemException {
      // The in-memory path still covers cleanup after the read.
    }
  }

  static Future<void> recover(Directory root, bool android) async {
    final File manifest = File.fromUri(root.uri.resolve(_manifestName));
    if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return;
    }
    final List<String> lines = const LineSplitter().convert(
      await manifest.readAsString(
        encoding: const Utf8Codec(allowMalformed: true),
      ),
    );
    Object? record;
    try {
      if (lines.isNotEmpty) record = jsonDecode(lines.first);
    } on FormatException {
      // The picker starts only after the opening record was flushed.
    }
    if (record case {
      'openedAt': final int openedAt,
      'existing': final List<Object?> existing,
    }) {
      final window = _PhotoPickWindow(
        root,
        manifest,
        openedAt,
        existing.whereType<String>().toSet(),
      );
      for (final String line in lines.skip(1)) {
        try {
          if (jsonDecode(line) case final String path) {
            if (Uri.tryParse(path) case final Uri uri) {
              window._returned.add(uri);
            }
          }
        } on FormatException {
          // The window can still recover plugin files if this write was torn.
        }
      }
      await window.close(android: android, recovering: true);
    } else {
      await manifest.delete();
    }
  }

  Future<void> close({required bool android, required bool recovering}) async {
    if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return;
    }
    try {
      final Set<Uri> returned = _returned;
      final Set<Uri> folders = <Uri>{
        for (final Uri uri in returned) uri.resolve('.'),
      };
      await for (final FileSystemEntity entry in root.list(
        followLinks: false,
      )) {
        final String name = _name(entry);
        if (name == _manifestName || existing.contains(name)) continue;
        try {
          if (entry is Directory &&
              android &&
              _galleryDirectory.hasMatch(name)) {
            await _delete(entry, recovering, recursive: true);
          } else if (entry is File &&
              (returned.contains(entry.uri) ||
                  name.startsWith('image_picker') ||
                  android &&
                      (name.startsWith('scaled_') ||
                          _cameraFile.hasMatch(name)))) {
            await _delete(entry, recovering);
          } else if (entry is Directory && folders.contains(entry.uri)) {
            await for (final FileSystemEntity child in entry.list(
              followLinks: false,
            )) {
              if (child is File && returned.contains(child.uri)) {
                await _delete(child, recovering);
              }
            }
          }
        } on FileSystemException {
          // Try the other entries even if one copy is already gone or locked.
        }
      }
    } finally {
      if (await FileSystemEntity.type(manifest.path, followLinks: false) ==
          FileSystemEntityType.file) {
        await manifest.delete();
      }
    }
  }

  Future<void> _delete(
    FileSystemEntity entry,
    bool recovering, {
    bool recursive = false,
  }) async {
    if (recovering &&
        (await entry.stat()).modified.millisecondsSinceEpoch <= openedAt) {
      return;
    }
    await entry.delete(recursive: recursive);
  }

  static String _name(FileSystemEntity entry) =>
      entry.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty);
}
