import 'dart:typed_data';

import '../layout_rect.dart';
import '../line_art/page_warp.dart';
import 'chart_manifest.dart';
import 'chart_photo.dart';
import 'readable_chart_layout.dart';

/// CRC-16/IBM-3740 (also called CCITT-FALSE): polynomial 0x1021, initial
/// value 0xFFFF, no reflection, no final XOR. `123456789` gives 0x29B1.
int crc16(List<int> bytes) {
  int crc = 0xFFFF;
  for (final int byte in bytes) {
    crc ^= (byte & 0xFF) << 8;
    for (int bit = 0; bit < 8; bit++) {
      crc = (crc & 0x8000) != 0 ? (crc << 1) ^ 0x1021 : crc << 1;
      crc &= 0xFFFF;
    }
  }
  return crc;
}

/// What the strip of a printed page says: which manifest and which page.
final class PageCode {
  PageCode(this.manifestId, this.pageIndex) {
    if (!isChartManifestId(manifestId)) {
      throw ArgumentError.value(manifestId, 'manifestId');
    }
    RangeError.checkValueInInterval(
      pageIndex,
      0,
      ChartManifest.maxPages - 1,
      'pageIndex',
    );
  }

  /// 12 lower-case hex digits.
  final String manifestId;

  /// 0-based page index, 0 to 31.
  final int pageIndex;

  @override
  bool operator ==(Object other) =>
      other is PageCode &&
      other.manifestId == manifestId &&
      other.pageIndex == pageIndex;

  @override
  int get hashCode => Object.hash(manifestId, pageIndex);

  @override
  String toString() => 'PageCode($manifestId, page $pageIndex)';
}

/// Bits of the message the CRC covers: sync, id, page and the reserved bit.
const int _messageBits = 56;

/// The 72 bits of [code] in transmission (cell) order, black = `true`:
/// sync `1 0`, the 48-bit id MSB first, the page index in five bits, a
/// reserved `0` and the CRC-16 of the first 56 bits as 7 bytes, MSB first.
List<bool> encodePageCode(PageCode code) {
  final List<bool> bits = List<bool>.filled(ReadableChart.stripBits, false);
  bits[0] = true;
  for (int digit = 0; digit < 12; digit++) {
    final int value = int.parse(code.manifestId[digit], radix: 16);
    for (int b = 0; b < 4; b++) {
      bits[2 + digit * 4 + b] = (value >> (3 - b)) & 1 == 1;
    }
  }
  for (int b = 0; b < 5; b++) {
    bits[50 + b] = (code.pageIndex >> (4 - b)) & 1 == 1;
  }
  final int crc = crc16(_messageBytes(bits));
  for (int b = 0; b < 16; b++) {
    bits[_messageBits + b] = (crc >> (15 - b)) & 1 == 1;
  }
  return List<bool>.unmodifiable(bits);
}

/// The code in [bits], or `null` when the sync, the reserved bit or the CRC
/// does not hold.
PageCode? decodePageCode(List<bool> bits) {
  if (bits.length != ReadableChart.stripBits) return null;
  if (!bits[0] || bits[1] || bits[55]) return null;
  int crc = 0;
  for (int b = 0; b < 16; b++) {
    crc = (crc << 1) | (bits[_messageBits + b] ? 1 : 0);
  }
  if (crc16(_messageBytes(bits)) != crc) return null;
  final StringBuffer id = StringBuffer();
  for (int digit = 0; digit < 12; digit++) {
    int value = 0;
    for (int b = 0; b < 4; b++) {
      value = (value << 1) | (bits[2 + digit * 4 + b] ? 1 : 0);
    }
    id.write(value.toRadixString(16));
  }
  int page = 0;
  for (int b = 0; b < 5; b++) {
    page = (page << 1) | (bits[50 + b] ? 1 : 0);
  }
  return PageCode(id.toString(), page);
}

Uint8List _messageBytes(List<bool> bits) {
  final Uint8List bytes = Uint8List(_messageBits ~/ 8);
  for (int i = 0; i < _messageBits; i++) {
    if (bits[i]) bytes[i >> 3] |= 0x80 >> (i & 7);
  }
  return bytes;
}

/// A cell darker than this fraction of the strip's white is black (1).
const double stripBlackBelow = 0.35;

/// A cell lighter than this fraction of the strip's white is white (0).
/// Anything between fails the whole read.
const double stripWhiteAbove = 0.70;

/// Reads the strip of the page whose marks are [mapping]'s corners, taken
/// as they are (no turn). The strip's white is the median of the blank band
/// right under it. `null` when a cell or the band under the strip
/// falls outside the photo, or a cell is neither clearly black nor white.
List<bool>? readStripBits(LinearPhoto photo, ChartMapping mapping) {
  final Float64List rgb = Float64List(3);
  final List<double> whites = <double>[];
  for (final ChartPoint p in ReadableChart.stripWhitePoints) {
    if (!mapping.average3x3(photo, p.x, p.y, ReadableChart.sampleStep, rgb)) {
      return null;
    }
    whites.add(linearLuminance(rgb[0], rgb[1], rgb[2]));
  }
  whites.sort();
  final int mid = whites.length ~/ 2;
  final double white = whites.length.isOdd
      ? whites[mid]
      : (whites[mid - 1] + whites[mid]) / 2;
  if (white <= 0.02) return null;
  final List<bool> bits = <bool>[];
  for (int bit = 0; bit < ReadableChart.stripBits; bit++) {
    final LayoutRect cell = ReadableChart.stripCellRect(bit);
    final double cx = cell.left + cell.width / 2;
    final double cy = cell.top + cell.height / 2;
    if (!mapping.average3x3(photo, cx, cy, cell.width / 5, rgb)) return null;
    final bool? black = classifyStripCell(
      linearLuminance(rgb[0], rgb[1], rgb[2]),
      white,
    );
    if (black == null) return null;
    bits.add(black);
  }
  return bits;
}

/// A strip cell of luminance [y] against the strip's [white]: black
/// (`true`) below [stripBlackBelow], white (`false`) above
/// [stripWhiteAbove], `null` between, which fails the read.
bool? classifyStripCell(double y, double white) {
  if (y < stripBlackBelow * white) return true;
  if (y > stripWhiteAbove * white) return false;
  return null;
}

/// What the strip of a photographed page says.
sealed class PageCodeOutcome {
  const PageCodeOutcome();
}

/// Exactly one orientation names a stored manifest and one of its pages.
final class PageCodeFound extends PageCodeOutcome {
  const PageCodeFound({
    required this.manifest,
    required this.pageIndex,
    required this.quarterTurns,
  });

  final ChartManifest manifest;
  final int pageIndex;

  /// The corner of the quad that is the page's top left (see [turnQuad]).
  final int quarterTurns;
}

/// One valid strip whose manifest is not stored on this phone.
final class PageCodeUnknown extends PageCodeOutcome {
  const PageCodeUnknown(this.code);

  final PageCode code;
}

/// No orientation, or more than one, gives an acceptable code.
final class PageCodeUnreadable extends PageCodeOutcome {
  const PageCodeUnreadable();
}

/// Decides between the codes read with each corner as the top left
/// ([byTurn], indexed by quarter turns, `null` where the strip failed).
///
/// Accepted only when exactly one order passes sync, reserved bit and CRC,
/// names a stored manifest and a page below its page count; two such orders
/// make the page unreadable. A single valid code with an unknown id is
/// [PageCodeUnknown].
PageCodeOutcome choosePageCode(
  List<PageCode?> byTurn,
  Iterable<ChartManifest> manifests,
) {
  final Map<String, ChartManifest> byId = <String, ChartManifest>{
    for (final ChartManifest m in manifests) m.id: m,
  };
  final List<PageCodeFound> accepted = <PageCodeFound>[];
  final List<PageCode> valid = <PageCode>[];
  for (int turn = 0; turn < byTurn.length; turn++) {
    final PageCode? code = byTurn[turn];
    if (code == null) continue;
    valid.add(code);
    final ChartManifest? manifest = byId[code.manifestId];
    if (manifest != null && code.pageIndex < manifest.pageCount) {
      accepted.add(
        PageCodeFound(
          manifest: manifest,
          pageIndex: code.pageIndex,
          quarterTurns: turn,
        ),
      );
    }
  }
  if (accepted.length == 1) return accepted.single;
  if (accepted.isEmpty &&
      valid.length == 1 &&
      !byId.containsKey(valid.single.manifestId)) {
    return PageCodeUnknown(valid.single);
  }
  return const PageCodeUnreadable();
}

/// Reads the strip in all four cyclic orders of [corners] and decides with
/// [choosePageCode].
PageCodeOutcome readPageCode(
  LinearPhoto photo,
  PageQuad corners,
  Iterable<ChartManifest> manifests,
) {
  final ChartMapping mapping = ChartMapping(corners);
  return choosePageCode(<PageCode?>[
    for (int turn = 0; turn < 4; turn++)
      _decode(readStripBits(photo, mapping.turned(turn))),
  ], manifests);
}

PageCode? _decode(List<bool>? bits) =>
    bits == null ? null : decodePageCode(bits);
