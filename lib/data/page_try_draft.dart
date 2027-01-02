import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../core/color_utils.dart' show LabColor;
import '../core/line_art/line_art_engine.dart';
import '../core/line_art/page_warp.dart' show pageTryMaxSide;
import '../core/line_art/paint_state.dart';

/// A marker history slot. [marker] is a single nullable assignment or a map
/// of zone labels to nullable assignments for a grouped edit. A non-null
/// [zone] means the edit only changed marker identities.
typedef PageTryMarkerStep = ({int? zone, Object? marker});

enum PageTryColorDecision { pending, keepColors, startBlank }

/// A page and the marker identities that accompany its RGB paint history.
/// A null history slot means bare paper and an empty id means an unknown
/// marker (for callers restoring a standalone line-art snapshot).
final class PageTryDraft {
  PageTryDraft(
    this.snapshot, {
    required Map<int, String> markers,
    required List<PageTryMarkerStep> undoMarkers,
    required List<PageTryMarkerStep> redoMarkers,
    this.hiddenRedo = 0,
    this.entryId,
    this.basePaintedPhoto,
    this.hasUnsavedChanges = true,
    this.prefillDecision,
    List<PrefilledZone> prefilledZones = const [],
    Map<int, String>? baseline,
    Map<int, int>? baselineColors,
  }) : baseline = baseline == null
           ? null
           : Map<int, String>.unmodifiable(baseline),
       baselineColors = baselineColors == null
           ? null
           : Map<int, int>.unmodifiable(baselineColors),
       markerAssignments = Map<int, String>.unmodifiable(markers),
       prefilledZones = List.unmodifiable(prefilledZones),
       undoMarkers = List<PageTryMarkerStep>.unmodifiable(undoMarkers),
       redoMarkers = List<PageTryMarkerStep>.unmodifiable(redoMarkers);

  factory PageTryDraft.fromSnapshot(LineArtSnapshot snapshot) => PageTryDraft(
    snapshot,
    markers: <int, String>{
      for (final String zone in _colors(snapshot).keys) int.parse(zone): '',
    },
    undoMarkers: _unknownMarkers(snapshot, 'undo', 1),
    redoMarkers: _unknownMarkers(snapshot, 'redo', 2),
  );

  final LineArtSnapshot snapshot;

  /// The marker identities the page started from, the state that leaving it
  /// costs nothing: the colours that came with a new page (none when it began
  /// blank), or what a Diary page held when it was saved. `null` when it is
  /// not known (a draft written before this was kept).
  final Map<int, String>? baseline;

  /// The colour (ARGB) of each painted zone at the same starting point: the
  /// marker may be the same and its colour not (an own colour changed and the
  /// zone painted again). `null` when it is not known.
  final Map<int, int>? baselineColors;

  /// The colour of each painted zone now.
  late final Map<int, int> colors = Map<int, int>.unmodifiable(<int, int>{
    for (final MapEntry<String, int> e in _colors(snapshot).entries)
      int.parse(e.key): e.value,
  });

  /// Whether leaving this page could lose the user's work. Drafts without both
  /// baseline maps cannot establish that the painting matches its starting point.
  bool get hasWorkToLose {
    if (baseline == null || baselineColors == null) return true;
    if (entryId == null && markerAssignments.isEmpty && colors.isEmpty) {
      return false;
    }
    return !mapEquals(baseline, markerAssignments) ||
        !mapEquals(baselineColors, colors);
  }

  /// Stored marker identities with their automatic matching provenance.
  final Map<int, String> markerAssignments;
  late final Map<int, String> markers = Map.unmodifiable({
    for (final entry in markerAssignments.entries)
      entry.key: markerId(entry.value),
  });
  final List<PageTryMarkerStep> undoMarkers;
  final List<PageTryMarkerStep> redoMarkers;
  final PageTryColorDecision? prefillDecision;
  final List<PrefilledZone> prefilledZones;

  // Catalogue IDs begin with a brand ID. The reserved prefix keeps provenance
  // on the same assignment through replacement, undo and redo.
  static const _automaticPrefix = '~';
  static String automaticMarker(String id) => '$_automaticPrefix$id';
  static bool isAutomaticMarker(String assignment) =>
      assignment.startsWith(_automaticPrefix);
  static String markerId(String assignment) =>
      isAutomaticMarker(assignment) ? assignment.substring(1) : assignment;

  /// Pixel redo steps abandoned by a marker-only edit. They remain in the
  /// engine snapshot until the next pixel edit clears them.
  final int hiddenRedo;

  /// The Diary entry an unsaved draft will update.
  final String? entryId;
  final String? basePaintedPhoto;
  final bool hasUnsavedChanges;

  /// Copies the draft with a different Diary link, or clears it with `null`.
  PageTryDraft forEntry(
    String? id, {
    String? basePaintedPhoto,
    bool hasUnsavedChanges = true,
    Map<int, String>? baseline,
    Map<int, int>? baselineColors,
    bool dropBaseline = false,
  }) => PageTryDraft(
    snapshot,
    markers: markerAssignments,
    undoMarkers: undoMarkers,
    redoMarkers: redoMarkers,
    hiddenRedo: hiddenRedo,
    entryId: id,
    basePaintedPhoto: basePaintedPhoto,
    hasUnsavedChanges: hasUnsavedChanges,
    prefillDecision: prefillDecision,
    prefilledZones: prefilledZones,
    baseline: dropBaseline ? null : baseline ?? this.baseline,
    baselineColors: dropBaseline ? null : baselineColors ?? this.baselineColors,
  );

  List<String> get markerIds =>
      markers.values.where((id) => id.isNotEmpty).toSet().toList();

  static Map<String, int> _colors(LineArtSnapshot snapshot) =>
      snapshot.paintState['colors']! as Map<String, int>;

  static List<PageTryMarkerStep> _unknownMarkers(
    LineArtSnapshot snapshot,
    String history,
    int colorIndex,
  ) => <PageTryMarkerStep>[
    for (final step in _pixelHistory(snapshot, history))
      (
        zone: null,
        marker: step.length == 3
            ? step[colorIndex] == null
                  ? null
                  : ''
            : Map<int, String?>.unmodifiable({
                for (var i = 0; i < step.length; i += 3)
                  step[i]!: step[i + colorIndex] == null ? null : '',
              }),
      ),
  ];

  static List<List<int?>> _pixelHistory(
    LineArtSnapshot snapshot,
    String name,
  ) => snapshot.paintState[name]! as List<List<int?>>;

  // The embedded snapshot keeps its own version and checksum. The envelope
  // adds marker history and Diary metadata without changing that format.
  static const int _legacyVersion = 0x49504431; // IPD1
  static const int _legacyIpd2 = 0x49504432; // IPD2
  static const int _version = 0x49504433; // IPD3
  static const int _headerSize = 12;

  // Allow 24 UTF-8 bytes for longer IDs and their automatic-matching prefix,
  // plus the zone label and JSON punctuation.
  static const int _maxMarkerIdBytes = 24;
  static const int _markerEntryBytes = _maxMarkerIdBytes + 14;
  static const int _historyBytes =
      PaintState.maxZonesPerStep * PaintState.maxHistory * _markerEntryBytes;
  // Hidden pixel redo can coexist with a full visible history. The current
  // marker map can have a label per pixel, plus room for the Diary link.
  static const int _maxMetadataBytes =
      2 * _historyBytes +
      pageTryMaxSide * pageTryMaxSide * _markerEntryBytes +
      64 * 1024;

  Future<Uint8List> encode({bool forDiary = false}) =>
      compute(forDiary ? _encodeDiaryPage : _encodeDraft, this);

  static Future<PageTryDraft> decode(Uint8List bytes) =>
      compute(_decode, bytes);

  /// Whether this is a readable IPD2 Diary page that ZIP import can skip.
  static Future<bool> isLegacyIpd2Page(Uint8List bytes) async {
    if (bytes.length <= _headerSize ||
        ByteData.sublistView(bytes).getUint32(0) != _legacyIpd2) {
      return false;
    }
    try {
      return await compute(_checkLegacyIpd2Page, bytes);
    } catch (_) {
      return false;
    }
  }

  static bool _checkLegacyIpd2Page(Uint8List bytes) =>
      _decode(bytes, allowIpd2: true).entryId == null;

  Uint8List _encode({bool forDiary = false}) {
    final List<int> metadata = utf8.encode(
      jsonEncode(<String, Object?>{
        'markers': <String, String>{
          for (final MapEntry<int, String> entry in markerAssignments.entries)
            entry.key.toString(): entry.value,
        },
        'undo': _encodeHistory(undoMarkers),
        'redo': _encodeHistory(redoMarkers),
        if (prefillDecision case final decision?)
          'prefill': {
            'version': 1,
            'decision': decision.name,
            'zones': [
              for (final zone in prefilledZones)
                [
                  zone.zone,
                  zone.colorFraction,
                  zone.color.l,
                  zone.color.a,
                  zone.color.b,
                ],
            ],
          },
        if (hiddenRedo != 0) 'hiddenRedo': hiddenRedo,
        // Only what differs from the markers now, so it costs next to nothing;
        // an empty one says the page is as it started.
        if (!forDiary)
          if (baseline case final Map<int, String> base) ...<String, Object?>{
            'baselineDiff': _baselineDiff(base, markerAssignments),
            if (baselineColors case final Map<int, int> was)
              'baselineColorDiff': _colorDiff(was, colors),
          },
        if (!forDiary && entryId != null) 'entryId': entryId,
        if (!forDiary && entryId != null && basePaintedPhoto != null)
          'basePaintedPhoto': basePaintedPhoto,
        if (!forDiary && entryId != null && !hasUnsavedChanges)
          'hasUnsavedChanges': false,
      }),
    );
    if (metadata.length > _maxMetadataBytes) {
      throw const FormatException('Oversized draft metadata');
    }
    final Uint8List snapshotBytes = snapshot.toBytes();
    final int offset = _headerSize + metadata.length;
    final bytes = Uint8List(offset + snapshotBytes.length)
      ..setRange(_headerSize, offset, metadata)
      ..setRange(offset, offset + snapshotBytes.length, snapshotBytes);
    ByteData.sublistView(bytes)
      ..setUint32(0, _version)
      ..setUint32(4, metadata.length)
      ..setUint32(8, getCrc32(metadata));
    return bytes;
  }

  static Map<String, String?> _baselineDiff(
    Map<int, String> baseline,
    Map<int, String> current,
  ) => <String, String?>{
    for (final MapEntry<int, String> e in baseline.entries)
      if (current[e.key] != e.value) e.key.toString(): e.value,
    for (final int zone in current.keys)
      if (!baseline.containsKey(zone)) zone.toString(): null,
  };

  static Map<String, int?> _colorDiff(Map<int, int> was, Map<int, int> now) =>
      <String, int?>{
        for (final MapEntry<int, int> e in was.entries)
          if (now[e.key] != e.value) e.key.toString(): e.value,
        for (final int zone in now.keys)
          if (!was.containsKey(zone)) zone.toString(): null,
      };

  static Map<int, int>? _readBaselineColors(
    Object? raw,
    Map<int, int> current,
    int zoneCount,
  ) {
    if (raw == null) return null;
    if (raw is! Map<String, Object?>) {
      throw const FormatException('Draft baseline colours');
    }
    final Map<int, int> was = Map<int, int>.of(current);
    for (final MapEntry<String, Object?> e in raw.entries) {
      final int? zone = int.tryParse(e.key);
      final Object? colour = e.value;
      if (zone == null ||
          zone <= 0 ||
          zone > zoneCount ||
          (colour != null &&
              (colour is! int || colour < 0 || colour > 0xFFFFFFFF))) {
        throw const FormatException('Draft baseline colours');
      }
      if (colour == null) {
        was.remove(zone);
      } else {
        was[zone] = colour as int;
      }
    }
    return was;
  }

  static Map<int, String>? _readBaseline(
    Object? raw,
    Map<int, String> current,
    int zoneCount,
  ) {
    if (raw == null) return null;
    if (raw is! Map<String, Object?>) {
      throw const FormatException('Draft baseline');
    }
    final Map<int, String> baseline = Map<int, String>.of(current);
    for (final MapEntry<String, Object?> e in raw.entries) {
      final int? zone = int.tryParse(e.key);
      final Object? id = e.value;
      if (zone == null ||
          zone <= 0 ||
          zone > zoneCount ||
          (id != null &&
              (id is! String || utf8.encode(id).length > _maxMarkerIdBytes))) {
        throw const FormatException('Draft baseline');
      }
      if (id == null) {
        baseline.remove(zone);
      } else {
        baseline[zone] = id as String;
      }
    }
    return baseline;
  }

  /// The Diary revision a draft is based on, or `null` for an unlinked draft.
  /// Throws when the envelope or its checksums cannot be verified.
  static String? peekBasePaintedPhoto(Uint8List bytes) {
    final (version, offset, metadata) = _readEnvelope(bytes);
    if (metadata['markers'] is! Map<String, Object?> ||
        metadata['undo'] is! List<Object?> ||
        metadata['redo'] is! List<Object?>) {
      throw const FormatException('Draft marker history');
    }
    LineArtSnapshot.verifyChecksum(Uint8List.sublistView(bytes, offset));
    final (_, photo, _) = _readDiaryLink(metadata, version);
    return photo;
  }

  /// Every marker id a draft or editable diary page names anywhere in its
  /// marker data: the assignments, the grouped undo and redo history and the
  /// baseline, with the automatic `~` prefix taken off. Only the metadata is
  /// read (the painted snapshot is not decoded), so it is cheap enough to scan
  /// every page for the custom-marker reference inventory. Throws a
  /// [FormatException] for bytes that are not a draft.
  static Set<String> markerIdsIn(Uint8List bytes) {
    final (_, _, metadata) = _readEnvelope(bytes, allowIpd2: true);
    final Set<String> ids = <String>{};
    void walk(Object? value) {
      switch (value) {
        case final String id when id.isNotEmpty:
          final String bare = markerId(id);
          if (bare.isNotEmpty) ids.add(bare);
        case final List<Object?> list:
          list.forEach(walk);
        case final Map<String, Object?> map:
          map.values.forEach(walk);
      }
    }

    for (final String field in const <String>[
      'markers',
      'undo',
      'redo',
      'baselineDiff',
    ]) {
      walk(metadata[field]);
    }
    return ids;
  }

  static (int, int, Map<String, Object?>) _readEnvelope(
    Uint8List bytes, {
    bool allowIpd2 = false,
  }) {
    if (bytes.length <= _headerSize) {
      throw const FormatException('Draft header');
    }
    final ByteData header = ByteData.sublistView(bytes);
    final int version = header.getUint32(0);
    final int metadataLength = header.getUint32(4);
    if (version != _version &&
        version != _legacyVersion &&
        !(allowIpd2 && version == _legacyIpd2)) {
      throw const FormatException('Draft format');
    }
    final int maxMetadataBytes = version == _legacyVersion
        ? 1024 * 1024
        : _maxMetadataBytes;
    if (metadataLength > maxMetadataBytes) {
      throw const FormatException('Oversized draft metadata');
    }
    final int offset = _headerSize + metadataLength;
    if (offset >= bytes.length) {
      throw const FormatException('Draft format');
    }
    final Uint8List metadataBytes = Uint8List.sublistView(
      bytes,
      _headerSize,
      offset,
    );
    if (getCrc32(metadataBytes) != header.getUint32(8)) {
      throw const FormatException('Draft marker checksum');
    }
    final Object? metadata = jsonDecode(utf8.decode(metadataBytes));
    if (metadata is! Map<String, Object?>) {
      throw const FormatException('Draft metadata');
    }
    return (version, offset, metadata);
  }

  static (String?, String?, bool) _readDiaryLink(
    Map<String, Object?> metadata,
    int version,
  ) {
    final Object? entry = metadata['entryId'];
    final Object? photo = metadata['basePaintedPhoto'];
    final Object dirty = metadata['hasUnsavedChanges'] ?? true;
    if ((entry != null &&
            (version != _version || entry is! String || entry.isEmpty)) ||
        (photo != null && (entry == null || photo is! String)) ||
        dirty is! bool) {
      throw const FormatException('Draft Diary revision');
    }
    return (entry as String?, photo as String?, entry == null || dirty);
  }

  static PageTryDraft _decode(Uint8List bytes, {bool allowIpd2 = false}) {
    final (version, offset, metadata) = _readEnvelope(
      bytes,
      allowIpd2: allowIpd2,
    );
    final LineArtSnapshot snapshot = LineArtSnapshot.fromBytes(
      Uint8List.sublistView(bytes, offset),
    );
    // Fully validate the compressed ink and zone count before offering it.
    snapshot.toBytes();
    if (metadata
        case {
          'markers': final Map<String, Object?> rawMarkers,
          'undo': final List<Object?> undo,
          'redo': final List<Object?> redo,
        }
        when rawMarkers.length == _colors(snapshot).length &&
            _colors(snapshot).keys
                .every((zone) => rawMarkers[zone] is String)) {
      final markers = <int, String>{
        for (final entry in rawMarkers.entries)
          int.parse(entry.key): entry.value! as String,
      };
      final Object hidden = metadata['hiddenRedo'] ?? 0;
      final (entryId, basePaintedPhoto, hasUnsavedChanges) = _readDiaryLink(
        metadata,
        version,
      );
      if (hidden is! int ||
          hidden < 0 ||
          hidden > redo.length ||
          undo.length + redo.length - hidden > PaintState.maxHistory) {
        throw const FormatException('Draft redo history');
      }
      final grouped = version != _legacyVersion;
      final undoMarkers = _decodeHistory(
        snapshot,
        'undo',
        undo,
        markers,
        1,
        grouped,
      );
      final redoMarkers = _decodeHistory(
        snapshot,
        'redo',
        redo,
        markers,
        2,
        grouped,
      );
      if (redoMarkers.take(hidden).any((step) => step.zone != null)) {
        throw const FormatException('Draft redo history');
      }
      final (decision, prefilledZones) = _decodePrefill(
        metadata['prefill'],
        snapshot.zoneCount,
      );
      return PageTryDraft(
        snapshot,
        markers: markers,
        undoMarkers: undoMarkers,
        redoMarkers: redoMarkers,
        hiddenRedo: hidden,
        entryId: entryId,
        basePaintedPhoto: basePaintedPhoto,
        hasUnsavedChanges: hasUnsavedChanges,
        prefillDecision: decision,
        prefilledZones: prefilledZones,
        baseline: _readBaseline(
          metadata['baselineDiff'],
          markers,
          snapshot.zoneCount,
        ),
        baselineColors: metadata['baselineDiff'] == null
            ? null
            : _readBaselineColors(metadata['baselineColorDiff'], <int, int>{
                for (final MapEntry<String, int> e in _colors(snapshot).entries)
                  int.parse(e.key): e.value,
              }, snapshot.zoneCount),
      );
    }
    throw const FormatException('Draft marker history');
  }

  static (PageTryColorDecision?, List<PrefilledZone>) _decodePrefill(
    Object? metadata,
    int zoneCount,
  ) {
    if (metadata == null) return (null, const []);
    if (metadata
        case {
          'version': 1,
          'decision': final String name,
          'zones': final List<Object?> zones,
        }
        when zones.isNotEmpty && zones.length <= PaintState.maxZonesPerStep) {
      final decision = PageTryColorDecision.values.asNameMap()[name];
      if (decision == null) throw const FormatException('Draft color decision');
      final seen = <int>{};
      final prefilled = <PrefilledZone>[];
      for (final zone in zones) {
        if (zone
            case [
              final int id,
              final num fraction,
              final num l,
              final num a,
              final num b,
            ]
            when id > 0 &&
                id <= zoneCount &&
                seen.add(id) &&
                fraction >= 0.6 &&
                fraction <= 1 &&
                l >= 0 &&
                l <= 100 &&
                a >= -128 &&
                a <= 127 &&
                b >= -128 &&
                b <= 127) {
          prefilled.add(
            PrefilledZone(
              id,
              fraction.toDouble(),
              LabColor(l.toDouble(), a.toDouble(), b.toDouble()),
            ),
          );
        } else {
          throw const FormatException('Draft prefilled zone');
        }
      }
      return (decision, prefilled);
    }
    throw const FormatException('Draft prefill metadata');
  }

  static List<Object?> _encodeHistory(List<PageTryMarkerStep> history) => [
    for (final (:zone, :marker) in history) _encodeStep(zone, marker),
  ];

  static Object? _encodeStep(int? zone, Object? marker) {
    final encoded = marker is Map<int, String?>
        ? {
            for (final entry in marker.entries)
              entry.key.toString(): entry.value,
          }
        : marker;
    return zone == null ? encoded : <Object?>[zone, encoded];
  }

  static List<PageTryMarkerStep> _decodeHistory(
    LineArtSnapshot snapshot,
    String name,
    List<Object?> history,
    Map<int, String> markers,
    int colorIndex,
    bool grouped,
  ) {
    final pixels = _pixelHistory(snapshot, name);
    if (history.length > pixels.length + PaintState.maxHistory) {
      throw const FormatException('Oversized draft marker history');
    }
    final painted = markers.keys.toSet();
    final steps = <PageTryMarkerStep>[];
    var remaining = pixels.length;
    for (final entry in history.reversed) {
      if (entry case [final int zone, final String marker]
          when painted.contains(zone)) {
        steps.add((zone: zone, marker: marker));
        continue;
      }
      if (entry case [final int zone, final Map<String, Object?> raw]
          when grouped) {
        final group = _decodeGroup(raw);
        if (!group.containsKey(zone) ||
            group.entries.any(
              (e) => !painted.contains(e.key) || e.value == null,
            )) {
          throw const FormatException('Draft marker-only group');
        }
        steps.add((zone: zone, marker: group));
        continue;
      }
      if (remaining == 0) throw const FormatException('Draft marker history');
      final List<int?> pixel = pixels[--remaining];
      if (grouped && entry is Map<String, Object?>) {
        final group = _decodeGroup(entry);
        final affected = <int>{};
        for (var i = 0; i < pixel.length; i += 3) {
          final zone = pixel[i]!;
          affected.add(zone);
          final hasColor = pixel[i + colorIndex] != null;
          if (!group.containsKey(zone) || (group[zone] != null) != hasColor) {
            throw const FormatException('Draft marker group');
          }
          if (hasColor) {
            painted.add(zone);
          } else {
            painted.remove(zone);
          }
        }
        if (group.entries.any(
          (e) =>
              !affected.contains(e.key) &&
              (!painted.contains(e.key) || e.value == null),
        )) {
          throw const FormatException('Draft marker group');
        }
        steps.add((zone: null, marker: group));
        continue;
      }
      if (pixel.length != 3) throw const FormatException('Draft marker group');
      final int zone = pixel.first!;
      if (pixel[colorIndex] == null && entry == null) {
        painted.remove(zone);
        steps.add((zone: null, marker: null));
      } else if (pixel[colorIndex] != null && entry is String) {
        painted.add(zone);
        steps.add((zone: null, marker: entry));
      } else {
        throw const FormatException('Draft marker history');
      }
    }
    if (remaining != 0) throw const FormatException('Draft marker history');
    return steps.reversed.toList();
  }

  static Map<int, String?> _decodeGroup(Map<String, Object?> raw) {
    if (raw.length < 2 || raw.length > PaintState.maxZonesPerStep) {
      throw const FormatException('Draft marker group size');
    }
    final markers = <int, String?>{};
    for (final entry in raw.entries) {
      final zone = int.tryParse(entry.key);
      final id = entry.value;
      if (zone == null ||
          zone <= 0 ||
          '$zone' != entry.key ||
          (id != null && id is! String)) {
        throw const FormatException('Draft marker group entry');
      }
      markers[zone] = id as String?;
    }
    return Map.unmodifiable(markers);
  }
}

/// One private draft under Application Support. The session orders access.
final class PageTryDraftStore {
  PageTryDraftStore({
    Future<Directory> Function()? directory,
    Future<PageTryDraft> Function(Uint8List)? decode,
  }) : _directory = directory ?? getApplicationSupportDirectory,
       _decode = decode ?? PageTryDraft.decode;

  final Future<Directory> Function() _directory;
  final Future<PageTryDraft> Function(Uint8List) _decode;
  static const String folderName = 'page_try';
  static const String fileName = 'draft.bin';
  static const MethodChannel _backup = MethodChannel('ink_lab/page_try_draft');

  Future<File> _file() async =>
      File('${(await _directory()).path}/$folderName/$fileName');

  Future<PageTryDraft?> read() async {
    final File file = await _file();
    final Uint8List? bytes = await _readBytes(file);
    if (bytes == null) return null;
    try {
      return await _decode(bytes);
    } catch (_) {
      return null;
    }
  }

  /// The photo and editable page names the stored
  /// draft is based on, without changing anything on disk. `null` when the
  /// folder could not be read, or while a write is on its way and its names are
  /// not on disk yet, so callers keep every file.
  Future<Set<String>?> referencedNames() async {
    if (_writes > 0) return null;
    try {
      final File file = await _file();
      final names = <String>{};
      // Check the temporary path first, in case a write renames it to draft.bin.
      for (final File candidate in [File('${file.path}.tmp'), file]) {
        final Uint8List? bytes = await _readBytes(candidate);
        if (bytes == null) continue;
        final String? name = await compute(
          PageTryDraft.peekBasePaintedPhoto,
          bytes,
        );
        if (name != null) names.add(name);
      }
      return names;
    } catch (_) {
      return null;
    }
  }

  /// The marker ids the stored draft names anywhere (assignments, history,
  /// baseline; see [PageTryDraft.markerIdsIn]), the temporary copy of a
  /// write included. A missing file names none. A file that exists but
  /// cannot be read or parsed throws: the custom code lock must not take it
  /// for a missing one, so it fails closed.
  Future<Set<String>> markerIdsInUse() async {
    final Set<String> ids = <String>{};
    final File file = await _file();
    for (final File candidate in [File('${file.path}.tmp'), file]) {
      final Uint8List? bytes = await _readBytes(candidate);
      if (bytes != null) ids.addAll(PageTryDraft.markerIdsIn(bytes));
    }
    return ids;
  }

  static Future<Uint8List?> _readBytes(File file) async {
    try {
      return await file.readAsBytes();
    } on PathNotFoundException {
      return null;
    }
  }

  /// Moves when a write starts and when it ends: the draft may name other
  /// files from then on. Shared, because the page that paints and the diary
  /// each have a store over the same file.
  int get revision => _revision;
  static int _revision = 0;

  /// The writes on their way, from the moment the page is encoded.
  static int _writes = 0;

  Future<void> write(PageTryDraft page) async {
    _writes++;
    _revision++;
    try {
      final Uint8List bytes = await page.encode();
      final File file = await _file();
      await file.parent.create(recursive: true);
      if (Platform.isIOS) {
        await _backup.invokeMethod<void>('excludeFromBackup');
      }
      final File temporary = File('${file.path}.tmp');
      try {
        await temporary.writeAsBytes(bytes, flush: true);
        await temporary.rename(file.path);
      } finally {
        await _delete(temporary);
      }
    } finally {
      _writes--;
      _revision++;
    }
  }

  Future<void> clear() async {
    final File file = await _file();
    await _delete(File('${file.path}.tmp'));
    await _delete(file);
  }

  static Future<void> _delete(File file) async {
    if (await file.exists()) await file.delete();
  }
}

Uint8List _encodeDraft(PageTryDraft draft) => draft._encode();

Uint8List _encodeDiaryPage(PageTryDraft draft) => draft._encode(forDiary: true);
