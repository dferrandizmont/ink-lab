import 'dart:math' as math;

import '../custom_marker_codes.dart';
import '../json_value.dart';
import 'marker_color.dart';

// Custom markers: the sets a person builds for a box no catalogue has, and
// the markers in them. Immutable values and the rules every snapshot keeps.
// Specification: docs/ideas/custom-markers.md §5.2.

/// Whether custom markers are offered anywhere in the app. Everything of the
/// feature ships behind it; it is on since 1.8.0 (spec §12, phase 14), and
/// tests of the build without custom markers turn them off with
/// `MarkerBrand.debugOfferCustom = false`.
const bool customMarkersEnabled = true;

/// The brand id of custom markers (`MarkerBrand.custom` once it exists).
const String customBrandId = 'custom';

/// The colour id of the custom marker with [code]: `custom:CODE`, the id
/// ownership, favourites and palettes store.
String customColorId(String code) => '$customBrandId:$code';

/// Where a custom marker's colour came from.
enum CustomColorSource {
  /// Read from a printed Ink Lab chart.
  chart,

  /// Sampled from a photo of a swatch or of a maker's chart.
  photo,

  /// Typed as a hex.
  typed,

  /// Came with a shared set.
  imported;

  /// Spelled as [name] on the wire (`"typed"`).
  static CustomColorSource fromJson(Object? json) {
    for (final CustomColorSource source in values) {
      if (source.name == json) return source;
    }
    throw FormatException('Unknown colour source: $json');
  }
}

/// The most sets a person can have.
const int customMaxSets = 50;

/// The most markers one set can hold.
const int customMaxMarkersPerSet = 500;

/// The most custom markers in all.
const int customMaxMarkers = 2000;

/// The most set memberships in all (a marker in two sets counts twice).
const int customMaxMemberships = 5000;

/// The version of the stored catalogue document.
const int customCatalogVersion = 1;

/// One custom marker.
///
/// Rules (checked by [CustomCatalog]): [code] canonical (§6.1); [uid] 13
/// base36 characters; [name] one line, at most 40 scalars; [hex] six lower-case
/// hex digits or `null`; [source] set exactly when [hex] is; [blender] ⇒
/// `hex == 'ffffff'`; [ownPending] ⇒ `hex == null`.
final class CustomMarker with JsonValue {
  CustomMarker({
    required this.uid,
    required this.code,
    this.name = '',
    this.hex,
    this.source,
    this.blender = false,
    this.ownPending = false,
    required this.updatedAtEpochMs,
  });

  /// Immutable identity, set at creation: a rename keeps it, a deleted and
  /// re-created code gets a new one. Print manifests resolve boxes by it.
  /// Stored and backed up, never shared.
  final String uid;

  /// The canonical code, unique in the brand.
  final String code;

  /// The name, `''` when there is none.
  final String name;

  /// The colour (`rrggbb`, lower case), or `null` while it has none.
  final String? hex;

  /// Where [hex] came from; non-null exactly when [hex] is.
  final CustomColorSource? source;

  /// Whether it is the colourless blender, as the person says.
  final bool blender;

  /// Ownership intent: the marker counts as owned as soon as it gets a colour
  /// (spec §5.6, Q1). Only a marker without colour can be pending.
  final bool ownPending;

  final int updatedAtEpochMs;

  /// Whether it has a colour.
  bool get hasColor => hex != null;

  /// Whether it has a colour to paint with: the blender stores white, and is
  /// not one.
  bool get isPigment => hasColor && !blender;

  /// Its colour id (`custom:CODE`).
  String get colorId => customColorId(code);

  /// This marker with other values. The colour is changed with
  /// [colorCustomMarker] and [uncolorCustomMarker], which keep the ownership
  /// rules.
  CustomMarker copyWith({
    String? code,
    String? name,
    bool? ownPending,
    int? updatedAtEpochMs,
  }) => CustomMarker(
    uid: uid,
    code: code ?? this.code,
    name: name ?? this.name,
    hex: hex,
    source: source,
    blender: blender,
    ownPending: ownPending ?? this.ownPending,
    updatedAtEpochMs: updatedAtEpochMs ?? this.updatedAtEpochMs,
  );

  factory CustomMarker.fromJson(Map<String, dynamic> json) {
    final Object? hex = json['hex'];
    final Object? source = json['source'];
    return CustomMarker(
      uid: _field<String>(json, 'uid'),
      code: _field<String>(json, 'code'),
      name: _field<String>(json, 'name'),
      hex: hex == null ? null : _cast<String>(hex, 'hex'),
      source: source == null ? null : _source(source),
      blender: _optional<bool>(json, 'blender', false),
      ownPending: _optional<bool>(json, 'ownPending', false),
      updatedAtEpochMs: _field<int>(json, 'updatedAt'),
    );
  }

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'uid': uid,
    'code': code,
    'name': name,
    if (hex != null) 'hex': hex,
    if (source != null) 'source': source!.name,
    if (blender) 'blender': true,
    if (ownPending) 'ownPending': true,
    'updatedAt': updatedAtEpochMs,
  };
}

/// One set of custom markers: a named box and its codes in box order.
final class CustomMarkerSet with JsonValue {
  CustomMarkerSet({
    required this.id,
    required this.name,
    required List<String> codes,
    required this.createdAtEpochMs,
  }) : codes = List<String>.unmodifiable(codes);

  /// `s` plus 8 base36 characters, unique, never shown.
  final String id;

  /// 1 to 40 scalars, trimmed, one line. Two sets may share a name.
  final String name;

  /// The codes of its markers, in set order (box and chart order), without
  /// repeats.
  final List<String> codes;

  final int createdAtEpochMs;

  CustomMarkerSet copyWith({String? name, List<String>? codes}) =>
      CustomMarkerSet(
        id: id,
        name: name ?? this.name,
        codes: codes ?? this.codes,
        createdAtEpochMs: createdAtEpochMs,
      );

  factory CustomMarkerSet.fromJson(Map<String, dynamic> json) =>
      CustomMarkerSet(
        id: _field<String>(json, 'id'),
        name: _field<String>(json, 'name'),
        createdAtEpochMs: _field<int>(json, 'createdAt'),
        codes: <String>[
          for (final Object? code in _field<List<dynamic>>(json, 'codes'))
            _cast<String>(code, 'codes'),
        ],
      );

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'createdAt': createdAtEpochMs,
    'codes': codes,
  };
}

/// A custom catalogue that breaks a rule of spec §5.2, or a stored document
/// that cannot be read. [field] names what is wrong.
final class CustomCatalogException extends FormatException {
  const CustomCatalogException(this.field, String message) : super(message);

  /// The field or rule that failed, for example `markers[3].hex`.
  final String field;

  @override
  String toString() => 'CustomCatalogException($field): $message';
}

/// An immutable snapshot of every custom set and marker.
///
/// A change produces a new snapshot (and so new [MarkerColor] objects from
/// [toMarkerColors]). Constructing one checks every invariant of spec §5.2
/// and throws [CustomCatalogException] when one fails, so a snapshot that
/// exists is valid.
final class CustomCatalog {
  CustomCatalog({
    required this.revision,
    required List<CustomMarkerSet> sets,
    required Map<String, CustomMarker> markers,
  }) : sets = List<CustomMarkerSet>.unmodifiable(sets),
       markers = Map<String, CustomMarker>.unmodifiable(markers) {
    _check();
  }

  /// No sets, no markers.
  static final CustomCatalog empty = CustomCatalog(
    revision: 0,
    sets: const <CustomMarkerSet>[],
    markers: const <String, CustomMarker>{},
  );

  /// Grows by one with every change the repository publishes.
  final int revision;

  /// The sets, in the person's order.
  final List<CustomMarkerSet> sets;

  /// Every marker by its code, with or without colour.
  final Map<String, CustomMarker> markers;

  /// Reads a stored document (spec §5.3) or a backup section (§5.7.1).
  ///
  /// Throws [CustomCatalogException] for a document of another version, a
  /// field of the wrong type or a broken invariant.
  factory CustomCatalog.fromJson(
    Map<String, dynamic> json, {
    int revision = 0,
  }) {
    final Object? version = json['version'];
    if (version != customCatalogVersion) {
      throw CustomCatalogException('version', 'Unsupported version $version');
    }
    final List<CustomMarkerSet> sets = <CustomMarkerSet>[];
    final List<dynamic> rawSets = _field<List<dynamic>>(json, 'sets');
    for (int i = 0; i < rawSets.length; i++) {
      sets.add(
        _nested('sets[$i]', () => CustomMarkerSet.fromJson(_map(rawSets[i]))),
      );
    }
    final Map<String, CustomMarker> markers = <String, CustomMarker>{};
    final List<dynamic> rawMarkers = _field<List<dynamic>>(json, 'markers');
    for (int i = 0; i < rawMarkers.length; i++) {
      final CustomMarker marker = _nested(
        'markers[$i]',
        () => CustomMarker.fromJson(_map(rawMarkers[i])),
      );
      if (markers.containsKey(marker.code)) {
        throw CustomCatalogException('markers[$i].code', 'Repeated code');
      }
      markers[marker.code] = marker;
    }
    return CustomCatalog(revision: revision, sets: sets, markers: markers);
  }

  /// The stored document: sets in the person's order, markers sorted by
  /// code, so writing what was read gives the same bytes.
  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': customCatalogVersion,
    'sets': <Map<String, dynamic>>[
      for (final CustomMarkerSet set in sets) set.toJson(),
    ],
    'markers': <Map<String, dynamic>>[
      for (final String code in markers.keys.toList()..sort())
        markers[code]!.toJson(),
    ],
  };

  /// This catalogue with other contents (checked again).
  CustomCatalog copyWith({
    int? revision,
    List<CustomMarkerSet>? sets,
    Map<String, CustomMarker>? markers,
  }) => CustomCatalog(
    revision: revision ?? this.revision,
    sets: sets ?? this.sets,
    markers: markers ?? this.markers,
  );

  /// Whether there is no set.
  bool get isEmpty => sets.isEmpty;

  /// The set with [id], or `null`.
  CustomMarkerSet? setById(String id) {
    for (final CustomMarkerSet set in sets) {
      if (set.id == id) return set;
    }
    return null;
  }

  /// The sets that hold [code], in set order.
  List<CustomMarkerSet> setsHolding(String code) => <CustomMarkerSet>[
    for (final CustomMarkerSet set in sets)
      if (set.codes.contains(code)) set,
  ];

  /// The markers with a colour; the blender is not one.
  int get coloredCount => markers.values.where((m) => m.isPigment).length;

  /// Set memberships in all (a marker in two sets counts twice).
  int get membershipCount =>
      sets.fold<int>(0, (int sum, CustomMarkerSet s) => sum + s.codes.length);

  /// The marker that [code] is, or is too close to (spec §6.1), or `null`.
  /// Compare its code with [code] to tell one from the other.
  CustomMarker? clash(String code) {
    final String? found = _index.clash(code);
    return found == null ? null : markers[found];
  }

  late final CustomCodeIndex _index = CustomCodeIndex(markers.keys);

  /// The markers with a colour as catalogue colours of the brand `custom`, in
  /// set order (each marker once, where it first appears). Their `lines` are
  /// the ids of the sets that hold them; an empty name shows the code. The
  /// list is built once per snapshot, so asking twice gives the same objects.
  List<MarkerColor> toMarkerColors() => _colors;

  late final List<MarkerColor> _colors = _buildColors();

  List<MarkerColor> _buildColors() {
    final Map<String, List<String>> lines = <String, List<String>>{};
    for (final CustomMarkerSet set in sets) {
      for (final String code in set.codes) {
        (lines[code] ??= <String>[]).add(set.id);
      }
    }
    return List<MarkerColor>.unmodifiable(<MarkerColor>[
      for (final MapEntry<String, List<String>> entry in lines.entries)
        if (markers[entry.key] case final CustomMarker m when m.hasColor)
          MarkerColor(
            brandId: customBrandId,
            newCode: m.code,
            oldCode: m.code,
            newName: m.name.isEmpty ? m.code : m.name,
            oldName: m.name.isEmpty ? m.code : m.name,
            hex: m.hex!,
            sets: const <String>[],
            lines: entry.value,
            blender: m.blender,
          ),
    ]);
  }

  void _check() {
    if (revision < 0) {
      throw const CustomCatalogException('revision', 'Negative revision');
    }
    if (sets.length > customMaxSets) {
      throw const CustomCatalogException('sets', 'Too many sets');
    }
    if (markers.length > customMaxMarkers) {
      throw const CustomCatalogException('markers', 'Too many markers');
    }
    final CustomCodeIndex index = CustomCodeIndex();
    final Set<String> uids = <String>{};
    for (final MapEntry<String, CustomMarker> entry in markers.entries) {
      final CustomMarker m = entry.value;
      final String field = 'markers.${entry.key}';
      if (m.code != entry.key) {
        throw CustomCatalogException('$field.code', 'Keyed by another code');
      }
      if (!isCanonicalCustomCode(m.code)) {
        throw CustomCatalogException('$field.code', 'Invalid code');
      }
      if (!index.add(m.code)) {
        throw CustomCatalogException('$field.code', 'Too close to another');
      }
      if (!isCustomMarkerUid(m.uid) || !uids.add(m.uid)) {
        throw CustomCatalogException('$field.uid', 'Invalid or repeated uid');
      }
      if (!isValidCustomMarkerName(m.name)) {
        throw CustomCatalogException('$field.name', 'Invalid name');
      }
      final String? hex = m.hex;
      if (hex != null && normalizeCustomHex(hex) != hex) {
        throw CustomCatalogException('$field.hex', 'Invalid hex');
      }
      if ((hex == null) != (m.source == null)) {
        throw CustomCatalogException('$field.source', 'Hex and source apart');
      }
      if (m.blender && hex != 'ffffff') {
        throw CustomCatalogException('$field.blender', 'Blender not white');
      }
      if (m.ownPending && hex != null) {
        throw CustomCatalogException('$field.ownPending', 'Pending with hex');
      }
    }
    final Set<String> ids = <String>{};
    final Set<String> held = <String>{};
    int memberships = 0;
    for (int i = 0; i < sets.length; i++) {
      final CustomMarkerSet set = sets[i];
      final String field = 'sets[$i]';
      if (!isCustomSetId(set.id) || !ids.add(set.id)) {
        throw CustomCatalogException('$field.id', 'Invalid or repeated id');
      }
      if (!isValidCustomSetName(set.name)) {
        throw CustomCatalogException('$field.name', 'Invalid name');
      }
      if (set.codes.length > customMaxMarkersPerSet) {
        throw CustomCatalogException('$field.codes', 'Too many markers');
      }
      if (set.codes.toSet().length != set.codes.length) {
        throw CustomCatalogException('$field.codes', 'Repeated code');
      }
      for (final String code in set.codes) {
        if (!markers.containsKey(code)) {
          throw CustomCatalogException('$field.codes', 'Unknown code $code');
        }
      }
      held.addAll(set.codes);
      memberships += set.codes.length;
    }
    if (memberships > customMaxMemberships) {
      throw const CustomCatalogException('sets', 'Too many memberships');
    }
    for (final String code in markers.keys) {
      if (!held.contains(code)) {
        throw CustomCatalogException('markers.$code', 'In no set');
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Identifiers.

const String _base36 = '0123456789abcdefghijklmnopqrstuvwxyz';
final RegExp _uidPattern = RegExp(r'^[0-9a-z]{13}$');
final RegExp _setIdPattern = RegExp(r'^s[0-9a-z]{8}$');

/// Whether [uid] has the shape of a custom marker uid: 13 base36 characters.
bool isCustomMarkerUid(String uid) => _uidPattern.hasMatch(uid);

/// Whether [id] has the shape of a set id: `s` plus 8 base36 characters.
bool isCustomSetId(String id) => _setIdPattern.hasMatch(id);

/// Makes new marker uids and set ids. Production uses a secure random
/// source; tests pass a seeded one.
final class CustomIdSource {
  CustomIdSource([math.Random? random])
    : _random = random ?? math.Random.secure();

  final math.Random _random;

  /// A new marker uid not in [taken].
  String markerUid([Set<String> taken = const <String>{}]) =>
      _fresh(13, '', taken);

  /// A new set id not in [taken].
  String setId([Set<String> taken = const <String>{}]) => _fresh(8, 's', taken);

  String _fresh(int length, String prefix, Set<String> taken) {
    while (true) {
      final String id =
          prefix +
          String.fromCharCodes(<int>[
            for (int i = 0; i < length; i++)
              _base36.codeUnitAt(_random.nextInt(_base36.length)),
          ]);
      if (!taken.contains(id)) return id;
    }
  }
}

// ---------------------------------------------------------------------------
// Colour and ownership intent (spec §5.6, Q1).

/// A marker after it got a colour.
final class CustomColoring {
  const CustomColoring(this.marker, {required this.takesOwnership});

  final CustomMarker marker;

  /// Whether its ownership intent turned into ownership: the same operation
  /// adds `custom:CODE` to the owned markers.
  final bool takesOwnership;
}

/// [marker] with the colour [hex] from [source].
///
/// [blender] defaults to the marker's own flag while the colour stays white,
/// and to `false` for any other colour. A blender must be white: anything else
/// throws an [ArgumentError], as does a [hex] that is not six hex digits.
/// A pending ownership intent is used up ([CustomColoring.takesOwnership]);
/// an explicit untick (no intent) is never undone here.
CustomColoring colorCustomMarker(
  CustomMarker marker,
  String hex,
  CustomColorSource source, {
  bool? blender,
  required int atEpochMs,
}) {
  final String? stored = normalizeCustomHex(hex);
  if (stored == null) throw ArgumentError.value(hex, 'hex', 'Not a hex');
  final bool isBlender = blender ?? (marker.blender && stored == 'ffffff');
  if (isBlender && stored != 'ffffff') {
    throw ArgumentError.value(hex, 'hex', 'A blender is white');
  }
  return CustomColoring(
    CustomMarker(
      uid: marker.uid,
      code: marker.code,
      name: marker.name,
      hex: stored,
      source: source,
      blender: isBlender,
      updatedAtEpochMs: atEpochMs,
    ),
    takesOwnership: marker.ownPending,
  );
}

/// A marker after its colour was taken away.
final class CustomUncoloring {
  const CustomUncoloring(this.marker, {required this.releasesOwnership});

  final CustomMarker marker;

  /// Whether `custom:CODE` must leave the owned markers: a marker without
  /// colour is never owned. The intent is kept on the marker instead.
  final bool releasesOwnership;
}

/// [marker] without a colour (and so not a blender). [owned] says whether it
/// is owned now; if so, ownership goes back to being an intent, so it comes
/// back with the next colour.
CustomUncoloring uncolorCustomMarker(
  CustomMarker marker, {
  required bool owned,
  required int atEpochMs,
}) => CustomUncoloring(
  CustomMarker(
    uid: marker.uid,
    code: marker.code,
    name: marker.name,
    ownPending: marker.ownPending || owned,
    updatedAtEpochMs: atEpochMs,
  ),
  releasesOwnership: owned,
);

// ---------------------------------------------------------------------------
// JSON helpers: wrong types become a CustomCatalogException naming the field.

T _field<T>(Map<String, dynamic> json, String key) {
  if (!json.containsKey(key)) {
    throw CustomCatalogException(key, 'Missing');
  }
  return _cast<T>(json[key], key);
}

T _optional<T>(Map<String, dynamic> json, String key, T fallback) =>
    json.containsKey(key) ? _cast<T>(json[key], key) : fallback;

T _cast<T>(Object? value, String key) {
  if (value is T) return value;
  throw CustomCatalogException(key, 'Expected $T');
}

CustomColorSource _source(Object source) {
  try {
    return CustomColorSource.fromJson(source);
  } on FormatException {
    throw const CustomCatalogException('source', 'Unknown source');
  }
}

Map<String, dynamic> _map(Object? value) {
  if (value is Map<String, dynamic>) return value;
  throw const CustomCatalogException('', 'Expected an object');
}

T _nested<T>(String prefix, T Function() read) {
  try {
    return read();
  } on CustomCatalogException catch (e) {
    final String field = e.field.isEmpty ? prefix : '$prefix.${e.field}';
    throw CustomCatalogException(field, e.message);
  }
}
