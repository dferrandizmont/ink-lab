part of 'set_qr_payload.dart';

// Dart's raw inflater does not expose the end-of-stream status or the number
// of input bytes consumed. Walk the block boundaries after capped inflation
// to check BFINAL and reject trailing bytes, including another stream.
void _checkDeflateBoundary(Uint8List bytes) {
  final _DeflateBits bits = _DeflateBits(bytes);
  bool finalBlock;
  do {
    finalBlock = bits.read(1) != 0;
    switch (bits.read(2)) {
      case 0:
        bits.align();
        final int length = bits.read(16);
        if (bits.read(16) != (length ^ 0xffff)) throw _invalidDeflate;
        bits.skip(length * 8);
      case 1:
        _skipDeflateCodes(bits, _fixedLiterals, _fixedDistances);
      case 2:
        final (_DeflateCodes literals, _DeflateCodes distances) = _dynamicCodes(
          bits,
        );
        _skipDeflateCodes(bits, literals, distances);
      default:
        throw _invalidDeflate;
    }
  } while (!finalBlock);
  bits.align();
  if (bits.offset != bytes.length * 8) throw _invalidDeflate;
}

const SetSharingException _invalidDeflate = SetSharingException(
  'deflate',
  'Invalid, incomplete or trailing DEFLATE data',
);

final class _DeflateBits {
  _DeflateBits(this.bytes);

  final Uint8List bytes;
  int offset = 0;

  void align() => skip((-offset) & 7);

  void skip(int count) {
    if (offset + count > bytes.length * 8) throw _invalidDeflate;
    offset += count;
  }

  int read(int count) {
    final int start = offset;
    skip(count);
    int value = 0;
    for (int i = 0; i < count; i++) {
      final int bit = start + i;
      value |= ((bytes[bit >> 3] >> (bit & 7)) & 1) << i;
    }
    return value;
  }
}

// Canonical Huffman codes. The leading 1 distinguishes codes of different
// lengths that start with zero. Huffman bits are read most significant first.
final class _DeflateCodes {
  _DeflateCodes(List<int> lengths) {
    final List<int> counts = List<int>.filled(16, 0);
    for (final int length in lengths) {
      if (length != 0) counts[length]++;
    }
    final List<int> next = List<int>.filled(16, 0);
    for (int length = 1; length <= 15; length++) {
      next[length] = (next[length - 1] + counts[length - 1]) << 1;
    }
    for (final (int symbol, int length) in lengths.indexed) {
      if (length == 0) continue;
      if (next[length] >= (1 << length)) throw _invalidDeflate;
      _symbols[(1 << length) | next[length]++] = symbol;
    }
  }

  final Map<int, int> _symbols = <int, int>{};

  int read(_DeflateBits bits) {
    int code = 1;
    for (int length = 1; length <= 15; length++) {
      code = (code << 1) | bits.read(1);
      final int? symbol = _symbols[code];
      if (symbol != null) return symbol;
    }
    throw _invalidDeflate;
  }
}

final _DeflateCodes _fixedLiterals = _DeflateCodes(<int>[
  ...List<int>.filled(144, 8),
  ...List<int>.filled(112, 9),
  ...List<int>.filled(24, 7),
  ...List<int>.filled(8, 8),
]);
final _DeflateCodes _fixedDistances = _DeflateCodes(List<int>.filled(32, 5));
const List<int> _codeLengthOrder = <int>[
  16,
  17,
  18,
  0,
  8,
  7,
  9,
  6,
  10,
  5,
  11,
  4,
  12,
  3,
  13,
  2,
  14,
  1,
  15,
];

(_DeflateCodes, _DeflateCodes) _dynamicCodes(_DeflateBits bits) {
  final int literalCount = bits.read(5) + 257;
  final int distanceCount = bits.read(5) + 1;
  final int lengthCount = bits.read(4) + 4;
  final List<int> lengths = List<int>.filled(19, 0);
  for (int i = 0; i < lengthCount; i++) {
    lengths[_codeLengthOrder[i]] = bits.read(3);
  }
  final _DeflateCodes codeLengths = _DeflateCodes(lengths);
  final List<int> values = <int>[];
  final int total = literalCount + distanceCount;
  while (values.length < total) {
    final int symbol = codeLengths.read(bits);
    switch (symbol) {
      case 16:
        if (values.isEmpty) throw _invalidDeflate;
        values.addAll(List<int>.filled(bits.read(2) + 3, values.last));
      case 17:
        values.addAll(List<int>.filled(bits.read(3) + 3, 0));
      case 18:
        values.addAll(List<int>.filled(bits.read(7) + 11, 0));
      default:
        values.add(symbol);
    }
  }
  if (values.length != total) throw _invalidDeflate;
  return (
    _DeflateCodes(values.sublist(0, literalCount)),
    _DeflateCodes(values.sublist(literalCount)),
  );
}

void _skipDeflateCodes(
  _DeflateBits bits,
  _DeflateCodes literals,
  _DeflateCodes distances,
) {
  while (true) {
    final int symbol = literals.read(bits);
    if (symbol < 256) continue;
    if (symbol == 256) return;
    if (symbol > 285) throw _invalidDeflate;
    if (symbol >= 265 && symbol < 285) bits.skip((symbol - 261) ~/ 4);
    final int distance = distances.read(bits);
    if (distance > 29) throw _invalidDeflate;
    if (distance >= 4) bits.skip(distance ~/ 2 - 1);
  }
}
