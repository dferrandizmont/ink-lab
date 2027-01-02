import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ink_lab/core/app_version.dart';
import 'package:ink_lab/core/line_art/line_art_engine.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/data/page_try_draft.dart';

import '../support/editable_page.dart';
import '../support/photo_fixture.dart';
import 'fixtures.dart';

Uint8List photoBytes([int seed = 0]) => sampleJpeg(seed);

/// A diary entry with the photos it refers to.
ArtworkEntry entry({
  String id = 'e1',
  String title = 'A painting',
  List<String> photos = const <String>[],
  String? paintedPhoto,
}) => ArtworkEntry(
  id: id,
  title: title,
  date: DateTime(2026, 10, 30),
  photos: photos,
  paintedPhoto: paintedPhoto,
  createdAtEpochMs: 1,
);

/// The archive of [entries], as a ZIP file.
Uint8List zipOf(Map<String, List<int>> entries) {
  final Archive archive = Archive();
  for (final MapEntry<String, List<int>> file in entries.entries) {
    archive.addFile(ArchiveFile.bytes(file.key, file.value));
  }
  return ZipEncoder().encodeBytes(archive);
}

/// The manifest of an archive.
String manifestJson({
  String format = BackupArchiveService.formatId,
  int version = BackupArchiveService.formatVersion,
  int photos = 1,
  int? pages,
}) => jsonEncode(<String, Object>{
  'format': format,
  'version': version,
  'appVersion': appVersion,
  'photos': photos,
  'pages': ?pages,
});

/// A backup document with one diary entry that refers to [photo].
String documentWith(String photo) => jsonEncode(<String, Object>{
  'version': 1,
  'artworkDiary': <Object>[
    <String, Object>{
      'id': 'e1',
      'title': 'A painting',
      'date': '2026-10-30',
      'photos': <String>[photo],
      'createdAtEpochMs': 1,
    },
  ],
});

/// An archive with a manifest, a backup document and one photo.
Uint8List archiveOf({
  String? manifest,
  String? document,
  Map<String, List<int>>? photos,
  Map<String, List<int>> pages = const <String, List<int>>{},
}) => zipOf(<String, List<int>>{
  'manifest.json': utf8.encode(
    manifest ?? manifestJson(photos: photos?.length ?? 1, pages: pages.length),
  ),
  'backup.json': utf8.encode(document ?? documentWith('a.jpg')),
  for (final photo in (photos ?? {'a.jpg': photoBytes()}).entries)
    'photos/${photo.key}': photo.value,
  for (final MapEntry<String, List<int>> page in pages.entries)
    'pages/${page.key}': page.value,
});

/// The archive service of [h].
BackupArchiveService service(Harness h) =>
    BackupArchiveService(backup: h.backup(), photos: h.photos);

/// A matcher for the archives the app refuses.
Matcher refused(BackupArchiveReason reason) => throwsA(
  isA<BackupArchiveException>().having(
    (BackupArchiveException e) => e.reason,
    'reason',
    reason,
  ),
);

void main() {
  test('ZIP export and import strip GPS from older photos', () async {
    final source = await harness();
    final target = await harness();
    final Uint8List clean = sampleJpeg();
    final Uint8List original = jpegWithExif(clean);
    await source.artworkDiary.save(entry(photos: ['a.jpg']));
    source.photos.put('a.jpg', original);

    final Archive exported = ZipDecoder().decodeBytes(
      await service(source).exportArchive(),
    );
    expect(exported.find('photos/a.jpg')!.content, clean);
    expect(await source.photos.read('a.jpg'), original);

    await service(target).importArchive(archiveOf(photos: {'a.jpg': original}));
    expect(await target.photos.read('a.jpg'), clean);
  });

  test(
    'ZIP recovers photos with damaged framing on export and import',
    () async {
      final source = await harness();
      final target = await harness();
      final Uint8List jpeg = jpegWithExif(sampleJpeg());
      final image = img.Image(width: 8, height: 8)
        ..textData = {'GPS': 'sample'}
        ..exif = samplePhotoExif(1);
      final Uint8List png = img.encodePng(image);
      final Uint8List webp = img.encodeWebP(image);
      ByteData.sublistView(webp).setUint32(4, webp.length - 6, Endian.little);
      final fixtures = {
        'no-eoi.jpg': Uint8List.sublistView(jpeg, 0, jpeg.length - 2),
        'padding.jpg': Uint8List.fromList([
          ...jpeg.take(2),
          0x7f,
          ...jpegSegment(0xfe, 'GPS'.codeUnits),
          ...jpeg.skip(2),
        ]),
        'no-iend.png': Uint8List.sublistView(png, 0, png.length - 12),
        'bad-riff.webp': webp,
      };
      final artwork = entry(photos: fixtures.keys.toList());
      await source.artworkDiary.save(artwork);
      for (final photo in fixtures.entries) {
        source.photos.put(photo.key, photo.value);
      }

      final exported = await service(source).exportArchiveWithReport();
      expect(exported.unreadablePhotos, 0);
      final Archive zip = ZipDecoder().decodeBytes(exported.bytes);
      final int omitted = await service(target).importArchive(
        archiveOf(
          document: jsonEncode({
            'artworkDiary': [artwork.toJson()],
          }),
          photos: fixtures,
        ),
      );
      expect(omitted, 0);
      for (final photo in fixtures.entries) {
        final Uint8List restored = (await target.photos.read(photo.key))!;
        expect(restored, zip.find('photos/${photo.key}')!.content);
        expect(restored, isNot(photo.value));
        expect(String.fromCharCodes(restored), isNot(contains('GPS')));
        final img.Image decoded = img.decodeImage(restored)!;
        expect((decoded.width, decoded.height), (8, 8));
        expect(decoded.exif, isEmpty);
        expect(await source.photos.read(photo.key), photo.value);
      }
    },
  );

  test(
    'ZIP counts an unreadable photo and leaves out its editable page',
    () async {
      final source = await harness();
      final target = await harness();
      final page = await editablePageFixture();
      final artwork = entry(
        photos: ['good.jpg', 'bad.jpg'],
        paintedPhoto: 'bad.jpg',
      );
      final Uint8List jpeg = sampleJpeg();
      final int scan = Iterable<int>.generate(jpeg.length - 1)
          .firstWhere((i) => jpeg[i] == 0xff && jpeg[i + 1] == 0xda);
      final Uint8List bad = Uint8List.sublistView(jpeg, 0, scan);
      source.photos.put('good.jpg', photoBytes());
      source.photos.put('bad.jpg', bad);
      await source.artworkDiary.save(artwork, editablePage: page);

      final exported = await service(source).exportArchiveWithReport();
      expect(exported.unreadablePhotos, 1);
      final Archive zip = ZipDecoder().decodeBytes(exported.bytes);
      expect(zip.find('photos/good.jpg'), isNotNull);
      expect(zip.find('photos/bad.jpg'), isNull);
      expect(zip.find('pages/bad.jpg'), isNull);

      final int omitted = await service(target).importArchive(
        archiveOf(
          document: jsonEncode({
            'artworkDiary': [artwork.toJson()],
          }),
          photos: {'good.jpg': photoBytes(), 'bad.jpg': bad},
          pages: {'bad.jpg': await page.encode(forDiary: true)},
        ),
      );
      expect(omitted, 1);
      expect(target.photos.names, {'good.jpg'});
      expect(target.artworkDiary.entries.single.paintedPhoto, isNull);
      expect(
        await target.artworkDiary.editablePageStore.read('bad.jpg'),
        isNull,
      );
    },
  );

  test(
    'ZIP keeps JPEGs that move between Diary, recipes and swatches',
    () async {
      final target = await harness();
      final source = await harness();
      const marker = 'ohuhu_oahu:T2';
      BlendRecipe recipe(String photo) => BlendRecipe(
        id: 'blend',
        title: 'Blend',
        markerIds: [marker, 'ohuhu_oahu:R1'],
        photo: photo,
        createdAtEpochMs: 1,
        updatedAtEpochMs: 1,
      );
      for (final name in ['diary.jpg', 'sw-blend.jpg', 'sw-swatch.jpg']) {
        target.photos.put(name, photoBytes(1));
        source.photos.put(name, photoBytes(2));
      }
      await target.artworkDiary.save(entry(photos: ['diary.jpg']));
      await target.blendRecipes.save(recipe('sw-blend.jpg'));
      await target.markerExtras.restore(photos: {marker: 'sw-swatch.jpg'});
      await source.artworkDiary.save(entry(photos: ['sw-swatch.jpg']));
      await source.blendRecipes.save(recipe('diary.jpg'));
      await source.markerExtras.restore(photos: {marker: 'sw-blend.jpg'});

      await service(target)
          .importArchive(await service(source).exportArchive());

      expect(target.artworkDiary.entries.single.photos, ['sw-swatch.jpg']);
      expect(target.blendRecipes.recipes.single.photo, 'diary.jpg');
      expect(target.markerExtras.photoNames, {marker: 'sw-blend.jpg'});
      for (final name in ['diary.jpg', 'sw-blend.jpg', 'sw-swatch.jpg']) {
        expect(await target.photos.read(name), photoBytes(2), reason: name);
      }
    },
  );

  test(
    'a JPEG shared after ZIP restore survives repaint and owner removal',
    () async {
      final source = await harness();
      final target = await harness();
      final page = await editablePageFixture();
      const name = 'sw-shared.jpg';
      const marker = 'ohuhu_oahu:T2';
      source.photos.put(name, photoBytes(1));
      await source.artworkDiary.save(
        entry(photos: [name], paintedPhoto: name),
        editablePage: page,
      );
      await source.blendRecipes.save(
        BlendRecipe(
          id: 'blend',
          title: 'Blend',
          markerIds: [marker, 'ohuhu_oahu:R1'],
          photo: name,
          createdAtEpochMs: 1,
          updatedAtEpochMs: 1,
        ),
      );
      await source.markerExtras.restore(photos: {marker: name});

      await service(target)
          .importArchive(await service(source).exportArchive());
      final newPhoto = await target.artworkDiary.repaint(
        'e1',
        photoBytes(2),
        page,
        [],
      );
      expect(await target.artworkDiary.photoBytes(newPhoto), photoBytes(2));
      expect(await target.artworkDiary.editablePageStore.read(name), isNull);
      expect(await target.blendRecipes.photoBytes(name), photoBytes(1));
      expect(await target.markerExtras.photoBytes(marker), photoBytes(1));

      await target.artworkDiary.save(entry(photos: [newPhoto, name]));
      await target.artworkDiary.delete('e1');
      expect(await target.blendRecipes.photoBytes(name), photoBytes(1));
      await target.blendRecipes.delete('blend');
      expect(await target.markerExtras.photoBytes(marker), photoBytes(1));
      await target.markerExtras.removePhoto(marker);
      expect(await target.photos.read(name), isNull);
    },
  );

  test(
    'ZIP stages only the last Diary record and its attachments for an ID',
    () async {
      final target = await harness();
      final page = await (await editablePageFixture()).encode(forDiary: true);
      final first = entry(photos: ['old.jpg'], paintedPhoto: 'old.jpg');
      final last = entry(photos: ['new.jpg'], paintedPhoto: 'new.jpg');
      await service(target).importArchive(
        archiveOf(
          document: jsonEncode({
            'artworkDiary': [first.toJson(), last.toJson()],
          }),
          photos: {'old.jpg': photoBytes(1), 'new.jpg': photoBytes(2)},
          pages: {'old.jpg': page, 'new.jpg': page},
        ),
      );
      expect(target.artworkDiary.entries, [last]);
      expect(target.photos.names, {'new.jpg'});
      expect(
        await target.artworkDiary.editablePageStore.read('old.jpg'),
        isNull,
      );
      expect(await target.artworkDiary.editablePage('e1'), isNotNull);
    },
  );

  test('an import marks itself in progress and always clears it', () async {
    final target = await harness();
    final references = ArtworkPhotoReferences.of(target.photos);
    final seen = <bool>[];
    expect(references.importInProgress, isFalse);

    final archive = archiveOf();
    final inspected = await service(target).inspectArchive(archive);
    expect(references.importInProgress, isFalse);
    final done = service(target).importInspected(inspected);
    seen.add(references.importInProgress);
    await done;
    expect(seen, [true]);
    expect(references.importInProgress, isFalse);

    await expectLater(
      service(target).importArchive(Uint8List.fromList([1, 2, 3])),
      throwsA(isA<BackupArchiveException>()),
    );
    expect(references.importInProgress, isFalse);
  });

  test(
    'ZIP skips a valid unreferenced page and restores the referenced files',
    () async {
      final target = await harness();
      final page = await (await editablePageFixture()).encode(forDiary: true);
      final imported = entry(photos: ['a.jpg'], paintedPhoto: 'a.jpg');
      await service(target).importArchive(
        archiveOf(
          document: jsonEncode({
            'artworkDiary': [imported.toJson()],
          }),
          photos: {'a.jpg': photoBytes(), 'orphan.jpg': photoBytes()},
          pages: {'a.jpg': page, 'orphan.jpg': page},
        ),
      );
      expect(target.artworkDiary.entries, [imported]);
      expect(target.photos.names, {'a.jpg'});
      expect(await target.artworkDiary.editablePage('e1'), isNotNull);
      expect(
        await target.artworkDiary.editablePageStore.read('orphan.jpg'),
        isNull,
      );
    },
  );

  test(
    'unsafe ZIP page names are refused before either attachment store changes',
    () async {
      final target = await harness();
      final page = await editablePageFixture();
      target.photos.put('a.jpg', photoBytes(1));
      final local = entry(
        title: 'Local',
        photos: ['a.jpg'],
        paintedPhoto: 'a.jpg',
      );
      await target.artworkDiary.save(local, editablePage: page);
      final pages = target.artworkDiary.editablePageStore;
      final originalPage = await pages.read('a.jpg');
      final incoming = entry(
        photos: ['a.jpg', 'new.jpg'],
        paintedPhoto: 'new.jpg',
      );
      final document = jsonEncode({
        'artworkDiary': [incoming.toJson()],
      });

      for (final name in [
        '../bad.jpg',
        './bad.jpg',
        'sub/bad.jpg',
        '.hidden',
      ]) {
        await expectLater(
          service(target).importArchive(
            archiveOf(
              document: document,
              photos: {'a.jpg': photoBytes(2), 'new.jpg': photoBytes()},
              pages: {'new.jpg': originalPage!, name: originalPage},
            ),
          ),
          refused(BackupArchiveReason.badEntryName),
          reason: name,
        );
        expect(target.artworkDiary.entries, [local]);
        expect(target.photos.names, {'a.jpg'});
        expect(await target.photos.read('a.jpg'), photoBytes(1));
        expect(await pages.read('a.jpg'), originalPage);
        expect(await pages.read('new.jpg'), isNull);
      }
    },
  );

  test(
    'ZIP restores editable ink, colours and history alongside the JPEG',
    () async {
      final source = await harness();
      final page = await editablePageFixture();
      source.photos.put('paint.jpg', photoBytes());
      await source.artworkDiary.save(
        entry(photos: ['paint.jpg'], paintedPhoto: 'paint.jpg'),
        editablePage: page,
      );
      final bytes = await service(source).exportArchive();
      final zip = ZipDecoder().decodeBytes(bytes);
      expect(zip.find('pages/paint.jpg'), isNotNull);
      final target = await harness();
      await service(target).importArchive(bytes);
      expect(target.artworkDiary.entries, source.artworkDiary.entries);
      expect(await target.artworkDiary.photoBytes('paint.jpg'), photoBytes());
      final PageTryDraft restored = (await target.artworkDiary.editablePage(
        'e1',
      ))!;
      expect(restored.markers, page.markers);
      expect(restored.undoMarkers, page.undoMarkers);
      expect(restored.redoMarkers, page.redoMarkers);
      expect(restored.snapshot.paintState, page.snapshot.paintState);
      final engine = await LineArtEngine.restore(restored.snapshot);
      try {
        expect((await engine.redo()).revision, greaterThan(0));
      } finally {
        await engine.dispose();
      }

      final limited = BackupArchiveService(
        backup: source.backup(),
        photos: source.photos,
        maxTotalBytes: zip.files
            .where((file) => file.name != 'pages/paint.jpg')
            .fold(0, (total, file) => total + file.size),
      );
      await expectLater(
        limited.exportArchive(),
        refused(BackupArchiveReason.tooLarge),
      );
      await expectLater(
        limited.importArchive(bytes),
        refused(BackupArchiveReason.tooLarge),
      );

      const path = 'pages/paint.jpg';
      final valid = zip.find(path)!.content;
      final localPhoto = photoBytes(1);
      target.photos.put('paint.jpg', localPhoto);
      final badZipCrc = Uint8List.fromList(bytes);
      badZipCrc[centralHeaderOf(badZipCrc, path) + 16] ^= 1;
      for (final (damaged, reason) in [
        for (final pageBytes in [
          [1, 2, 3],
          Uint8List.fromList(valid)..[3] = 0x34,
          Uint8List.fromList(valid)..[8] ^= 1,
          Uint8List.fromList(valid)
            ..[3] = 0x32
            ..[8] ^= 1,
        ])
          (
            zipOf({
              for (final file in zip.files)
                file.name: file.name == path ? pageBytes : file.content,
            }),
            BackupArchiveReason.unsupportedFormat,
          ),
        (badZipCrc, BackupArchiveReason.notAnArchive),
        (breakData(bytes, path), BackupArchiveReason.notAnArchive),
      ]) {
        await expectLater(
          service(target).importArchive(damaged),
          refused(reason),
        );
        expect(target.artworkDiary.byId('e1')?.paintedPhoto, 'paint.jpg');
        expect(await target.artworkDiary.photoBytes('paint.jpg'), localPhoto);
        expect(
          await target.artworkDiary.editablePageStore.read('paint.jpg'),
          valid,
        );
        expect(await target.artworkDiary.editablePage('e1'), isNotNull);
      }
    },
  );

  test(
    'ZIP keeps JPEGs and current pages alongside a recognized IPD2 page',
    () async {
      final target = await harness();
      final valid = await (await editablePageFixture()).encode(forDiary: true);
      final pages = {
        'ipd2.jpg': Uint8List.fromList(valid)..[3] = 0x32,
        'valid.jpg': valid,
      };
      final document = jsonEncode({
        'artworkDiary': [
          for (final name in pages.keys)
            entry(id: name, photos: [name], paintedPhoto: name).toJson(),
        ],
        'wishlist': ['ohuhu_oahu:T2'],
      });
      final zip = archiveOf(
        document: document,
        photos: {for (final name in pages.keys) name: photoBytes()},
        pages: pages,
      );
      await service(target).importArchive(zip);

      expect(target.artworkDiary.entries, hasLength(pages.length));
      expect(target.wishlist.ids, contains('ohuhu_oahu:T2'));
      for (final name in pages.keys) {
        expect(await target.photos.read(name), photoBytes());
        expect(
          target.artworkDiary.byId(name)?.paintedPhoto,
          name == 'valid.jpg' ? name : null,
        );
        expect(
          await target.artworkDiary.editablePageStore.read(name),
          name == 'valid.jpg' ? valid : null,
        );
      }
      expect(await target.artworkDiary.editablePage('valid.jpg'), isNotNull);
    },
  );

  test('archive preserves mixed scope and per-marker brands', () async {
    final source = await harness();
    await source.appSettings.setScope(BrandScope.mixedBrands);
    await source.savedPalettes.save(
      palette(
        baseCode: 'ohuhu_oahu:120',
        colorCodes: ['ohuhu_oahu:120', 'decotime:120'],
      ),
    );
    final bytes = await service(source).exportArchive();
    final target = await harness();
    await service(target).importArchive(bytes);
    expect(target.appSettings.scope, BrandScope.mixedBrands);
    expect(
      target.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu).single.colorIds,
      ['ohuhu_oahu:120', 'decotime:120'],
    );
  });
  test(
    'ZIP preserves a migrated file diary and persists the restored diary',
    () async {
      final temp = Directory.systemTemp.createTempSync('ink_lab_backup_diary');
      addTearDown(() => temp.deleteSync(recursive: true));
      final sourceStorage = FileArtworkDiaryStorage(
        directory: () => Directory('${temp.path}/source'),
      );
      final source = await harness({
        StoredArtworkDiaryRepository.storageKey: jsonEncode([
          entry(photos: ['a.jpg']).toJson(),
        ]),
      }, sourceStorage);
      source.photos.put('a.jpg', photoBytes());
      expect(
        await source.store.containsKey(StoredArtworkDiaryRepository.storageKey),
        isFalse,
      );
      final archive = await service(source).exportArchive();
      final document = jsonDecode(
        utf8.decode(
          ZipDecoder().decodeBytes(archive).find('backup.json')!.content,
        ),
      ) as Map<String, dynamic>;
      final Map<String, dynamic> diary =
          (document['artworkDiary'] as List).single as Map<String, dynamic>;
      expect(diary['id'], 'e1');

      final targetStorage = FileArtworkDiaryStorage(
        directory: () => Directory('${temp.path}/target'),
      );
      final target = await harness(null, targetStorage);
      await service(target).importArchive(archive);
      final reloaded = StoredArtworkDiaryRepository(
        target.store,
        photos: target.photos,
        storage: targetStorage,
      );
      await reloaded.load();
      expect(reloaded.entries, source.artworkDiary.entries);
      expect(await reloaded.photoBytes('a.jpg'), photoBytes());
      expect(
        await target.store.containsKey(StoredArtworkDiaryRepository.storageKey),
        isFalse,
      );
    },
  );
  group('an incomplete backup', () {
    /// A diary entry, a recipe and a swatch, with their photos, and two
    /// painted pages.
    Future<Harness> device() async {
      final Harness h = await harness();
      final page = await editablePageFixture();
      for (final String name in <String>[
        'a.jpg',
        'p1.jpg',
        'p2.jpg',
        'recipe.jpg',
        'sw-1.jpg',
      ]) {
        h.photos.put(name, photoBytes());
      }
      await h.artworkDiary.save(
        entry(photos: <String>['a.jpg', 'p1.jpg'], paintedPhoto: 'p1.jpg'),
        editablePage: page,
      );
      await h.artworkDiary.save(
        entry(id: 'e2', photos: <String>['p2.jpg'], paintedPhoto: 'p2.jpg'),
        editablePage: page,
      );
      await h.blendRecipes.save(
        BlendRecipe(
          id: 'blend',
          title: 'Blend',
          markerIds: <String>['ohuhu_oahu:T2', 'ohuhu_oahu:R1'],
          photo: 'recipe.jpg',
          createdAtEpochMs: 1,
          updatedAtEpochMs: 1,
        ),
      );
      await h.markerExtras.restore(
        photos: <String, String>{'ohuhu_oahu:T2': 'sw-1.jpg'},
      );
      return h;
    }

    List<int> counts(BackupExport made) => <int>[
      made.missingPhotos,
      made.unreadablePhotos,
      made.lostPages,
    ];

    test('counts what is missing, what is unreadable and the pages', () async {
      final Harness h = await device();
      final BackupExport whole = await service(h).exportArchiveWithReport();
      expect(counts(whole), <int>[0, 0, 0]);
      expect(whole.partial, isFalse);

      // Gone: a recipe photo and a swatch. Unreadable: a diary photo.
      await h.photos.delete('recipe.jpg');
      await h.photos.delete('sw-1.jpg');
      h.photos.put('a.jpg', Uint8List.fromList(<int>[0xff, 0xd8, 0xff]));
      expect(counts(await service(h).exportArchiveWithReport()), <int>[
        2,
        1,
        0,
      ]);

      // A page that is gone and one that cannot be decoded.
      final pages = h.artworkDiary.editablePageStore;
      await pages.delete('p1.jpg');
      await pages.restore('p2.jpg', Uint8List.fromList(<int>[1, 2, 3]));
      final BackupExport made = await service(h).exportArchiveWithReport();
      expect(counts(made), <int>[2, 1, 2]);
      expect(made.partial, isTrue);
      final Archive read = ZipDecoder().decodeBytes(made.bytes);
      expect(read.find('photos/p1.jpg'), isNotNull);
      expect(read.find('pages/p1.jpg'), isNull);
    });

    test('a page whose photo is gone is lost with it', () async {
      final Harness h = await device();
      await h.photos.delete('p1.jpg');
      final BackupExport made = await service(h).exportArchiveWithReport();
      expect(counts(made), <int>[1, 0, 1]);
    });

    test('a change while the files are read starts the copy again', () async {
      final Harness h = await device();
      bool changed = false;
      final store = HookedPhotoStore(h.photos, (String name) async {
        if (changed) return;
        changed = true;
        // The entry read first goes, with its photos and its page.
        await h.artworkDiary.delete('e1');
      });
      final BackupExport made = await BackupArchiveService(
        backup: h.backup(),
        photos: store,
      ).exportArchiveWithReport();
      expect(counts(made), <int>[0, 0, 0]);
      final Archive read = ZipDecoder().decodeBytes(made.bytes);
      expect(read.files.map((ArchiveFile f) => f.name).toSet(), <String>{
        'manifest.json',
        'backup.json',
        'photos/p2.jpg',
        'photos/recipe.jpg',
        'photos/sw-1.jpg',
        'pages/p2.jpg',
      });
      final Harness target = await harness();
      await service(target).importArchive(made.bytes);
      expect(target.artworkDiary.entries.single.id, 'e2');
    });

    test('data that never stays still makes no copy', () async {
      final Harness h = await device();
      int edits = 0;
      final store = HookedPhotoStore(h.photos, (String name) async {
        await h.artworkDiary.save(entry(id: 'busy', title: 'Edit ${edits++}'));
      });
      await expectLater(
        BackupArchiveService(backup: h.backup(), photos: store).exportArchive(),
        throwsA(isA<BackupExportException>()),
      );
      expect(edits, lessThan(40), reason: 'a few attempts only');
    });
  });

  group('a big backup', () {
    Future<Harness> device(int photos) async {
      final Harness h = await harness();
      for (int i = 0; i < photos; i++) {
        h.photos.put('p$i.jpg', photoBytes(i));
        await h.artworkDiary.save(entry(id: '$i', photos: <String>['p$i.jpg']));
      }
      return h;
    }

    test('stops reading at the first photo that does not fit', () async {
      final Harness h = await device(12);
      final int size = photoBytes().length;
      for (final (
            BackupArchiveService Function(ArtworkPhotoStore),
            BackupArchiveReason,
            int,
          )
          limit
          in <
            (
              BackupArchiveService Function(ArtworkPhotoStore),
              BackupArchiveReason,
              int,
            )
          >[
            (
              (ArtworkPhotoStore photos) => BackupArchiveService(
                backup: h.backup(),
                photos: photos,
                maxTotalBytes: size * 3 + size ~/ 2,
              ),
              BackupArchiveReason.tooLarge,
              4,
            ),
            (
              (ArtworkPhotoStore photos) => BackupArchiveService(
                backup: h.backup(),
                photos: photos,
                maxEntryBytes: size - 1,
              ),
              BackupArchiveReason.entryTooLarge,
              1,
            ),
            (
              // The document and the manifest are two entries.
              (ArtworkPhotoStore photos) => BackupArchiveService(
                backup: h.backup(),
                photos: photos,
                maxEntries: 5,
              ),
              BackupArchiveReason.tooManyEntries,
              4,
            ),
          ]) {
        final HookedPhotoStore photos = HookedPhotoStore(
          h.photos,
          (_) async {},
        );
        await expectLater(
          limit.$1(photos).exportArchive(),
          refused(limit.$2),
          reason: '${limit.$2}',
        );
        expect(photos.reads, limit.$3, reason: '${limit.$2}');
      }
    });

    test('stops at the first page that does not fit', () async {
      final Harness h = await harness();
      final PageTryDraft page = await editablePageFixture();
      for (int i = 0; i < 4; i++) {
        h.photos.put('p$i.jpg', photoBytes(i));
        await h.artworkDiary.save(
          entry(id: '$i', photos: <String>['p$i.jpg'], paintedPhoto: 'p$i.jpg'),
          editablePage: page,
        );
      }
      await expectLater(
        BackupArchiveService(
          backup: h.backup(),
          photos: h.photos,
          maxEntries: 7,
        ).exportArchive(),
        refused(BackupArchiveReason.tooManyEntries),
      );
    });

    test('inspecting and importing read and check the file once', () async {
      final Harness source = await device(3);
      final Uint8List zip = await service(source).exportArchive();
      final Harness target = await harness();
      final BackupArchiveService archive = service(target);
      final BackupInspection found = await archive.inspectArchive(zip);
      // The file itself is not needed any more.
      zip.fillRange(0, zip.length, 0);
      await archive.importInspected(found);
      expect(target.artworkDiary.entries, hasLength(3));
      expect(target.photos.names, source.photos.names);
      // What was unpacked is let go when the restore ends.
      expect(found.released, isTrue);
      await expectLater(archive.importInspected(found), throwsStateError);
    });

    test('an inspected file is released when it is not restored', () async {
      final Uint8List zip = await service(await device(1)).exportArchive();
      final Harness target = await harness();
      final BackupInspection found = await service(target).inspectArchive(zip);
      expect(found.released, isFalse);
      found.release();
      expect(found.released, isTrue);
      await expectLater(
        service(target).importInspected(found),
        throwsStateError,
      );
      expect(target.artworkDiary.entries, isEmpty);
    });

    test('the ZIP is written and read away from the UI isolate', () async {
      final Harness source = await device(40);
      int runs = 0;
      Future<R> counted<R>(FutureOr<R> Function() work) {
        runs++;
        return Isolate.run(work);
      }

      BackupArchiveService over(Harness h) => BackupArchiveService(
        backup: h.backup(),
        photos: h.photos,
        run: counted,
      );
      final BackupExport made = await over(source).exportArchiveWithReport();
      expect(runs, 1);
      expect(ZipDecoder().decodeBytes(made.bytes).files, hasLength(42));
      final Harness target = await harness();
      final BackupInspection found = await over(target)
          .inspectArchive(made.bytes);
      expect(runs, 2);
      await over(target).importInspected(found);
      expect(runs, 2, reason: 'unpacked once for the question and the restore');
      expect(target.photos.names, source.photos.names);
      // A refusal comes back from the isolate as it is.
      await expectLater(
        over(target).inspectArchive(
          archiveOf(photos: <String, List<int>>{'../a.jpg': photoBytes()}),
        ),
        refused(BackupArchiveReason.badEntryName),
      );
    });
  });

  group('before a restore', () {
    Future<Uint8List> pageBytes() async =>
        (await editablePageFixture()).encode(forDiary: true);

    String diary(List<ArtworkEntry> entries) => jsonEncode(<String, Object>{
      'version': 1,
      'artworkDiary': <Object>[for (final e in entries) e.toJson()],
    });

    test('says what the archive lacks', () async {
      final Uint8List page = await pageBytes();
      final BackupInspection found = await service(await harness())
          .inspectArchive(
            archiveOf(
              document: diary(<ArtworkEntry>[
                entry(
                  photos: <String>['a.jpg', 'gone.jpg'],
                  paintedPhoto: 'a.jpg',
                ),
                entry(
                  id: 'e2',
                  photos: <String>['b.jpg'],
                  paintedPhoto: 'b.jpg',
                ),
                entry(
                  id: 'e3',
                  photos: <String>['gone2.jpg'],
                  paintedPhoto: 'gone2.jpg',
                ),
              ]),
              photos: <String, List<int>>{
                'a.jpg': photoBytes(),
                'b.jpg': photoBytes(),
              },
              pages: <String, List<int>>{'a.jpg': page},
            ),
          );
      expect(found.missingPhotos, 2);
      expect(found.missingPages, 2);
      expect(found.lostLocalPages, 0);
    });

    test('counts only the local pages that are lost and still open', () async {
      final Harness h = await harness();
      final page = await editablePageFixture();
      for (final String id in <String>['same', 'lost', 'broken', 'only-here']) {
        h.photos.put('$id.jpg', photoBytes());
        await h.artworkDiary.save(
          entry(id: id, photos: <String>['$id.jpg'], paintedPhoto: '$id.jpg'),
          editablePage: page,
        );
      }
      await h.artworkDiary.editablePageStore.restore(
        'broken.jpg',
        Uint8List.fromList(<int>[1, 2, 3]),
      );
      final Uint8List archive = archiveOf(
        document: diary(<ArtworkEntry>[
          for (final String id in <String>['same', 'lost', 'broken', 'new'])
            entry(id: id, photos: <String>['$id.jpg'], paintedPhoto: '$id.jpg'),
        ]),
        photos: <String, List<int>>{
          for (final String id in <String>['same', 'lost', 'broken', 'new'])
            '$id.jpg': photoBytes(),
        },
        pages: <String, List<int>>{'same.jpg': await pageBytes()},
      );
      final BackupInspection found = await service(h).inspectArchive(archive);
      expect(found.missingPages, 3);
      expect(found.lostLocalPages, 1);

      // It still restores, as it always did.
      await service(h).importArchive(archive);
      expect(h.artworkDiary.byId('lost')?.paintedPhoto, isNull);
      expect(h.artworkDiary.byId('same')?.paintedPhoto, 'same.jpg');
    });

    test('a page lost to an unreadable photo of the archive counts', () async {
      final Harness h = await harness();
      h.photos.put('a.jpg', photoBytes());
      await h.artworkDiary.save(
        entry(photos: <String>['a.jpg'], paintedPhoto: 'a.jpg'),
        editablePage: await editablePageFixture(),
      );
      final BackupInspection found = await service(h).inspectArchive(
        archiveOf(
          document: diary(<ArtworkEntry>[
            entry(photos: <String>['a.jpg'], paintedPhoto: 'a.jpg'),
          ]),
          photos: <String, List<int>>{
            'a.jpg': <int>[0xff, 0xd8, 0xff],
          },
          pages: <String, List<int>>{'a.jpg': await pageBytes()},
        ),
      );
      expect(found.lostLocalPages, 1);
    });

    test('a backup without a diary takes no page away', () async {
      final Harness h = await harness();
      h.photos.put('a.jpg', photoBytes());
      await h.artworkDiary.save(
        entry(photos: <String>['a.jpg'], paintedPhoto: 'a.jpg'),
        editablePage: await editablePageFixture(),
      );
      final BackupInspection found = await service(h).inspectArchive(
        archiveOf(document: '{"version":1}', photos: <String, List<int>>{}),
      );
      expect(found.lostLocalPages, 0);
    });

    test('refuses counts that contradict the files', () async {
      final Harness h = await harness();
      final Uint8List page = await pageBytes();
      for (final Uint8List archive in <Uint8List>[
        archiveOf(manifest: manifestJson(photos: 2)),
        archiveOf(
          manifest: manifestJson(pages: 2),
          pages: <String, List<int>>{'a.jpg': page},
        ),
      ]) {
        await expectLater(
          service(h).inspectArchive(archive),
          refused(BackupArchiveReason.inconsistent),
        );
        await expectLater(
          service(h).importArchive(archive),
          refused(BackupArchiveReason.inconsistent),
        );
      }
      expect(h.artworkDiary.entries, isEmpty);
      // A manifest that gives no count contradicts nothing.
      await service(h).inspectArchive(
        archiveOf(
          manifest: '{"format":"ink-lab-backup","version":2}',
          pages: <String, List<int>>{'a.jpg': page},
        ),
      );
    });
  });

  group('the backup archive', () {
    test('carries the document, the manifest and the diary photos', () async {
      final Harness source = await harness();
      await source.artworkDiary.save(entry(photos: <String>['a.jpg']));
      source.photos.put('a.jpg', photoBytes());

      final Uint8List archive = await service(source).exportArchive();
      final Archive read = ZipDecoder().decodeBytes(archive);
      expect(
        read.files.map((ArchiveFile f) => f.name),
        containsAll(<String>['manifest.json', 'backup.json', 'photos/a.jpg']),
      );

      final Map<String, dynamic> manifest = jsonDecode(
        utf8.decode(read.find('manifest.json')!.content),
      ) as Map<String, dynamic>;
      expect(manifest['format'], 'ink-lab-backup');
      expect(manifest['version'], 1);
      expect(manifest['appVersion'], appVersion);
      expect(manifest['photos'], 1);

      // The document inside is the one the clipboard backup carries.
      expect(
        utf8.decode(read.find('backup.json')!.content),
        source.backup().exportJson(),
      );
    });

    test('comes back with the diary and the photos', () async {
      final Harness source = await harness();
      await source.artworkDiary.save(entry(photos: <String>['a.jpg']));
      source.photos.put('a.jpg', photoBytes());
      final Uint8List archive = await service(source).exportArchive();

      final Harness target = await harness();
      await service(target).importArchive(archive);

      expect(target.artworkDiary.entries.single.id, 'e1');
      expect(target.artworkDiary.entries.single.photos, <String>['a.jpg']);
      expect(await target.photos.read('a.jpg'), photoBytes());
    });

    test(
      'a temporary photo read error aborts export and can be retried',
      () async {
        final source = await harness();
        await source.artworkDiary.save(entry(photos: ['a.jpg']));
        source.photos.put('a.jpg', photoBytes());
        final archive = BackupArchiveService(
          backup: source.backup(),
          photos: RefusingPhotoStore(source.photos, {})..failRead = true,
        );
        await expectLater(
          archive.exportArchive(),
          throwsA(isA<FileSystemException>()),
        );
        final zip = ZipDecoder().decodeBytes(await archive.exportArchive());
        expect(zip.find('photos/a.jpg'), isNotNull);
      },
    );

    test('leaves out the photo whose file is missing', () async {
      final Harness source = await harness();
      await source.artworkDiary.save(
        entry(photos: <String>['a.jpg', 'gone.jpg']),
      );
      source.photos.put('a.jpg', photoBytes());

      final Uint8List archive = await service(source).exportArchive();
      final Archive read = ZipDecoder().decodeBytes(archive);
      expect(read.find('photos/a.jpg'), isNotNull);
      expect(read.find('photos/gone.jpg'), isNull);
    });

    test(
      'restore keeps existing attachment bytes when cleanup is suspended',
      () async {
        final source = await harness();
        await source.artworkDiary.save(entry(photos: ['a.jpg']));
        source.photos.put('a.jpg', photoBytes(2));
        final archive = await service(source).exportArchive();

        final target = await harness();
        target.photos.put('a.jpg', photoBytes(1));
        ArtworkPhotoReferences.of(target.photos).cleanupSuspended = true;
        await service(target).importArchive(archive);

        final restoredName = target.artworkDiary.entries.single.photos.single;
        expect(restoredName, isNot('a.jpg'));
        expect(await target.photos.read('a.jpg'), photoBytes(1));
        expect(await target.photos.read(restoredName), photoBytes(2));
      },
    );

    test('deletes the photos of the entries it replaces', () async {
      final Harness source = await harness();
      await source.artworkDiary.save(entry(photos: <String>['a.jpg']));
      source.photos.put('a.jpg', photoBytes());
      final Uint8List archive = await service(source).exportArchive();

      final Harness target = await harness();
      await target.artworkDiary.save(
        entry(id: 'old', photos: <String>['o.jpg']),
      );
      target.photos.put('o.jpg', photoBytes());

      await service(target).importArchive(archive);
      expect(target.artworkDiary.entries.single.id, 'e1');
      expect(await target.photos.read('a.jpg'), photoBytes());
      expect(await target.photos.read('o.jpg'), isNull);
    });

    test('keeps the diary as it was when a photo cannot be written', () async {
      final Harness source = await harness();
      await source.artworkDiary.save(entry(photos: <String>['a.jpg', 'b.jpg']));
      source.photos.put('a.jpg', photoBytes());
      source.photos.put('b.jpg', photoBytes());
      final Uint8List archive = await service(source).exportArchive();

      final Harness target = await harness();
      await target.artworkDiary.save(
        entry(id: 'old', photos: <String>['o.jpg']),
      );
      target.photos.put('o.jpg', photoBytes());

      final BackupArchiveService failing = BackupArchiveService(
        backup: target.backup(),
        photos: RefusingPhotoStore(target.photos, <String>{'b.jpg'}),
      );
      await expectLater(
        failing.importArchive(archive),
        refused(BackupArchiveReason.writeFailed),
      );
      // Nothing was imported: the diary is as it was and so are the photos.
      expect(target.artworkDiary.entries.single.id, 'old');
      expect(target.photos.names, <String>{'o.jpg'});
    });

    test(
      'a failed Diary import puts back every section and its photos',
      () async {
        final Harness source = await harness();
        final page = await editablePageFixture();
        const marker = 'ohuhu_oahu:T2';
        await source.artworkDiary.save(
          entry(photos: ['a.jpg', 'b.jpg'], paintedPhoto: 'b.jpg'),
          editablePage: page,
        );
        await source.blendRecipes.save(
          BlendRecipe(
            id: 'blend',
            title: 'Blend',
            markerIds: [marker, 'ohuhu_oahu:R1'],
            photo: 'recipe.jpg',
            createdAtEpochMs: 1,
            updatedAtEpochMs: 1,
          ),
        );
        await source.markerExtras.restore(photos: {marker: 'sw-imported.jpg'});
        source.photos.put('a.jpg', photoBytes(8));
        source.photos.put('b.jpg', photoBytes(8));
        source.photos.put('recipe.jpg', photoBytes(5));
        source.photos.put('sw-imported.jpg', photoBytes(7));
        final Uint8List archive = await service(source).exportArchive();

        final Harness target = await harness(null, RefusingDiaryStorage());
        // The photo 'a.jpg' exists with other bytes, and must come back as it
        // was; 'b.jpg' is new, and must go.
        final Uint8List mine = photoBytes(3);
        target.photos.put('a.jpg', mine);
        await expectLater(
          service(target).importArchive(archive),
          throwsA(anything),
        );

        expect(await target.photos.read('a.jpg'), mine);
        expect(await target.photos.read('b.jpg'), isNull);
        expect(target.artworkDiary.entries, isEmpty);
        expect(
          await target.artworkDiary.editablePageStore.read('b.jpg'),
          isNull,
        );
        // The sections published before the diary failed are put back as
        // they were (none), and the photos staged for them go.
        expect(target.blendRecipes.recipes, isEmpty);
        expect(await target.photos.read('recipe.jpg'), isNull);
        expect(target.markerExtras.photoNames, isEmpty);
        expect(await target.photos.read('sw-imported.jpg'), isNull);
      },
    );
  });

  group('the archive that is refused', () {
    for (final String damaged in <String>[
      'photos/a.jpg',
      BackupArchiveService.backupEntryName,
      BackupArchiveService.manifestEntryName,
    ]) {
      test('a changed byte in $damaged', () async {
        // Stored, so the byte changed is a byte of the entry.
        final Archive archive = Archive()
          ..addFile(ArchiveFile.string('manifest.json', manifestJson()))
          ..addFile(ArchiveFile.string('backup.json', documentWith('a.jpg')))
          ..addFile(ArchiveFile.bytes('photos/a.jpg', photoBytes()));
        for (final ArchiveFile file in archive) {
          file.compression = CompressionType.none;
        }
        final Uint8List zip = ZipEncoder().encodeBytes(archive);
        await service(await harness()).inspectArchive(zip);

        final Uint8List entry = archive.find(damaged)!.readBytes()!;
        int at = 0;
        while (!Iterable<int>.generate(entry.length)
            .every((int i) => zip[at + i] == entry[i])) {
          at++;
        }
        // A letter of a text ("Ink", a version or a title), or pixels.
        final int inside = damaged == 'photos/a.jpg'
            ? entry.length - 10
            : utf8.decode(entry).indexOf(RegExp(r'[a-z0-9]"[,}]'));
        zip[at + inside] ^= 1;
        final Harness h = await harness();
        await expectLater(
          service(h).inspectArchive(zip),
          throwsA(isA<BackupArchiveException>()),
        );
        expect(h.photos.names, isEmpty);
      });
    }

    test('a count that is not a whole number', () async {
      for (final Object? count in <Object?>['1', 1.5, null, true]) {
        for (final String field in <String>['photos', 'pages']) {
          await expectLater(
            service(await harness()).inspectArchive(
              archiveOf(
                manifest: jsonEncode(<String, Object?>{
                  'format': BackupArchiveService.formatId,
                  'version': 1,
                  field: count,
                }),
              ),
            ),
            refused(BackupArchiveReason.inconsistent),
            reason: '$field: $count',
          );
        }
      }
      // No counts at all, as a hand-made archive, is fine.
      await service(await harness()).inspectArchive(
        archiveOf(
          manifest: jsonEncode(<String, Object?>{
            'format': BackupArchiveService.formatId,
            'version': 1,
          }),
        ),
      );
    });

    test('a file that is not a ZIP', () async {
      final Harness h = await harness();
      await expectLater(
        service(h).importArchive(Uint8List.fromList(utf8.encode('not a zip'))),
        refused(BackupArchiveReason.notAnArchive),
      );
    });

    test('an archive bigger than the limit', () async {
      final Harness h = await harness();
      final BackupArchiveService small = BackupArchiveService(
        backup: h.backup(),
        photos: h.photos,
        maxArchiveBytes: 16,
      );
      await expectLater(
        small.importArchive(archiveOf()),
        refused(BackupArchiveReason.tooLarge),
      );
    });

    test('an archive with too many entries', () async {
      final Harness h = await harness();
      final BackupArchiveService few = BackupArchiveService(
        backup: h.backup(),
        photos: h.photos,
        maxEntries: 2,
      );
      await expectLater(
        few.importArchive(archiveOf()),
        refused(BackupArchiveReason.tooManyEntries),
      );
    });

    test('a ZIP bomb, before it is unpacked', () async {
      final Harness h = await harness();
      final Uint8List bomb = zipOf(<String, List<int>>{
        'manifest.json': utf8.encode(manifestJson()),
        'backup.json': utf8.encode(documentWith('bomb.jpg')),
        'photos/bomb.jpg': Uint8List(40 * 1024 * 1024),
      });
      // The file is tiny; what it holds is not.
      expect(bomb.length, lessThan(1024 * 1024));
      await expectLater(
        service(h).importArchive(bomb),
        refused(BackupArchiveReason.entryTooLarge),
      );
    });

    test('a link or another special file, before it is unpacked', () async {
      final Harness h = await harness();
      final Uint8List plain = zipOf(<String, List<int>>{
        'manifest.json': utf8.encode(manifestJson()),
        'backup.json': utf8.encode(documentWith('a.jpg')),
        // 20 MB of zeros: small once packed, big when it is unpacked.
        'photos/a.jpg': Uint8List(20 * 1024 * 1024),
      });
      expect(plain.length, lessThan(1024 * 1024));
      for (final int mode in <int>[0xA1FF, 0x41ED, 0x11A4, 0x21A4, 0x61A4]) {
        final Uint8List archive = markUnix(plain, 'photos/a.jpg', mode);
        await expectLater(
          service(h).importArchive(archive),
          refused(BackupArchiveReason.badEntryName),
          reason: 'mode ${mode.toRadixString(16)} should be refused',
        );
      }
    });

    test('a link is never unpacked, not even to be refused', () async {
      final Harness h = await harness();
      final Uint8List plain = zipOf(<String, List<int>>{
        'manifest.json': utf8.encode(manifestJson()),
        'backup.json': utf8.encode(documentWith('a.jpg')),
        'photos/a.jpg': Uint8List(1024 * 1024),
      });
      // The packed bytes of the entry are broken: unpacking them would end in
      // a different refusal (an unreadable archive), so being refused as a
      // link proves nothing was unpacked.
      final Uint8List broken = breakData(plain, 'photos/a.jpg');
      await expectLater(
        service(h).importArchive(broken),
        refused(BackupArchiveReason.notAnArchive),
      );
      await expectLater(
        service(h).importArchive(markUnix(broken, 'photos/a.jpg', 0xA1FF)),
        refused(BackupArchiveReason.badEntryName),
      );
    });

    test('a regular file made on a Unix system is accepted', () async {
      final Harness h = await harness();
      final Uint8List archive = markUnix(archiveOf(), 'photos/a.jpg', 0x81A4);
      await service(h).importArchive(archive);
      expect(await h.photos.read('a.jpg'), isNotNull);
    });

    test('an entry whose local name is not the one that was checked', () async {
      final Harness h = await harness();
      final Uint8List plain = zipOf(<String, List<int>>{
        'manifest.json': utf8.encode(manifestJson()),
        'backup.json': utf8.encode(documentWith('a.jpg')),
        'photos/a.jpg': photoBytes(),
        'photos/b.jpg': photoBytes(),
      });
      // Only the local header is changed, so the central directory, which is
      // what the checks read, still names the entry 'photos/b.jpg'.
      for (final String name in <String>['photos/c.jpg', 'photos/a.jpg']) {
        await expectLater(
          service(h)
              .importArchive(renameLocalEntry(plain, 'photos/b.jpg', name)),
          refused(BackupArchiveReason.badEntryName),
          reason: 'a local header named "$name" should be refused',
        );
      }
      expect(h.photos.names, isEmpty);
    });

    test('an entry name that points outside the folder', () async {
      final Harness h = await harness();
      for (final String name in <String>[
        'photos/../evil.jpg',
        'photos/./evil.jpg',
        '/etc/passwd',
        'evil.jpg',
        'photos/',
        'photos',
        'photos/sub/evil.jpg',
      ]) {
        final Uint8List archive = zipOf(<String, List<int>>{
          'manifest.json': utf8.encode(manifestJson()),
          'backup.json': utf8.encode(documentWith('a.jpg')),
          name: photoBytes(),
        });
        await expectLater(
          service(h).importArchive(archive),
          refused(BackupArchiveReason.badEntryName),
          reason: 'the entry "$name" should be refused',
        );
      }
    });

    test('an entry name with a backslash', () async {
      final Harness h = await harness();
      // The ZIP writer turns a backslash into a slash, so the name is put
      // back the way a hostile file would have it.
      final Uint8List archive = renameEntry(
        zipOf(<String, List<int>>{
          'manifest.json': utf8.encode(manifestJson()),
          'backup.json': utf8.encode(documentWith('a.jpg')),
          'photos/a.jpg': photoBytes(),
        }),
        'photos/a.jpg',
        r'photos\a.jpg',
      );
      await expectLater(
        service(h).importArchive(archive),
        refused(BackupArchiveReason.badEntryName),
      );
    });

    test('the same entry twice', () async {
      final Harness h = await harness();
      final Uint8List archive = renameEntry(
        zipOf(<String, List<int>>{
          'manifest.json': utf8.encode(manifestJson()),
          'backup.json': utf8.encode(documentWith('a.jpg')),
          'photos/a.jpg': photoBytes(),
          'photos/b.jpg': photoBytes(),
        }),
        'photos/b.jpg',
        'photos/a.jpg',
      );
      await expectLater(
        service(h).importArchive(archive),
        refused(BackupArchiveReason.duplicateEntry),
      );
    });

    test('a photo that is not an image', () async {
      final Harness h = await harness();
      final Uint8List archive = archiveOf(
        photos: <String, List<int>>{
          'a.jpg': utf8.encode('this is not a photo'),
        },
      );
      await expectLater(
        service(h).importArchive(archive),
        refused(BackupArchiveReason.notAPhoto),
      );
    });

    test('a manifest of another version', () async {
      final Harness h = await harness();
      await expectLater(
        service(h).importArchive(archiveOf(manifest: manifestJson(version: 3))),
        refused(BackupArchiveReason.unsupportedFormat),
      );
    });

    test('a manifest of another format', () async {
      final Harness h = await harness();
      await expectLater(
        service(h).importArchive(
          archiveOf(manifest: manifestJson(format: 'somebody-else')),
        ),
        refused(BackupArchiveReason.unsupportedFormat),
      );
    });

    test('an archive without a manifest', () async {
      final Harness h = await harness();
      final Uint8List archive = zipOf(<String, List<int>>{
        'backup.json': utf8.encode(documentWith('a.jpg')),
        'photos/a.jpg': photoBytes(),
      });
      await expectLater(
        service(h).importArchive(archive),
        refused(BackupArchiveReason.unsupportedFormat),
      );
    });

    test('a document this build does not read', () async {
      final Harness h = await harness();
      await h.artworkDiary.save(entry(id: 'old', photos: <String>['o.jpg']));
      h.photos.put('o.jpg', photoBytes());

      await expectLater(
        service(h).importArchive(archiveOf(document: '{"version": 99}')),
        refused(BackupArchiveReason.unsupportedFormat),
      );
      // Nothing was written: the diary and the photos are as they were.
      expect(h.artworkDiary.entries.single.id, 'old');
      expect(h.photos.names, <String>{'o.jpg'});
    });
  });

  test('the clipboard JSON still imports', () async {
    final Harness source = await harness();
    await source.savedPalettes.save(palette(id: 'p1'));
    await source.artworkDiary.save(entry(id: 'd1', title: 'Forest page'));
    final String json = source.backup().exportJson();

    final Harness target = await harness();
    await target.backup().importJson(json);
    expect(target.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu), isNotEmpty);
    expect(target.artworkDiary.entries.single.title, 'Forest page');
  });
}

/// Copies [bytes] with every [from] replaced by [to], which must be as long.
Uint8List renameEntry(Uint8List bytes, String from, String to) {
  final List<int> needle = utf8.encode(from);
  final List<int> replacement = utf8.encode(to);
  expect(replacement, hasLength(needle.length));
  final Uint8List copy = Uint8List.fromList(bytes);
  for (int i = 0; i + needle.length <= copy.length; i++) {
    bool matches = true;
    for (int j = 0; j < needle.length; j++) {
      if (copy[i + j] != needle[j]) {
        matches = false;
        break;
      }
    }
    if (matches) copy.setRange(i, i + needle.length, replacement);
  }
  return copy;
}

/// Copies [bytes] with the first [from] replaced by [to], which must be as
/// long: the local header of an entry comes before its data and before the
/// central directory, so this renames the entry in the local header only.
Uint8List renameLocalEntry(Uint8List bytes, String from, String to) {
  final List<int> needle = utf8.encode(from);
  expect(utf8.encode(to), hasLength(needle.length));
  final Uint8List copy = Uint8List.fromList(bytes);
  final int at = indexOf(copy, needle);
  expect(at, greaterThan(0));
  copy.setRange(at, at + needle.length, utf8.encode(to));
  return copy;
}

/// Where [needle] first appears in [bytes], from [start]; -1 when it does not.
int indexOf(Uint8List bytes, List<int> needle, [int start = 0]) {
  for (int i = start; i + needle.length <= bytes.length; i++) {
    bool matches = true;
    for (int j = 0; j < needle.length; j++) {
      if (bytes[i + j] != needle[j]) {
        matches = false;
        break;
      }
    }
    if (matches) return i;
  }
  return -1;
}

/// Where the central directory header of the entry [name] starts.
int centralHeaderOf(Uint8List bytes, String name) {
  const List<int> signature = <int>[0x50, 0x4B, 0x01, 0x02];
  int at = indexOf(bytes, signature);
  while (at >= 0) {
    final int nameLength = bytes[at + 28] | (bytes[at + 29] << 8);
    final String found = utf8.decode(
      bytes.sublist(at + 46, at + 46 + nameLength),
    );
    if (found == name) return at;
    at = indexOf(bytes, signature, at + 4);
  }
  fail('no central directory header for $name');
}

/// Copies [bytes] with the entry [name] marked, in the central directory, as
/// made on a Unix system with the file mode [mode] (type and permissions).
Uint8List markUnix(Uint8List bytes, String name, int mode) {
  final Uint8List copy = Uint8List.fromList(bytes);
  final int at = centralHeaderOf(copy, name);
  // "Version made by": the upper byte is the system, 3 for Unix.
  copy[at + 5] = 3;
  // The external attributes: the mode in the upper 16 bits.
  copy[at + 38] = 0;
  copy[at + 39] = 0;
  copy[at + 40] = mode & 0xFF;
  copy[at + 41] = (mode >> 8) & 0xFF;
  return copy;
}

/// Copies [bytes] with the packed data of the entry [name] overwritten with
/// bytes no deflate stream can start with.
Uint8List breakData(Uint8List bytes, String name) {
  final Uint8List copy = Uint8List.fromList(bytes);
  final int at = centralHeaderOf(copy, name);
  final int packed =
      copy[at + 20] |
      (copy[at + 21] << 8) |
      (copy[at + 22] << 16) |
      (copy[at + 23] << 24);
  expect(packed, greaterThan(0));
  // The local header: 30 bytes, then the name, then the extra field.
  final int local =
      copy[at + 42] |
      (copy[at + 43] << 8) |
      (copy[at + 44] << 16) |
      (copy[at + 45] << 24);
  final int nameLength = copy[local + 26] | (copy[local + 27] << 8);
  final int extraLength = copy[local + 28] | (copy[local + 29] << 8);
  final int start = local + 30 + nameLength + extraLength;
  copy.fillRange(start, start + packed, 0xFF);
  return copy;
}

/// A diary document store that refuses writes, like a full disk.
final class RefusingDiaryStorage implements ArtworkDiaryStorage {
  @override
  Future<String?> read({bool backup = false}) async => null;

  @override
  Future<void> write(String json, {bool backup = false}) async {
    throw const FileSystemException('the disk is full');
  }
}

/// A photo store that refuses to write the photos whose name it was given.
/// Runs [onRead] before each read, to change the data while a copy is made.
final class HookedPhotoStore implements ArtworkPhotoStore, StrictPhotoReader {
  HookedPhotoStore(this.inner, this.onRead);

  final InMemoryArtworkPhotoStore inner;
  final Future<void> Function(String name) onRead;
  int reads = 0;

  @override
  Future<Uint8List?> readOrThrow(String name) async {
    reads++;
    await onRead(name);
    return inner.read(name);
  }

  @override
  Future<String> save(Uint8List bytes) => inner.save(bytes);

  @override
  Future<Uint8List?> read(String name) => readOrThrow(name);

  @override
  Future<void> delete(String name) => inner.delete(name);

  @override
  Future<void> restore(String name, Uint8List bytes) =>
      inner.restore(name, bytes);
}

final class RefusingPhotoStore implements ArtworkPhotoStore, StrictPhotoReader {
  RefusingPhotoStore(this.inner, this.failures);

  final ArtworkPhotoStore inner;
  final Set<String> failures;
  bool failRead = false;

  @override
  Future<String> save(Uint8List bytes) => inner.save(bytes);

  @override
  Future<Uint8List?> read(String name) => inner.read(name);

  @override
  Future<Uint8List?> readOrThrow(String name) async {
    if (failRead) {
      failRead = false;
      throw FileSystemException('temporary read error', name);
    }
    return inner.read(name);
  }

  @override
  Future<void> delete(String name) => inner.delete(name);

  @override
  Future<void> restore(String name, Uint8List bytes) async {
    if (failures.contains(name)) {
      throw FileSystemException('the disk is full', name);
    }
    await inner.restore(name, bytes);
  }
}
