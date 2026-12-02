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

/// [ImagePickerService] backed by `package:image_picker`.
///
/// Photos are read into memory on the device and never leave it: this service
/// performs no network access.
final class PlatformImagePickerService implements ImagePickerService {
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
  Uri? _returned;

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
    _returned = uri;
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
      if (lines.length > 1) {
        try {
          if (jsonDecode(lines[1]) case final String path) {
            window._returned = Uri.tryParse(path);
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
      final Uri? returned = _returned;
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
              (entry.uri == returned ||
                  name.startsWith('image_picker') ||
                  android &&
                      (name.startsWith('scaled_') ||
                          _cameraFile.hasMatch(name)))) {
            await _delete(entry, recovering);
          } else if (entry is Directory &&
              entry.uri == returned?.resolve('.')) {
            await for (final FileSystemEntity child in entry.list(
              followLinks: false,
            )) {
              if (child is File && child.uri == returned) {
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
