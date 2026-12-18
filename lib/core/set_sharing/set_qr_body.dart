part of 'set_qr_payload.dart';

const int _bodyVersion = 1;
const int _maxNameBytes = customNameMaxLength * 4;
const int _hasColour = 1;
const int _isBlender = 2;
const int _hasName = 4;
const int _allowedFlags = _hasColour | _isBlender | _hasName;

/// Encodes the uncompressed version 1 body of a shared QR payload.
Uint8List encodeSetQrBody(SharedSet set, {bool includeNames = true}) {
  final BytesBuilder body = BytesBuilder(copy: false)..addByte(_bodyVersion);
  _writeName(body, set.name);
  _writeLeb128(body, set.markers.length);
  for (final SharedMarker marker in set.markers) {
    body.addByte(
      (marker.hex != null ? _hasColour : 0) |
          (marker.blender ? _isBlender : 0) |
          (includeNames && marker.name.isNotEmpty ? _hasName : 0),
    );
  }
  String previous = '';
  for (final SharedMarker marker in set.markers) {
    final String code = marker.code;
    int prefix = 0;
    while (prefix < previous.length &&
        prefix < code.length &&
        previous.codeUnitAt(prefix) == code.codeUnitAt(prefix)) {
      prefix++;
    }
    final String suffix = code.substring(prefix);
    body
      ..addByte((prefix << 4) | suffix.length)
      ..add(suffix.codeUnits);
    previous = code;
  }
  for (final SharedMarker marker in set.markers) {
    if (marker.hex case final String hex) {
      final int colour = int.parse(hex, radix: 16);
      body
        ..addByte(colour >> 16)
        ..addByte((colour >> 8) & 255)
        ..addByte(colour & 255);
    }
  }
  if (includeNames) {
    for (final SharedMarker marker in set.markers) {
      if (marker.name.isNotEmpty) _writeName(body, marker.name);
    }
  }
  return body.takeBytes();
}

/// Decodes a version 1 body and validates every field and the final offset.
SharedSet decodeSetQrBody(Uint8List bytes) {
  if (bytes.length > setQrMaxInflatedBytes) {
    throw const SetSharingException('body', 'Body exceeds the size limit');
  }
  final _BodyReader reader = _BodyReader(bytes);
  final int version = reader.byte('version');
  if (version != _bodyVersion) {
    throw SetSharingException.newer('version', version);
  }
  final String name = reader.name('name');
  final int count = reader.leb128('markers');
  if (count < 1 || count > customMaxMarkersPerSet) {
    throw const SetSharingException('markers', 'Marker count out of range');
  }
  final Uint8List flags = reader.take(count, 'flags');
  for (final (int i, int flag) in flags.indexed) {
    if ((flag & ~_allowedFlags) != 0 ||
        ((flag & _isBlender) != 0 && (flag & _hasColour) == 0)) {
      throw SetSharingException('markers[$i].flags', 'Invalid flags');
    }
  }
  final List<String> codes = <String>[];
  String previous = '';
  for (int i = 0; i < count; i++) {
    final String field = 'markers[$i].code';
    final int lengths = reader.byte(field);
    final int prefix = lengths >> 4;
    final int suffix = lengths & 15;
    if (prefix > previous.length ||
        prefix + suffix < 1 ||
        prefix + suffix > customCodeMaxLength) {
      throw SetSharingException(field, 'Invalid front-coded length');
    }
    final String code =
        previous.substring(0, prefix) +
        String.fromCharCodes(reader.take(suffix, field));
    codes.add(code);
    previous = code;
  }
  final List<String?> colours = <String?>[
    for (final (int i, int flag) in flags.indexed)
      (flag & _hasColour) == 0 ? null : reader.colour('markers[$i].hex'),
  ];
  final List<SharedMarker> markers = <SharedMarker>[
    for (final (int i, int flag) in flags.indexed)
      SharedMarker(
        code: codes[i],
        name: (flag & _hasName) == 0 ? '' : reader.name('markers[$i].name'),
        hex: colours[i],
        blender: (flag & _isBlender) != 0,
      ),
  ];
  if (!reader.atEnd) throw const SetSharingException('body', 'Trailing bytes');
  return SharedSet(name: name, markers: markers);
}

void _writeName(BytesBuilder body, String name) {
  final Uint8List bytes = utf8.encode(name);
  _writeLeb128(body, bytes.length);
  body.add(bytes);
}

void _writeLeb128(BytesBuilder body, int value) {
  while (value >= 128) {
    body.addByte((value & 127) | 128);
    value >>= 7;
  }
  body.addByte(value);
}

final class _BodyReader {
  _BodyReader(this.bytes);

  final Uint8List bytes;
  int _offset = 0;

  bool get atEnd => _offset == bytes.length;

  int byte(String field) {
    if (atEnd) throw SetSharingException(field, 'Truncated body');
    return bytes[_offset++];
  }

  Uint8List take(int length, String field) {
    final int end = _offset + length;
    if (end > bytes.length) throw SetSharingException(field, 'Truncated body');
    final Uint8List result = Uint8List.sublistView(bytes, _offset, end);
    _offset = end;
    return result;
  }

  int leb128(String field) {
    int value = 0;
    for (int shift = 0; shift < 21; shift += 7) {
      final int next = byte(field);
      value |= (next & 127) << shift;
      if ((next & 128) != 0) continue;
      if (shift != 0 && next == 0) {
        throw SetSharingException(field, 'Overlong LEB128');
      }
      return value;
    }
    throw SetSharingException(field, 'LEB128 exceeds three bytes');
  }

  String name(String field) {
    final int length = leb128(field);
    if (length < 1 || length > _maxNameBytes) {
      throw SetSharingException(field, 'Name byte length out of range');
    }
    final Uint8List encoded = take(length, field);
    try {
      // The UTF-8 codec strips an initial BOM. Here it is part of the name.
      final bool bom =
          encoded.length >= 3 &&
          encoded[0] == 0xef &&
          encoded[1] == 0xbb &&
          encoded[2] == 0xbf;
      return '${bom ? '\uFEFF' : ''}${utf8.decode(encoded)}';
    } on FormatException {
      throw SetSharingException(field, 'Invalid UTF-8');
    }
  }

  String colour(String field) {
    final int rgb = (byte(field) << 16) | (byte(field) << 8) | byte(field);
    return rgb.toRadixString(16).padLeft(6, '0');
  }
}
