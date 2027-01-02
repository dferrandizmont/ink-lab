import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';

import '../support/photo_fixture.dart';
import 'fixtures.dart';

/// A protection that records its steps.
final class _Session {
  _Session({required bool interrupted, Set<UserData> damaged = const {}}) {
    recovery.markSetAside(damaged);
    protection = RecoveryProtection(
      references: references,
      restoreState: RestoreState(_MarkStore(this)),
      recovery: recovery,
      interruptedRestore: interrupted,
      recoverCustomMarkers: () async {
        expect(references.cleanupSuspended, isFalse);
        await Future<void>.delayed(Duration.zero);
        steps.add('custom markers');
      },
      startWishlistSync: () => steps.add('wishlist sync'),
      retryPendingDeletes: () async => steps.add('deletes'),
    );
  }

  final ArtworkPhotoReferences references = ArtworkPhotoReferences.of(
    InMemoryArtworkPhotoStore(),
  );
  final UserDataRecovery recovery = UserDataRecovery();
  final List<String> steps = <String>[];
  bool failClear = false;
  int clears = 0;
  late final RecoveryProtection protection;
}

/// Where the mark is kept: it counts the clears and can refuse them.
final class _MarkStore implements KeyValueStore {
  _MarkStore(this.session);
  final _Session session;

  @override
  Future<void> remove(String key) async {
    session.clears++;
    if (session.failClear) throw const FileSystemException('read-only');
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const List<String> all = <String>[
    'custom markers',
    'wishlist sync',
    'deletes',
  ];

  test('with nothing wrong the steps run in order, and only once', () async {
    final _Session s = _Session(interrupted: false);
    expect(s.references.cleanupSuspended, isFalse);
    await Future.wait(<Future<void>>[s.protection.lift(), s.protection.lift()]);
    // Retrying the deletes again is harmless; the rest is not repeated.
    expect(s.steps, <String>[...all, 'deletes']);
    await s.protection.acceptDeviceData();
    expect(s.clears, 0);
  });

  test('an interrupted restore holds everything until accepted', () async {
    final _Session s = _Session(interrupted: true);
    await s.protection.lift();
    expect(s.references.cleanupSuspended, isTrue);
    expect(s.steps, isEmpty);

    await s.protection.acceptDeviceData();
    expect(s.clears, 1);
    expect(s.references.cleanupSuspended, isFalse);
    expect(s.steps, all);
    await s.protection.acceptDeviceData();
    expect(s.clears, 1);
    expect(s.steps, all);
  });

  test('a mark that cannot be cleared changes nothing', () async {
    final _Session s = _Session(interrupted: true)..failClear = true;
    await s.protection.acceptDeviceData();
    expect(s.protection.suspended, isTrue);
    expect(s.references.cleanupSuspended, isTrue);
    expect(s.steps, isEmpty);
  });

  test('accepting keeps damaged photo owners protected', () async {
    final _Session s = _Session(
      interrupted: true,
      damaged: <UserData>{UserData.recipes},
    );
    await s.protection.acceptDeviceData();
    expect(s.clears, 1);
    expect(s.references.cleanupSuspended, isTrue);
    expect(s.steps, isEmpty);
  });

  RestoredData zip(Set<UserData> sections, {bool customSettled = true}) =>
      RestoredData(sections, withFiles: true, customSettled: customSettled);

  test('a restore lifts only what it replaced', () async {
    final _Session s = _Session(
      interrupted: false,
      damaged: <UserData>{UserData.diary, UserData.recipes, UserData.wishlist},
    );
    await s.protection.restored(zip(<UserData>{UserData.diary}));
    expect(s.references.cleanupSuspended, isTrue);
    expect(s.steps, isEmpty);

    await s.protection.restored(zip(<UserData>{UserData.recipes}));
    expect(s.references.cleanupSuspended, isFalse);
    expect(s.steps, <String>['custom markers', 'deletes']);

    await s.protection.restored(zip(<UserData>{UserData.wishlist}));
    expect(s.steps, <String>[
      'custom markers',
      'deletes',
      'wishlist sync',
      'deletes',
    ]);
  });

  test('an interrupted restore ends only with a whole backup', () async {
    final Set<UserData> every = UserData.values.toSet();
    for (final (String why, RestoredData data) in <(String, RestoredData)>[
      (
        'a text brings no photos',
        RestoredData(every, withFiles: false, customSettled: true),
      ),
      ('custom markers left', zip(every, customSettled: false)),
      for (final UserData missing in <UserData>[
        UserData.diary,
        UserData.recipes,
        UserData.swatchPhotos,
        UserData.settings,
        UserData.wishlist,
      ])
        ('no ${missing.name}', zip(every.difference(<UserData>{missing}))),
    ]) {
      final _Session s = _Session(interrupted: true);
      await s.protection.restored(data);
      expect(s.references.cleanupSuspended, isTrue, reason: why);
      expect(s.steps, isEmpty, reason: why);
      await s.protection.restored(zip(every));
      expect(s.references.cleanupSuspended, isFalse, reason: why);
      expect(s.steps, all, reason: why);
    }
  });

  test('a section without a copy of its original stays damaged', () async {
    final UserDataRecovery recovery = UserDataRecovery();
    await recovery.preserve(
      UserData.diary,
      () async => throw const FileSystemException('full'),
      onFailure: () {},
    );
    recovery.markReplaced(<UserData>{UserData.diary}, withFiles: true);
    expect(recovery.photoOwnersDamaged, isTrue);
  });

  group('a real restore', () {
    Future<(Harness, RecoveryProtection, BackupService)> device(
      Set<UserData> damaged, {
      bool interrupted = false,
    }) async {
      final Harness h = await harness();
      final UserDataRecovery recovery = UserDataRecovery()
        ..markSetAside(damaged);
      final RestoreState state = RestoreState(InMemoryKeyValueStore());
      if (interrupted) await state.start();
      final RecoveryProtection protection = RecoveryProtection(
        references: ArtworkPhotoReferences.of(h.photos),
        restoreState: state,
        recovery: recovery,
        interruptedRestore: interrupted,
        recoverCustomMarkers: null,
        startWishlistSync: () {},
        retryPendingDeletes: h.artworkDiary.retryPendingDeletes,
      );
      final BackupService base = h.backup();
      h.photos.put('old.jpg', sampleJpeg());
      await h.artworkDiary.save(
        ArtworkEntry(
          id: 'old',
          title: 'Old',
          date: DateTime(2026),
          photos: const <String>['old.jpg'],
          createdAtEpochMs: 1,
        ),
      );
      return (
        h,
        protection,
        BackupService(
          appSettings: base.appSettings,
          savedPalettes: base.savedPalettes,
          history: base.history,
          aiSettings: base.aiSettings,
          ownColors: base.ownColors,
          wishlist: base.wishlist,
          dried: base.dried,
          artworkDiary: base.artworkDiary,
          ideaFavorites: base.ideaFavorites,
          recipes: base.recipes,
          markerExtras: base.markerExtras,
          restoreState: state,
          recoveryProtection: protection,
        ),
      );
    }

    test('deletes at last the photos it replaced', () async {
      final (h, protection, backup) = await device(<UserData>{UserData.diary});
      await backup.importJson(
        '{"version":1,"artworkDiary":[]}',
        acceptedPages: <String>{},
      );
      expect(protection.suspended, isFalse);
      expect(h.photos.names, isEmpty);
    });

    test('by text keeps the photos the damaged data named', () async {
      final (h, protection, backup) = await device(<UserData>{UserData.diary});
      await backup.importJson('{"version":1,"artworkDiary":[]}');
      expect(h.artworkDiary.entries, isEmpty);
      expect(h.photos.names, <String>{'old.jpg'});
      expect(protection.suspended, isTrue);
      // A file brings the photos it needs.
      await backup.importJson(
        '{"version":1,"artworkDiary":[]}',
        acceptedPages: <String>{},
      );
      expect(protection.suspended, isFalse);
      expect(h.photos.names, isEmpty);
    });

    test('by text or in part leaves an interrupted one pending', () async {
      final (h, protection, backup) = await device(
        const <UserData>{},
        interrupted: true,
      );
      final String whole = h.backup().exportJson();
      Future<bool> pending() => backup.restoreState!.isPending();
      await backup.importJson(whole);
      expect((protection.suspended, await pending()), (true, true));
      await backup.importJson(
        '{"version":1,"artworkDiary":[]}',
        acceptedPages: <String>{},
      );
      expect((protection.suspended, await pending()), (true, true));
      expect(h.photos.names, <String>{'old.jpg'});

      await backup.importJson(whole, acceptedPages: <String>{});
      expect((protection.suspended, await pending()), (false, false));
    });

    test('keeps them while another owner is still damaged', () async {
      final (h, protection, backup) = await device(<UserData>{
        UserData.diary,
        UserData.swatchPhotos,
      });
      await backup.importJson(
        '{"version":1,"artworkDiary":[]}',
        acceptedPages: <String>{},
      );
      expect(protection.suspended, isTrue);
      expect(h.photos.names, <String>{'old.jpg'});
      await backup.importJson(
        '{"version":1,"swatchPhotos":{}}',
        acceptedPages: <String>{},
      );
      expect(protection.suspended, isFalse);
      expect(h.photos.names, isEmpty);
    });

    test('a refused backup changes nothing', () async {
      final (_, protection, backup) = await device(
        const <UserData>{},
        interrupted: true,
      );
      await expectLater(
        backup.importJson('{"version":1,"artworkDiary":7}'),
        throwsA(isA<BackupFormatException>()),
      );
      expect(protection.suspended, isTrue);
      expect(await backup.restoreState!.isPending(), isTrue);
    });
  });
}
