import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

import '../custom_marker_codes.dart';
import '../model/custom_marker.dart';
import 'base45.dart';
import 'shared_set.dart';

part 'raw_deflate.dart';
part 'set_qr_body.dart';
part 'set_qr_session.dart';

/// QR version 30-M's per-part byte budget after the header.
const int setQrPartBytes = 1308;

/// The maximum number of cards in one export.
const int setQrMaxParts = 8;

/// The hard output limit for raw DEFLATE inflation.
const int setQrMaxInflatedBytes = 128 * 1024;

const int _maxChunkLength = 1965;
const int _maxHeaderLength = 29;
const String _shareAlphabet = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';
final RegExp _headerPattern = RegExp(r'^ILS([1-9][0-9]*)/');
final RegExp _shareIdPattern = RegExp(r'^[0-9A-Z]{6}$');
final RegExp _crcPattern = RegExp(r'^[0-9A-F]{8}$');
final RegExp _lengthPattern = RegExp(r'^[1-9][0-9]{0,3}$');

/// The fields that identify a group of QR parts.
typedef SetQrGroupKey = ({String shareId, int count, int crc32});

/// One validated ILS1 part, independent of any QR image.
final class SetQrPart {
  SetQrPart._(this.group, this.number, this._bytes);

  final SetQrGroupKey group;

  /// Its 1-based position in [group].
  final int number;

  final Uint8List _bytes;
  bool _sameChunk(SetQrPart other) {
    if (_bytes.length != other._bytes.length) return false;
    for (int i = 0; i < _bytes.length; i++) {
      if (_bytes[i] != other._bytes[i]) return false;
    }
    return true;
  }

  /// The canonical wire text for this part.
  String get text {
    final String crc = group.crc32
        .toRadixString(16)
        .padLeft(8, '0')
        .toUpperCase();
    final String chunk = encodeBase45(_bytes);
    return 'ILS1/$number${group.count}/${group.shareId}/$crc/${chunk.length}/$chunk';
  }
}

/// One export's compressed size and cards. An over-capacity variant reports
/// its size and required card count with an empty [parts] list.
final class SetQrExport {
  const SetQrExport._(this.compressedBytes, this.cardCount, this.parts);

  final int compressedBytes;
  final int cardCount;
  final List<String> parts;

  bool get fits => cardCount <= setQrMaxParts;
}

/// Compresses and balances a named or nameless variant. Supply [shareId] for
/// a reproducible export. Otherwise a fresh ID is generated for each call.
SetQrExport encodeSetQr(
  SharedSet set, {
  bool includeNames = true,
  String? shareId,
}) {
  final Uint8List body = encodeSetQrBody(set, includeNames: includeNames);
  final Uint8List bytes = Uint8List.fromList(
    ZLibCodec(raw: true, level: 9).encode(body),
  );
  final int count = _ceilDivide(bytes.length, setQrPartBytes);
  if (count > setQrMaxParts) {
    return SetQrExport._(bytes.length, count, const <String>[]);
  }
  final String id = shareId ?? _newShareId();
  if (id.length != 6 || !_shareIdPattern.hasMatch(id)) {
    throw ArgumentError.value(
      id,
      'shareId',
      'Expected six upper-case letters or digits',
    );
  }
  final SetQrGroupKey group = (
    shareId: id,
    count: count,
    crc32: getCrc32(bytes),
  );
  final int partSize = _ceilDivide(bytes.length, count);
  final List<String> parts = <String>[];
  for (int i = 0; i < count; i++) {
    final Uint8List part = Uint8List.sublistView(
      bytes,
      i * partSize,
      math.min((i + 1) * partSize, bytes.length),
    );
    parts.add(SetQrPart._(group, i + 1, part).text);
  }
  return SetQrExport._(bytes.length, count, List<String>.unmodifiable(parts));
}

String _newShareId() {
  final math.Random random = math.Random.secure();
  return String.fromCharCodes(<int>[
    for (int i = 0; i < 6; i++)
      _shareAlphabet.codeUnitAt(random.nextInt(_shareAlphabet.length)),
  ]);
}

int _ceilDivide(int value, int divisor) => (value + divisor - 1) ~/ divisor;

/// Reads a QR part without trimming its Base45 field or splitting on its
/// slashes.
SetQrPart decodeSetQrPart(String text) {
  final RegExpMatch? header = _headerPattern.firstMatch(text);
  if (header == null) {
    throw const SetSharingException('header', 'Not an Ink Lab code');
  }
  final int version = int.tryParse(header.group(1)!, radix: 10) ?? 0x7fffffff;
  if (version > 1) throw SetSharingException.newer('header', version);
  if (text.length > _maxHeaderLength + _maxChunkLength) {
    throw const SetSharingException('header', 'Invalid Ink Lab code');
  }

  final List<String> fields = <String>[];
  int start = header.end;
  for (int i = 0; i < 4; i++) {
    final int slash = text.indexOf('/', start);
    if (slash < 0) {
      throw const SetSharingException('header', 'Incomplete header');
    }
    fields.add(text.substring(start, slash));
    start = slash + 1;
  }
  final String positions = fields[0];
  if (positions.length != 2) {
    throw const SetSharingException('part', 'Invalid part index');
  }
  final int number = positions.codeUnitAt(0) - 48;
  final int count = positions.codeUnitAt(1) - 48;
  if (number < 1 || number > count || count > setQrMaxParts) {
    throw const SetSharingException('part', 'Part index out of range');
  }
  final String id = fields[1];
  if (id.length != 6 || !_shareIdPattern.hasMatch(id)) {
    throw const SetSharingException('shareId', 'Invalid share ID');
  }
  final String crc = fields[2];
  if (crc.length != 8 || !_crcPattern.hasMatch(crc)) {
    throw const SetSharingException('crc32', 'Invalid CRC-32');
  }
  final String lengthText = fields[3];
  final String chunk = text.substring(start);
  if (!_lengthPattern.hasMatch(lengthText) ||
      int.parse(lengthText) != chunk.length ||
      chunk.length > _maxChunkLength) {
    throw const SetSharingException('length', 'Invalid Base45 length');
  }
  final Uint8List bytes;
  try {
    bytes = decodeBase45(chunk);
  } on FormatException catch (error) {
    throw SetSharingException('chunk', error.message);
  }
  return SetQrPart._(
    (shareId: id, count: count, crc32: int.parse(crc, radix: 16)),
    number,
    bytes,
  );
}

/// Reassembles one complete group in any order, with identical replays allowed.
SharedSet decodeSetQr(Iterable<String> texts) {
  final Map<int, SetQrPart> parts = <int, SetQrPart>{};
  SetQrGroupKey? key;
  for (final String text in texts) {
    final SetQrPart part = decodeSetQrPart(text);
    key ??= part.group;
    if (key != part.group) {
      throw const SetSharingException('group', 'Mixed QR groups');
    }
    final SetQrPart? previous = parts[part.number];
    if (previous != null && !previous._sameChunk(part)) {
      throw const SetSharingException('part', 'Conflicting QR parts');
    }
    parts[part.number] = part;
  }
  if (key == null || parts.length != key.count) {
    throw const SetSharingException('group', 'Missing QR parts');
  }
  return _assemble(key, parts);
}

SharedSet _assemble(SetQrGroupKey key, Map<int, SetQrPart> parts) {
  final int length = parts.values.fold(
    0,
    (total, part) => total + part._bytes.length,
  );
  if (_ceilDivide(length, setQrPartBytes) != key.count) {
    throw const SetSharingException('part', 'Incorrect number of QR parts');
  }
  final int partSize = _ceilDivide(length, key.count);
  final BytesBuilder compressed = BytesBuilder(copy: false);
  for (int i = 1; i <= key.count; i++) {
    final Uint8List bytes = parts[i]!._bytes;
    if (bytes.length != math.min(partSize, length - (i - 1) * partSize)) {
      throw const SetSharingException('part', 'Unbalanced QR parts');
    }
    compressed.add(bytes);
  }
  final Uint8List bytes = compressed.takeBytes();
  if (getCrc32(bytes) != key.crc32) {
    throw const SetSharingException('crc32', 'QR checksum mismatch');
  }
  return decodeSetQrBody(_inflateSetQr(bytes));
}

Uint8List _inflateSetQr(Uint8List compressed) {
  final _InflateOutput output = _InflateOutput();
  try {
    ZLibDecoder(raw: true).startChunkedConversion(output)
      ..add(compressed)
      ..close();
  } on SetSharingException {
    rethrow;
  } on FormatException {
    throw const SetSharingException('deflate', 'Invalid raw DEFLATE stream');
  }
  _checkDeflateBoundary(compressed);
  return output.bytes.takeBytes();
}

final class _InflateOutput implements Sink<List<int>> {
  final BytesBuilder bytes = BytesBuilder();

  @override
  void add(List<int> data) {
    if (bytes.length + data.length > setQrMaxInflatedBytes) {
      throw const SetSharingException(
        'deflate',
        'Inflated data exceeds the size limit',
      );
    }
    bytes.add(data);
  }

  @override
  void close() {}
}
