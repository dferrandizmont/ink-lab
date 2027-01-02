import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodCall, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/app_version.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/model/custom_marker.dart' show customBrandId;
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/data/preferences_file_recovery.dart';
import 'package:ink_lab/ui/pages/settings/backup_file_io.dart';
import 'package:ink_lab/ui/pages/settings/backup_section.dart';
import 'package:ink_lab/ui/pages/settings/settings_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/editable_page.dart';
import '../../support/fake_backup_file_io.dart';
import '../../support/l10n.dart';
import '../../support/photo_fixture.dart';

MarkerRepository _markers() =>
    MarkerRepository(loadAsset: (String path) => File(path).readAsStringSync());

final Uint8List _jpeg = sampleJpeg();

ArtworkEntry _entry(String id, List<String> photos, {String? painted}) =>
    ArtworkEntry(
      id: id,
      title: 'Painting $id',
      date: DateTime(2026, 10, 30),
      photos: photos,
      paintedPhoto: painted,
      createdAtEpochMs: 1,
    );

/// A backup archive with [document] (a version 1 document with one diary
/// entry by default) and one photo.
Uint8List _archive({
  String photo = 'new.jpg',
  Uint8List? photoBytes,
  Map<String, Object?>? document,
}) {
  final Archive archive = Archive()
    ..addFile(
      ArchiveFile.string(
        'manifest.json',
        jsonEncode(<String, Object>{
          'format': 'ink-lab-backup',
          'version': 1,
          'appVersion': appVersion,
          'photos': 1,
        }),
      ),
    )
    ..addFile(
      ArchiveFile.string(
        'backup.json',
        jsonEncode(
          document ??
              <String, Object>{
                'version': 1,
                'artworkDiary': <Object>[
                  <String, Object>{
                    'id': 'from-file',
                    'title': 'From the file',
                    'date': '2026-10-30',
                    'photos': <String>[photo],
                    'createdAtEpochMs': 1,
                  },
                ],
              },
        ),
      ),
    )
    ..addFile(ArchiveFile.bytes('photos/$photo', photoBytes ?? _jpeg));
  return ZipEncoder().encodeBytes(archive);
}

/// A store whose values cannot be removed.
final class _StuckStore implements KeyValueStore {
  final InMemoryKeyValueStore _inner = InMemoryKeyValueStore();

  @override
  Future<void> remove(String key) async =>
      throw const FileSystemException('read-only');

  @override
  Future<bool?> getBool(String key) => _inner.getBool(key);

  @override
  Future<void> setBool(String key, bool value) => _inner.setBool(key, value);

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Env {
  _Env(this.scope, this.photos, this.io);
  final AppScope scope;
  final InMemoryArtworkPhotoStore photos;
  final FakeBackupFileIo io;
}

Future<_Env> _pump(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  double width = 390,
  double textScale = 1.0,
  CustomMarkerRepository? customMarkers,
  UserDataRecovery? recovery,
  RestoreState? restoreState,
  bool interruptedRestore = false,
}) async {
  tester.view.physicalSize = Size(width, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final InMemoryArtworkPhotoStore photos = InMemoryArtworkPhotoStore();
  final FakeBackupFileIo io = FakeBackupFileIo();
  late AppScope scope;
  scope = AppScope.inMemory(
    markers: _markers(),
    artworkDiary: StoredArtworkDiaryRepository(
      InMemoryKeyValueStore(),
      photos: photos,
      storage: InMemoryArtworkDiaryStorage(),
    ),
    customMarkers: customMarkers,
    dataRecovery: recovery,
    restoreState: restoreState,
    interruptedRestore: interruptedRestore,
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Builder(
            builder: (BuildContext context) =>
                BackupSection(scope: AppScope.of(context), fileIo: io),
          ),
        ),
      ),
    ),
  );
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return _Env(scope, photos, io);
}

String _describe(Object? error) => error is FlutterError
    ? error.diagnostics.map((DiagnosticsNode n) => n.toStringDeep()).join(' | ')
    : '$error';

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Finder _inDialog(String text) =>
    find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

ButtonStyleButton _button(WidgetTester tester, String key) =>
    tester.widget<ButtonStyleButton>(
      find.descendant(
        of: _key(key),
        matching: find.byWidgetPredicate((Widget w) => w is ButtonStyleButton),
      ),
    );

void main() {
  setUpAll(loadAppFonts);

  testWidgets(
    'a backup during recovery warns and does not advance the backup date',
    (tester) async {
      final recovery = UserDataRecovery();
      await recovery.preserve(UserData.diary, () async {}, onFailure: () {});
      final env = await _pump(tester, recovery: recovery);
      await tester.tap(_key('settings-backup-file-save'));
      await settleBackupWork(tester);
      expect(env.io.sharedBytes, isNotNull);
      expect(find.text(l10n.settingsBackupDamagedData), findsOneWidget);
      expect(env.scope.settings.lastBackupAt, isNull);
    },
  );

  testWidgets(
    'startup combines damage and an interrupted restore in one notice',
    (tester) async {
      final recovery = UserDataRecovery();
      await recovery.preserve(UserData.diary, () async {}, onFailure: () {});
      tester.platformDispatcher.localeTestValue = const Locale('en');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      final scope = AppScope.inMemory(
        markers: _markers(),
        dataRecovery: recovery,
        interruptedRestore: true,
        child: const InkLabApp(),
      );
      await tester.pumpWidget(scope);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.textContaining(l10n.startupDataDamaged(l10n.ideasDiarySegment)),
        findsOneWidget,
      );
      expect(
        find.textContaining(l10n.startupRestoreInterrupted),
        findsOneWidget,
      );
      expect(find.text(l10n.settingsRestoreBackupFile), findsOneWidget);
      // Two ways out only; the copy by text stays in Settings.
      expect(find.text(l10n.settingsImportBackup), findsNothing);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
        findsNWidgets(2),
      );
      await tester.tap(find.text(l10n.pageTryContinue));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  group('an interrupted restore', () {
    /// The app over the same storage, as each start opens it.
    Future<AppScope> start(
      WidgetTester tester, {
      required RestoreState state,
      required ArtworkDiaryRepository diary,
      UserDataRecovery? recovery,
    }) async {
      tester.platformDispatcher.localeTestValue = const Locale('en');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      final AppScope scope = AppScope.inMemory(
        key: UniqueKey(),
        markers: _markers(),
        artworkDiary: diary,
        settingsState: AppSettingsState(onboardingCompleted: true),
        dataRecovery: recovery,
        restoreState: state,
        interruptedRestore: await state.isPending(),
        child: const InkLabApp(),
      );
      await tester.pumpWidget(scope);
      await tester.pumpAndSettle();
      return scope;
    }

    (InMemoryArtworkPhotoStore, ArtworkDiaryRepository) newDiary() {
      final InMemoryArtworkPhotoStore photos = InMemoryArtworkPhotoStore();
      return (
        photos,
        StoredArtworkDiaryRepository(
          InMemoryKeyValueStore(),
          photos: photos,
          storage: InMemoryArtworkDiaryStorage(),
        ),
      );
    }

    /// Saves an entry with a new photo and deletes it again.
    Future<bool> photoGoes(
      InMemoryArtworkPhotoStore photos,
      ArtworkDiaryRepository diary,
    ) async {
      photos.put('later.jpg', _jpeg);
      await diary.save(_entry('later', <String>['later.jpg']));
      await diary.delete('later');
      return !photos.names.contains('later.jpg');
    }

    testWidgets('ends in the session when the user continues', (
      WidgetTester tester,
    ) async {
      final RestoreState state = RestoreState(InMemoryKeyValueStore());
      await state.start();
      final (photos, diary) = newDiary();
      final AppScope scope = await start(tester, state: state, diary: diary);
      expect(find.text(l10n.startupRestoreInterrupted), findsOneWidget);

      await tester.tap(find.text(l10n.pageTryContinue));
      await tester.pumpAndSettle();
      expect(await state.isPending(), isFalse);
      expect(await photoGoes(photos, diary), isTrue);

      // A marker that joins the collection leaves the wishlist again.
      const String id = 'ohuhu_oahu:B08';
      final WishlistOwnershipSync sync = scope.wishlistSync!;
      await scope.wishlist.add(id);
      await driveAsync(tester, () => sync.idle);
      await scope.settings.addExtraMarkerIds(<String>{id});
      await driveAsync(tester, () => sync.idle);
      expect(scope.wishlist.ids, isEmpty);

      await start(tester, state: state, diary: diary);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('keeps damaged photo owners protected when continuing', (
      WidgetTester tester,
    ) async {
      final RestoreState state = RestoreState(InMemoryKeyValueStore());
      await state.start();
      final UserDataRecovery recovery = UserDataRecovery();
      await recovery.preserve(UserData.diary, () async {}, onFailure: () {});
      final (photos, diary) = newDiary();
      await start(tester, state: state, diary: diary, recovery: recovery);
      await tester.tap(find.text(l10n.pageTryContinue));
      await tester.pumpAndSettle();
      expect(await state.isPending(), isFalse);
      expect(await photoGoes(photos, diary), isFalse);
    });

    testWidgets('stays when its mark cannot be cleared', (
      WidgetTester tester,
    ) async {
      final RestoreState state = RestoreState(_StuckStore());
      await state.start();
      final (photos, diary) = newDiary();
      await start(tester, state: state, diary: diary);
      await tester.tap(find.text(l10n.pageTryContinue));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(await photoGoes(photos, diary), isFalse);

      await start(tester, state: state, diary: diary);
      expect(find.text(l10n.startupRestoreInterrupted), findsOneWidget);
    });

    testWidgets('stays when the new restore does not finish', (
      WidgetTester tester,
    ) async {
      final RestoreState state = RestoreState(InMemoryKeyValueStore());
      await state.start();
      final (photos, diary) = newDiary();
      await start(tester, state: state, diary: diary);
      // No file picker in tests: the restore fails on the settings page.
      await tester.tap(find.text(l10n.settingsRestoreBackupFile));
      await settleBackupWork(tester);
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(await state.isPending(), isTrue);
      expect(await photoGoes(photos, diary), isFalse);
    });

    testWidgets('ends with a complete restore, without a restart', (
      WidgetTester tester,
    ) async {
      final RestoreState state = RestoreState(InMemoryKeyValueStore());
      await state.start();
      final UserDataRecovery recovery = UserDataRecovery();
      await recovery.preserve(UserData.diary, () async {}, onFailure: () {});
      final _Env env = await _pump(
        tester,
        recovery: recovery,
        restoreState: state,
        interruptedRestore: true,
      );
      env.photos.put('old.jpg', _jpeg);
      await env.scope.artworkDiary.save(_entry('old', <String>['old.jpg']));
      // Everything a backup of the app carries, with its one entry.
      env.io.pick = pickOf(
        _archive(
          document: <String, Object?>{
            'version': 1,
            'appSettings': <String, Object?>{'brand': 'ohuhu_oahu'},
            'wishlist': <Object?>[],
            'swatchPhotos': <String, Object?>{},
            'blendRecipes': <Object?>[],
            'artworkDiary': <Object?>[
              _entry('from-file', <String>['new.jpg']).toJson(),
            ],
          },
        ),
      );

      // Cancelled first: nothing changes.
      await tester.tap(_key('settings-backup-file-restore'));
      await settleBackupWork(tester);
      await tester.tap(_inDialog(l10n.settingsCancel));
      await settleBackupWork(tester);
      expect(await state.isPending(), isTrue);
      expect(await photoGoes(env.photos, env.scope.artworkDiary), isFalse);

      await tester.tap(_key('settings-backup-file-restore'));
      await settleBackupWork(tester);
      await tester.tap(_inDialog(l10n.settingsImportConfirm));
      await settleBackupWork(tester);
      expect(await state.isPending(), isFalse);
      // What waited is deleted now, and so is what goes from here on.
      expect(env.photos.names, <String>{'new.jpg'});
      expect(await photoGoes(env.photos, env.scope.artworkDiary), isTrue);
    });
  });

  group('the notice of data set aside', () {
    /// What a start reads about it.
    Future<UserDataRecovery> read(KeyValueStore store) async {
      final UserDataRecovery recovery = UserDataRecovery();
      await recovery.loadSetAside(store);
      await recovery.loadNotice(store);
      return recovery;
    }

    Future<KeyValueStore> lost() async {
      final InMemoryKeyValueStore store = InMemoryKeyValueStore();
      await UserDataRecovery().rememberSetAside(store, preferencesFileSections);
      return store;
    }

    Future<void> open(WidgetTester tester, KeyValueStore store) async {
      tester.platformDispatcher.localeTestValue = const Locale('en');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      await tester.pumpWidget(
        AppScope.inMemory(
          key: UniqueKey(),
          markers: _markers(),
          dataRecovery: await read(store),
          child: const InkLabApp(),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('comes back when the restore it led to was not made', (
      WidgetTester tester,
    ) async {
      final KeyValueStore store = await lost();
      await open(tester, store);
      // No file picker in tests: nothing is restored.
      await tester.tap(find.text(l10n.settingsRestoreBackupFile));
      await settleBackupWork(tester);
      expect(find.byType(SettingsPage), findsOneWidget);

      await open(tester, store);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect((await read(store)).photoOwnersDamaged, isTrue);
      // Closing it is reading it.
      await tester.tap(_inDialog(l10n.commonClose));
      await tester.pumpAndSettle();
      await open(tester, store);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('ends with a restore of what it told', (
      WidgetTester tester,
    ) async {
      final KeyValueStore store = await lost();
      final _Env env = await _pump(tester, recovery: await read(store));
      env.photos.put('a.jpg', _jpeg);
      await env.scope.artworkDiary.save(_entry('e1', <String>['a.jpg']));

      // A backup of a few sections: the rest is told again.
      env.io.pick = pickOf(
        _archive(
          document: <String, Object?>{
            'version': 1,
            'wishlist': <Object?>[],
            'artworkDiary': <Object?>[
              _entry('from-file', <String>['new.jpg']).toJson(),
            ],
          },
        ),
      );
      Future<void> restore() async {
        await tester.tap(_key('settings-backup-file-restore'));
        await settleBackupWork(tester);
        await tester.tap(_inDialog(l10n.settingsImportConfirm));
        await settleBackupWork(tester);
      }

      await restore();
      expect(
        (await read(store)).unrecovered,
        preferencesFileSections.difference(<UserData>{UserData.wishlist}),
      );

      await tester.tap(_key('settings-backup-file-save'));
      await settleBackupWork(tester);
      env.io.pick = pickOf(env.io.sharedBytes!);
      await restore();
      // The printed charts are in no backup: nothing is left to tell.
      expect((await read(store)).unrecovered, isEmpty);
      await open(tester, store);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('does not promise a copy that was not kept', (
      WidgetTester tester,
    ) async {
      final InMemoryKeyValueStore store = InMemoryKeyValueStore();
      await UserDataRecovery().rememberSetAside(store, <UserData>{
        UserData.wishlist,
      }, copied: false);
      await open(tester, store);
      expect(
        _inDialog(l10n.startupDataDamagedCopiesFailed(l10n.wishlistTitle)),
        findsOneWidget,
      );
    });
  });

  testWidgets('restoring from the startup notice opens a whole page', (
    tester,
  ) async {
    final recovery = UserDataRecovery();
    await recovery.preserve(UserData.diary, () async {}, onFailure: () {});
    tester.platformDispatcher.localeTestValue = const Locale('en');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(
      AppScope.inMemory(
        markers: _markers(),
        dataRecovery: recovery,
        child: const InkLabApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.settingsRestoreBackupFile));
    await tester.pumpAndSettle();
    final Finder page = find.byType(SettingsPage);
    expect(page, findsOneWidget);
    expect(ScaffoldMessenger.maybeOf(tester.element(page)), isNotNull);
    expect(
      Scaffold.maybeOf(tester.element(page))?.hasAppBar,
      isTrue,
      reason: 'the page has a surface, a way back and room for messages',
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(page, findsNothing);
  });

  test('the backup file is named after the day', () {
    expect(
      backupFileName(DateTime(2026, 11, 1)),
      'ink-lab-backup-2026-11-01.zip',
    );
    expect(
      backupFileName(DateTime(2026, 12, 31)),
      'ink-lab-backup-2026-12-31.zip',
    );
  });

  testWidgets('keeps the clipboard backup and adds the two file buttons', (
    WidgetTester tester,
  ) async {
    await _pump(tester);

    // The file is the primary action of the card; the copy by text is
    // folded, so it is not in the way.
    expect(find.text(l10n.settingsSaveBackupFile), findsOneWidget);
    expect(find.text(l10n.settingsRestoreBackupFile), findsOneWidget);
    expect(find.text(l10n.settingsBackupFileCaption), findsOneWidget);
    expect(find.text(l10n.settingsBackupTextTitle), findsOneWidget);
    expect(find.text(l10n.settingsExportBackup), findsNothing);
    expect(find.text(l10n.settingsImportBackup), findsNothing);

    await tester.tap(find.text(l10n.settingsBackupTextTitle));
    await tester.pumpAndSettle();

    expect(find.text(l10n.settingsExportBackup), findsOneWidget);
    expect(find.text(l10n.settingsImportBackup), findsOneWidget);
  });

  testWidgets('the copy by text is exported from the folded block', (
    WidgetTester tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await _pump(tester);
    await tester.tap(find.text(l10n.settingsBackupTextTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.settingsExportBackup));
    await tester.pumpAndSettle();

    expect(copied, isNotNull);
    final Map<String, Object?> backup =
        jsonDecode(copied!) as Map<String, Object?>;
    expect(backup['version'], 1);
    expect(find.text(l10n.settingsBackupExported), findsOneWidget);
  });

  testWidgets(
    'saving builds the ZIP with the photos and opens the share sheet',
    (WidgetTester tester) async {
      final _Env env = await _pump(tester);
      env.photos.put('a.jpg', _jpeg);
      await env.scope.artworkDiary.save(_entry('e1', <String>['a.jpg']));

      await tester.tap(_key('settings-backup-file-save'));
      await settleBackupWork(tester);

      expect(
        env.io.sharedName,
        matches(RegExp(r'^ink-lab-backup-\d{4}-\d{2}-\d{2}\.zip$')),
      );
      final Archive zip = ZipDecoder().decodeBytes(env.io.sharedBytes!);
      expect(
        zip.files.map((ArchiveFile f) => f.name),
        containsAll(<String>['manifest.json', 'backup.json', 'photos/a.jpg']),
      );
      // Nothing is left running: the progress is gone and no error showed.
      expect(_key('settings-backup-file-progress'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets('shows progress while it works and blocks a second tap', (
    WidgetTester tester,
  ) async {
    final _Env env = await _pump(tester);
    env.io.shareGate = Completer<void>();

    await tester.tap(_key('settings-backup-file-save'));
    await tester.pump();
    await tester.pump();

    expect(find.text(l10n.settingsBackupFileSaving), findsOneWidget);
    // Both buttons are off while the backup is being made.
    expect(_button(tester, 'settings-backup-file-save').onPressed, isNull);
    expect(_button(tester, 'settings-backup-file-restore').onPressed, isNull);

    env.io.shareGate!.complete();
    await settleBackupWork(tester);
    expect(find.text(l10n.settingsBackupFileSaving), findsNothing);
  });

  testWidgets('reports photos omitted from a saved or restored ZIP', (
    WidgetTester tester,
  ) async {
    final _Env env = await _pump(tester);
    final Uint8List broken = Uint8List.fromList([0xff, 0xd8, 0xff]);
    env.photos.put('bad.jpg', broken);
    await env.scope.artworkDiary.save(_entry('old', ['bad.jpg']));

    await tester.tap(_key('settings-backup-file-save'));
    await settleBackupWork(tester);
    expect(_inDialog(l10n.settingsBackupMissingPhotos(1)), findsOneWidget);
    expect(env.io.sharedBytes, isNull);
    await tester.tap(_inDialog(l10n.settingsBackupPartialShare));
    await settleBackupWork(tester);
    expect(env.io.sharedBytes, isNotNull);
    final String notice = l10n.settingsBackupPhotosOmitted(1);

    env.io.pick = pickOf(_archive(photoBytes: broken));
    await tester.tap(_key('settings-backup-file-restore'));
    await settleBackupWork(tester);
    await tester.tap(_inDialog(l10n.settingsImportConfirm));
    await settleBackupWork(tester);
    expect(env.scope.artworkDiary.entries.single.id, 'from-file');
    expect(await env.photos.read('new.jpg'), isNull);
    expect(
      find.text('${l10n.settingsBackupImported}. $notice'),
      findsOneWidget,
    );
  });

  testWidgets(
    'a lost editable page is asked about, and sharing moves the backup date',
    (WidgetTester tester) async {
      final _Env env = await _pump(tester);
      final DateTime before = DateTime(2026, 11, 2);
      await env.scope.settings.setLastBackupAt(before);
      env.photos.put('page.jpg', _jpeg);
      await env.scope.artworkDiary.save(
        _entry('e1', <String>['page.jpg'], painted: 'page.jpg'),
      );

      await tester.tap(_key('settings-backup-file-save'));
      await settleBackupWork(tester);
      expect(find.text(l10n.settingsBackupPartialTitle), findsOneWidget);
      expect(_inDialog(l10n.settingsBackupMissingPages(1)), findsOneWidget);
      expect(env.io.sharedBytes, isNull);

      await tester.tap(_inDialog(l10n.settingsBackupPartialShare));
      await settleBackupWork(tester);
      expect(env.io.sharedBytes, isNotNull);
      // The page is gone for good: waiting for a whole backup would ask for
      // one for ever.
      expect(env.scope.settings.lastBackupAt!.isAfter(before), isTrue);
      expect(_key('settings-backup-file-progress'), findsNothing);
    },
  );

  testWidgets('cancelling an incomplete backup shares nothing', (
    WidgetTester tester,
  ) async {
    final _Env env = await _pump(tester);
    await env.scope.artworkDiary.save(
      _entry('e1', <String>['a.jpg', 'page.jpg'], painted: 'page.jpg'),
    );

    await tester.tap(_key('settings-backup-file-save'));
    await settleBackupWork(tester);
    expect(
      _inDialog(
        '${l10n.settingsBackupMissingPhotos(2)} '
        '${l10n.settingsBackupMissingPages(1)}',
      ),
      findsOneWidget,
    );
    await tester.tap(_inDialog(l10n.settingsCancel));
    await settleBackupWork(tester);
    expect(env.io.sharedBytes, isNull);
    expect(env.io.sharedName, isNull);
    expect(env.scope.settings.lastBackupAt, isNull);
    expect(find.byType(SnackBar), findsNothing);
    expect(_button(tester, 'settings-backup-file-save').onPressed, isNotNull);
  });

  testWidgets(
    'the question before a restore says which local pages would be lost',
    (WidgetTester tester) async {
      final _Env env = await _pump(tester);
      env.photos.put('mine.jpg', _jpeg);
      await driveAsync(
        tester,
        () async => env.scope.artworkDiary.save(
          _entry('from-file', <String>['mine.jpg'], painted: 'mine.jpg'),
          editablePage: await editablePageFixture(),
        ),
      );
      // The backup was made when the page and another photo were gone.
      env.io.pick = pickOf(
        _archive(
          document: <String, Object?>{
            'version': 1,
            'artworkDiary': <Object?>[
              _entry('from-file', <String>[
                'new.jpg',
                'gone.jpg',
              ], painted: 'new.jpg').toJson(),
            ],
          },
        ),
      );

      await tester.tap(_key('settings-backup-file-restore'));
      await settleBackupWork(tester);
      expect(
        find.textContaining(
          '${l10n.settingsBackupMissingPhotos(1)} '
          '${l10n.settingsRestoreLosesPages(1)}',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(l10n.settingsRestoreConfirmBody),
        findsOneWidget,
      );

      // Cancelling keeps the page; an old or partial file still restores.
      await tester.tap(_inDialog(l10n.settingsCancel));
      await settleBackupWork(tester);
      expect(
        await driveAsync(
          tester,
          () => env.scope.artworkDiary.editablePage('from-file'),
        ),
        isNotNull,
      );
      await tester.tap(_key('settings-backup-file-restore'));
      await settleBackupWork(tester);
      await tester.tap(_inDialog(l10n.settingsImportConfirm));
      await settleBackupWork(tester);
      expect(env.scope.artworkDiary.entries.single.photos, <String>[
        'new.jpg',
        'gone.jpg',
      ]);
      expect(env.scope.artworkDiary.entries.single.paintedPhoto, isNull);
    },
  );

  testWidgets('a share sheet that fails shows a clear message', (
    WidgetTester tester,
  ) async {
    final _Env env = await _pump(tester);
    env.io.shareError = const FileSystemException('disk full');

    await tester.tap(_key('settings-backup-file-save'));
    await settleBackupWork(tester);

    expect(find.text(l10n.settingsBackupFileSaveFailed), findsOneWidget);
    expect(_key('settings-backup-file-progress'), findsNothing);
  });

  // The file of these tests is a backup from before custom markers: with
  // them on (1.8.0) the confirmation says they stay; with them off (the 1.7
  // build) it is the plain text.
  for (final bool custom in <bool>[true, false]) {
    testWidgets(
      'restoring asks first, then brings the data and the photos back '
      '(custom markers ${custom ? 'on' : 'off'})',
      (WidgetTester tester) async {
        MarkerBrand.debugOfferCustom = custom;
        addTearDown(() => MarkerBrand.debugOfferCustom = null);
        final _Env env = await _pump(tester);
        // A photo the file does not have: it goes with the replaced entry.
        env.photos.put('old.jpg', _jpeg);
        await env.scope.artworkDiary.save(_entry('old', <String>['old.jpg']));
        env.io.pick = pickOf(_archive());

        await tester.tap(_key('settings-backup-file-restore'));
        await settleBackupWork(tester);

        // The confirmation says the photos come back and the others go.
        expect(find.text(l10n.settingsImportConfirmTitle), findsOneWidget);
        expect(
          find.text(
            custom
                ? '${l10n.settingsRestoreConfirmBody}\n\n'
                      '${l10n.backupKeepsCustom}'
                : l10n.settingsRestoreConfirmBody,
          ),
          findsOneWidget,
        );
        expect(l10n.settingsRestoreConfirmBody, contains('photos'));
        expect(env.scope.artworkDiary.entries.single.id, 'old');

        await tester.tap(_inDialog(l10n.settingsImportConfirm));
        await settleBackupWork(tester);

        expect(env.scope.artworkDiary.entries.single.id, 'from-file');
        expect(await env.photos.read('new.jpg'), _jpeg);
        expect(await env.photos.read('old.jpg'), isNull);
        expect(find.text(l10n.settingsBackupFileRestored), findsOneWidget);
        expect(_key('settings-backup-file-progress'), findsNothing);
      },
    );
  }

  testWidgets(
    'a cancelled share sheet and a restore do not count as a backup, a '
    'saved one does',
    (WidgetTester tester) async {
      final _Env env = await _pump(tester);
      await env.scope.artworkDiary.save(_entry('old', <String>[]));
      env.io.shareCompleted = false;

      // Share sheet closed without a target: nothing was saved.
      await tester.tap(_key('settings-backup-file-save'));
      await settleBackupWork(tester);
      expect(env.scope.settings.lastBackupAt, isNull);

      // Restoring brings data in; it is not a copy of the data.
      env.io.pick = pickOf(_archive());
      await tester.tap(_key('settings-backup-file-restore'));
      await settleBackupWork(tester);
      await tester.tap(_inDialog(l10n.settingsImportConfirm));
      await settleBackupWork(tester);
      expect(env.scope.artworkDiary.entries.single.id, 'from-file');
      expect(env.scope.settings.lastBackupAt, isNull);
      expect(find.text(l10n.settingsNoBackupYet), findsOneWidget);

      // A share that goes through is a backup.
      env.io.shareCompleted = true;
      await tester.tap(_key('settings-backup-file-save'));
      await settleBackupWork(tester);
      final DateTime? saved = env.scope.settings.lastBackupAt;
      expect(saved, isNotNull);
      expect(find.text(l10n.settingsLastBackup(saved!)), findsOneWidget);

      // And restoring afterwards does not move that date.
      env.io.pick = pickOf(_archive());
      await tester.tap(_key('settings-backup-file-restore'));
      await settleBackupWork(tester);
      await tester.tap(_inDialog(l10n.settingsImportConfirm));
      await settleBackupWork(tester);
      expect(env.scope.settings.lastBackupAt, saved);
    },
  );

  testWidgets('declining the question leaves everything as it was', (
    WidgetTester tester,
  ) async {
    final _Env env = await _pump(tester);
    env.photos.put('old.jpg', _jpeg);
    await env.scope.artworkDiary.save(_entry('old', <String>['old.jpg']));
    env.io.pick = pickOf(_archive());

    await tester.tap(_key('settings-backup-file-restore'));
    await settleBackupWork(tester);
    await tester.tap(_inDialog(l10n.settingsCancel));
    await settleBackupWork(tester);

    expect(env.scope.artworkDiary.entries.single.id, 'old');
    expect(await env.photos.read('old.jpg'), _jpeg);
    expect(await env.photos.read('new.jpg'), isNull);
    expect(find.byType(SnackBar), findsNothing);
    expect(_key('settings-backup-file-progress'), findsNothing);
  });

  testWidgets('a cancelled picker does nothing', (WidgetTester tester) async {
    final _Env env = await _pump(tester);
    env.io.pick = null;

    await tester.tap(_key('settings-backup-file-restore'));
    await settleBackupWork(tester);

    expect(env.io.picks, 1);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(_key('settings-backup-file-progress'), findsNothing);
  });

  testWidgets('a file that is not a ZIP is refused before any question', (
    WidgetTester tester,
  ) async {
    final _Env env = await _pump(tester);
    env.io.pick = pickOf(Uint8List.fromList(utf8.encode('{"version": 1}')));

    await tester.tap(_key('settings-backup-file-restore'));
    await settleBackupWork(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(l10n.settingsBackupFileNotZip), findsOneWidget);
  });

  testWidgets('the copy the picker made is discarded, even on a refusal', (
    WidgetTester tester,
  ) async {
    final _Env env = await _pump(tester);
    int discards = 0;
    env.io.pick = BackupFilePick(
      name: 'notes.zip',
      length: 14,
      read: () async => Uint8List.fromList(utf8.encode('{"version": 1}')),
      discard: () async => discards++,
    );

    await tester.tap(_key('settings-backup-file-restore'));
    await settleBackupWork(tester);

    expect(find.text(l10n.settingsBackupFileNotZip), findsOneWidget);
    expect(discards, 1);
  });

  testWidgets('a file that is too big is refused without being read', (
    WidgetTester tester,
  ) async {
    final _Env env = await _pump(tester);
    env.io.pick = BackupFilePick(
      name: 'huge.zip',
      length: BackupArchiveService.defaultMaxArchiveBytes + 1,
      read: () async => fail('a file that is too big must not be read'),
    );

    await tester.tap(_key('settings-backup-file-restore'));
    await settleBackupWork(tester);

    expect(find.text(l10n.settingsBackupFileTooLarge), findsOneWidget);
  });

  testWidgets('an archive the app refuses leaves the data alone and says why', (
    WidgetTester tester,
  ) async {
    final _Env env = await _pump(tester);
    env.photos.put('old.jpg', _jpeg);
    await env.scope.artworkDiary.save(_entry('old', <String>['old.jpg']));
    // A photo that is not an image.
    env.io.pick = pickOf(
      _archive(photoBytes: Uint8List.fromList(utf8.encode('not an image'))),
    );

    await tester.tap(_key('settings-backup-file-restore'));
    await settleBackupWork(tester);

    // The whole archive is checked before the question: no question for an
    // archive that would be refused.
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(l10n.settingsBackupFileNotAPhoto), findsOneWidget);
    expect(env.scope.artworkDiary.entries.single.id, 'old');
    expect(await env.photos.read('old.jpg'), _jpeg);
    expect(_key('settings-backup-file-progress'), findsNothing);
  });

  group('the message of every refusal', () {
    test('has its own text in all six languages', () {
      final List<AppLocalizations> all = <AppLocalizations>[
        l10n,
        ...l10nTranslated,
      ];
      for (final AppLocalizations t in all) {
        final Map<BackupArchiveReason?, String> messages =
            <BackupArchiveReason?, String>{
              for (final BackupArchiveReason reason
                  in BackupArchiveReason.values)
                reason: backupArchiveMessage(
                  t,
                  BackupArchiveException('x', reason: reason),
                ),
              null: backupArchiveMessage(t, const BackupArchiveException('x')),
            };
        for (final MapEntry<BackupArchiveReason?, String> entry
            in messages.entries) {
          expect(
            entry.value,
            isNotEmpty,
            reason: '${t.localeName} ${entry.key}',
          );
          expect(entry.value.length, lessThan(90));
        }
        // The reasons that mean different things say different things.
        expect(
          <String>{
            for (final BackupArchiveReason reason in BackupArchiveReason.values)
              messages[reason]!,
          }.length,
          greaterThanOrEqualTo(7),
          reason: t.localeName,
        );
      }
    });

    test('an exception without a reason shows what it says', () {
      expect(
        backupArchiveMessage(
          l10n,
          const BackupArchiveException('nope', field: 'artworkDiary'),
        ),
        l10n.settingsImportFailed('nope (artworkDiary)'),
      );
    });
  });

  testWidgets(
    'the file buttons fit at 360 dp with big text in every language',
    (WidgetTester tester) async {
      for (final String code in <String>['en', 'es', 'de', 'fr', 'pt', 'it']) {
        await _pump(tester, locale: Locale(code), width: 360, textScale: 1.3);
        final Object? error = tester.takeException();
        expect(error, isNull, reason: '$code ${_describe(error)}');
        final AppLocalizations t = lookupAppLocalizations(Locale(code));
        for (final String label in <String>[
          t.settingsSaveBackupFile,
          t.settingsRestoreBackupFile,
        ]) {
          final Finder text = find.text(label);
          expect(text, findsOneWidget, reason: '$code $label');
          final RenderBox box = tester.renderObject(text);
          // One line: a label never wraps.
          expect(box.size.height, lessThan(30), reason: '$code $label');
        }
      }
    },
  );

  group('custom markers (spec §5.7.5)', () {
    const Map<String, Object?> section = <String, Object?>{
      'version': 1,
      'sets': <Object?>[
        <String, Object?>{
          'id': 's12345678',
          'name': 'Box',
          'createdAt': 1,
          'codes': <String>['ZQX9'],
        },
      ],
      'markers': <Object?>[
        <String, Object?>{
          'uid': 'z9y8x7w6v5u4t',
          'code': 'ZQX9',
          'name': 'Zzyzx Fixture',
          'hex': '0a1b2c',
          'source': 'typed',
          'updatedAt': 1,
        },
      ],
    };

    Future<_Env> pumpWithSet(WidgetTester tester) async {
      MarkerBrand.debugOfferCustom = true;
      addTearDown(() => MarkerBrand.debugOfferCustom = null);
      final StoredCustomMarkerRepository custom = StoredCustomMarkerRepository(
        InMemoryKeyValueStore(),
      );
      await custom.restore(Map<String, dynamic>.of(section));
      return _pump(tester, customMarkers: custom);
    }

    testWidgets('a backup made before them says the sets stay', (
      WidgetTester tester,
    ) async {
      final _Env env = await pumpWithSet(tester);
      env.io.pick = pickOf(_archive());

      await tester.tap(_key('settings-backup-file-restore'));
      await settleBackupWork(tester);
      expect(
        find.text(
          '${l10n.settingsRestoreConfirmBody}\n\n${l10n.backupKeepsCustom}',
        ),
        findsOneWidget,
      );

      await tester.tap(_inDialog(l10n.settingsImportConfirm));
      await settleBackupWork(tester);
      expect(env.scope.artworkDiary.entries.single.id, 'from-file');
      expect(env.scope.customMarkerRepository!.snapshot.markers.keys, <String>[
        'ZQX9',
      ]);
    });

    testWidgets('a backup made before them says so with no set left too', (
      WidgetTester tester,
    ) async {
      MarkerBrand.debugOfferCustom = true;
      addTearDown(() => MarkerBrand.debugOfferCustom = null);
      final _Env env = await _pump(
        tester,
        customMarkers: StoredCustomMarkerRepository(InMemoryKeyValueStore()),
      );
      env.io.pick = pickOf(_archive());

      await tester.tap(_key('settings-backup-file-restore'));
      await settleBackupWork(tester);
      expect(
        find.text(
          '${l10n.settingsRestoreConfirmBody}\n\n${l10n.backupKeepsCustom}',
        ),
        findsOneWidget,
      );
      await tester.tap(_inDialog(l10n.settingsCancel));
      await settleBackupWork(tester);
    });

    testWidgets('an unreadable editable page is refused before any question', (
      WidgetTester tester,
    ) async {
      final _Env env = await pumpWithSet(tester);
      final Archive archive = Archive()
        ..addFile(
          ArchiveFile.string(
            'manifest.json',
            jsonEncode(<String, Object>{
              'format': 'ink-lab-backup',
              'version': 2,
              'appVersion': appVersion,
              'photos': 1,
              'pages': 1,
            }),
          ),
        )
        ..addFile(
          ArchiveFile.string(
            'backup.json',
            jsonEncode(<String, Object>{
              'version': 1,
              'artworkDiary': <Object>[
                <String, Object>{
                  'id': 'from-file',
                  'title': 'From the file',
                  'date': '2026-10-30',
                  'photos': <String>['new.jpg'],
                  'paintedPhoto': 'new.jpg',
                  'createdAtEpochMs': 1,
                },
              ],
            }),
          ),
        )
        ..addFile(ArchiveFile.bytes('photos/new.jpg', _jpeg))
        ..addFile(ArchiveFile.bytes('pages/new.jpg', <int>[1, 2, 3]));
      env.io.pick = pickOf(ZipEncoder().encodeBytes(archive));

      await tester.tap(_key('settings-backup-file-restore'));
      await settleBackupWork(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(l10n.settingsBackupFileUnsupported), findsOneWidget);
    });

    testWidgets('a backup with them does not add the line', (
      WidgetTester tester,
    ) async {
      final _Env env = await pumpWithSet(tester);
      env.io.pick = pickOf(
        _archive(
          document: <String, Object?>{
            'version': 2,
            'customMarkers': section,
            'artworkDiary': <Object?>[],
          },
        ),
      );

      await tester.tap(_key('settings-backup-file-restore'));
      await settleBackupWork(tester);
      expect(find.text(l10n.settingsRestoreConfirmBody), findsOneWidget);
      await tester.tap(_inDialog(l10n.settingsCancel));
      await settleBackupWork(tester);
    });

    testWidgets('an inconsistent backup is refused before any question', (
      WidgetTester tester,
    ) async {
      final _Env env = await pumpWithSet(tester);
      env.io.pick = pickOf(
        _archive(
          document: <String, Object?>{
            'version': 1,
            'wishlist': <String>['$customBrandId:ZQX9'],
          },
        ),
      );

      await tester.tap(_key('settings-backup-file-restore'));
      await settleBackupWork(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(l10n.backupInconsistent), findsOneWidget);
    });

    testWidgets('the references left out are reported after the restore', (
      WidgetTester tester,
    ) async {
      final _Env env = await pumpWithSet(tester);
      env.io.pick = pickOf(
        _archive(
          document: <String, Object?>{
            'version': 2,
            'customMarkers': section,
            'wishlist': <String>['$customBrandId:GONE', 'ohuhu_oahu:R5'],
            'refillNotes': <String, String>{'$customBrandId:GONE': 'x'},
          },
        ),
      );

      await tester.tap(_key('settings-backup-file-restore'));
      await settleBackupWork(tester);
      await tester.tap(_inDialog(l10n.settingsImportConfirm));
      await settleBackupWork(tester);
      expect(
        find.text(
          '${l10n.settingsBackupFileRestored}. ${l10n.backupDroppedRefs(2)}',
        ),
        findsOneWidget,
      );
      expect(env.scope.wishlist.ids, <String>{'ohuhu_oahu:R5'});
    });
  });
}
