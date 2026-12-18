part of 'set_qr_payload.dart';

/// The number of images accepted by one import session.
const int setQrMaxImages = 16;

/// The number of incomplete groups retained by one import session.
const int setQrMaxPendingGroups = 8;

/// The byte budget for retained chunk data in one import session.
const int setQrMaxBufferedBytes = 16 * 1024;

/// The outcome of processing the decoded QR texts from one image.
final class SetQrImageResult {
  SetQrImageResult._(
    Map<SetQrGroupKey, SharedSet> completed,
    List<SetQrGroupKey> droppedGroups,
    List<SetSharingException> problems, {
    required this.imageLimitReached,
  }) : completed = Map<SetQrGroupKey, SharedSet>.unmodifiable(completed),
       droppedGroups = List<SetQrGroupKey>.unmodifiable(droppedGroups),
       problems = List<SetSharingException>.unmodifiable(problems);

  final Map<SetQrGroupKey, SharedSet> completed;
  final List<SetQrGroupKey> droppedGroups;
  final List<SetSharingException> problems;

  /// Whether this image was beyond the session's limit.
  final bool imageLimitReached;
}

/// Collects out-of-order parts from decoded images for one import session.
final class SetQrImportSession {
  final Map<SetQrGroupKey, Map<int, SetQrPart>> _pending = {};
  final Map<SetQrGroupKey, Map<int, SetQrPart>> _completed = {};
  final Set<SetQrGroupKey> _refused = {};
  final Set<SetQrGroupKey> _delivered = {};
  int _images = 0;
  int _bufferedBytes = 0;

  /// The part numbers received for each incomplete group.
  Map<SetQrGroupKey, List<int>> get pendingGroups =>
      Map<SetQrGroupKey, List<int>>.unmodifiable({
        for (final entry in _pending.entries)
          entry.key: List<int>.unmodifiable(entry.value.keys.toList()..sort()),
      });

  /// Compressed chunk bytes retained for assembly and duplicate detection.
  int get bufferedBytes => _bufferedBytes;

  /// Adds the texts already decoded from one image. Malformed parts are
  /// reported while the remaining texts in the image are processed.
  SetQrImageResult addImage(Iterable<String> texts) {
    final List<SetQrGroupKey> dropped = <SetQrGroupKey>[];
    final List<SetSharingException> problems = <SetSharingException>[];
    final Map<SetQrGroupKey, SharedSet> completed =
        <SetQrGroupKey, SharedSet>{};
    if (_images == setQrMaxImages) {
      if (_pending.isNotEmpty) _dropOldest(dropped);
      return SetQrImageResult._(
        completed,
        dropped,
        problems,
        imageLimitReached: true,
      );
    }
    _images++;
    for (final String text in texts) {
      try {
        _accept(decodeSetQrPart(text), dropped, completed);
      } on SetSharingException catch (error) {
        problems.add(error);
      }
    }
    return SetQrImageResult._(
      completed,
      dropped,
      problems,
      imageLimitReached: false,
    );
  }

  void _accept(
    SetQrPart part,
    List<SetQrGroupKey> dropped,
    Map<SetQrGroupKey, SharedSet> completed,
  ) {
    final SetQrGroupKey key = part.group;
    if (_refused.contains(key)) {
      throw const SetSharingException('group', 'QR group already refused');
    }
    if (_delivered.contains(key) && !_completed.containsKey(key)) return;
    final Map<int, SetQrPart> group =
        _completed[key] ?? _pending.putIfAbsent(key, () => <int, SetQrPart>{});
    final SetQrPart? previous = group[part.number];
    if (previous != null) {
      if (previous._sameChunk(part)) return;
      _refuse(key);
      completed.remove(key);
      throw const SetSharingException('part', 'Conflicting QR parts');
    }

    group[part.number] = part;
    _bufferedBytes += part._bytes.length;
    if (group.length == key.count) {
      try {
        completed[key] = _assemble(key, group);
      } on SetSharingException {
        _refuse(key);
        rethrow;
      }
      _pending.remove(key);
      _completed[key] = group;
      _delivered.add(key);
    }
    // Keep completed chunks only as long as their replay data fits.
    while (_bufferedBytes > setQrMaxBufferedBytes && _completed.isNotEmpty) {
      _forget(_completed, _completed.keys.first);
    }
    while (_pending.length > setQrMaxPendingGroups ||
        _bufferedBytes > setQrMaxBufferedBytes) {
      _dropOldest(dropped);
    }
  }

  void _dropOldest(List<SetQrGroupKey> dropped) {
    final SetQrGroupKey oldest = _pending.keys.first;
    _forget(_pending, oldest);
    dropped.add(oldest);
  }

  void _refuse(SetQrGroupKey key) {
    _forget(_pending, key);
    _forget(_completed, key);
    _refused.add(key);
  }

  void _forget(
    Map<SetQrGroupKey, Map<int, SetQrPart>> groups,
    SetQrGroupKey key,
  ) {
    final Map<int, SetQrPart>? group = groups.remove(key);
    if (group == null) return;
    for (final SetQrPart part in group.values) {
      _bufferedBytes -= part._bytes.length;
    }
  }
}
