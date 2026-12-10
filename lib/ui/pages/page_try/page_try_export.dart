import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as image;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/line_art/line_art_engine.dart';
import '../../share/share_sink.dart';

const int pageTryMaxPngBytes = 2000000;

/// Renders the committed artwork at its own resolution, independent of zoom,
/// theme and the canvas's display modes. The render is already opaque sRGB.
Future<Uint8List> encodePageTryPng(LineArtSnapshot snapshot) async {
  final LineArtEngine engine = await LineArtEngine.restore(snapshot);
  final List<RgbaTile> tiles;
  try {
    tiles = await engine.tiles(engine.page!.tiles);
  } finally {
    await engine.dispose();
  }
  final int width = snapshot.width;
  final int height = snapshot.height;
  return Isolate.run(() => _encode(tiles, width, height));
}

Uint8List _encode(List<RgbaTile> tiles, int width, int height) {
  final Uint8List rgba = Uint8List(width * height * 4);
  for (final RgbaTile tile in tiles) {
    final int left = tile.coordinates.x * tileSize;
    final int top = tile.coordinates.y * tileSize;
    final int rowBytes = tile.width * 4;
    for (var y = 0; y < tile.height; y++) {
      final int start = ((top + y) * width + left) * 4;
      rgba.setRange(start, start + rowBytes, tile.rgba, y * rowBytes);
    }
  }
  final image.Image original = image.Image.fromBytes(
    width: width,
    height: height,
    bytes: rgba.buffer,
    numChannels: 4,
  );
  return encodePageTryPngImage(original);
}

/// Encodes without quantization, shrinking only if the PNG exceeds the cap.
Uint8List encodePageTryPngImage(image.Image original) {
  var page = original;
  var iteration = 0;
  for (;;) {
    final Uint8List bytes = image.encodePng(page);
    if (bytes.length <= pageTryMaxPngBytes) return bytes;
    final double scale = math.pow(0.8, ++iteration).toDouble();
    page = image.copyResize(
      original,
      width: math.max(1, (original.width * scale).floor()),
      height: math.max(1, (original.height * scale).floor()),
      interpolation: image.Interpolation.average,
    );
  }
}

const String _sharePrefix = 'ink-lab-page-';
const Duration _androidReadWindow = Duration(minutes: 5);
final RegExp _shareName = RegExp(r'^ink-lab-page-\d+-[a-z0-9]+\.(?:png|jpg)$');
final Set<String> _activeShares = <String>{};
final Map<String, Timer> _shareTimers = <String, Timer>{};

/// Passes a path to share_plus so it does not create an extra Dart cache file.
Future<void> sharePageTryPng(Uint8List bytes) async {
  final Directory cache = await getTemporaryDirectory();
  final String stamp = DateTime.now().microsecondsSinceEpoch.toString();
  final String salt = math.Random.secure().nextInt(1 << 31).toRadixString(36);
  final String name = '$_sharePrefix$stamp-$salt.png';
  final File file = File('${cache.path}/$name');
  final File androidCopy = File('${cache.path}/share_plus/$name');
  bool allowAndroidRead = false;
  _activeShares.add(name);
  try {
    await file.writeAsBytes(bytes, flush: true);
    final ShareResult result = await SharePlus.instance.share(
      ShareParams(
        files: <XFile>[XFile(file.path, mimeType: 'image/png')],
        sharePositionOrigin: systemShareOrigin(),
      ),
    );
    allowAndroidRead =
        Platform.isAndroid && result.status != ShareResultStatus.dismissed;
  } finally {
    await _deleteShareFile(file);
    if (Platform.isAndroid) {
      // Android's chooser reports selection before the receiving app can
      // open the FileProvider URI. Only the plugin's copy needs this window.
      if (allowAndroidRead) {
        try {
          await androidCopy.setLastModified(DateTime.now());
        } on FileSystemException {
          // The plugin may already have cleared its cache.
        }
        _scheduleShareDeletion(androidCopy, _androidReadWindow);
      } else {
        await _deleteShareFile(androidCopy);
      }
    }
    _activeShares.remove(name);
  }
}

/// Recovers files left if the process ended while the share sheet was open.
Future<void> removeExpiredPageTryShares({
  Future<Directory> Function() cacheDirectory = getTemporaryDirectory,
  bool? android,
  DateTime Function() now = DateTime.now,
}) async {
  try {
    final Directory cache = await cacheDirectory();
    for (final Directory folder in <Directory>[
      cache,
      if (android ?? Platform.isAndroid) Directory('${cache.path}/share_plus'),
    ]) {
      if (await FileSystemEntity.type(folder.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        continue;
      }
      await for (final FileSystemEntity entry in folder.list(
        followLinks: false,
      )) {
        if (entry is! File) continue;
        final String name = entry.uri.pathSegments.last;
        if (!_shareName.hasMatch(name) || _activeShares.contains(name)) {
          continue;
        }
        final DateTime modified;
        try {
          modified = await entry.lastModified();
        } on FileSystemException {
          // share_plus can clear its cache while it starts another share.
          continue;
        }
        final DateTime expiry = modified.add(_androidReadWindow);
        final Duration remaining = expiry.difference(now());
        if (remaining <= Duration.zero) {
          await _deleteShareFile(entry);
        } else {
          _scheduleShareDeletion(entry, remaining);
        }
      }
    }
  } catch (_) {
    // Cache cleanup can be retried the next time the page opens.
  }
}

void _scheduleShareDeletion(File file, Duration delay) {
  _shareTimers.putIfAbsent(
    file.path,
    () => Timer(delay, () {
      _shareTimers.remove(file.path);
      unawaited(_deleteShareFile(file));
    }),
  );
}

Future<void> _deleteShareFile(File file) async {
  try {
    await file.delete();
  } on FileSystemException {
    // The plugin may have already cleared its cache.
  }
}
