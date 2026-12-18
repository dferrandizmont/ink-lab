import 'dart:convert';
import 'dart:typed_data';

import '../custom_marker_codes.dart';
import '../model/custom_marker.dart';
import 'shared_set.dart';

part 'filename_nfc.dart';
part 'filename_nfc_data.dart';

/// The maximum shared file size, in bytes.
const int setFileMaxBytes = 256 * 1024;

/// The media type for an exported set file.
const String setFileMimeType = 'application/json';

const String _format = 'ink-lab-set';
const int _version = 1;
const Set<String> _rootKeys = <String>{'format', 'version', 'name', 'markers'};
const Set<String> _markerKeys = <String>{'code', 'name', 'hex', 'blender'};
final RegExp _unsafeFilename = RegExp(r'[/\\:*?"<>|]');
final RegExp _filenameEdges = RegExp(r'^[. ]+|[. ]+$');

/// A portable filename derived from the set name, including its extension.
String setFileName(String name) {
  final String clean = _normalizeFilenameNfc(name).runes
      .map((rune) {
        final String char = String.fromCharCode(rune);
        return _unsafeFilename.hasMatch(char) || hasControlCharacters(char)
            ? '_'
            : char;
      })
      .join()
      .replaceAll(_filenameEdges, '');
  final String base = cutToScalars(clean, 60).replaceAll(_filenameEdges, '');
  return '${base.isEmpty ? 'inklab-set' : base}.inklab-set.json';
}

/// Encodes the set as UTF-8 JSON, preserving the order of the markers.
Uint8List encodeSetFile(SharedSet set) => utf8.encode(
  jsonEncode(<String, Object>{
    'format': _format,
    'version': _version,
    'name': set.name,
    'markers': <Map<String, Object>>[
      for (final SharedMarker marker in set.markers)
        <String, Object>{
          'code': marker.code,
          if (marker.name.isNotEmpty) 'name': marker.name,
          if (marker.hex case final String hex) 'hex': hex,
          if (marker.blender) 'blender': true,
        },
    ],
  }),
);

/// Checks the declared byte count before invoking the caller's byte reader.
Future<SharedSet> readSetFile(
  int length,
  Future<Uint8List> Function() readBytes,
) async {
  _checkLength(length);
  return decodeSetFile(await readBytes());
}

/// Validates a file's contents independently of its name and media type.
SharedSet decodeSetFile(Uint8List bytes) {
  _checkLength(bytes.length);
  final Object? document;
  try {
    document = jsonDecode(utf8.decode(bytes));
  } on FormatException catch (error) {
    throw _invalidFile('document', error.message);
  }

  final Map<String, Object?> root = _object(document, 'document');
  if (root['format'] != _format) {
    throw _invalidFile('format', 'Expected $_format');
  }
  final int version = _required<int>(root, 'version');
  if (version > _version) throw SetSharingException.newer('version', version);
  if (version != _version) throw _invalidFile('version', 'Expected $_version');
  _checkKeys(root, _rootKeys, '');
  final String name = _required<String>(root, 'name');
  final List<Object?> rows = _required<List<Object?>>(root, 'markers');
  if (rows.isEmpty || rows.length > customMaxMarkersPerSet) {
    throw _invalidFile('markers', 'Marker count out of range');
  }
  final List<SharedMarker> markers = <SharedMarker>[];
  for (final (int i, Object? row) in rows.indexed) {
    final String field = 'markers[$i]';
    final Map<String, Object?> marker = _object(row, field);
    _checkKeys(marker, _markerKeys, field);
    markers.add(
      SharedMarker(
        code: _required<String>(marker, 'code', field),
        name: _optional<String>(marker, 'name', field) ?? '',
        hex: _optional<String>(marker, 'hex', field),
        blender: _optional<bool>(marker, 'blender', field) ?? false,
      ),
    );
  }
  try {
    return SharedSet(name: name, markers: markers);
  } on SetSharingException catch (error) {
    throw _invalidFile(error.field, error.message);
  }
}

void _checkLength(int length) {
  if (length < 0 || length > setFileMaxBytes) {
    throw _invalidFile('size', 'Byte count out of range');
  }
}

Map<String, Object?> _object(Object? value, String field) {
  if (value is Map<String, Object?>) return value;
  throw _invalidFile(field, 'Expected an object');
}

void _checkKeys(Map<String, Object?> object, Set<String> keys, String field) {
  for (final String key in object.keys) {
    if (!keys.contains(key)) {
      throw _invalidFile(_field(field, key), 'Unknown key');
    }
  }
}

T _required<T>(Map<String, Object?> object, String key, [String parent = '']) {
  final Object? value = object[key];
  if (value is T) return value;
  throw _invalidFile(_field(parent, key), 'Expected $T');
}

T? _optional<T>(Map<String, Object?> object, String key, String parent) =>
    object.containsKey(key) ? _required<T>(object, key, parent) : null;

String _field(String parent, String key) =>
    parent.isEmpty ? key : '$parent.$key';

SetSharingException _invalidFile(String field, String reason) =>
    SetSharingException(field, 'This file is not an Ink Lab set. $reason');
