import '../custom_marker_codes.dart';
import 'shared_set.dart';

/// Writes a version 1 share block with its Markdown fences.
String encodeSetText(SharedSet set) =>
    _block(set.name, set.markers.map(_record));

/// Cuts the share at record boundaries into complete blocks of at most 1,900
/// UTF-16 code units, including each repeated title and both fences.
List<String> encodeSetTextParts(SharedSet set) {
  const int limit = 1900;
  final int overhead = _block(set.name, const <String>[]).length;
  final List<String> parts = <String>[];
  final List<String> records = <String>[];
  int length = overhead;
  for (final SharedMarker marker in set.markers) {
    final String record = _record(marker);
    final int added = record.length + 1;
    if (length + added > limit) {
      parts.add(_block(set.name, records));
      records.clear();
      length = overhead;
    }
    records.add(record);
    length += added;
  }
  parts.add(_block(set.name, records));
  return List<String>.unmodifiable(parts);
}

String _block(String name, Iterable<String> records) => <String>[
  '```',
  'Ink Lab set v$strictSetTextVersion: $name',
  '',
  ...records,
  '```',
].join('\n');

String _record(SharedMarker marker) {
  final String name = marker.name;
  final String? hex = marker.hex;
  return <String>[
    marker.code,
    if (marker.blender) '[blender]',
    if (name.isNotEmpty) _needsEscape(name) ? '\\$name' : name,
    if (hex == null) '#none' else '#${hex.toUpperCase()}',
  ].join(' ');
}

bool _needsEscape(String name) => name.startsWith('[') || name.startsWith(r'\');

/// Reads shared text with the strict grammar, falling back through the
/// existing paste parser for an ordinary list.
ParsedMarkerText parseSetText(String text) =>
    parseMarkerText(text, strict: parseStrictSetText);

/// The [StrictMarkerTextParser] implementation for a detected v1 block.
ParsedMarkerText parseStrictSetText(String text) {
  final List<String> lines = strictMarkerTextLines(text);
  final List<ParsedMarkerLine> records = <ParsedMarkerLine>[];
  String? setName;
  for (int i = 0; i < lines.length; i++) {
    final String raw = lines[i];
    final String trimmed = raw.trim();
    if (trimmed.isEmpty || isCodeFence(trimmed)) continue;
    final bool blankAfter = i + 1 < lines.length && lines[i + 1].trim().isEmpty;
    final (int, String)? header = strictMarkerTextHeader(
      raw,
      blankAfter: blankAfter,
    );
    if (header != null) {
      final (int version, String name) = header;
      if (version > strictSetTextVersion) {
        return ParsedMarkerText(strict: true, newerVersion: version);
      }
      if (version != strictSetTextVersion || !isValidSharedSetName(name)) {
        records.add(
          ParsedMarkerLine(
            lineNumber: i + 1,
            raw: raw,
            problem: MarkerLineProblem.mergedTitle,
          ),
        );
      } else {
        setName ??= name;
      }
    } else {
      records.add(_parseRecord(i + 1, raw, trimmed));
    }
  }
  return ParsedMarkerText(
    setName: setName,
    strict: true,
    lines: List<ParsedMarkerLine>.unmodifiable(markMarkerTextClashes(records)),
  );
}

final RegExp _strictRecord = RegExp(
  r'^([^ \t]+)[ \t](?:(.*)[ \t])?(#none|#[0-9A-F]{6})$',
);
final RegExp _blenderToken = RegExp(r'^\[blender\](?:[ \t]|$)');

ParsedMarkerLine _parseRecord(int number, String raw, String trimmed) {
  ParsedMarkerLine malformed() => ParsedMarkerLine(
    lineNumber: number,
    raw: raw,
    problem: MarkerLineProblem.noColour,
  );

  final RegExpMatch? match = _strictRecord.firstMatch(trimmed);
  if (match == null) return malformed();
  final String token = match.group(1)!;
  final String? code = canonicalCustomCode(token);
  if (code == null) {
    return ParsedMarkerLine(
      lineNumber: number,
      raw: raw,
      problem: MarkerLineProblem.invalidCode,
      codeProblem: customCodeProblem(token),
    );
  }
  final String colour = match.group(3)!;
  final String? hex = normalizeCustomHex(colour);
  String name = match.group(2) ?? '';
  final RegExpMatch? blenderToken = _blenderToken.firstMatch(name);
  if (blenderToken != null) {
    if (hex != 'ffffff') return malformed();
    name = name.substring(blenderToken.end);
  }
  if (name.startsWith(r'\')) {
    name = name.substring(1);
    if (!_needsEscape(name)) return malformed();
  } else if (name.startsWith('[')) {
    return malformed();
  }
  if (hasControlCharacters(name) || hasUnpairedSurrogate(name)) {
    return malformed();
  }
  final String cut = cutToScalars(name, customNameMaxLength);
  return ParsedMarkerLine(
    lineNumber: number,
    raw: raw,
    code: code,
    name: cut,
    nameCut: cut != name,
    hex: hex,
    blender: blenderToken != null,
  );
}
