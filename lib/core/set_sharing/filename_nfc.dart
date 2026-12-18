part of 'set_file_format.dart';

// Unicode canonical normalization, used only for the suggested filename.
// Hangul uses the algorithmic decomposition and composition from UAX #15.
String _normalizeFilenameNfc(String text) {
  if (text.codeUnits.every((int codeUnit) => codeUnit < 0x80)) return text;

  final List<int> ordered = <int>[];
  void decompose(int rune) {
    final int syllable = rune - 0xac00;
    if (syllable >= 0 && syllable < 11172) {
      ordered.addAll(<int>[
        0x1100 + syllable ~/ 588,
        0x1161 + syllable % 588 ~/ 28,
        if (syllable % 28 != 0) 0x11a7 + syllable % 28,
      ]);
      return;
    }
    final List<int>? expansion = _canonicalMaps.decompositions[rune];
    if (expansion != null) {
      expansion.forEach(decompose);
      return;
    }
    final int order = _combiningClasses[rune] ?? 0;
    int position = ordered.length;
    if (order != 0) {
      while (position > 0 &&
          (_combiningClasses[ordered[position - 1]] ?? 0) > order) {
        position--;
      }
    }
    ordered.insert(position, rune);
  }

  text.runes.forEach(decompose);
  final List<int> result = <int>[];
  int? starter;
  int previousClass = 0;
  for (final int rune in ordered) {
    final int order = _combiningClasses[rune] ?? 0;
    if (starter != null && (previousClass == 0 || previousClass < order)) {
      final int? combined = _compose(result[starter], rune);
      if (combined != null) {
        result[starter] = combined;
        continue;
      }
    }
    if (order == 0) starter = result.length;
    result.add(rune);
    previousClass = order;
  }
  return String.fromCharCodes(result);
}

int? _compose(int first, int second) {
  if (first >= 0x1100 &&
      first <= 0x1112 &&
      second >= 0x1161 &&
      second <= 0x1175) {
    return 0xac00 + ((first - 0x1100) * 21 + second - 0x1161) * 28;
  }
  if (first >= 0xac00 &&
      first <= 0xd7a3 &&
      (first - 0xac00) % 28 == 0 &&
      second >= 0x11a8 &&
      second <= 0x11c2) {
    return first + second - 0x11a7;
  }
  return _canonicalMaps.compositions[first * 0x110000 + second];
}

final _canonicalMaps = _buildCanonicalMaps();

({Map<int, List<int>> decompositions, Map<int, int> compositions})
_buildCanonicalMaps() {
  final Map<int, List<int>> decompositions = <int, List<int>>{};
  final Map<int, int> compositions = <int, int>{};
  for (final String entry in _decompositionData.split(RegExp(r'\s+'))) {
    if (entry.isEmpty) continue;
    final List<int> row = entry
        .split(',')
        .map((part) => int.parse(part, radix: 16))
        .toList();
    // A fourth value marks a decomposition that is also a composition pair.
    final bool isPair = row.length == 4;
    decompositions[row[0]] = row.sublist(1, isPair ? 3 : row.length);
    if (isPair) compositions[row[1] * 0x110000 + row[2]] = row[0];
  }
  return (decompositions: decompositions, compositions: compositions);
}

final Map<int, int> _combiningClasses = _buildCombiningClasses();

Map<int, int> _buildCombiningClasses() {
  final Map<int, int> classes = <int, int>{};
  for (final String entry in _combiningClassData.split(RegExp(r'\s+'))) {
    if (entry.isEmpty) continue;
    final List<String> fields = entry.split(',');
    classes[int.parse(fields[0], radix: 16)] = int.parse(fields[1], radix: 16);
  }
  return classes;
}
