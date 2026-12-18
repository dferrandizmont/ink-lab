import 'dart:async';
import 'dart:math' as math;

import 'package:ink_lab/core/custom_marker_codes.dart';
import 'package:ink_lab/core/custom_marker_source.dart';
import 'package:ink_lab/core/model/custom_marker.dart';

/// A custom catalogue of one set, `Box`, holding [markers] (code to hex, or
/// `null` for a marker without colour) in their order.
CustomCatalog customCatalogOf(
  int revision,
  Map<String, String?> markers, {
  String name = 'Box',
}) => CustomCatalog(
  revision: revision,
  sets: <CustomMarkerSet>[
    if (markers.isNotEmpty)
      CustomMarkerSet(
        id: 'sabcdefgh',
        name: name,
        codes: markers.keys.toList(),
        createdAtEpochMs: 1,
      ),
  ],
  markers: <String, CustomMarker>{
    for (final MapEntry<String, String?> m in markers.entries)
      m.key: CustomMarker(
        uid: m.key.toLowerCase().padRight(13, 'x').substring(0, 13),
        code: m.key,
        name: 'Name ${m.key}',
        hex: m.value,
        source: m.value == null ? null : CustomColorSource.typed,
        updatedAtEpochMs: 1,
      ),
  },
);

/// A [CustomMarkerSource] that publishes [next] once, in the middle of a
/// read: right after `MarkerRepository` takes the custom colours, before the
/// reader gets them back. It makes a "catalogue changed while it was read"
/// race happen on purpose.
final class RacingCustomMarkerSource implements CustomMarkerSource {
  RacingCustomMarkerSource(this._snapshot);

  CustomCatalog _snapshot;

  /// Published once, during the next read of the custom colours.
  CustomCatalog? next;

  // A test source: it lives as long as the test.
  // ignore: close_sinks
  final StreamController<void> _changes = StreamController<void>.broadcast(
    sync: true,
  );

  @override
  CustomCatalog get snapshot {
    final CustomCatalog? pending = next;
    if (pending != null &&
        StackTrace.current.toString().contains('MarkerRepository._custom')) {
      next = null;
      scheduleMicrotask(() {
        _snapshot = pending;
        _changes.add(null);
      });
    }
    return _snapshot;
  }

  @override
  Stream<void> get changes => _changes.stream;
}

/// 2,000 markers with 12-character codes and 40-scalar names of 4-byte
/// characters, 50 sets and 5,000 memberships: the worst case of spec §5.3.
CustomCatalog largestCustomCatalog() {
  final math.Random random = math.Random(7);
  final String name = String.fromCharCodes(
    List<int>.filled(customNameMaxLength, 0x1F58D),
  );
  final List<String> codes = <String>[
    for (int i = 0; i < customMaxMarkers; i++)
      // Twelve characters, the longest code.
      'Q${i.toString().padLeft(10, '0')}X',
  ];
  final CustomIdSource ids = CustomIdSource(random);
  final Set<String> uids = <String>{};
  final Map<String, CustomMarker> markers = <String, CustomMarker>{};
  for (final String code in codes) {
    final String uid = ids.markerUid(uids);
    uids.add(uid);
    markers[code] = CustomMarker(
      uid: uid,
      code: code,
      name: name,
      hex: '0a1b2c',
      source: CustomColorSource.chart,
      updatedAtEpochMs: 1765900000000,
    );
  }
  final Set<String> setIds = <String>{};
  final List<CustomMarkerSet> sets = <CustomMarkerSet>[];
  for (int s = 0; s < customMaxSets; s++) {
    final String id = ids.setId(setIds);
    setIds.add(id);
    // 100 memberships per set: 5,000 in all, every marker in at least one.
    sets.add(
      CustomMarkerSet(
        id: id,
        name: name,
        codes: <String>[
          for (int i = 0; i < 100; i++) codes[(s * 40 + i) % codes.length],
        ],
        createdAtEpochMs: 1765900000000,
      ),
    );
  }
  return CustomCatalog(revision: 0, sets: sets, markers: markers);
}
