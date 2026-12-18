import '../custom_import_preview.dart';
import '../custom_marker_codes.dart';
import '../model/custom_marker.dart';

/// A marker's public fields in a shared set (spec §8).
final class SharedMarker {
  const SharedMarker({
    required this.code,
    this.name = '',
    this.hex,
    this.blender = false,
  });

  /// Projects the shareable fields of a catalogue marker.
  factory SharedMarker.fromCustomMarker(CustomMarker marker) => SharedMarker(
    code: marker.code,
    name: marker.name,
    hex: marker.hex,
    blender: marker.blender,
  );

  final String code;
  final String name;
  final String? hex;
  final bool blender;
}

/// The ordered markers and name shared by the text, file and QR formats.
final class SharedSet {
  SharedSet({required this.name, required Iterable<SharedMarker> markers})
    : markers = List<SharedMarker>.unmodifiable(markers) {
    if (!isValidSharedSetName(name)) {
      throw const SetSharingException(
        'name',
        'Expected a trimmed, single-line set name',
      );
    }
    if (this.markers.isEmpty || this.markers.length > customMaxMarkersPerSet) {
      throw const SetSharingException('markers', 'Marker count out of range');
    }
    final CustomCodeIndex codes = CustomCodeIndex();
    for (final (int i, SharedMarker marker) in this.markers.indexed) {
      final String field = 'markers[$i]';
      if (!isCanonicalCustomCode(marker.code)) {
        throw SetSharingException('$field.code', 'Expected a canonical code');
      }
      final String? clash = codes.clash(marker.code);
      if (clash != null) {
        throw SetSharingException('$field.code', 'Collides with $clash');
      }
      codes.add(marker.code);
      if (!isValidSharedName(marker.name)) {
        throw SetSharingException('$field.name', 'Invalid single-line name');
      }
      final String? hex = marker.hex;
      if (hex != null && normalizeCustomHex(hex) != hex) {
        throw SetSharingException('$field.hex', 'Expected lower-case RRGGBB');
      }
      if (marker.blender && hex != 'ffffff') {
        throw SetSharingException('$field.blender', 'A blender must be white');
      }
    }
  }

  /// Exports the given set in catalogue order.
  factory SharedSet.fromCatalog(CustomCatalog catalog, String setId) {
    final CustomMarkerSet? set = catalog.setById(setId);
    if (set == null) throw ArgumentError.value(setId, 'setId', 'Unknown set');
    return SharedSet(
      name: set.name,
      markers: set.codes.map(
        (code) => SharedMarker.fromCustomMarker(catalog.markers[code]!),
      ),
    );
  }

  final String name;
  final List<SharedMarker> markers;

  /// Supplies decoded file or QR records to the existing text import preview.
  ParsedMarkerText toParsedMarkerText() => ParsedMarkerText(
    setName: name,
    lines: List<ParsedMarkerLine>.unmodifiable(<ParsedMarkerLine>[
      for (final (int i, SharedMarker marker) in markers.indexed)
        ParsedMarkerLine(
          lineNumber: i + 1,
          raw: marker.code,
          code: marker.code,
          name: marker.name,
          hex: marker.hex,
          blender: marker.blender,
        ),
    ]),
  );

  /// Classifies an import against the current catalogue using its usual rules.
  CustomImportPreview previewImport(
    CustomCatalog catalog,
    CustomImportTarget target, {
    String? prefix,
    bool ownNew = true,
  }) => previewCustomImport(
    catalog,
    target,
    toParsedMarkerText().lines,
    prefix: prefix,
    ownNew: ownNew,
  );
}

/// Whether a wire name is one line, up to 40 Unicode scalars, with valid UTF-16.
bool isValidSharedName(String name) =>
    isValidCustomMarkerName(name) && !hasUnpairedSurrogate(name);

/// A validation failure in a shared field, with an optional wire version.
final class SetSharingException extends FormatException {
  const SetSharingException(this.field, String message)
    : newerVersion = null,
      super(message);

  const SetSharingException.newer(this.field, int version)
    : newerVersion = version,
      super('Made by a newer Ink Lab. Update the app.');

  final String field;
  final int? newerVersion;

  @override
  String toString() => 'SetSharingException($field): $message';
}
