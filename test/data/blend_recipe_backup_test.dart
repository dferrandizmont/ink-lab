import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';

import '../support/photo_fixture.dart';
import 'fixtures.dart';

Uint8List jpeg([int fill = 0]) => sampleJpeg(fill);

BlendRecipe recipe({
  String id = 'r1',
  String title = 'Sunset',
  String? photo,
  List<String> markers = const <String>['ohuhu_oahu:B1', 'copic:R20'],
}) => BlendRecipe(
  id: id,
  title: title,
  markerIds: markers,
  note: 'B1 then R20, E40 on the edges',
  photo: photo,
  createdAtEpochMs: 1000,
  updatedAtEpochMs: 2000,
);

void main() {
  group('clipboard backup (JSON document)', () {
    test(
      'carries the recipes, and export, import, export is byte-identical',
      () async {
        final Harness a = await harness();
        await a.blendRecipes.save(recipe(photo: 'p.jpg'));
        await a.blendRecipes.save(recipe(id: 'r2', title: 'Two'));
        final String first = a.backup().exportJson();
        expect(
          (jsonDecode(first) as Map<String, dynamic>)['blendRecipes'],
          hasLength(2),
        );

        final Harness b = await harness();
        await b.backup().importJson(first);
        expect(b.blendRecipes.recipes, a.blendRecipes.recipes);
        expect(b.backup().exportJson(), first);
      },
    );

    test('importing replaces the recipes the user had', () async {
      final Harness a = await harness();
      await a.blendRecipes.save(recipe(id: 'new', title: 'New'));
      final String document = a.backup().exportJson();

      final Harness b = await harness();
      await b.blendRecipes.save(recipe(id: 'old', title: 'Old'));
      await b.backup().importJson(document);
      expect(b.blendRecipes.recipes.map((BlendRecipe r) => r.id), <String>[
        'new',
      ]);
    });

    test(
      'a backup without the section leaves the recipes as they are',
      () async {
        final Harness a = await harness();
        await a.blendRecipes.save(recipe());
        await a.backup().importJson(jsonEncode(<String, Object>{'version': 1}));
        expect(a.blendRecipes.recipes.single.id, 'r1');
      },
    );

    test('an old backup (before the recipes) still imports', () async {
      final Harness a = await harness();
      final Map<String, dynamic> document =
          jsonDecode(a.backup().exportJson()) as Map<String, dynamic>
            ..remove('blendRecipes');
      final Harness b = await harness();
      await b.backup().importJson(jsonEncode(document));
      expect(b.blendRecipes.recipes, isEmpty);
    });

    test(
      'a damaged recipes section is refused and nothing is written',
      () async {
        final Harness a = await harness();
        await a.blendRecipes.save(recipe());
        final Map<String, dynamic> document =
            jsonDecode(a.backup().exportJson()) as Map<String, dynamic>;
        document['blendRecipes'] = 'nope';
        document['wishlist'] = <String>['copic:B00'];
        await expectLater(
          a.backup().importJson(jsonEncode(document)),
          throwsA(isA<BackupFormatException>()),
        );
        expect(a.blendRecipes.recipes.single.id, 'r1');
        expect(a.wishlist.ids, isEmpty);
      },
    );

    test('the document names the photo, never carries it', () async {
      final Harness a = await harness();
      await a.blendRecipes.save(recipe(photo: 'p.jpg'));
      final String document = a.backup().exportJson();
      expect(document, contains('"photo":"p.jpg"'));
      expect(a.backup().readDiaryPhotoNames(document), <String>{'p.jpg'});
    });

    test('an unsafe photo name in a document is not trusted', () async {
      final Harness a = await harness();
      final String document = jsonEncode(<String, Object>{
        'version': 1,
        'blendRecipes': <Object>[
          recipe(photo: '../../evil.jpg').toJson(),
          recipe(id: 'ok', photo: 'fine.jpg').toJson(),
        ],
      });
      expect(a.backup().readDiaryPhotoNames(document), <String>{'fine.jpg'});
    });

    test('a service without recipes ignores the section', () async {
      final Harness a = await harness();
      final BackupService plain = BackupService(
        appSettings: a.appSettings,
        savedPalettes: a.savedPalettes,
        history: a.history,
        aiSettings: a.aiSettings,
        ownColors: a.ownColors,
        wishlist: a.wishlist,
        dried: a.dried,
        artworkDiary: a.artworkDiary,
        ideaFavorites: a.ideaFavorites,
      );
      expect(jsonDecode(plain.exportJson()), isNot(contains('blendRecipes')));
      final String document = jsonEncode(<String, Object>{
        'version': 1,
        'blendRecipes': <Object>[recipe().toJson()],
      });
      await plain.importJson(document);
      expect(a.blendRecipes.recipes, isEmpty);
      expect(plain.readDiaryPhotoNames(document), isNull);
    });
  });

  group('ZIP backup (document and photos)', () {
    BackupArchiveService archive(Harness h) =>
        BackupArchiveService(backup: h.backup(), photos: h.photos);

    test('a recipe photo travels in the archive and comes back', () async {
      final Harness a = await harness();
      final String name = await a.blendRecipes.addPhoto(jpeg(7));
      await a.blendRecipes.save(recipe(photo: name));
      final Uint8List zip = await archive(a).exportArchive();
      expect(
        ZipDecoder().decodeBytes(zip).files.map((ArchiveFile f) => f.name),
        contains('photos/$name'),
      );

      final Harness b = await harness();
      await archive(b).importArchive(zip);
      expect(b.blendRecipes.recipes.single.photo, name);
      expect(await b.blendRecipes.photoBytes(name), jpeg(7));
    });

    test('diary photos and recipe photos travel together', () async {
      final Harness a = await harness();
      final String diaryPhoto = await a.artworkDiary.addPhoto(jpeg(1));
      await a.artworkDiary.save(
        ArtworkEntry(
          id: 'e1',
          title: 'Forest',
          date: DateTime(2026, 11, 1),
          photos: <String>[diaryPhoto],
          createdAtEpochMs: 1,
        ),
      );
      final String recipePhoto = await a.blendRecipes.addPhoto(jpeg(2));
      await a.blendRecipes.save(recipe(photo: recipePhoto));
      final Uint8List zip = await archive(a).exportArchive();

      final Harness b = await harness();
      await archive(b).importArchive(zip);
      expect(await b.artworkDiary.photoBytes(diaryPhoto), jpeg(1));
      expect(await b.blendRecipes.photoBytes(recipePhoto), jpeg(2));
      expect(b.photos.names, <String>{diaryPhoto, recipePhoto});
    });

    test('recipe photos and swatch photos travel together', () async {
      final Harness a = await harness();
      final String recipePhoto = await a.blendRecipes.addPhoto(jpeg(4));
      await a.blendRecipes.save(recipe(photo: recipePhoto));
      expect(await a.markerExtras.setPhoto('copic:B00', jpeg(5)), isTrue);
      final String swatchPhoto = a.markerExtras.photoNames.values.single;
      final Uint8List zip = await archive(a).exportArchive();

      final Harness b = await harness();
      await archive(b).importArchive(zip);
      expect(await b.blendRecipes.photoBytes(recipePhoto), jpeg(4));
      expect(await b.markerExtras.photoBytes('copic:B00'), jpeg(5));
      expect(b.photos.names, <String>{recipePhoto, swatchPhoto});
    });

    test('importing an archive replaces the recipes and deletes the photos that go away', () async {
      final Harness a = await harness();
      final String name = await a.blendRecipes.addPhoto(jpeg(3));
      await a.blendRecipes.save(recipe(id: 'new', photo: name));
      final Uint8List zip = await archive(a).exportArchive();

      final Harness b = await harness();
      final String stale = await b.blendRecipes.addPhoto(jpeg(9));
      await b.blendRecipes.save(recipe(id: 'old', photo: stale));
      await archive(b).importArchive(zip);
      expect(b.blendRecipes.recipes.map((BlendRecipe r) => r.id), <String>[
        'new',
      ]);
      expect(b.photos.names, <String>{name}, reason: 'the old photo is gone');
    });

    test(
      'a recipe photo whose file is missing is left out of the archive',
      () async {
        final Harness a = await harness();
        await a.blendRecipes.save(recipe(photo: 'gone.jpg'));
        final Uint8List zip = await archive(a).exportArchive();
        expect(
          ZipDecoder()
              .decodeBytes(zip)
              .files
              .where((ArchiveFile f) => f.name.startsWith('photos/')),
          isEmpty,
        );
        final Harness b = await harness();
        await archive(b).importArchive(zip);
        expect(
          b.blendRecipes.recipes.single.photo,
          'gone.jpg',
          reason: 'the name stays; the card just shows no photo',
        );
      },
    );

    test('a photo no recipe or diary entry uses is not written', () async {
      final Harness a = await harness();
      await a.blendRecipes.save(recipe(photo: 'used.jpg'));
      a.photos.put('used.jpg', jpeg(1));
      final Uint8List zip = await archive(a).exportArchive();
      // Add an orphan photo to the archive by hand, and to its count.
      final Archive tampered = ZipDecoder().decodeBytes(zip)
        ..addFile(ArchiveFile.bytes('photos/orphan.jpg', jpeg(5)))
        ..addFile(
          ArchiveFile.string(
            'manifest.json',
            '{"format":"ink-lab-backup","version":1,"photos":2}',
          ),
        );
      final Harness b = await harness();
      await archive(b).importArchive(ZipEncoder().encodeBytes(tampered));
      expect(b.photos.names, <String>{'used.jpg'});
    });
  });
}
