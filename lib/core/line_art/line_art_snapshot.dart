part of 'line_art_engine.dart';

/// A portable draft containing only cleaned ink and paint state.
///
/// Both versions use a big-endian header with the magic, version, three section
/// lengths and a CRC-32 of the sections. The sections are UTF-8 JSON metadata
/// (including paint state), zlib grayscale, and a zlib bit-packed mask. Mask
/// bits run in row-major order, least significant bit first. Version 2 groups
/// multiple zone changes in one history step.
final class LineArtSnapshot {
  LineArtSnapshot._(
    this.width,
    this.height,
    this.params,
    this.k,
    this._zoneCount,
    this.paintState,
    this.compressedGray,
    this.compressedMask,
    this._generated,
  );

  static const _magic = 0x494c4153; // ILAS
  static const _singleZoneVersion = 1;
  static const _groupedVersion = 2;
  static const _headerSize = 24;
  static const _maxMetadataBytes = 1024 * 1024;
  // A triple needs at most 30 bytes (label, two ARGB values and separators).
  static const _maxGroupedMetadataBytes =
      _maxMetadataBytes +
      PaintState.maxHistory * PaintState.maxZonesPerStep * 30;
  static final _codec = ZLibCodec();

  final int width;
  final int height;
  final LineArtParams params;
  final int k;
  final int _zoneCount;
  int get zoneCount => _zoneCount;
  final bool _generated;

  /// The painted colors, undo and redo history and revision from [PaintState.toJson].
  final Map<String, Object?> paintState;

  /// The zlib-compressed row-major grayscale ink.
  final Uint8List compressedGray;

  /// The zlib-compressed binary ink mask, packed at one bit per pixel.
  final Uint8List compressedMask;

  /// Encodes the draft for storage. Imported images are validated and
  /// recompressed so the encoder controls all bytes in the output.
  Uint8List toBytes() {
    if (_generated) return _encodeForRestore();
    final (gray, ink, _) = _decodeVerified();
    return _write(_metadata, _codec.encode(gray), _compressMask(ink));
  }

  /// Validates the header, section lengths, CRC and metadata of a draft.
  /// Image validation is deferred until restore or [toBytes].
  static LineArtSnapshot fromBytes(Uint8List bytes) =>
      _read(bytes, copyImages: true);

  /// Checks the envelope and checksum without parsing metadata or images.
  static void verifyChecksum(Uint8List bytes) {
    _readHeader(bytes);
    _checkCrc(bytes);
  }

  Map<String, Object?> get _metadata =>
      _makeMetadata(width, height, params, k, _zoneCount, paintState);

  Uint8List _encodeForRestore() =>
      _write(_metadata, compressedGray, compressedMask);

  static Uint8List _encode(
    Uint8List gray,
    Uint8List ink,
    ZoneMap zones,
    LineArtParams params,
    int k,
    PaintState paint,
  ) => _write(
    _makeMetadata(
      zones.width,
      zones.height,
      params,
      k,
      zones.zoneCount,
      paint.toJson(),
    ),
    _codec.encode(gray),
    _compressMask(ink),
  );

  static List<int> _compressMask(Uint8List ink) {
    final packed = Uint8List((ink.length + 7) ~/ 8);
    for (var i = 0; i < ink.length; i++) {
      packed[i >> 3] |= ink[i] << (i & 7);
    }
    return _codec.encode(packed);
  }

  static Map<String, Object?> _makeMetadata(
    int width,
    int height,
    LineArtParams params,
    int k,
    int zones,
    Map<String, Object?> paint,
  ) => {
    'width': width,
    'height': height,
    'k': k,
    'zones': zones,
    'params': {
      'paperRadius': params.paperRadius,
      'bradleyWindow': params.bradleyWindow,
      'bradleyT': params.bradleyT,
      'minSpeck': params.minSpeck,
      'darkSpeckLuma': params.darkSpeckLuma,
      'solidInkPercent': params.solidInkPercent,
      'k': params.k,
    },
    'paint': paint,
  };

  static Uint8List _write(
    Map<String, Object?> fields,
    List<int> compressedGray,
    List<int> compressedMask,
  ) {
    final grouped = _hasGroupedHistory(
      fields['paint']! as Map<String, Object?>,
    );
    final metadata = utf8.encode(jsonEncode(fields));
    if (metadata.length >
        (grouped ? _maxGroupedMetadataBytes : _maxMetadataBytes)) {
      throw const FormatException('Oversized snapshot metadata.');
    }
    final grayOffset = _headerSize + metadata.length;
    final maskOffset = grayOffset + compressedGray.length;
    final bytes = Uint8List(maskOffset + compressedMask.length)
      ..setRange(_headerSize, grayOffset, metadata)
      ..setRange(grayOffset, maskOffset, compressedGray)
      ..setRange(
        maskOffset,
        maskOffset + compressedMask.length,
        compressedMask,
      );
    ByteData.sublistView(bytes)
      ..setUint32(0, _magic)
      ..setUint32(4, grouped ? _groupedVersion : _singleZoneVersion)
      ..setUint32(8, metadata.length)
      ..setUint32(12, compressedGray.length)
      ..setUint32(16, compressedMask.length)
      ..setUint32(20, _snapshotCrc(bytes, _headerSize));
    return bytes;
  }

  static (int, int, int) _readHeader(Uint8List bytes) {
    if (bytes.length < _headerSize) {
      throw const FormatException('Truncated line-art snapshot.');
    }
    final header = ByteData.sublistView(bytes);
    final version = header.getUint32(4);
    if (header.getUint32(0) != _magic ||
        (version != _singleZoneVersion && version != _groupedVersion)) {
      throw const FormatException('Unknown line-art snapshot format.');
    }
    final metadataLength = header.getUint32(8);
    if (metadataLength >
        (version == _groupedVersion
            ? _maxGroupedMetadataBytes
            : _maxMetadataBytes)) {
      throw const FormatException('Oversized snapshot metadata.');
    }
    final grayOffset = _headerSize + metadataLength;
    final maskOffset = grayOffset + header.getUint32(12);
    if (grayOffset == _headerSize ||
        maskOffset == grayOffset ||
        maskOffset >= bytes.length ||
        maskOffset + header.getUint32(16) != bytes.length) {
      throw const FormatException('Corrupt line-art snapshot.');
    }
    return (grayOffset, maskOffset, version);
  }

  static void _checkCrc(Uint8List bytes) {
    if (ByteData.sublistView(bytes).getUint32(20) !=
        _snapshotCrc(bytes, _headerSize)) {
      throw const FormatException('Corrupt line-art snapshot.');
    }
  }

  static LineArtSnapshot _read(
    Uint8List bytes, {
    bool copyImages = false,
    bool generated = false,
  }) {
    final (grayOffset, maskOffset, version) = _readHeader(bytes);
    _checkCrc(bytes);
    final text = utf8.decode(
      Uint8List.sublistView(bytes, _headerSize, grayOffset),
    );
    final metadata = jsonDecode(text);
    if (metadata is Map) _rejectDuplicateKeys(text);
    if (metadata
        case final Map<String, Object?> fields &&
            {
              'width': final int width,
              'height': final int height,
              'k': final int k,
              'zones': final int zones,
              'params': final Map<String, Object?> rawParams,
              'paint': final Map<String, Object?> paint,
            }
        when fields.length == 6 &&
            _validDimensions(width, height) &&
            _validK(k) &&
            _inRange(zones, 0, width * height)) {
      final params = _readParams(rawParams);
      final paintState = _readPaint(paint, zones);
      if (version == _singleZoneVersion && _hasGroupedHistory(paintState)) {
        throw const FormatException(
          'Grouped paint history requires version 2.',
        );
      }
      return LineArtSnapshot._(
        width,
        height,
        params,
        k,
        zones,
        paintState,
        _imageSection(bytes, grayOffset, maskOffset, copyImages),
        _imageSection(bytes, maskOffset, bytes.length, copyImages),
        generated,
      );
    }
    throw const FormatException('Invalid line-art snapshot metadata.');
  }

  /// Rejects any JSON object that repeats a key. [jsonDecode] keeps only the
  /// last member, which would hide fields from the schema checks. The text is
  /// already known to be well-formed JSON with an object at the root.
  static void _rejectDuplicateKeys(String text) {
    final scopes = <Set<String>?>[];
    for (var i = 0; i < text.length; i++) {
      switch (text.codeUnitAt(i)) {
        case 0x7b: // {
          scopes.add(<String>{});
        case 0x5b: // [
          scopes.add(null);
        case 0x7d || 0x5d: // } ]
          scopes.removeLast();
        case 0x22: // "
          final start = i;
          for (i++; text.codeUnitAt(i) != 0x22; i++) {
            if (text.codeUnitAt(i) == 0x5c) i++;
          }
          var next = i + 1;
          while (next < text.length && _isJsonSpace(text.codeUnitAt(next))) {
            next++;
          }
          if (next < text.length &&
              text.codeUnitAt(next) == 0x3a &&
              scopes.isNotEmpty &&
              !scopes.last!.add(jsonDecode(text.substring(start, i + 1)))) {
            throw const FormatException('Duplicate snapshot metadata key.');
          }
      }
    }
  }

  static bool _isJsonSpace(int unit) =>
      unit == 0x20 || unit == 0x09 || unit == 0x0a || unit == 0x0d;

  static Uint8List _imageSection(
    Uint8List bytes,
    int start,
    int end,
    bool copy,
  ) {
    final view = Uint8List.sublistView(bytes, start, end);
    return (copy ? Uint8List.fromList(view) : view).asUnmodifiableView();
  }

  static LineArtParams _readParams(Map<String, Object?> raw) {
    if (raw
        case {
          'paperRadius': final int? paperRadius,
          'bradleyWindow': final int? bradleyWindow,
          'bradleyT': final num bradleyT,
          'minSpeck': final int? minSpeck,
          'darkSpeckLuma': final int darkSpeckLuma,
          'solidInkPercent': final int solidInkPercent,
          'k': final int k,
        }
        when raw.length == 7) {
      final params = LineArtParams(
        paperRadius: paperRadius,
        bradleyWindow: bradleyWindow,
        bradleyT: bradleyT.toDouble(),
        minSpeck: minSpeck,
        darkSpeckLuma: darkSpeckLuma,
        solidInkPercent: solidInkPercent,
        k: k,
      );
      if (_validParams(params)) return params;
    }
    throw const FormatException('Invalid line-art snapshot parameters.');
  }

  static Map<String, Object?> _readPaint(Map<String, Object?> json, int zones) {
    final paint = PaintState.fromJson(json).toJson();
    final colors = paint['colors']! as Map<String, int>;
    final undo = paint['undo']! as List<List<int?>>;
    final redo = paint['redo']! as List<List<int?>>;
    bool outside(List<int?> step) {
      for (var i = 0; i < step.length; i += 3) {
        if (step[i]! > zones) return true;
      }
      return false;
    }

    if (colors.keys.any((zone) => int.parse(zone) > zones) ||
        undo.any(outside) ||
        redo.any(outside)) {
      throw const FormatException('Paint refers to a zone outside the page.');
    }
    return Map.unmodifiable({
      'colors': Map<String, int>.unmodifiable(colors),
      'undo': List<List<int?>>.unmodifiable([
        for (final step in undo) List<int?>.unmodifiable(step),
      ]),
      'redo': List<List<int?>>.unmodifiable([
        for (final step in redo) List<int?>.unmodifiable(step),
      ]),
      'revision': paint['revision'],
    });
  }

  static bool _hasGroupedHistory(Map<String, Object?> paint) =>
      (paint['undo']! as List<List<int?>>).any((step) => step.length > 3) ||
      (paint['redo']! as List<List<int?>>).any((step) => step.length > 3);

  /// Decodes both images and checks them against the declared zone count by
  /// rebuilding the zones, so every consumer sees the same verified data.
  (Uint8List, Uint8List, ZoneMap) _decodeVerified() {
    final (gray, ink) = _decodeImages();
    final zones = buildZones(ink, width, height, k: k);
    if (zones.zoneCount != _zoneCount) {
      throw const FormatException(
        'Snapshot zone count does not match the mask.',
      );
    }
    return (gray, ink, zones);
  }

  (Uint8List, Uint8List) _decodeImages() {
    final count = width * height;
    final gray = _inflate(compressedGray, count, 'grayscale');
    final packed = _inflate(compressedMask, (count + 7) ~/ 8, 'mask');
    if (count % 8 != 0 && packed.last >> (count % 8) != 0) {
      throw const FormatException('Invalid snapshot mask padding.');
    }
    final ink = Uint8List(count);
    for (var i = 0; i < count; i++) {
      final bit = packed[i >> 3] >> (i & 7) & 1;
      if (bit == 0 && gray[i] != 255) {
        throw const FormatException('Snapshot mask does not match grayscale.');
      }
      ink[i] = bit;
    }
    return (gray, ink);
  }

  static Uint8List _inflate(Uint8List compressed, int length, String name) {
    final output = _FixedLengthSink(length, name);
    final input = _codec.decoder.startChunkedConversion(output);
    input.add(compressed);
    input.close();
    return output.bytes;
  }
}

/// Caps decoder output at the dimensions recorded in the draft.
final class _FixedLengthSink implements Sink<List<int>> {
  _FixedLengthSink(int length, this._name) : bytes = Uint8List(length);

  final String _name;
  final Uint8List bytes;
  int _offset = 0;

  @override
  void add(List<int> data) {
    final end = _offset + data.length;
    if (end > bytes.length) {
      throw FormatException('Oversized snapshot $_name image.');
    }
    bytes.setRange(_offset, end, data);
    _offset = end;
  }

  @override
  void close() {
    if (_offset != bytes.length) {
      throw FormatException('Truncated snapshot $_name image.');
    }
  }
}

final _crcTable = Uint32List.fromList([
  for (var byte = 0; byte < 256; byte++) _crcEntry(byte),
]);

int _crcEntry(int crc) {
  for (var bit = 0; bit < 8; bit++) {
    crc = (crc >> 1) ^ (crc.isOdd ? 0xedb88320 : 0);
  }
  return crc;
}

int _snapshotCrc(Uint8List bytes, int start) {
  var crc = 0xffffffff;
  for (var i = start; i < bytes.length; i++) {
    crc = (crc >> 8) ^ _crcTable[(crc ^ bytes[i]) & 255];
  }
  return crc ^ 0xffffffff;
}
