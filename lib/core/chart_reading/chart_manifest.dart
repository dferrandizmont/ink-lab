import 'dart:math' as math;

import '../custom_marker_codes.dart';
import '../json_value.dart';
import '../model/custom_marker.dart';
import 'readable_chart_layout.dart';

/// Which markers a chart was printed for.
enum ChartPrintMode {
  /// Only the markers without a colour.
  withoutColour,

  /// Every marker of the set (blenders excepted).
  all,
}

/// A manifest that breaks a rule, or a stored one that cannot be read.
final class ChartManifestException extends FormatException {
  const ChartManifestException(super.message);
}

/// One printed box: the code printed on it and the marker it belongs to.
final class ChartBoxRef {
  const ChartBoxRef({required this.code, required this.uid});

  /// The code as it was printed (a later rename does not change it).
  final String code;

  /// The marker's immutable uid: what the box resolves to when it is read.
  final String uid;

  @override
  bool operator ==(Object other) =>
      other is ChartBoxRef && other.code == code && other.uid == uid;

  @override
  int get hashCode => Object.hash(code, uid);

  @override
  String toString() => 'ChartBoxRef($code, $uid)';
}

final RegExp _idPattern = RegExp(r'^[0-9a-f]{12}$');

/// Whether [id] is a manifest id: 48 bits as 12 lower-case hex digits.
bool isChartManifestId(String id) => _idPattern.hasMatch(id);

/// A new manifest id (48 random bits) that is not in [taken]. Production
/// passes `Random.secure()`; tests pass a seeded or scripted source.
String newChartManifestId(math.Random random, Iterable<String> taken) {
  final Set<String> used = taken.toSet();
  while (true) {
    final String id = <String>[
      for (int i = 0; i < 12; i++) random.nextInt(16).toRadixString(16),
    ].join();
    if (!used.contains(id)) return id;
  }
}

/// What a printed chart holds, frozen when it is shared or saved (spec §7.2).
///
/// Immutable: saving the colours of page 1 never moves page 2, pages read in
/// any order and after a restart, and every box resolves by its marker's
/// [ChartBoxRef.uid].
final class ChartManifest with JsonValue {
  ChartManifest({
    required this.id,
    required this.setId,
    required this.createdAtEpochMs,
    this.layoutVersion = readableChartLayoutVersion,
    required this.mode,
    required List<List<ChartBoxRef>> pages,
  }) : pages = List<List<ChartBoxRef>>.unmodifiable(<List<ChartBoxRef>>[
         for (final List<ChartBoxRef> page in pages)
           List<ChartBoxRef>.unmodifiable(page),
       ]) {
    _check();
  }

  /// The manifest for a chart of [entries], in set order, 36 per page.
  factory ChartManifest.print({
    required String id,
    required String setId,
    required int createdAtEpochMs,
    required ChartPrintMode mode,
    required List<ReadableChartEntry> entries,
  }) => ChartManifest(
    id: id,
    setId: setId,
    createdAtEpochMs: createdAtEpochMs,
    mode: mode,
    pages: <List<ChartBoxRef>>[
      for (final List<ReadableChartEntry> page in ReadableChart.paginate(
        entries,
      ))
        <ChartBoxRef>[
          for (final ReadableChartEntry entry in page)
            ChartBoxRef(code: entry.code, uid: entry.uid),
        ],
    ],
  );

  /// The page code strip holds the page index in five bits.
  static const int maxPages = 32;

  /// 48 bits as 12 lower-case hex digits, unique among the stored manifests.
  final String id;

  /// The set it was printed from.
  final String setId;
  final int createdAtEpochMs;

  /// Geometry it was printed with ([readableChartLayoutVersion]).
  final int layoutVersion;
  final ChartPrintMode mode;

  /// The boxes of each page, in print order.
  final List<List<ChartBoxRef>> pages;

  int get pageCount => pages.length;

  void _check() {
    if (!isChartManifestId(id)) {
      throw ChartManifestException('Invalid manifest id "$id"');
    }
    if (!isCustomSetId(setId)) {
      throw ChartManifestException('Invalid set id "$setId"');
    }
    if (layoutVersion != readableChartLayoutVersion) {
      throw ChartManifestException('Unsupported layout $layoutVersion');
    }
    if (pages.isEmpty || pages.length > maxPages) {
      throw const ChartManifestException('A chart has 1 to $maxPages pages');
    }
    final Set<String> uids = <String>{};
    final CustomCodeIndex codes = CustomCodeIndex();
    for (int p = 0; p < pages.length; p++) {
      final List<ChartBoxRef> page = pages[p];
      final bool last = p == pages.length - 1;
      if (page.isEmpty ||
          page.length > ReadableChart.perPage ||
          (!last && page.length != ReadableChart.perPage)) {
        throw ChartManifestException('Page ${p + 1} has ${page.length} boxes');
      }
      for (final ChartBoxRef box in page) {
        if (!isCustomMarkerUid(box.uid) || !uids.add(box.uid)) {
          throw ChartManifestException('Invalid or repeated uid ${box.uid}');
        }
        if (!isCanonicalCustomCode(box.code)) {
          throw ChartManifestException('Invalid code "${box.code}"');
        }
        if (!codes.add(box.code)) {
          throw ChartManifestException('Repeated code "${box.code}"');
        }
      }
    }
  }

  factory ChartManifest.fromJson(Map<String, dynamic> json) {
    T field<T>(String key) {
      final Object? value = json[key];
      if (value is T) return value;
      throw ChartManifestException('Expected $T for "$key"');
    }

    final String modeName = field<String>('mode');
    final ChartPrintMode mode = ChartPrintMode.values.firstWhere(
      (ChartPrintMode m) => m.name == modeName,
      orElse: () => throw ChartManifestException('Unknown mode "$modeName"'),
    );
    return ChartManifest(
      id: field<String>('id'),
      setId: field<String>('setId'),
      createdAtEpochMs: field<int>('createdAt'),
      layoutVersion: field<int>('layoutVersion'),
      mode: mode,
      pages: <List<ChartBoxRef>>[
        for (final Object? page in field<List<dynamic>>('pages'))
          <ChartBoxRef>[for (final Object? box in _list(page)) _box(box)],
      ],
    );
  }

  static List<dynamic> _list(Object? value) {
    if (value is List<dynamic>) return value;
    throw const ChartManifestException('Expected a list of boxes');
  }

  static ChartBoxRef _box(Object? value) {
    if (value is List<dynamic> &&
        value.length == 2 &&
        value[0] is String &&
        value[1] is String) {
      return ChartBoxRef(code: value[0] as String, uid: value[1] as String);
    }
    throw const ChartManifestException('Expected [code, uid]');
  }

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'setId': setId,
    'createdAt': createdAtEpochMs,
    'layoutVersion': layoutVersion,
    'mode': mode.name,
    'pages': <List<List<String>>>[
      for (final List<ChartBoxRef> page in pages)
        <List<String>>[
          for (final ChartBoxRef box in page) <String>[box.code, box.uid],
        ],
    ],
  };
}

/// The manifests worth keeping (spec §7.2): those of sets that still exist
/// (when [liveSetIds] is given), at most [perSet] per set and [total] in
/// all, newest first. On equal dates the later one in [manifests] is newer.
List<ChartManifest> keepChartManifests(
  Iterable<ChartManifest> manifests, {
  Set<String>? liveSetIds,
  int perSet = 3,
  int total = 10,
}) {
  final List<ChartManifest> all = manifests.toList();
  final List<int> order = <int>[for (int i = 0; i < all.length; i++) i]
    ..sort((int a, int b) {
      final int byDate = all[b].createdAtEpochMs.compareTo(
        all[a].createdAtEpochMs,
      );
      return byDate != 0 ? byDate : b.compareTo(a);
    });
  final Map<String, int> kept = <String, int>{};
  final Set<String> ids = <String>{};
  final List<ChartManifest> result = <ChartManifest>[];
  for (final int i in order) {
    final ChartManifest m = all[i];
    if (liveSetIds != null && !liveSetIds.contains(m.setId)) continue;
    if (!ids.add(m.id)) continue;
    final int count = kept[m.setId] ?? 0;
    if (count >= perSet) continue;
    kept[m.setId] = count + 1;
    result.add(m);
    if (result.length == total) break;
  }
  return result;
}
