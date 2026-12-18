import 'dart:async';

import 'model/custom_marker.dart';

/// Where the catalogue gets the user's custom markers from (spec
/// `docs/ideas/custom-markers.md` §5.4).
///
/// The implementation that stores them lives in the data layer; the core only
/// reads the current snapshot and hears about changes.
abstract interface class CustomMarkerSource {
  /// The custom catalogue in force now. A change publishes a new snapshot with
  /// a higher [CustomCatalog.revision]; a snapshot is never changed in place.
  CustomCatalog get snapshot;

  /// Fires after [snapshot] changed. It may replay to a new listener: a
  /// listener compares revisions instead of counting events.
  Stream<void> get changes;
}

/// A [CustomMarkerSource] held in memory: tests, previews, and the app until
/// the stored repository exists.
final class InMemoryCustomMarkerSource implements CustomMarkerSource {
  InMemoryCustomMarkerSource([CustomCatalog? initial])
    : _snapshot = initial ?? CustomCatalog.empty;

  final StreamController<void> _controller = StreamController<void>.broadcast(
    sync: true,
  );
  CustomCatalog _snapshot;

  @override
  CustomCatalog get snapshot => _snapshot;

  @override
  Stream<void> get changes => _controller.stream;

  /// Publishes [catalog] as the new snapshot. Its revision is raised above the
  /// current one when it is not already higher, so revisions only grow.
  void publish(CustomCatalog catalog) {
    _snapshot = catalog.revision > _snapshot.revision
        ? catalog
        : catalog.copyWith(revision: _snapshot.revision + 1);
    _controller.add(null);
  }
}
