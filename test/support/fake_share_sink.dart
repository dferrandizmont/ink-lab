import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:ink_lab/ui/share/share_sink.dart';

/// A [ShareSink] that records what would have gone to the share sheet.
class FakeShareSink implements ShareSink {
  FakeShareSink({this.fail = false});

  /// Throws instead of sharing, to test the error notice.
  final bool fail;

  /// One entry per call: the images handed to the sheet.
  final List<List<ShareImage>> shared = <List<ShareImage>>[];
  final List<String?> subjects = <String?>[];

  /// The button rect of each [shareImages] and [shareFile] call.
  final List<Rect?> origins = <Rect?>[];

  @override
  Future<void> shareImages(
    List<ShareImage> images, {
    String? subject,
    Rect? origin,
  }) async {
    if (fail) throw StateError('no share sheet');
    origins.add(origin);
    shared.add(images);
    subjects.add(subject);
  }

  /// One entry per [shareText] call: the text handed to the sheet.
  final List<String> sharedPlainTexts = <String>[];

  @override
  Future<void> shareText(String text, {String? subject}) async {
    if (fail) throw StateError('no share sheet');
    sharedPlainTexts.add(text);
    subjects.add(subject);
  }

  /// One entry per [shareTextFile] call: the file name and its text.
  final List<({String name, String text})> sharedTexts =
      <({String name, String text})>[];

  /// The media type of each [shareTextFile] call, in the same order.
  final List<String> sharedMimeTypes = <String>[];

  @override
  Future<void> shareTextFile(
    String text, {
    required String name,
    String? subject,
    String mimeType = 'text/plain',
  }) async {
    if (fail) throw StateError('no share sheet');
    sharedTexts.add((name: name, text: text));
    sharedMimeTypes.add(mimeType);
    subjects.add(subject);
  }

  /// One entry per [shareFile] call.
  final List<({String name, String mimeType, Uint8List bytes})> sharedFiles =
      <({String name, String mimeType, Uint8List bytes})>[];

  @override
  Future<void> shareFile(
    Uint8List bytes, {
    required String name,
    required String mimeType,
    String? subject,
    Rect? origin,
  }) async {
    if (fail) throw StateError('no share sheet');
    origins.add(origin);
    sharedFiles.add((name: name, mimeType: mimeType, bytes: bytes));
    subjects.add(subject);
  }
}

/// The page sizes of a PDF in whole millimetres.
List<({int width, int height})> pdfPages(Uint8List bytes) =>
    <({int width, int height})>[
      for (final RegExpMatch m in RegExp(
        r'/MediaBox \[0 0 ([\d.]+) ([\d.]+)\]',
      ).allMatches(latin1.decode(bytes)))
        (
          width: (double.parse(m[1]!) * 25.4 / 72).round(),
          height: (double.parse(m[2]!) * 25.4 / 72).round(),
        ),
    ];

/// Width and height of a PNG, read from its IHDR chunk; `null` if [bytes] is
/// not a PNG.
({int width, int height})? pngSize(Uint8List bytes) {
  const List<int> signature = <int>[137, 80, 78, 71, 13, 10, 26, 10];
  if (bytes.length < 24) return null;
  for (int i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) return null;
  }
  final ByteData data = ByteData.sublistView(bytes);
  return (width: data.getUint32(16), height: data.getUint32(20));
}
