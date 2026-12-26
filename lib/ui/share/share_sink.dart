import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'share_cache_cleaner.dart';

/// One PNG image to hand to the system share sheet.
final class ShareImage {
  const ShareImage({required this.bytes, required this.name});

  /// The encoded PNG.
  final Uint8List bytes;

  /// File name the receiving app sees ("ink-lab-palette.png").
  final String name;
}

/// Where a rendered image goes: the system share sheet in the app, a fake in
/// tests. Nothing leaves the phone unless the user picks an app in that sheet.
abstract interface class ShareSink {
  /// Opens the share sheet with [images]; completes when it closes. [origin]
  /// is the rect of the pressed button, see [systemShareOrigin].
  Future<void> shareImages(
    List<ShareImage> images, {
    String? subject,
    Rect? origin,
  });

  /// Opens the share sheet with [text] as plain text, to paste into a chat or
  /// a note; completes when it closes.
  Future<void> shareText(String text, {String? subject});

  /// Opens the share sheet with [text] as a text file called [name] of media
  /// type [mimeType]; completes when it closes.
  Future<void> shareTextFile(
    String text, {
    required String name,
    String? subject,
    String mimeType = 'text/plain',
  });

  /// Opens the share sheet with a file called [name] of media type [mimeType];
  /// completes when it closes. [origin] as in [shareImages].
  Future<void> shareFile(
    Uint8List bytes, {
    required String name,
    required String mimeType,
    String? subject,
    Rect? origin,
  });
}

/// The system share sheet, through `share_plus`. The images are handed over as
/// in-memory data (`XFile.fromData`); the plugin stages them in the app's
/// cache folder only for the receiving app to read.
final class SystemShareSink implements ShareSink {
  const SystemShareSink();

  Future<void> _clean() async {
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        await ShareCacheCleaner(
          await getTemporaryDirectory(),
          DateTime.now,
        ).clean();
      }
    } catch (_) {
      /* Sharing must still work if cleanup fails. */
    }
  }

  @override
  Future<void> shareImages(
    List<ShareImage> images, {
    String? subject,
    Rect? origin,
  }) async {
    if (images.isEmpty) return;
    await _clean();
    await SharePlus.instance.share(
      ShareParams(
        files: <XFile>[
          for (final ShareImage image in images)
            XFile.fromData(
              image.bytes,
              mimeType: 'image/png',
              name: image.name,
            ),
        ],
        fileNameOverrides: <String>[
          for (final ShareImage image in images) image.name,
        ],
        subject: subject,
        sharePositionOrigin: systemShareOrigin(origin),
      ),
    );
  }

  @override
  Future<void> shareText(String text, {String? subject}) async {
    await _clean();
    await SharePlus.instance.share(
      ShareParams(
        text: text,
        subject: subject,
        sharePositionOrigin: systemShareOrigin(),
      ),
    );
  }

  @override
  Future<void> shareTextFile(
    String text, {
    required String name,
    String? subject,
    String mimeType = 'text/plain',
  }) => shareFile(
    Uint8List.fromList(utf8.encode(text)),
    name: name,
    mimeType: mimeType,
    subject: subject,
  );

  @override
  Future<void> shareFile(
    Uint8List bytes, {
    required String name,
    required String mimeType,
    String? subject,
    Rect? origin,
  }) async {
    await _clean();
    await SharePlus.instance.share(
      ShareParams(
        files: <XFile>[XFile.fromData(bytes, mimeType: mimeType, name: name)],
        fileNameOverrides: <String>[name],
        subject: subject,
        sharePositionOrigin: systemShareOrigin(origin),
      ),
    );
  }
}

/// Where the system share sheet points from. On iPad and Mac the sheet is a
/// popover and needs a non-empty rect or it closes at once; phones ignore it.
/// The popover points at the part of [button] that is inside the window; the
/// bottom centre stands in when there is none.
Rect systemShareOrigin([Rect? button]) {
  final PlatformDispatcher dispatcher = PlatformDispatcher.instance;
  final FlutterView? view =
      dispatcher.implicitView ?? dispatcher.views.firstOrNull;
  if (view == null) return const Rect.fromLTWH(0, 0, 1, 1);
  final Size size = view.physicalSize / view.devicePixelRatio;
  final Rect? visible = button?.intersect(Offset.zero & size);
  if (visible != null && !visible.isEmpty) return visible;
  return Rect.fromLTWH(size.width / 2, size.height - 1, 1, 1);
}
