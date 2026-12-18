import 'dart:typed_data';

/// The RFC 9285 alphabet, in digit order.
const String base45Alphabet = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ \$%*+-./:';

/// Encodes bytes in RFC 9285 Base45.
String encodeBase45(Uint8List bytes) {
  final StringBuffer output = StringBuffer();
  for (int i = 0; i < bytes.length; i += 2) {
    final bool pair = i + 1 < bytes.length;
    final int value = pair ? bytes[i] * 256 + bytes[i + 1] : bytes[i];
    output
      ..write(base45Alphabet[value % 45])
      ..write(base45Alphabet[(value ~/ 45) % 45]);
    if (pair) output.write(base45Alphabet[value ~/ 2025]);
  }
  return output.toString();
}

/// Decodes canonical RFC 9285 Base45, including literal internal spaces.
Uint8List decodeBase45(String text) {
  if (text.length % 3 == 1) {
    throw const FormatException('Invalid Base45 length');
  }
  final Uint8List output = Uint8List(text.length * 2 ~/ 3);
  int offset = 0;
  for (int i = 0; i < text.length; i += 3) {
    final bool triplet = i + 2 < text.length;
    final int value =
        _digit(text[i]) +
        _digit(text[i + 1]) * 45 +
        (triplet ? _digit(text[i + 2]) * 2025 : 0);
    if (value > (triplet ? 65535 : 255)) {
      throw const FormatException('Base45 group out of range');
    }
    if (triplet) output[offset++] = value ~/ 256;
    output[offset++] = value % 256;
  }
  return output;
}

int _digit(String char) {
  final int digit = base45Alphabet.indexOf(char);
  if (digit < 0) throw const FormatException('Invalid Base45 character');
  return digit;
}
