import 'zone_map.dart';

/// An edit would advance the revision beyond [PaintState.maxRevision].
final class PaintRevisionLimitException implements Exception {
  const PaintRevisionLimitException();

  @override
  String toString() => 'The paint revision limit was reached.';
}

/// Paint colors and a bounded edit history for a single fixed [ZoneMap].
final class PaintState {
  PaintState();

  /// The maximum number of undo and redo steps combined.
  static const int maxHistory = 200;

  /// The maximum number of zones in one grouped fill.
  static const int maxZonesPerStep = ZoneMap.maxBackgroundZones;

  /// The largest revision that can be represented exactly in JSON clients.
  static const int maxRevision = 0x1fffffffffffff;

  final _colors = <int, int>{};
  final _undo = <List<_PaintChange>>[];
  final _redo = <List<_PaintChange>>[];
  int _revision = 0;

  /// Increases on each effective paint, erase, undo or redo.
  int get revision => _revision;

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// Distinct ARGB colors currently on the page, sorted by numeric value.
  List<int> get usedColors => _colors.values.toSet().toList()..sort();

  /// The opaque ARGB color of [zone], or null for paper or ink.
  int? colorForZone(int zone) => _colors[zone];

  /// Paints a positive label with an opaque ARGB color. Returns whether it
  /// changed. Use a label belonging to this page's fixed zone map.
  bool paintZone(int zone, int color) {
    RangeError.checkValueInInterval(color, 0xff000000, 0xffffffff, 'color');
    return _edit(zone, color);
  }

  /// Restores the paper in a positive label. Returns whether it changed.
  bool eraseZone(int zone) => _edit(zone, null);

  /// Paints every background zone as one edit and returns the changed labels.
  List<int> fillBackground(ZoneMap zones, int color) {
    RangeError.checkValueInInterval(color, 0xff000000, 0xffffffff, 'color');
    final changes = [
      for (final zone in zones.backgroundZones)
        if (colorForZone(zone) != color)
          (zone: zone, before: colorForZone(zone), after: color),
    ];
    if (changes.isEmpty) return const [];
    _record(changes);
    return [for (final change in changes) change.zone];
  }

  /// Paints the labels and their individual colors as one edit.
  List<int> paintZones(Map<int, int> colors) {
    RangeError.checkValueInInterval(
      colors.length,
      0,
      maxZonesPerStep,
      'length',
    );
    final changes = <_PaintChange>[];
    for (final MapEntry(key: zone, value: color) in colors.entries) {
      RangeError.checkValueInInterval(zone, 1, 0x7fffffff, 'zone');
      RangeError.checkValueInInterval(color, 0xff000000, 0xffffffff, 'color');
      final before = colorForZone(zone);
      if (before != color) {
        changes.add((zone: zone, before: before, after: color));
      }
    }
    if (changes.isEmpty) return const [];
    _record(changes);
    return [for (final change in changes) change.zone];
  }

  /// Undoes the last edit and returns its changed zones.
  List<int> undo() => _move(_undo, _redo, undoing: true);

  /// Reapplies the last undone edit and returns its changed zones.
  List<int> redo() => _move(_redo, _undo, undoing: false);

  List<int> _move(
    List<List<_PaintChange>> from,
    List<List<_PaintChange>> to, {
    required bool undoing,
  }) {
    if (from.isEmpty) return const [];
    _checkRevision();
    final changes = from.removeLast();
    to.add(changes);
    _apply(changes, undoing: undoing);
    return [for (final change in changes) change.zone];
  }

  /// Drops the oldest undo steps, keeping at most [length].
  void retainUndoHistory(int length) {
    if (_undo.length > length) _undo.removeRange(0, _undo.length - length);
  }

  bool _edit(int zone, int? color) {
    if (zone <= 0) {
      throw RangeError.value(zone, 'zone', 'Expected a positive zone label.');
    }
    final previous = colorForZone(zone);
    if (previous == color) return false;
    _record([(zone: zone, before: previous, after: color)]);
    return true;
  }

  void _record(List<_PaintChange> changes) {
    _checkRevision();
    _redo.clear();
    if (_undo.length == maxHistory) _undo.removeAt(0);
    _undo.add(changes);
    _apply(changes, undoing: false);
  }

  void _checkRevision() {
    if (_revision == maxRevision) throw const PaintRevisionLimitException();
  }

  void _apply(List<_PaintChange> changes, {required bool undoing}) {
    for (final change in changes) {
      final color = undoing ? change.before : change.after;
      if (color == null) {
        _colors.remove(change.zone);
      } else {
        _colors[change.zone] = color;
      }
    }
    _revision++;
  }

  /// Takes a JSON-compatible snapshot of colors, history and revision.
  Map<String, Object> toJson() => {
    'colors': {
      for (final entry in _colors.entries) entry.key.toString(): entry.value,
    },
    'undo': _encodeHistory(_undo),
    'redo': _encodeHistory(_redo),
    'revision': revision,
  };

  /// Restores a snapshot from [toJson]. Throws [FormatException] for invalid
  /// fields or history that conflicts with the current colors. Zone labels
  /// refer to the same fixed map used to create it.
  factory PaintState.fromJson(Map<String, Object?> json) {
    final rawColors = json['colors'];
    final revision = json['revision'];
    if (json.length != 4 ||
        rawColors is! Map<String, Object?> ||
        revision is! int ||
        revision < 0 ||
        revision > maxRevision) {
      throw const FormatException('Invalid paint state');
    }
    final state = PaintState().._revision = revision;
    for (final entry in rawColors.entries) {
      final zone = int.tryParse(entry.key);
      final color = entry.value;
      if (zone == null ||
          zone <= 0 ||
          zone.toString() != entry.key ||
          color is! int ||
          !_isOpaque(color)) {
        throw const FormatException('Invalid zone color');
      }
      state._colors[zone] = color;
    }
    _decodeHistory(json['undo'], state._undo, maxHistory);
    _decodeHistory(json['redo'], state._redo, maxHistory - state._undo.length);
    _validateHistory(state._colors, state._undo, undoing: true);
    _validateHistory(state._colors, state._redo, undoing: false);
    return state;
  }
}

typedef _PaintChange = ({int zone, int? before, int? after});

bool _isOpaque(int color) => color >= 0xff000000 && color <= 0xffffffff;

// Each edit is one array of (label, before, after) triples. The original
// single-zone encoding is a one-triple array.
List<List<int?>> _encodeHistory(List<List<_PaintChange>> history) => [
  for (final step in history)
    [
      for (final change in step) ...[change.zone, change.before, change.after],
    ],
];

void _decodeHistory(
  Object? value,
  List<List<_PaintChange>> history,
  int limit,
) {
  if (value is! List<Object?> || value.length > limit) {
    throw const FormatException('Invalid paint history');
  }
  for (final step in value) {
    if (step is! List<Object?> ||
        step.isEmpty ||
        step.length % 3 != 0 ||
        step.length > PaintState.maxZonesPerStep * 3) {
      throw const FormatException('Invalid paint history step');
    }
    final changes = <_PaintChange>[];
    final seen = <int>{};
    for (var i = 0; i < step.length; i += 3) {
      final (zone, before, after) = (step[i], step[i + 1], step[i + 2]);
      if (zone is! int ||
          zone <= 0 ||
          !seen.add(zone) ||
          before == after ||
          (before != null && (before is! int || !_isOpaque(before))) ||
          (after != null && (after is! int || !_isOpaque(after)))) {
        throw const FormatException('Invalid paint history change');
      }
      changes.add((zone: zone, before: before as int?, after: after as int?));
    }
    history.add(changes);
  }
}

void _validateHistory(
  Map<int, int> colors,
  List<List<_PaintChange>> history, {
  required bool undoing,
}) {
  // Only zones touched by the retained history need a simulated color.
  final simulated = <int, int?>{};
  for (final step in history.reversed) {
    for (final change in step) {
      final current = simulated.putIfAbsent(
        change.zone,
        () => colors[change.zone],
      );
      final (expected, next) = undoing
          ? (change.after, change.before)
          : (change.before, change.after);
      if (current != expected) {
        throw const FormatException('Paint history conflicts with zone colors');
      }
      simulated[change.zone] = next;
    }
  }
}
