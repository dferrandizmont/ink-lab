import 'dart:async';

import 'artwork_photo_store.dart';
import 'restore_state.dart';
import 'user_data_recovery.dart';

/// What a finished restore replaced.
final class RestoredData {
  const RestoredData(
    this.sections, {
    required this.withFiles,
    required this.customSettled,
  });

  final Set<UserData> sections;

  /// Whether the backup brought the photo files (a ZIP, not a text).
  final bool withFiles;

  /// Whether it replaced the custom markers, or there are none.
  final bool customSettled;

  /// Whether nothing of a restore interrupted before this one can be left:
  /// everything that names photos or that the wishlist follows is new.
  bool get settlesInterruption =>
      withFiles &&
      customSettled &&
      sections.containsAll(const <UserData>{
        UserData.diary,
        UserData.recipes,
        UserData.swatchPhotos,
        UserData.settings,
        UserData.wishlist,
      });
}

/// What is on hold while it is not certain which data is good: a restore that
/// never finished, or a damaged section that refers to photos. Meanwhile no
/// file is deleted, a custom marker operation the app was killed in is not
/// rolled back and the wishlist does not follow the collection.
/// (Temporary copies of the photo picker wait for the next start: one may be in
/// use by then.)
///
/// The one place that starts all of it, in the same order, whether nothing was
/// wrong at startup ([lift]), the user accepts the data on the device
/// ([acceptDeviceData]) or a backup replaced it ([restored]).
final class RecoveryProtection {
  RecoveryProtection({
    required this._references,
    required this._restoreState,
    required this._recovery,
    required bool interruptedRestore,
    required this._recoverCustomMarkers,
    required this._startWishlistSync,
    required this._retryPendingDeletes,
  }) : _interrupted = interruptedRestore {
    _references.cleanupSuspended = suspended;
  }

  final ArtworkPhotoReferences _references;
  final RestoreState? _restoreState;
  final UserDataRecovery? _recovery;
  final Future<void> Function()? _recoverCustomMarkers;
  final void Function() _startWishlistSync;
  final Future<void> Function() _retryPendingDeletes;

  bool _interrupted;
  bool _customRecovered = false;
  bool _syncStarted = false;
  Future<void> _pending = Future<void>.value();

  /// Whether the files and the custom markers are on hold.
  bool get suspended =>
      holds(interruptedRestore: _interrupted, recovery: _recovery);

  static bool holds({
    required bool interruptedRestore,
    required UserDataRecovery? recovery,
  }) => interruptedRestore || (recovery?.photoOwnersDamaged ?? false);

  /// Starts what is on hold and no longer has a reason to be. Each step runs
  /// once, and waits for the one before it: the sync takes its first baseline
  /// after the custom markers are settled.
  Future<void> lift() => _pending = _pending.then((_) async {
    if (suspended) return;
    _references.cleanupSuspended = false;
    if (!_customRecovered) {
      _customRecovered = true;
      try {
        await _recoverCustomMarkers?.call();
      } catch (_) {
        // The journal stays and blocks custom operations until it is solved.
      }
    }
    final Set<UserData> damaged = _recovery?.damaged ?? const <UserData>{};
    if (!_syncStarted &&
        !damaged.contains(UserData.wishlist) &&
        !damaged.contains(UserData.settings)) {
      _syncStarted = true;
      _startWishlistSync();
    }
    try {
      await _retryPendingDeletes();
    } catch (_) {
      // The files stay on the device.
    }
  });

  /// The user goes on with the data as it is: the interrupted restore is
  /// over. Damaged photo owners stay protected. When the mark cannot be
  /// cleared nothing changes, and the next start asks again.
  Future<void> acceptDeviceData() async {
    if (!_interrupted) return;
    try {
      await _restoreState?.clear();
    } catch (_) {
      return;
    }
    _interrupted = false;
    await lift();
  }

  /// A restore finished. Only what it replaced stops being protected, and an
  /// interrupted one is over when nothing of it can be left (the same rule
  /// that clears its mark).
  Future<void> restored(RestoredData data) async {
    if (data.settlesInterruption) _interrupted = false;
    _recovery?.markReplaced(data.sections, withFiles: data.withFiles);
    await _recovery?.settleNotice();
    await lift();
  }
}
