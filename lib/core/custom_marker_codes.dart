import 'code_keys.dart';
import 'recipe_codes.dart';

// Custom markers: the rules for their codes and names, and the tolerant
// parser that turns a pasted list ("3572 Incarnadine Pink", one marker per
// line) into records. Pure text work: nothing here knows about storage or the
// screen. Specification: docs/ideas/custom-markers.md §6.

/// The longest a custom code can be, in characters.
///
/// `~custom:` plus 12 characters is 20 bytes, inside the 24-byte marker id
/// cap of the Try on a page draft (`page_try_draft.dart`).
const int customCodeMaxLength = 12;

/// The longest a marker name or a set name can be, in Unicode scalar values.
const int customNameMaxLength = 40;

/// Why a code is not a valid custom code.
enum CustomCodeProblem {
  /// Nothing but whitespace.
  empty,

  /// A character other than ASCII letters, digits, `.`, `-` and `_` (spaces,
  /// `/`, `+`, `:`, `#`, quotes, non-ASCII letters…).
  character,

  /// Longer than [customCodeMaxLength].
  tooLong,

  /// Starts or ends with `.`, `-` or `_`.
  edge,
}

final RegExp _codeCharacters = RegExp(r'^[A-Za-z0-9._-]+$');
final RegExp _alphanumeric = RegExp(r'[A-Za-z0-9]');

/// Why [raw] (trimmed) is not a valid custom code, or `null` when it is one.
///
/// The characters are checked before anything is upper-cased, so a letter
/// whose upper case is ASCII (`ß`, `ı`, `ﬁ`) is refused rather than turned
/// into a valid code.
CustomCodeProblem? customCodeProblem(String raw) {
  final String code = raw.trim();
  if (code.isEmpty) return CustomCodeProblem.empty;
  if (!_codeCharacters.hasMatch(code)) return CustomCodeProblem.character;
  if (code.length > customCodeMaxLength) return CustomCodeProblem.tooLong;
  if (!_alphanumeric.hasMatch(code[0]) ||
      !_alphanumeric.hasMatch(code[code.length - 1])) {
    return CustomCodeProblem.edge;
  }
  return null;
}

/// The canonical form of [raw] (trimmed, upper case), or `null` when it is
/// not a valid custom code (see [customCodeProblem]).
String? canonicalCustomCode(String raw) =>
    customCodeProblem(raw) == null ? raw.trim().toUpperCase() : null;

/// Whether [code] is already canonical: valid and in upper case.
bool isCanonicalCustomCode(String code) => canonicalCustomCode(code) == code;

/// The identity keys of a canonical custom [code]. Two custom codes that
/// share one are too close to live together: the app reads them as the same
/// marker in some places. `A-1` and `A1` share [recipeCodeKey]; `6`, `06` and
/// `006` share [normalizeCodeForMatch].
List<String> customCodeIdentityKeys(String code) => <String>[
  'r:${recipeCodeKey(code)}',
  'n:${normalizeCodeForMatch(code)}',
];

/// Canonical custom codes by identity key, to find a code that is the same as,
/// or too close to, another one.
final class CustomCodeIndex {
  CustomCodeIndex([Iterable<String> codes = const <String>[]]) {
    codes.forEach(add);
  }

  final Map<String, String> _byKey = <String, String>{};

  /// The code of the index that [code] is or collides with, or `null`. It is
  /// [code] itself when the same code is there, another code when [code] is
  /// only too close to it.
  String? clash(String code) {
    for (final String key in customCodeIdentityKeys(code)) {
      final String? found = _byKey[key];
      if (found != null) return found;
    }
    return null;
  }

  /// Adds [code] and returns `true`, or returns `false` and adds nothing when
  /// it clashes with a code already there.
  bool add(String code) {
    if (clash(code) != null) return false;
    for (final String key in customCodeIdentityKeys(code)) {
      _byKey[key] = code;
    }
    return true;
  }
}

/// Whether a marker looks like the colourless blender by its [code] and
/// [name] alone: the code `0` or a name with "blender".
bool looksLikeBlender(String code, String name) =>
    code == '0' || name.toLowerCase().contains('blender');

/// Whether a new marker starts as the colourless blender: it looks like one
/// ([looksLikeBlender]) and no colour other than white was supplied, so
/// `0 Black #123456` stays black.
bool defaultCustomBlender({
  required String code,
  required String name,
  String? hex,
}) => (hex == null || hex == 'ffffff') && looksLikeBlender(code, name);

/// The number of Unicode scalar values in [text], the unit of every custom
/// name limit.
int scalarLength(String text) => text.runes.length;

/// [text] cut to its first [max] Unicode scalar values.
String cutToScalars(String text, int max) => scalarLength(text) <= max
    ? text
    : String.fromCharCodes(text.runes.take(max));

final RegExp _controlCharacters = RegExp('[\u0000-\u001F\u007F-\u009F  ]');
final RegExp _unpairedSurrogate = RegExp(r'[\uD800-\uDFFF]', unicode: true);

/// Whether [text] holds a control character or a line break of any kind.
bool hasControlCharacters(String text) => _controlCharacters.hasMatch(text);

/// Whether [text] contains an unpaired UTF-16 surrogate.
bool hasUnpairedSurrogate(String text) => _unpairedSurrogate.hasMatch(text);

/// Whether [name] is a valid marker name: empty or up to
/// [customNameMaxLength] scalars on one line, without control characters.
bool isValidCustomMarkerName(String name) =>
    scalarLength(name) <= customNameMaxLength && !hasControlCharacters(name);

/// Whether [name] is a valid stored set name: already trimmed, 1 to
/// [customNameMaxLength] scalars on one line, without control characters.
bool isValidCustomSetName(String name) =>
    name.isNotEmpty &&
    name == name.trim() &&
    scalarLength(name) <= customNameMaxLength &&
    !hasControlCharacters(name);

/// Whether [name] is a set name that can be shared and imported.
bool isValidSharedSetName(String name) =>
    isValidCustomSetName(name) && !hasUnpairedSurrogate(name);

/// [raw] as a stored hex (`rrggbb`, lower case), with or without a leading
/// `#`, or `null` when it is not six hex digits.
String? normalizeCustomHex(String raw) {
  final String value = raw.trim();
  final RegExpMatch? match = RegExp(r'^#?([0-9A-Fa-f]{6})$').firstMatch(value);
  return match?.group(1)!.toLowerCase();
}

// ---------------------------------------------------------------------------
// The list parser.

/// Why one record of a pasted list was not read, or is left out.
enum MarkerLineProblem {
  /// The code breaks the rules of [customCodeProblem]; see
  /// [ParsedMarkerLine.codeProblem].
  invalidCode,

  /// A quoted field was never closed.
  openQuote,

  /// A forum joined the title line with the first record.
  mergedTitle,

  /// A strict record has no valid colour or does not match the record grammar.
  noColour,

  /// The same code came earlier in the list: the first one wins.
  repeated,

  /// The code shares an identity key with an earlier one
  /// ([ParsedMarkerLine.clashWith]).
  tooClose,
}

/// One record of a pasted list.
final class ParsedMarkerLine {
  const ParsedMarkerLine({
    required this.lineNumber,
    required this.raw,
    this.code,
    this.name = '',
    this.hex,
    this.blender = false,
    this.problem,
    this.codeProblem,
    this.clashWith,
    this.nameCut = false,
  });

  /// The 1-based line of the pasted text it came from. A merged line gives
  /// several records with the same number.
  final int lineNumber;

  /// The text of the record, as found.
  final String raw;

  /// The canonical code, or `null` when none could be read.
  final String? code;

  /// The name: one line, inner whitespace kept in strict mode, at most
  /// [customNameMaxLength] scalars; `''` when there is none.
  final String name;

  /// The colour (`rrggbb`, lower case) written on the line, or `null`.
  final String? hex;

  /// Whether the record is the colourless blender. In tolerant mode it comes
  /// from [defaultCustomBlender]; in strict mode only from `[blender]`.
  final bool blender;

  /// Why the record is not read or left out, or `null` when it is fine.
  final MarkerLineProblem? problem;

  /// For [MarkerLineProblem.invalidCode]: what is wrong with the code.
  final CustomCodeProblem? codeProblem;

  /// For [MarkerLineProblem.repeated] and [MarkerLineProblem.tooClose]: the
  /// earlier code it clashes with.
  final String? clashWith;

  /// Whether the name was cut to [customNameMaxLength] scalars. The record is
  /// still read.
  final bool nameCut;

  /// Whether the record can be imported as far as the list itself goes.
  bool get readable => problem == null && code != null;

  /// This record with [problem] (and [clashWith]) set.
  ParsedMarkerLine withProblem(
    MarkerLineProblem problem, {
    String? clashWith,
  }) => ParsedMarkerLine(
    lineNumber: lineNumber,
    raw: raw,
    code: code,
    name: name,
    hex: hex,
    blender: blender,
    problem: problem,
    codeProblem: codeProblem,
    clashWith: clashWith,
    nameCut: nameCut,
  );
}

/// A pasted list, parsed.
final class ParsedMarkerText {
  const ParsedMarkerText({
    this.setName,
    this.lines = const <ParsedMarkerLine>[],
    this.strict = false,
    this.newerVersion,
  });

  /// The set name given by an `Ink Lab set` header, or `null`.
  final String? setName;

  /// One entry per record, in order.
  final List<ParsedMarkerLine> lines;

  /// Whether the strict export grammar (spec §8.2) was used.
  final bool strict;

  /// The version of a strict header newer than this build can read ("Made by
  /// a newer Ink Lab"); [lines] is empty then.
  final int? newerVersion;
}

/// Parses a text that starts with a strict `Ink Lab set v1:` header.
///
/// The strict grammar belongs to set sharing (phase 7,
/// `lib/core/set_sharing/set_text_format.dart`); until it is passed to
/// [parseMarkerText], a strict block is read with the tolerant rules, which
/// already take the header's name.
typedef StrictMarkerTextParser = ParsedMarkerText Function(String text);

/// The version of the strict header this build reads.
const int strictSetTextVersion = 1;

final RegExp _colourToken = RegExp(
  r'(?<![0-9A-Za-z])#[0-9A-Fa-f]{6}(?![0-9A-Za-z])',
);
final RegExp _titleColourToken = RegExp(
  r'(?<![0-9A-Za-z])#(?:[0-9A-Fa-f]{6}|none)(?![0-9A-Za-z])',
);
final RegExp _trailingNoneToken = RegExp(r'[\s,;]#none$', caseSensitive: false);
final RegExp _headerStart = RegExp(r'^ink lab set\b', caseSensitive: false);
final RegExp _strictHeader = RegExp(r'^Ink Lab set v(\d+):(?:[ \t](.*))?$');

/// Strict input keeps the literal name characters and their whitespace.
List<String> strictMarkerTextLines(String text) =>
    text.replaceFirst(RegExp(r'^\uFEFF'), '').split(RegExp(r'\r\n?|\n'));

/// The version and name on a strict title line. A blank line disambiguates a
/// title containing a colour token from a forum-merged title and record.
/// Trailing whitespace on the title is ignored.
(int, String)? strictMarkerTextHeader(String line, {required bool blankAfter}) {
  final String title = line.trimLeft();
  final RegExpMatch? header = _strictHeader.firstMatch(title);
  if (header == null || (!blankAfter && _titleColourToken.hasMatch(title))) {
    return null;
  }
  // An overflowing decimal version is still newer than this parser.
  final int version = int.tryParse(header.group(1)!, radix: 10) ?? 0x7fffffff;
  return (version, (header.group(2) ?? '').trimRight());
}

/// The lines of [text] after tolerant normalisation: line
/// breaks as `\n`, no byte order mark, no-break and ideographic spaces as
/// plain spaces, markdown escapes (`\#`, `\_`, `\*`, `\.`) removed. Line
/// numbers are kept: nothing is dropped here.
List<String> markerTextLines(String text) => text
    .replaceAll('\r\n', '\n')
    .replaceAll('\r', '\n')
    .replaceAll('﻿', '')
    .replaceAll(RegExp('[  　]'), ' ')
    .replaceAllMapped(RegExp(r'\\([#_*.])'), (Match m) => m.group(1)!)
    .split('\n');

/// Whether [trimmedLine] opens or closes a code fence.
bool isCodeFence(String trimmedLine) =>
    trimmedLine.startsWith('```') || trimmedLine.startsWith('~~~');

/// Reads a pasted list of markers, one per line.
///
/// A text with a strict `Ink Lab set vN:` header (a set exported by Ink Lab,
/// spec §8.2) goes to [strict] when given; a header newer than
/// [strictSetTextVersion] gives [ParsedMarkerText.newerVersion] and no lines.
/// Everything else is read with the tolerant rules of spec §6.2: tabs, commas
/// and semicolons, quoted CSV fields, bullets and list numbers, a trailing
/// colour, a column header line, lines a forum merged, repeated codes and
/// codes too close to an earlier one.
ParsedMarkerText parseMarkerText(
  String text, {
  StrictMarkerTextParser? strict,
}) {
  final List<String> lines = strictMarkerTextLines(text);
  bool hasV1Header = false;
  for (int i = 0; i < lines.length; i++) {
    final (int, String)? header = strictMarkerTextHeader(
      lines[i],
      blankAfter: i + 1 < lines.length && lines[i + 1].trim().isEmpty,
    );
    if (header == null) continue;
    if (header.$1 > strictSetTextVersion) {
      return ParsedMarkerText(strict: true, newerVersion: header.$1);
    }
    if (header.$1 == strictSetTextVersion) hasV1Header = true;
  }
  if (hasV1Header && strict != null) return strict(text);
  return _parseTolerant(markerTextLines(text));
}

ParsedMarkerText _parseTolerant(List<String> lines) {
  String? setName;
  bool firstRecord = true;
  final List<ParsedMarkerLine> records = <ParsedMarkerLine>[];
  for (int i = 0; i < lines.length; i++) {
    final int number = i + 1;
    final String t = lines[i].trim();
    if (t.isEmpty || isCodeFence(t)) continue;
    if (_headerStart.hasMatch(t)) {
      final (int, String)? header = strictMarkerTextHeader(
        lines[i],
        blankAfter: i + 1 < lines.length && lines[i + 1].trim().isEmpty,
      );
      if (header != null && header.$1 == strictSetTextVersion) {
        if (isValidSharedSetName(header.$2)) setName ??= header.$2;
        continue;
      }
      final bool versionedTitle = _strictHeader.hasMatch(t);
      final RegExp titleColours = versionedTitle
          ? _titleColourToken
          : _colourToken;
      if (!titleColours.hasMatch(t)) {
        final int colon = t.indexOf(':');
        final String name = colon < 0 ? '' : _collapse(t.substring(colon + 1));
        if (isValidSharedSetName(name)) setName ??= name;
        continue;
      }
      final List<String> segments = _splitAfterColours(t, titleColours);
      records.add(
        _record(
          number,
          segments.first,
        ).withProblem(MarkerLineProblem.mergedTitle),
      );
      for (final String segment in segments.skip(1)) {
        final String record = versionedTitle
            ? segment.replaceFirst(_trailingNoneToken, '')
            : segment;
        records.add(_readRecord(record).toLine(number, segment));
      }
      firstRecord = false;
      continue;
    }
    final int tokens = _colourToken.allMatches(t).length;
    final List<String> segments = tokens >= 2
        ? _splitAfterColours(t, _colourToken)
        : [t];
    for (final String segment in segments) {
      final _RawRecord raw = _readRecord(segment);
      if (firstRecord && tokens == 0 && raw.isColumnHeader) {
        firstRecord = false;
        continue;
      }
      firstRecord = false;
      records.add(raw.toLine(number, segment));
    }
  }
  return ParsedMarkerText(
    setName: setName,
    lines: markMarkerTextClashes(records),
  );
}

/// Marks the records whose code repeats, or is too close to, an earlier one.
List<ParsedMarkerLine> markMarkerTextClashes(List<ParsedMarkerLine> records) {
  final CustomCodeIndex index = CustomCodeIndex();
  final List<ParsedMarkerLine> marked = <ParsedMarkerLine>[];
  for (final ParsedMarkerLine line in records) {
    final String? other = line.readable ? index.clash(line.code!) : null;
    if (other == null) {
      if (line.readable) index.add(line.code!);
      marked.add(line);
    } else {
      marked.add(
        line.withProblem(
          other == line.code
              ? MarkerLineProblem.repeated
              : MarkerLineProblem.tooClose,
          clashWith: other,
        ),
      );
    }
  }
  return marked;
}

/// [line] cut after each colour token; text after the last token is a record
/// too.
List<String> _splitAfterColours(String line, RegExp colourTokens) {
  final List<String> segments = <String>[];
  int start = 0;
  for (final RegExpMatch match in colourTokens.allMatches(line)) {
    segments.add(line.substring(start, match.end));
    start = match.end;
  }
  segments.add(line.substring(start));
  return <String>[
    for (final String s in segments)
      if (s.trim().isNotEmpty) s.trim(),
  ];
}

ParsedMarkerLine _record(int number, String segment) =>
    _readRecord(segment).toLine(number, segment);

final RegExp _bullet = RegExp(r'^(?:[-*•·]|\d+[.)])\s+');
final RegExp _codeToken = RegExp(r'^[^\s,;:=]+');
final RegExp _trailingColourToken = RegExp(r'(?:^|\s)#([0-9A-Fa-f]{6})\s*$');
final RegExp _trailingColourField = RegExp(r'[\t,;]\s*#?([0-9A-Fa-f]{6})\s*$');

_RawRecord _readRecord(String segment) {
  final String s = segment.replaceFirst(_bullet, '').trim();
  if (s.startsWith('"')) return _readQuoted(s);
  final String codeToken = _codeToken.firstMatch(s)?.group(0) ?? '';
  String rest = s.substring(codeToken.length);
  final RegExpMatch? noColour = _trailingNoneToken.firstMatch(rest);
  if (noColour != null) {
    return _RawRecord(
      codeToken: codeToken,
      name: _cleanName(rest.substring(0, noColour.start)),
    );
  }
  String? hex;
  final RegExpMatch? token = _trailingColourToken.firstMatch(rest);
  final RegExpMatch? field = token == null
      ? _trailingColourField.firstMatch(rest)
      : null;
  final RegExpMatch? colour = token ?? field;
  if (colour != null) {
    hex = colour.group(1)!.toLowerCase();
    rest = rest.substring(0, colour.start);
  }
  return _RawRecord(codeToken: codeToken, name: _cleanName(rest), hex: hex);
}

/// A record written as CSV-style quoted fields: `"3572","Incarnadine Pink"`.
_RawRecord _readQuoted(String s) {
  final List<String> fields = <String>[];
  final StringBuffer field = StringBuffer();
  bool quoted = false;
  bool closed = true;
  for (int i = 0; i < s.length; i++) {
    final String c = s[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < s.length && s[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          quoted = false;
          closed = true;
        }
      } else {
        field.write(c);
      }
    } else if (c == '"') {
      quoted = true;
      closed = false;
    } else if (c == ',' || c == ';' || c == '\t') {
      fields.add(field.toString().trim());
      field.clear();
    } else {
      field.write(c);
    }
  }
  if (!closed) return const _RawRecord(codeToken: '', openQuote: true);
  fields.add(field.toString().trim());
  String? hex;
  if (fields.length >= 2) {
    hex = normalizeCustomHex(fields.last);
    if (hex != null || fields.last.toLowerCase() == '#none') {
      fields.removeLast();
    }
  }
  return _RawRecord(
    codeToken: fields.first,
    name: _cleanName(fields.skip(1).join(' ')),
    hex: hex,
  );
}

final RegExp _leadingNameMark = RegExp(r'^[-–—:=,;\t]');
final RegExp _trailingSeparators = RegExp(r'[,;\s]+$');

String _cleanName(String rest) {
  String name = rest.trim();
  name = name.replaceFirst(_leadingNameMark, '');
  name = name.replaceFirst(_trailingSeparators, '');
  return _collapse(name);
}

String _collapse(String text) => text
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(_controlCharacters, '')
    .trim();

const Set<String> _columnHeaderCodes = <String>{'CODE', 'NO', 'NO.', '#'};

final class _RawRecord {
  const _RawRecord({
    required this.codeToken,
    this.name = '',
    this.hex,
    this.openQuote = false,
  });

  final String codeToken;
  final String name;
  final String? hex;
  final bool openQuote;

  bool get isColumnHeader =>
      hex == null &&
      _columnHeaderCodes.contains(codeToken.toUpperCase()) &&
      name.toUpperCase().startsWith('NAME');

  ParsedMarkerLine toLine(int number, String raw) {
    if (openQuote) {
      return ParsedMarkerLine(
        lineNumber: number,
        raw: raw,
        problem: MarkerLineProblem.openQuote,
      );
    }
    final bool cut = scalarLength(name) > customNameMaxLength;
    final String shown = cut ? cutToScalars(name, customNameMaxLength) : name;
    final CustomCodeProblem? codeProblem = customCodeProblem(codeToken);
    if (codeProblem != null) {
      return ParsedMarkerLine(
        lineNumber: number,
        raw: raw,
        name: shown,
        hex: hex,
        problem: MarkerLineProblem.invalidCode,
        codeProblem: codeProblem,
        nameCut: cut,
      );
    }
    final String code = codeToken.trim().toUpperCase();
    return ParsedMarkerLine(
      lineNumber: number,
      raw: raw,
      code: code,
      name: shown,
      hex: hex,
      blender: defaultCustomBlender(code: code, name: shown, hex: hex),
      nameCut: cut,
    );
  }
}
