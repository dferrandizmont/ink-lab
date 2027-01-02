import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/data/page_try_draft.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/editable_page.dart';
import '../support/photo_fixture.dart';

Uint8List _jpeg(int seed) => sampleJpeg(seed);

Uint8List _png() => img.encodePng(img.Image(width: 2, height: 2));

ArtworkEntry _entry({
  String id = 'a1',
  String title = 'Forest page',
  DateTime? date,
  String onWhat = '',
  ArtworkStatus status = ArtworkStatus.finished,
  List<String> markerIds = const <String>[],
  String? paletteId,
  String notes = '',
  List<String> photos = const <String>[],
  String? paintedPhoto,
  int createdAtEpochMs = 1000,
}) => ArtworkEntry(
  id: id,
  title: title,
  date: date ?? DateTime(2026, 10, 30),
  onWhat: onWhat,
  status: status,
  markerIds: markerIds,
  paletteId: paletteId,
  notes: notes,
  photos: photos,
  paintedPhoto: paintedPhoto,
  createdAtEpochMs: createdAtEpochMs,
);

({
  StoredArtworkDiaryRepository repo,
  InMemoryKeyValueStore store,
  InMemoryArtworkPhotoStore photos,
  InMemoryArtworkDiaryStorage storage,
})
_repo([Map<String, Object>? initial]) {
  final InMemoryKeyValueStore store = InMemoryKeyValueStore(initial);
  final InMemoryArtworkPhotoStore photos = InMemoryArtworkPhotoStore();
  final storage = InMemoryArtworkDiaryStorage();
  return (
    storage: storage,
    repo: StoredArtworkDiaryRepository(store, photos: photos, storage: storage),
    store: store,
    photos: photos,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'editable pages survive reload and follow their painted photo',
    () async {
      final temp = Directory.systemTemp.createTempSync('diary-editable-page');
      addTearDown(() => temp.deleteSync(recursive: true));
      final store = InMemoryKeyValueStore();
      final photos = DirectoryArtworkPhotoStore(
        () => Directory('${temp.path}/artworks'),
      );
      final storage = FileArtworkDiaryStorage(directory: () => temp);
      final diary = StoredArtworkDiaryRepository(
        store,
        photos: photos,
        storage: storage,
      );
      final page = await editablePageFixture();
      final first = await photos.save(_jpeg(1));
      final painted = await photos.save(_jpeg(2));
      final last = await photos.save(_jpeg(3));
      await diary.save(
        _entry(
          photos: [first, painted, last],
          paintedPhoto: painted,
          markerIds: ['ohuhu_oahu:T2', 'ohuhu_oahu:R1'],
          notes: 'Keep my notes',
        ),
        editablePage: page,
      );
      final other = await photos.save(_jpeg(4));
      await diary.save(
        _entry(id: 'a2', photos: [other], paintedPhoto: other),
        editablePage: page,
      );
      final reloaded = StoredArtworkDiaryRepository(
        store,
        photos: photos,
        storage: storage,
      );
      await reloaded.load();
      expect(await reloaded.editablePage('a1'), isNotNull);
      expect(await reloaded.editablePage('a2'), isNotNull);
      final before = (await reloaded.editablePage('a1'))!;
      expect(before.snapshot.paintState, page.snapshot.paintState);
      expect(before.redoMarkers, page.redoMarkers);

      await reloaded.repaint('a1', _jpeg(5), page, [
        'ohuhu_oahu:T2',
        'ohuhu_oahu:G1',
      ]);
      final updated = reloaded.byId('a1')!;
      final String replacement = updated.paintedPhoto!;
      expect(reloaded.entries, hasLength(2));
      expect(replacement, isNot(painted));
      expect(updated.photos, [first, replacement, last]);
      expect(updated.markerIds, [
        'ohuhu_oahu:T2',
        'ohuhu_oahu:R1',
        'ohuhu_oahu:G1',
      ]);
      expect(updated.notes, 'Keep my notes');
      expect(await photos.read(replacement), _jpeg(5));
      expect(await photos.read(painted), isNull);
      expect(await reloaded.editablePageStore.read(painted), isNull);

      await reloaded.save(
        updated.withPhotosAndMarkers(
          photos: [first, last],
          markerIds: updated.markerIds,
          paintedPhoto: updated.paintedPhoto,
        ),
      );
      expect(reloaded.byId('a1')!.paintedPhoto, isNull);
      expect(await reloaded.editablePage('a1'), isNull);
      expect(await reloaded.editablePageStore.read(replacement), isNull);
      expect(await photos.read(replacement), isNull);
      await reloaded.delete('a2');
      expect(await reloaded.editablePageStore.read(other), isNull);
      expect(await photos.read(other), isNull);
    },
  );

  test(
    'a failed live read after repaint leaves both attachments on reload',
    () async {
      final storage = _FaultyDiaryStorage();
      final store = InMemoryKeyValueStore();
      final photos = InMemoryArtworkPhotoStore();
      final pages = InMemoryArtworkPhotoStore();
      StoredArtworkDiaryRepository repository() => StoredArtworkDiaryRepository(
        store,
        photos: photos,
        storage: storage,
        editablePages: pages,
      );
      final diary = repository();
      final page = await editablePageFixture();
      photos.put('old.jpg', _jpeg(1));
      await diary.save(
        _entry(photos: ['old.jpg'], paintedPhoto: 'old.jpg'),
        editablePage: page,
      );

      storage.failNextLiveRead = true;
      final String name = await diary.repaint('a1', _jpeg(2), page, []);
      final reloaded = repository();
      await expectLater(reloaded.load(), throwsA(isA<FileSystemException>()));
      await reloaded.load();
      expect(storage.failNextLiveRead, isFalse);
      expect(reloaded.byId('a1')?.paintedPhoto, name);
      expect(await reloaded.photoBytes(name), _jpeg(2));
      expect((await reloaded.editablePage('a1'))?.markers, page.markers);
    },
  );

  test(
    'a stale recovery copy keeps its JPEG and editable page until refreshed',
    () async {
      final storage = _FaultyDiaryStorage();
      final store = InMemoryKeyValueStore();
      final photos = InMemoryArtworkPhotoStore();
      final pages = InMemoryArtworkPhotoStore();
      StoredArtworkDiaryRepository repository() => StoredArtworkDiaryRepository(
        store,
        photos: photos,
        storage: storage,
        editablePages: pages,
      );
      final diary = repository();
      final page = await editablePageFixture();
      photos.put('old.jpg', _jpeg(1));
      await diary.save(
        _entry(photos: ['old.jpg'], paintedPhoto: 'old.jpg'),
        editablePage: page,
      );

      storage.failBackupWrite = true;
      final String name = await diary.repaint('a1', _jpeg(2), page, []);
      expect(diary.byId('a1')?.paintedPhoto, name);
      expect(await photos.read('old.jpg'), _jpeg(1));
      expect(await pages.read('old.jpg'), isNotNull);

      storage.failBackupWrite = false;
      storage.failNextLiveRead = true;
      final recovered = repository();
      final backup = await storage.read(backup: true);
      await expectLater(recovered.load(), throwsA(isA<FileSystemException>()));
      expect(await storage.read(backup: true), backup);
      expect(await photos.read('old.jpg'), _jpeg(1));
      expect(await pages.read('old.jpg'), isNotNull);

      await recovered.load();
      expect(recovered.byId('a1')?.paintedPhoto, name);
      expect(await recovered.photoBytes(name), _jpeg(2));
      await diary.save(_entry(id: 'another'));
      expect(await photos.read('old.jpg'), isNull);
      expect(await pages.read('old.jpg'), isNull);
    },
  );

  test('loading deletes no file, even an unreferenced one', () async {
    final temp = Directory.systemTemp.createTempSync('diary-no-startup-sweep');
    addTearDown(() => temp.deleteSync(recursive: true));
    final photos = DirectoryArtworkPhotoStore(
      () => Directory('${temp.path}/artworks'),
    );
    final store = InMemoryKeyValueStore();
    final storage = FileArtworkDiaryStorage(directory: () => temp);
    StoredArtworkDiaryRepository repository() =>
        StoredArtworkDiaryRepository(store, photos: photos, storage: storage);
    final diary = repository();
    final page = await editablePageFixture();
    final kept = await diary.addPhoto(_jpeg(1));
    await diary.save(
      _entry(photos: [kept], paintedPhoto: kept),
      editablePage: page,
    );
    final stray = await diary.addPhoto(_jpeg(2));
    await diary.editablePageStore.restore(stray, Uint8List(20));

    final reloaded = repository();
    await reloaded.load();
    expect(await reloaded.photoBytes(stray), _jpeg(2));
    expect(await reloaded.editablePageStore.read(stray), isNotNull);
    expect(await reloaded.photoBytes(kept), _jpeg(1));
    expect(reloaded.byId('a1')?.paintedPhoto, kept);
  });

  test(
    'a stale recovery copy never deletes files on the next launch',
    () async {
      final temp = Directory.systemTemp.createTempSync('diary-stale-launch');
      addTearDown(() => temp.deleteSync(recursive: true));
      final store = InMemoryKeyValueStore();
      bool failBackup = false;
      final storage = FileArtworkDiaryStorage(
        directory: () => temp,
        readStaged: (file) {
          if (failBackup && file.path.contains('.bak.')) {
            throw const FileSystemException('cannot read staged backup');
          }
          return file.readAsString();
        },
      );
      StoredArtworkDiaryRepository repository() => StoredArtworkDiaryRepository(
        store,
        photos: DirectoryArtworkPhotoStore(
          () => Directory('${temp.path}/artworks'),
        ),
        storage: storage,
      );
      final diary = repository();
      final page = await editablePageFixture();
      final original = await diary.addPhoto(_jpeg(1));
      await diary.save(
        _entry(photos: [original], paintedPhoto: original),
        editablePage: page,
      );
      failBackup = true;
      final replacement = await diary.repaint('a1', _jpeg(2), page, []);
      await diary.retryPendingDeletes();
      expect(await diary.photoBytes(original), _jpeg(1));
      expect(await diary.editablePageStore.read(original), isNotNull);

      // The queue lived in memory only: the old files stay after a restart.
      final reloaded = repository();
      await reloaded.load();
      await ArtworkPhotoReferences.of(reloaded.photoStore)
          .deleteUnused([original]);
      await ArtworkPhotoReferences.of(reloaded.photoStore)
          .deleteUnusedPages([original], reloaded.editablePageStore);
      expect(reloaded.byId('a1')?.paintedPhoto, replacement);
      expect(await reloaded.photoBytes(replacement), _jpeg(2));
      expect(await reloaded.photoBytes(original), _jpeg(1));
      expect(await reloaded.editablePageStore.read(original), isNotNull);
    },
  );

  group('shared photos and deferred cleanup', () {
    BlendRecipe recipe(String? photo) => BlendRecipe(
      id: 'r1',
      title: 'Blend',
      markerIds: const ['ohuhu_oahu:T2'],
      photo: photo,
      createdAtEpochMs: 1,
      updatedAtEpochMs: 1,
    );

    test('a JPEG only a recipe recovery copy names survives', () async {
      final photos = InMemoryArtworkPhotoStore();
      final recipeStorage = _FaultyDiaryStorage();
      final recipes = StoredBlendRecipeRepository(
        storage: recipeStorage,
        photos: photos,
      );
      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: photos,
        storage: InMemoryArtworkDiaryStorage(),
      );
      photos.put('shared.jpg', _jpeg(1));
      await recipes.save(recipe('shared.jpg'));
      await diary.save(_entry(photos: ['shared.jpg']));

      // The recipe drops the photo, but its recovery copy is not refreshed.
      recipeStorage.failBackupWrite = true;
      await recipes.save(recipe(null));
      expect(recipes.byId('r1')?.photo, isNull);
      expect(await recipeStorage.read(backup: true), contains('shared.jpg'));

      await diary.delete('a1');
      expect(await photos.read('shared.jpg'), _jpeg(1));

      // Once the copy is refreshed, the next save lets the file go.
      recipeStorage.failBackupWrite = false;
      await recipes.save(recipe(null));
      await diary.save(_entry(id: 'other'));
      expect(await photos.read('shared.jpg'), isNull);
    });

    test('files the temporary draft names survive until it is gone', () async {
      final temp = Directory.systemTemp.createTempSync('diary-draft-refs');
      addTearDown(() => temp.deleteSync(recursive: true));
      final draftStore = PageTryDraftStore(directory: () async => temp);
      final attachments = Directory('${temp.path}/artworks');
      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: DirectoryArtworkPhotoStore(() => attachments),
        storage: InMemoryArtworkDiaryStorage(),
        draftStore: draftStore,
      );
      final page = await editablePageFixture();
      final oldName = await diary.addPhoto(_jpeg(1));
      final oldPhoto = File('${attachments.path}/$oldName');
      final oldPage = File('${attachments.path}/.pages/$oldName');
      await diary.save(
        _entry(photos: [oldName], paintedPhoto: oldName),
        editablePage: page,
      );
      await draftStore.write(page.forEntry('a1', basePaintedPhoto: oldName));

      final String name = await diary.repaint('a1', _jpeg(2), page, []);
      expect(await oldPhoto.readAsBytes(), _jpeg(1));
      expect(await oldPage.exists(), isTrue);

      await diary.retryPendingDeletes();
      expect(await oldPhoto.readAsBytes(), _jpeg(1));
      expect(await oldPage.exists(), isTrue);

      await diary.delete('a1');
      expect(await diary.photoBytes(name), isNull);
      expect(await oldPhoto.readAsBytes(), _jpeg(1));
      expect(await oldPage.exists(), isTrue);

      await draftStore.clear();
      await diary.retryPendingDeletes();
      expect(await oldPhoto.exists(), isFalse);
      expect(await oldPage.exists(), isFalse);
    });

    test(
      'a draft retry leaves both candidates queued while ZIP imports',
      () async {
        final photos = InMemoryArtworkPhotoStore();
        final pages = InMemoryArtworkPhotoStore();
        final diary = StoredArtworkDiaryRepository(
          InMemoryKeyValueStore(),
          photos: photos,
          storage: InMemoryArtworkDiaryStorage(),
          editablePages: pages,
        );
        final references = ArtworkPhotoReferences.of(photos);
        final page = await editablePageFixture();
        const oldName = 'old.jpg';
        photos.put(oldName, _jpeg(1));
        await diary.save(
          _entry(photos: [oldName], paintedPhoto: oldName),
          editablePage: page,
        );
        Set<String> draftNames = {oldName};
        references.draftNames = () async => draftNames;
        await diary.repaint('a1', _jpeg(2), page, []);

        draftNames = {};
        await references.runImport(diary.retryPendingDeletes);
        // Releasing the lock must not start a delete outside the draft clear.
        expect(await photos.read(oldName), _jpeg(1));
        expect(await pages.read(oldName), isNotNull);

        draftNames = {oldName};
        await diary.retryPendingDeletes();
        expect(await photos.read(oldName), _jpeg(1));
        expect(await pages.read(oldName), isNotNull);

        draftNames = {};
        await diary.retryPendingDeletes();
        expect(await photos.read(oldName), isNull);
        expect(await pages.read(oldName), isNull);
      },
    );

    test('deferred cleanup waits while a ZIP import runs', () async {
      final storage = _FaultyDiaryStorage();
      final photos = InMemoryArtworkPhotoStore();
      final pages = InMemoryArtworkPhotoStore();
      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: photos,
        storage: storage,
        editablePages: pages,
      );
      final page = await editablePageFixture();
      photos.put('old.jpg', _jpeg(1));
      await diary.save(
        _entry(photos: ['old.jpg'], paintedPhoto: 'old.jpg'),
        editablePage: page,
      );
      storage.failBackupWrite = true;
      await diary.repaint('a1', _jpeg(2), page, []);
      storage.failBackupWrite = false;
      expect(await photos.read('old.jpg'), _jpeg(1));

      final references = ArtworkPhotoReferences.of(photos);
      await references.runImport(() async {
        await diary.save(_entry(id: 'during-import'));
        expect(await photos.read('old.jpg'), _jpeg(1));
        expect(await pages.read('old.jpg'), isNotNull);
      });
      await diary.save(_entry(id: 'after-import'));
      expect(await photos.read('old.jpg'), isNull);
      expect(await pages.read('old.jpg'), isNull);
    });

    test(
      'an import waits for in-flight cleanup before staging both files',
      () async {
        final photos = InMemoryArtworkPhotoStore();
        final pages = InMemoryArtworkPhotoStore();
        final diary = StoredArtworkDiaryRepository(
          InMemoryKeyValueStore(),
          photos: photos,
          storage: InMemoryArtworkDiaryStorage(),
          editablePages: pages,
        );
        final references = ArtworkPhotoReferences.of(photos);
        final page = await editablePageFixture();
        final pageBytes = await page.encode(forDiary: true);
        final original = _entry(photos: ['a.jpg'], paintedPhoto: 'a.jpg');
        photos.put('a.jpg', _jpeg(1));
        await diary.save(original, editablePage: page);
        // Queue 'a.jpg' for retry while the draft still needs it.
        references.draftNames = () async => {'a.jpg'};
        await diary.repaint('a1', _jpeg(2), page, []);

        final reading = Completer<void>();
        final resume = Completer<void>();
        references.draftNames = () async {
          if (!reading.isCompleted) reading.complete();
          await resume.future;
          return {};
        };
        final cleaning = diary.save(_entry(id: 'retry'));
        await reading.future;
        bool staged = false;
        final importing = references.runImport(() async {
          staged = true;
          await photos.restore('a.jpg', _jpeg(3));
          await pages.restore('a.jpg', pageBytes);
          await diary.restore([original]);
        });
        try {
          expect(staged, isFalse);
        } finally {
          resume.complete();
        }
        await Future.wait([cleaning, importing]);
        expect(staged, isTrue);
        expect(diary.entries, [original]);
        expect(await photos.read('a.jpg'), _jpeg(3));
        expect(await pages.read('a.jpg'), pageBytes);
      },
    );

    test('a hundred deletes read the recovery copies once per batch', () async {
      final storage = _FaultyDiaryStorage();
      final photos = InMemoryArtworkPhotoStore();
      final pages = InMemoryArtworkPhotoStore();
      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: photos,
        storage: storage,
        editablePages: pages,
      );
      int draftReads = 0;
      ArtworkPhotoReferences.of(photos).draftNames = () async {
        draftReads++;
        return <String>{'p7.jpg'};
      };
      await diary.restore(<ArtworkEntry>[
        for (int i = 0; i < 100; i++)
          _entry(id: '$i', photos: ['p$i.jpg'], paintedPhoto: 'p$i.jpg'),
      ]);
      for (int i = 0; i < 100; i++) {
        photos.put('p$i.jpg', _jpeg(1));
        pages.put('p$i.jpg', _jpeg(1));
      }
      storage.reads.clear();
      draftReads = 0;
      await diary.restore(const <ArtworkEntry>[]);
      // Still held by the draft; everything else goes.
      expect(photos.names, {'p7.jpg'});
      expect(pages.names, {'p7.jpg'});
      // One batch of photos and one of pages.
      expect(storage.reads, hasLength(2));
      expect(draftReads, 2);
    });

    test('a change in the middle of a batch is read before going on', () async {
      final photos = _HookedStore();
      final references = ArtworkPhotoReferences.of(photos);
      final live = <String>{};
      final copy = <String>{};
      int reads = 0;
      references
        ..register(ArtworkPhotoOwner.recipes, () => live)
        ..registerRecovery(ArtworkPhotoOwner.recipes, () async {
          reads++;
          return (photos: {...copy}, pages: <String>{});
        });
      for (final name in ['a.jpg', 'b.jpg', 'c.jpg', 'd.jpg']) {
        photos.put(name, _jpeg(1));
      }
      photos.onDelete = (name) {
        if (name != 'a.jpg') return;
        // While the first file goes, a repository saves: one file is in use
        // again and another one is only in its recovery copy.
        live.add('b.jpg');
        copy.add('c.jpg');
        references.changed();
      };
      final kept = await references.deleteUnused([
        'a.jpg',
        'b.jpg',
        'c.jpg',
        'd.jpg',
      ]);
      expect(photos.names, {'b.jpg', 'c.jpg'});
      expect(kept, ['c.jpg']);
      expect(reads, 2);
    });

    test('a draft on its way to disk keeps every file', () async {
      final temp = Directory.systemTemp.createTempSync('diary-draft-write');
      addTearDown(() => temp.deleteSync(recursive: true));
      final photos = InMemoryArtworkPhotoStore();
      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: photos,
        storage: InMemoryArtworkDiaryStorage(),
        draftStore: PageTryDraftStore(directory: () async => temp),
      );
      photos.put('a.jpg', _jpeg(1));
      await diary.save(_entry(photos: ['a.jpg']));

      final reached = Completer<void>();
      final resume = Completer<void>();
      // The page that paints has a store of its own, stuck before its file.
      final writing = PageTryDraftStore(
        directory: () async {
          if (!reached.isCompleted) reached.complete();
          await resume.future;
          return temp;
        },
      ).write(await editablePageFixture());
      // From the very first moment, while the page is encoded, too.
      expect(
        await PageTryDraftStore(directory: () async => temp).referencedNames(),
        isNull,
      );
      await reached.future;
      await diary.delete('a1');
      expect(photos.names, {'a.jpg'});

      resume.complete();
      await writing;
      await diary.retryPendingDeletes();
      expect(photos.names, isEmpty);

      // A write that fails does not hold the files for good.
      await expectLater(
        PageTryDraftStore(
          directory: () async => throw const FileSystemException('gone'),
        ).write(await editablePageFixture()),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        await PageTryDraftStore(directory: () async => temp).referencedNames(),
        isNotNull,
      );
    });

    test('the repositories and the draft announce their changes', () async {
      final temp = Directory.systemTemp.createTempSync('diary-revision');
      addTearDown(() => temp.deleteSync(recursive: true));
      final draftStore = PageTryDraftStore(directory: () async => temp);
      final photos = InMemoryArtworkPhotoStore();
      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: photos,
        storage: InMemoryArtworkDiaryStorage(),
        draftStore: draftStore,
      );
      final recipes = StoredBlendRecipeRepository(
        storage: InMemoryArtworkDiaryStorage(),
        photos: photos,
      );
      final references = ArtworkPhotoReferences.of(photos);
      final page = await editablePageFixture();
      for (final change in <Future<void> Function()>[
        () => diary.save(_entry()),
        () => recipes.restore(const <BlendRecipe>[]),
        // The page that paints has a store of its own.
        () => PageTryDraftStore(directory: () async => temp).write(page),
      ]) {
        final before = references.revision;
        await change();
        expect(references.revision, greaterThan(before));
      }
    });

    test('an IPD2 draft blocks cleanup of unrelated JPEGs and pages too', () async {
      final temp = Directory.systemTemp.createTempSync('diary-draft-refs');
      addTearDown(() => temp.deleteSync(recursive: true));
      final draftStore = PageTryDraftStore(directory: () async => temp);
      final photos = InMemoryArtworkPhotoStore();
      final pages = InMemoryArtworkPhotoStore();
      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: photos,
        storage: InMemoryArtworkDiaryStorage(),
        editablePages: pages,
        draftStore: draftStore,
      );
      final page = await editablePageFixture();
      for (final (id, name) in [('a1', 'old.jpg'), ('a2', 'other.jpg')]) {
        photos.put(name, _jpeg(1));
        await diary.save(
          _entry(id: id, photos: [name], paintedPhoto: name),
          editablePage: page,
        );
      }
      final draft = page.forEntry('a1', basePaintedPhoto: 'old.jpg');
      await draftStore.write(draft);
      final file = File(
        '${temp.path}/${PageTryDraftStore.folderName}/${PageTryDraftStore.fileName}',
      );
      final unsupported = await draft.encode()
        ..[3] = 0x32;
      await file.writeAsBytes(unsupported);
      expect(await draftStore.read(), isNull);

      await diary.repaint('a1', _jpeg(2), page, []);
      await diary.delete('a2');
      for (final name in ['old.jpg', 'other.jpg']) {
        expect(await photos.read(name), _jpeg(1));
        expect(await pages.read(name), isNotNull);
      }
      await draftStore.clear();
      await diary.save(_entry(id: 'retry'));
      for (final name in ['old.jpg', 'other.jpg']) {
        expect(await photos.read(name), isNull);
        expect(await pages.read(name), isNull);
      }
    });

    for (final owner in [ArtworkPhotoOwner.diary, ArtworkPhotoOwner.recipes]) {
      test('$owner recovery protects names on damaged rows', () async {
        final photos = InMemoryArtworkPhotoStore();
        final diaryStorage = InMemoryArtworkDiaryStorage();
        final recipeStorage = InMemoryArtworkDiaryStorage();
        final preferences = InMemoryKeyValueStore();
        final diary = StoredArtworkDiaryRepository(
          preferences,
          photos: photos,
          storage: diaryStorage,
        );
        final recipes = StoredBlendRecipeRepository(
          storage: recipeStorage,
          photos: photos,
        );
        final extras = StoredMarkerExtrasRepository(
          preferences,
          dried: StoredDriedMarkerRepository(preferences),
          photos: photos,
        );
        const marker = 'ohuhu_oahu:T2';
        const name = 'shared.jpg';
        final isDiary = owner == ArtworkPhotoOwner.diary;
        final storage = isDiary ? diaryStorage : recipeStorage;
        await storage.write(
          jsonEncode([
            isDiary
                ? {
                    'id': 'damaged',
                    'photos': [name],
                    'paintedPhoto': 'page-only.jpg',
                  }
                : {'id': 'damaged', 'photo': name},
          ]),
        );
        await diary.load();
        await recipes.load();
        expect(diary.entries, isEmpty);
        expect(recipes.recipes, isEmpty);
        photos.put(name, _jpeg(1));
        photos.put('unused.jpg', _jpeg(2));
        await extras.restore(photos: {marker: name});
        await extras.removePhoto(marker);
        expect(await photos.read(name), _jpeg(1));
        final references = ArtworkPhotoReferences.of(photos);
        await references.deleteUnused(['unused.jpg']);
        expect(await photos.read('unused.jpg'), isNull);

        if (isDiary) {
          photos.put('page-only.jpg', _jpeg(3));
          final pages = diary.editablePageStore;
          await pages.restore('page-only.jpg', Uint8List(20));
          await references.deleteUnused(['page-only.jpg']);
          await references.deleteUnusedPages(['page-only.jpg'], pages);
          expect(await photos.read('page-only.jpg'), isNotNull);
          expect(await pages.read('page-only.jpg'), isNotNull);
        }

        await storage.write('{', backup: true);
        photos.put('unused.jpg', _jpeg(2));
        await extras.restore(photos: {marker: 'unused.jpg'});
        await extras.removePhoto(marker);
        expect(await photos.read('unused.jpg'), _jpeg(2));
        await diary.editablePageStore.restore('unused.jpg', Uint8List(20));
        await references.deleteUnusedPages([
          'unused.jpg',
        ], diary.editablePageStore);
        expect(await diary.editablePageStore.read('unused.jpg'), isNotNull);
      });
    }
  });

  test(
    'a corrupt or missing editable file leaves the Diary image available',
    () async {
      final h = _repo();
      h.photos.put('paint.jpg', _jpeg(1));
      await h.repo.save(
        _entry(photos: ['paint.jpg'], paintedPhoto: 'paint.jpg'),
      );
      expect(await h.repo.editablePage('a1'), isNull);
      await h.repo.editablePageStore.restore('paint.jpg', Uint8List(20));
      expect(await h.repo.editablePage('a1'), isNull);
      expect(await h.repo.photoBytes('paint.jpg'), _jpeg(1));
      expect(h.repo.byId('a1'), isNotNull);
    },
  );

  test('an edit never brings a deleted entry back', () async {
    final h = _repo();
    h.photos.put('paint.jpg', _jpeg(1));
    final original = _entry(photos: ['paint.jpg'], paintedPhoto: 'paint.jpg');
    await h.repo.save(original);
    await h.repo.delete('a1');

    await expectLater(
      h.repo.save(
        _entry(title: 'Edited', photos: ['paint.jpg']),
        basedOn: original,
      ),
      throwsStateError,
    );
    expect(h.repo.entries, isEmpty);
    expect(jsonDecode((await h.storage.read())!), isEmpty);

    // Creating it again, as undo and restore do, is still possible.
    await h.repo.save(original);
    expect(h.repo.entries.single.id, 'a1');
  });

  test('an edit of an older revision cannot drop a newer painting', () async {
    final h = _repo();
    h.photos
      ..put('old.jpg', _jpeg(1))
      ..put('new.jpg', _jpeg(2));
    final original = _entry(photos: ['old.jpg'], paintedPhoto: 'old.jpg');
    final painted = _entry(photos: ['new.jpg'], paintedPhoto: 'new.jpg');
    await h.repo.save(original);
    await h.repo.save(painted, basedOn: original);
    final before = await h.storage.read();

    for (final stale in [
      _entry(title: 'Edited'),
      _entry(title: 'Edited', photos: ['old.jpg'], paintedPhoto: 'old.jpg'),
      // The image stays, but not its editable page.
      _entry(title: 'Edited', photos: ['new.jpg']),
    ]) {
      await expectLater(
        h.repo.save(stale, basedOn: original),
        throwsStateError,
      );
      expect(h.repo.entries.single, painted);
      expect(await h.storage.read(), before);
      expect(await h.photos.read('new.jpg'), _jpeg(2));
    }

    // Whoever saw the new painting can still take it out.
    await h.repo.save(_entry(title: 'Edited'), basedOn: painted);
    expect(h.repo.entries.single.photos, isEmpty);
  });

  group('file storage and migration', () {
    late Directory temp;
    late FileArtworkDiaryStorage storage;
    late InMemoryKeyValueStore preferences;

    StoredArtworkDiaryRepository repository({
      KeyValueStore? store,
      ArtworkDiaryStorage? documents,
    }) => StoredArtworkDiaryRepository(
      store ?? preferences,
      photos: InMemoryArtworkPhotoStore(),
      storage: documents ?? storage,
    );
    File document([bool backup = false]) => File(
      '${temp.path}/${FileArtworkDiaryStorage.fileName}${backup ? '.bak' : ''}',
    );
    String json([String title = 'Forest page']) =>
        jsonEncode([_entry(title: title).toJson()]);

    setUp(() {
      temp = Directory.systemTemp.createTempSync('ink_lab_diary_document');
      storage = FileArtworkDiaryStorage(directory: () => temp);
      preferences = InMemoryKeyValueStore();
    });
    tearDown(() => temp.deleteSync(recursive: true));

    test('healthy startup leaves an identical recovery copy alone', () async {
      final documents = _FaultyDiaryStorage();
      await documents.write(json());
      await documents.write(json(), backup: true);
      documents.backupWrites = 0;
      await preferences.setString('artwork_diary', json());
      final diary = StoredArtworkDiaryRepository(
        preferences,
        photos: InMemoryArtworkPhotoStore(),
        storage: documents,
        decodeJson: documents.decode,
      );
      await diary.load();

      expect(diary.entries.single.title, 'Forest page');
      expect(documents.reads, [false, true]);
      expect(documents.decodes, 1);
      expect(documents.backupWrites, 0);
      expect(await preferences.containsKey('artwork_diary'), isFalse);
    });

    for (final (label, contents, unreadable) in [
      ('missing', null, false),
      ('stale', '[]', false),
      ('corrupt', '[unfinished', false),
      ('unreadable', '[]', true),
    ]) {
      test('healthy startup repairs the $label recovery copy', () async {
        final documents = _FaultyDiaryStorage();
        final live = ' ${json()}\n';
        await documents.write(live);
        if (contents != null) await documents.write(contents, backup: true);
        documents.backupWrites = 0;
        documents.failNextBackupRead = unreadable;

        final diary = repository(documents: documents);
        await diary.load();

        expect(diary.entries.single.title, 'Forest page');
        expect(documents.backupWrites, 1);
        expect(await documents.read(backup: true), live);
        if (label == 'corrupt') expect(documents.preserved, [contents]);
      });
    }

    for (final canPreserve in [true, false]) {
      test(
        'deferred repair checks preservation success ($canPreserve)',
        () async {
          final documents = _FaultyDiaryStorage()..failPreserve = !canPreserve;
          const damaged = '[unfinished';
          await documents.write(json());
          await documents.write(damaged, backup: true);
          documents.backupWrites = 0;
          final recovery = UserDataRecovery(deferStartupWrites: true);
          final prefs = RecoveringKeyValueStore(preferences, recovery, {
            StoredArtworkDiaryRepository.storageKey: UserData.diary,
          });

          final diary = repository(store: prefs, documents: documents);
          await diary.load();
          expect(documents.backupWrites, 0);
          expect(documents.preserved, isEmpty);
          await recovery.finishStartup();

          // Repaired, there is nothing left to protect.
          expect(recovery.photoOwnersDamaged, !canPreserve);
          expect(recovery.allCopiesKept, canPreserve);
          expect(documents.preserved, canPreserve ? [damaged] : isEmpty);
          expect(
            await documents.read(backup: true),
            canPreserve ? json() : damaged,
          );
          if (!canPreserve) return;
          // And the copy follows the next changes again.
          await diary.save(_entry(id: 'later'));
          expect(await documents.read(backup: true), contains('later'));
        },
      );
    }

    test('desktop benchmark', () async {
      final documents = _FaultyDiaryStorage();
      final live = jsonEncode([
        for (var index = 0; index < 100; index++)
          _entry(id: 'diary-$index').toJson(),
      ]);
      await documents.write(live);
      await documents.write(live, backup: true);
      documents.backupWrites = 0;
      final diary = StoredArtworkDiaryRepository(
        preferences,
        photos: InMemoryArtworkPhotoStore(),
        storage: documents,
        decodeJson: documents.decode,
      );
      final timer = Stopwatch()..start();
      for (var index = 0; index < 30; index++) {
        await diary.load();
      }
      timer.stop();
      stdout.writeln(
        'Diary healthy loads: ${timer.elapsedMilliseconds} ms, '
        '${documents.reads.length} reads, ${documents.decodes} decodes, '
        '${documents.backupWrites} backup writes',
      );
      expect(documents.reads, hasLength(60));
      expect(documents.decodes, 30);
      expect(documents.backupWrites, 0);

      await documents.write('[]', backup: true);
      documents.backupWrites = 0;
      documents.decodes = 0;
      timer
        ..reset()
        ..start();
      await diary.load();
      timer.stop();
      stdout.writeln(
        'Diary stale backup: ${timer.elapsedMicroseconds} µs, '
        '${documents.decodes} decodes, ${documents.backupWrites} backup writes',
      );
      expect(documents.backupWrites, 1);
    }, skip: !const bool.fromEnvironment('INK_LAB_BENCHMARK'));

    test(
      'migrates SharedPreferences once, verifies the file and removes the key',
      () async {
        SharedPreferences.setMockInitialValues({'artwork_diary': json()});
        final store = await SharedPreferencesStore.open();
        final repo = repository(store: store);
        await repo.load();
        expect(repo.entries.single.title, 'Forest page');
        expect(await document().readAsString(), json());
        expect(await document(true).readAsString(), json());
        expect(await store.containsKey('artwork_diary'), isFalse);

        // An interrupted removal must prefer the already migrated document.
        await store.setString('artwork_diary', json('Obsolete'));
        await repository(store: store).load();
        expect(await document().readAsString(), json());
        expect(await store.containsKey('artwork_diary'), isFalse);
      },
    );

    test(
      'round trips saves through the file and keeps a verified backup',
      () async {
        final repo = repository();
        await repo.load();
        await repo.save(_entry());
        await repo.save(_entry(title: 'Edited'));
        final again = repository();
        await again.load();
        expect(again.entries, repo.entries);
        expect(
          await document(true).readAsString(),
          await document().readAsString(),
        );
        expect(await preferences.containsKey('artwork_diary'), isFalse);
        expect(
          temp.listSync().where((file) => file.path.endsWith('.tmp')),
          isEmpty,
        );
      },
    );

    test(
      'recovers a corrupt file from the legacy key before the backup',
      () async {
        await storage.write(json('Backup'), backup: true);
        await document().writeAsString('[partial');
        await preferences.setString('artwork_diary', json('Legacy'));
        final repo = repository();
        await repo.load();
        expect(repo.entries.single.title, 'Legacy');
        expect(await document().readAsString(), json('Legacy'));
        expect(await preferences.containsKey('artwork_diary'), isFalse);
      },
    );

    test(
      'recovers corrupt, empty and missing files from the last good backup',
      () async {
        final repo = repository();
        await repo.save(_entry());
        await repo.save(_entry(title: 'Latest'));
        for (final corrupt in ['[partial', '', '{"wrong":true}']) {
          await document().writeAsString(corrupt);
          final again = repository();
          await again.load();
          expect(again.entries.single.title, 'Latest');
          expect(await document().readAsString(), json('Latest'));
        }
        await document().delete();
        final again = repository();
        await again.load();
        expect(again.entries.single.title, 'Latest');
      },
    );

    test(
      'a rejected diary record and its photos survive later saves',
      () async {
        final backup = json('Deleted');
        final raw = jsonEncode([
          _entry(id: 'kept').toJson(),
          {
            'id': 'broken',
            'photos': ['rejected.jpg'],
          },
        ]);
        await storage.write(backup, backup: true);
        await storage.write(raw);
        final diary = repository();
        await diary.load();
        expect(diary.entries.map((entry) => entry.id), ['kept']);
        await diary.save(_entry(id: 'another'));
        expect(await storage.read(backup: true), backup);
        expect(await File('${document().path}.damaged').readAsString(), raw);

        final reopened = repository();
        await reopened.load();
        expect(
          reopened.entries.map((entry) => entry.id),
          unorderedEquals(['kept', 'another']),
        );
        await reopened.photoStore.restore('rejected.jpg', _jpeg(1));
        await ArtworkPhotoReferences.of(reopened.photoStore)
            .deleteUnused(['rejected.jpg']);
        expect(await reopened.photoBytes('rejected.jpg'), _jpeg(1));
      },
    );

    test('uses the backup even when the legacy key is also corrupt', () async {
      await storage.write(json(), backup: true);
      await document().writeAsString('bad file');
      await preferences.setString('artwork_diary', 'bad legacy');
      final repo = repository();
      await repo.load();
      expect(repo.entries.single.title, 'Forest page');
    });

    test('loads an empty diary while keeping both damaged documents', () async {
      final repo = repository();
      await repo.save(_entry());
      await document().writeAsString('bad file');
      await document(true).writeAsString('bad backup');
      await repo.load();
      expect(repo.entries, isEmpty);
      expect(
        await File('${document().path}.damaged').readAsString(),
        'bad file',
      );
      expect(
        await File('${document(true).path}.damaged').readAsString(),
        'bad backup',
      );
      expect(await document().readAsString(), 'bad file');
      expect(await document(true).readAsString(), 'bad backup');
    });

    test(
      'a failed rename retains the migration key and removes temporary files',
      () async {
        await preferences.setString('artwork_diary', json());
        await Directory(document().path).create();
        await expectLater(
          repository().load(),
          throwsA(isA<FileSystemException>()),
        );
        expect(await preferences.getString('artwork_diary'), json());
        expect(
          temp.listSync().where((file) => file.path.endsWith('.tmp')),
          isEmpty,
        );
      },
    );

    test('failed staged verification retains the legacy key and leaves no live entry', () async {
      await preferences.setString('artwork_diary', json());
      final repo = repository(
        documents: _FaultyDiaryStorage()..failLiveWrite = true,
      );
      await expectLater(repo.load(), throwsA(isA<FileSystemException>()));
      expect(await preferences.getString('artwork_diary'), json());
      expect(repo.entries, isEmpty);
    });

    test(
      'a staged read mismatch keeps the live page and photo on reload',
      () async {
        String? staged;
        bool mismatch = false;
        final checkedStorage = FileArtworkDiaryStorage(
          directory: () => temp,
          readStaged: (file) async {
            final contents = await file.readAsString();
            if (mismatch) {
              staged = contents;
              return '[]';
            }
            return contents;
          },
        );
        final photos = DirectoryArtworkPhotoStore(
          () => Directory('${temp.path}/artworks'),
        );
        StoredArtworkDiaryRepository reopen() => StoredArtworkDiaryRepository(
          preferences,
          photos: photos,
          storage: checkedStorage,
        );
        final diary = reopen();
        final page = await editablePageFixture();
        final original = await diary.addPhoto(_jpeg(1));
        final entry = _entry(photos: [original], paintedPhoto: original);
        await diary.save(entry, editablePage: page);

        mismatch = true;
        await expectLater(
          diary.repaint('a1', _jpeg(2), page, []),
          throwsA(isA<FileSystemException>()),
        );
        final stagedEntry = ArtworkEntry.fromJson(
          (jsonDecode(staged!) as List).single as Map<String, dynamic>,
        );
        expect(stagedEntry.paintedPhoto, isNot(original));
        expect(await document().readAsString(), jsonEncode([entry.toJson()]));
        expect(
          await document(true).readAsString(),
          jsonEncode([entry.toJson()]),
        );
        expect(
          Directory('${temp.path}/artworks')
              .listSync()
              .whereType<File>()
              .map((file) => file.uri.pathSegments.last),
          [original],
        );
        expect(
          await diary.editablePageStore.read(stagedEntry.paintedPhoto!),
          isNull,
        );
        expect(
          temp.listSync().where((file) => file.path.endsWith('.tmp')),
          isEmpty,
        );

        mismatch = false;
        final reloaded = reopen();
        await reloaded.load();
        expect(reloaded.entries, [entry]);
        expect(await reloaded.photoBytes(original), _jpeg(1));
        expect(
          (await reloaded.editablePage('a1'))?.snapshot.paintState,
          page.snapshot.paintState,
        );
      },
    );

    test('overlapping saves keep both entries', () async {
      final repo = repository();
      await repo.load();
      await Future.wait([
        repo.save(_entry(id: 'one')),
        repo.save(_entry(id: 'two')),
      ]);
      final again = repository();
      await again.load();
      expect(again.entries.map((entry) => entry.id).toSet(), {'one', 'two'});
    });
  });

  group('entries', () {
    test('adds, edits and deletes an entry, keeping its id', () async {
      final r = _repo();
      await r.repo.load();
      expect(r.repo.entries, isEmpty);

      await r.repo.save(_entry());
      expect(r.repo.entries.single.title, 'Forest page');

      await r.repo.save(
        _entry(title: 'Forest page, done', status: ArtworkStatus.inProgress),
      );
      expect(r.repo.entries, hasLength(1));
      expect(r.repo.byId('a1')!.title, 'Forest page, done');
      expect(r.repo.byId('a1')!.status, ArtworkStatus.inProgress);

      await r.repo.delete('a1');
      expect(r.repo.entries, isEmpty);
      expect(r.repo.byId('a1'), isNull);
      // Deleting what is not there does nothing.
      await r.repo.delete('a1');
    });

    test('lists the newest first, by date and then by creation', () async {
      final r = _repo();
      await r.repo.load();
      await r.repo.save(_entry(id: 'old', date: DateTime(2026, 1, 5)));
      await r.repo.save(
        _entry(id: 'mid-a', date: DateTime(2026, 6, 1), createdAtEpochMs: 1),
      );
      await r.repo.save(
        _entry(id: 'mid-b', date: DateTime(2026, 6, 1), createdAtEpochMs: 2),
      );
      await r.repo.save(_entry(id: 'new', date: DateTime(2026, 10, 30)));
      expect(r.repo.entries.map((e) => e.id), ['new', 'mid-b', 'mid-a', 'old']);

      // Editing the date moves the entry.
      await r.repo.save(_entry(id: 'old', date: DateTime(2026, 12, 1)));
      expect(r.repo.entries.first.id, 'old');
    });

    test('round-trips through the store as JSON', () async {
      final r = _repo();
      await r.repo.load();
      await r.repo.save(
        _entry(
          onWhat: 'Forest colouring book',
          markerIds: const ['ohuhu_oahu:B08', 'copic:BV04'],
          paletteId: 'p9',
          notes: 'Blended with colourless',
          photos: const ['one.jpg', 'two.jpg'],
        ),
      );
      final String raw = (await r.storage.read())!;
      expect(await r.store.containsKey('artwork_diary'), isFalse);
      final List<dynamic> json = jsonDecode(raw) as List<dynamic>;
      expect(json.single, {
        'id': 'a1',
        'title': 'Forest page',
        'date': '2026-10-30',
        'onWhat': 'Forest colouring book',
        'status': 'finished',
        'markers': ['ohuhu_oahu:B08', 'copic:BV04'],
        'paletteId': 'p9',
        'notes': 'Blended with colourless',
        'photos': ['one.jpg', 'two.jpg'],
        'createdAtEpochMs': 1000,
      });

      final again = StoredArtworkDiaryRepository(
        r.store,
        storage: r.storage,
        photos: InMemoryArtworkPhotoStore(),
      );
      await again.load();
      expect(again.entries, r.repo.entries);
    });

    test('scopes marker ids, drops duplicates and caps the photos', () async {
      final r = _repo();
      await r.repo.load();
      await r.repo.save(
        _entry(
          markerIds: const ['b08', 'ohuhu_oahu:B08', 'copic:bv04', ':', ''],
          photos: const ['1.jpg', '2.jpg', '3.jpg', '4.jpg', '5.jpg', '1.jpg'],
        ),
      );
      final ArtworkEntry saved = r.repo.entries.single;
      expect(saved.markerIds, ['ohuhu_oahu:B08', 'copic:BV04']);
      expect(saved.photos, ['1.jpg', '2.jpg', '3.jpg', '4.jpg']);
    });

    test(
      'streams the list: the current one first, then every change',
      () async {
        final r = _repo();
        await r.repo.load();
        final List<List<String>> seen = [];
        final sub = r.repo.changes.listen(
          (entries) => seen.add([for (final e in entries) e.id]),
        );
        await Future<void>.delayed(Duration.zero);
        await r.repo.save(_entry());
        await r.repo.delete('a1');
        await Future<void>.delayed(Duration.zero);
        await sub.cancel();
        expect(seen, [
          <String>[],
          ['a1'],
          <String>[],
        ]);
      },
    );

    test('a damaged entry is skipped, a damaged store is reported', () async {
      final good = jsonEncode(_entry().toJson());
      final r = _repo({
        'artwork_diary': '[$good, {"id": 5}, "x", {"title": "no id"}]',
      });
      await r.repo.load();
      expect(r.repo.entries.map((e) => e.id), ['a1']);

      for (final raw in ['{"a": 1}', 'not json']) {
        final damaged = _repo({'artwork_diary': raw});
        await damaged.repo.load();
        expect(damaged.repo.entries, isEmpty);
        expect(await damaged.store.getString('artwork_diary'), raw);
      }
    });

    test('an entry without a date falls back to when it was created', () {
      final entry = ArtworkEntry.fromJson({
        'id': 'x',
        'title': 'Old',
        'createdAtEpochMs': DateTime(2026, 3, 4, 15).millisecondsSinceEpoch,
      });
      expect(entry.date, DateTime(2026, 3, 4));
      expect(entry.status, ArtworkStatus.finished);
      expect(entry.photos, isEmpty);
      expect(entry.paletteId, isNull);
    });
  });

  group('photos', () {
    test('a photo is copied in and read back by its name', () async {
      final r = _repo();
      final String name = await r.repo.addPhoto(_jpeg(1));
      expect(name, endsWith('.jpg'));
      expect(isSafePhotoName(name), isTrue);
      expect(await r.repo.photoBytes(name), _jpeg(1));
      expect(await r.repo.photoBytes('missing.jpg'), isNull);
      expect(await r.repo.addPhoto(_png()), endsWith('.png'));
    });

    test('removing a photo from an entry deletes its file', () async {
      final r = _repo();
      await r.repo.load();
      final String a = await r.repo.addPhoto(_jpeg(1));
      final String b = await r.repo.addPhoto(_jpeg(2));
      await r.repo.save(_entry(photos: [a, b]));
      expect(r.photos.names, {a, b});

      await r.repo.save(_entry(photos: [b]));
      expect(r.photos.names, {b});
      expect(r.repo.entries.single.photos, [b]);
    });

    test('deleting an entry deletes its photos, and only its own', () async {
      final r = _repo();
      await r.repo.load();
      final String a = await r.repo.addPhoto(_jpeg(1));
      final String b = await r.repo.addPhoto(_jpeg(2));
      await r.repo.save(_entry(id: 'one', photos: [a]));
      await r.repo.save(_entry(id: 'two', photos: [b]));

      await r.repo.delete('one');
      expect(r.photos.names, {b});
    });

    test('a photo still used by another entry is kept', () async {
      final r = _repo();
      await r.repo.load();
      final String shared = await r.repo.addPhoto(_jpeg(1));
      await r.repo.save(_entry(id: 'one', photos: [shared]));
      await r.repo.save(_entry(id: 'two', photos: [shared]));
      await r.repo.delete('one');
      expect(r.photos.names, {shared});
    });

    test('a missing file is ignored when its entry goes', () async {
      final r = _repo();
      await r.repo.load();
      await r.repo.save(_entry(photos: ['gone.jpg']));
      await r.repo.delete('a1');
      expect(r.repo.entries, isEmpty);
    });

    test('a name that is a path is never read or deleted', () async {
      expect(isSafePhotoName('../secret.jpg'), isFalse);
      expect(isSafePhotoName('a/b.jpg'), isFalse);
      expect(isSafePhotoName(r'a\b.jpg'), isFalse);
      expect(isSafePhotoName('.hidden'), isFalse);
      expect(isSafePhotoName(''), isFalse);
      expect(isSafePhotoName('abc-1_2.jpg'), isTrue);

      final r = _repo();
      r.photos.put('ok.jpg', _jpeg(1));
      expect(await r.repo.photoBytes('../ok.jpg'), isNull);
      await r.photos.delete('../ok.jpg');
      expect(r.photos.names, {'ok.jpg'});
    });

    test(
      'restoring replaces the entries and deletes the photos that go',
      () async {
        final r = _repo();
        await r.repo.load();
        final String keep = await r.repo.addPhoto(_jpeg(1));
        final String drop = await r.repo.addPhoto(_jpeg(2));
        await r.repo.save(_entry(id: 'kept', photos: [keep]));
        await r.repo.save(_entry(id: 'dropped', photos: [drop]));

        await r.repo.restore([
          _entry(id: 'kept', photos: [keep], title: 'Restored'),
          _entry(id: 'new', photos: ['from-another-phone.jpg']),
        ]);
        expect(r.repo.entries.map((e) => e.id).toSet(), {'kept', 'new'});
        expect(r.photos.names, {keep});
        // The photo of the other phone is not there: no bytes, no crash.
        expect(await r.repo.photoBytes('from-another-phone.jpg'), isNull);
      },
    );
  });

  group('DirectoryArtworkPhotoStore', () {
    late Directory temp;

    setUp(() => temp = Directory.systemTemp.createTempSync('ink_lab_diary'));
    tearDown(() => temp.deleteSync(recursive: true));

    DirectoryArtworkPhotoStore store() => DirectoryArtworkPhotoStore(
      () => Directory('${temp.path}${Platform.pathSeparator}artworks'),
    );

    test('creates its folder, saves, reads and deletes real files', () async {
      final s = store();
      expect(await s.read('nothing.jpg'), isNull);

      final String name = await s.save(_jpeg(7));
      final File file = File(
        '${temp.path}${Platform.pathSeparator}artworks'
        '${Platform.pathSeparator}$name',
      );
      expect(file.existsSync(), isTrue);
      expect(await s.read(name), _jpeg(7));

      await s.delete(name);
      expect(file.existsSync(), isFalse);
      expect(await s.read(name), isNull);
      // A second delete, or a path, is quietly ignored.
      await s.delete(name);
      await s.delete('../x');
    });

    test('the repository cleans real files up with the entry', () async {
      final repo = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: store(),
        storage: FileArtworkDiaryStorage(directory: () => temp),
      );
      await repo.load();
      final String a = await repo.addPhoto(_jpeg(1));
      final String b = await repo.addPhoto(_png());
      await repo.save(_entry(photos: [a, b]));
      final Directory folder = Directory(
        '${temp.path}${Platform.pathSeparator}artworks',
      );
      expect(folder.listSync(), hasLength(2));

      await repo.save(_entry(photos: [b]));
      expect(folder.listSync(), hasLength(1));
      await repo.delete('a1');
      expect(folder.listSync(), isEmpty);
    });

    test('a failed file deletion stays queued for retry', () async {
      final repo = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: store(),
        storage: InMemoryArtworkDiaryStorage(),
      );
      final name = await repo.addPhoto(_jpeg(1));
      final file = File(
        '${temp.path}${Platform.pathSeparator}artworks'
        '${Platform.pathSeparator}$name',
      );
      await repo.save(_entry(photos: [name]));

      await IOOverrides.runZoned(
        () => repo.delete('a1'),
        createFile: (path) {
          expect(path, file.path);
          return _DeleteDeniedFile(file);
        },
      );
      expect(repo.entries, isEmpty);
      expect(await file.exists(), isTrue);

      await repo.retryPendingDeletes();
      expect(await file.exists(), isFalse);
    });
  });
}

final class _DeleteDeniedFile implements File {
  _DeleteDeniedFile(this._file);

  final File _file;

  @override
  Future<bool> exists() => _file.exists();

  @override
  Future<File> delete({bool recursive = false}) async {
    throw PathAccessException(_file.path, const OSError('access denied'));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Runs [onDelete] while a file is being deleted.
final class _HookedStore implements ArtworkPhotoStore {
  final _inner = InMemoryArtworkPhotoStore();
  void Function(String name) onDelete = (_) {};

  Set<String> get names => _inner.names;
  void put(String name, Uint8List bytes) => _inner.put(name, bytes);

  @override
  Future<void> delete(String name) async {
    await _inner.delete(name);
    onDelete(name);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FaultyDiaryStorage
    implements ArtworkDiaryStorage, ArtworkRecoveryCopies {
  final _inner = InMemoryArtworkDiaryStorage();
  final preserved = <String>[];
  final reads = <bool>[];
  int decodes = 0;
  int backupWrites = 0;
  bool failNextLiveRead = false;
  bool failNextBackupRead = false;
  bool failLiveWrite = false;
  bool failBackupWrite = false;
  bool failPreserve = false;

  Object? decode(String raw) {
    final value = jsonDecode(raw);
    decodes++;
    return value;
  }

  @override
  Future<String?> read({bool backup = false}) async {
    reads.add(backup);
    if (backup && failNextBackupRead) {
      failNextBackupRead = false;
      throw const FileSystemException('cannot read the diary backup');
    }
    if (!backup && failNextLiveRead) {
      failNextLiveRead = false;
      throw const FileSystemException('cannot read the live diary');
    }
    return _inner.read(backup: backup);
  }

  @override
  Future<void> write(String json, {bool backup = false}) async {
    if (backup) backupWrites++;
    if (backup ? failBackupWrite : failLiveWrite) {
      throw const FileSystemException('cannot verify the staged diary');
    }
    await _inner.write(json, backup: backup);
  }

  @override
  Future<void> preserveDocument(List<int> bytes, {bool backup = false}) async {
    if (failPreserve) throw const FileSystemException('cannot set aside copy');
    preserved.add(utf8.decode(bytes));
    await _inner.preserveDocument(bytes, backup: backup);
  }

  @override
  Future<List<String>> readPartialCopies() => _inner.readPartialCopies();
}
