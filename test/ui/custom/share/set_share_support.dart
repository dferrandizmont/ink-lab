import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'package:ink_lab/core/set_sharing/qr_image.dart';
import 'package:ink_lab/ui/pages/custom/share/set_file_io.dart';
import 'package:ink_lab/ui/pages/custom/share/set_qr_tools.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/share/set_card_renderer.dart';

/// A picker that hands over what a test puts in [next] (once), counting how
/// often it was asked, whether the bytes were read and whether the copy was
/// let go.
class FakeSetFileIo implements SetFileIo {
  FakeSetFileIo([this.next]);

  SetFilePick? next;
  int picks = 0;
  int reads = 0;
  int discards = 0;

  void offer(Uint8List bytes, {int? length, String name = 'a.json'}) {
    next = SetFilePick(
      name: name,
      length: length ?? bytes.length,
      read: () async {
        reads++;
        return bytes;
      },
      discard: () async => discards++,
    );
  }

  void offerText(String text) => offer(Uint8List.fromList(utf8.encode(text)));

  @override
  Future<SetFilePick?> pick() async {
    picks++;
    final SetFilePick? pick = next;
    next = null;
    return pick;
  }
}

/// The text of a set file, with what a test changes.
String setFileJson({
  String name = 'Shared box',
  List<Map<String, Object?>>? markers,
  int version = 1,
  Map<String, Object?> extra = const <String, Object?>{},
}) => jsonEncode(<String, Object?>{
  'format': 'ink-lab-set',
  'version': version,
  'name': name,
  'markers':
      markers ??
      <Map<String, Object?>>[
        <String, Object?>{'code': 'N1', 'name': 'New one', 'hex': 'aabbcc'},
        <String, Object?>{'code': 'N2', 'name': 'Two'},
        <String, Object?>{'code': '193', 'name': 'Red', 'hex': 'cc2222'},
      ],
  ...extra,
});

/// A writer that hands back a blank version-1 matrix at once, recording the
/// texts it was given; [fail] makes it throw.
class FakeQrWriter implements QrImageWriter {
  FakeQrWriter({this.fail = false});

  final bool fail;
  final List<String> texts = <String>[];

  @override
  Future<QrMatrix> encode(String text) async {
    if (fail) throw const QrCapacityException(31);
    texts.add(text);
    return QrMatrix(21, Uint8List(21 * 21));
  }
}

/// A 1 × 1 PNG: what the fake card painter draws for every card.
final Uint8List tinyPng = img.encodePng(img.Image(width: 1, height: 1));

/// The cards a fake painter drew: the spec and which card of how many.
final List<({SetCardSpec spec, int card, int total})> paintedCards =
    <({SetCardSpec spec, int card, int total})>[];

Future<Uint8List> fakeCardPainter(
  SetCardSpec spec,
  QrMatrix matrix, {
  required int card,
  required int total,
}) async {
  paintedCards.add((spec: spec, card: card, total: total));
  return tinyPng;
}

/// A reader for test images: an image is one byte, its id; [images] says
/// which QR texts each id holds. An id it does not know is not an image.
class FakeQrReader implements QrImageReader {
  FakeQrReader([Map<int, List<String>>? images])
    : images = images ?? <int, List<String>>{};

  final Map<int, List<String>> images;
  int reads = 0;

  @override
  Future<List<String>> read(Uint8List encodedImage) async {
    reads++;
    final List<String>? texts = images[encodedImage.first];
    if (texts == null) throw const QrImageUnreadable('not a test image');
    return texts;
  }
}

/// A picker of original images that hands over the next pick queued with
/// [offer] (image ids), or a cancel, a refusal or a failure.
class FakeOriginalPicker implements OriginalImagePicker {
  final List<Object> _next = <Object>[];
  final List<PhotoSource> sources = <PhotoSource>[];
  final List<int> limits = <int>[];

  void offer(List<int> ids) => _next.add(ids);
  void cancel() => _next.add(const OriginalsCancelled());
  void deny() => _next.add(const OriginalsDenied(PhotoSource.camera));

  @override
  Future<OriginalsPickResult> pickOriginals(
    PhotoSource source, {
    required OriginalImageReader onImage,
    int limit = 16,
  }) async {
    sources.add(source);
    limits.add(limit);
    if (_next.isEmpty) return const OriginalsCancelled();
    final Object next = _next.removeAt(0);
    if (next is OriginalsPickResult) return next;
    final List<int> ids = next as List<int>;
    for (int i = 0; i < ids.length; i++) {
      final Uint8List bytes = Uint8List.fromList(<int>[ids[i]]);
      // An id of 200 or more stands for a file of that many megabytes.
      await onImage(
        OriginalImage(
          length: ids[i] >= 200 ? ids[i] * 1024 * 1024 : 1,
          read: () async => bytes,
        ),
        i,
        ids.length,
      );
    }
    return OriginalsRead(ids.length);
  }
}

/// The QR tools of a test: fakes all through.
SetQrTools fakeQrTools({
  FakeQrWriter? writer,
  FakeQrReader? reader,
  FakeOriginalPicker? picker,
}) => SetQrTools(
  writer: writer ?? FakeQrWriter(),
  reader: reader ?? FakeQrReader(),
  renderCard: fakeCardPainter,
  picker: picker ?? FakeOriginalPicker(),
);
