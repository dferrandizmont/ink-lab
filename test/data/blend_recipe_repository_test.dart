import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';

Uint8List bytes([int fill = 1]) =>
    Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, fill]);

BlendRecipe recipe({
  String id = 'r1',
  String title = 'Sunset',
  List<String> markers = const <String>['ohuhu_oahu:B1', 'copic:R20'],
  String note = 'B1 then R20',
  String? photo,
  int created = 1000,
  int? updated,
}) => BlendRecipe(
  id: id,
  title: title,
  markerIds: markers,
  note: note,
  photo: photo,
  createdAtEpochMs: created,
  updatedAtEpochMs: updated,
);

StoredBlendRecipeRepository repo({
  ArtworkDiaryStorage? storage,
  ArtworkPhotoStore? photos,
}) => StoredBlendRecipeRepository(
  storage: storage ?? InMemoryArtworkDiaryStorage(),
  photos: photos ?? InMemoryArtworkPhotoStore(),
);

void main() {
  group('BlendRecipe', () {
    test('JSON round trip keeps every field', () {
      final BlendRecipe r = recipe(photo: 'a.jpg', updated: 2000);
      expect(BlendRecipe.fromJson(r.toJson()), r);
      expect(BlendRecipe.fromJson(r.toJson()).updatedAtEpochMs, 2000);
    });

    test(
      'optional fields take their defaults, a missing title is an error',
      () {
        final BlendRecipe r = BlendRecipe.fromJson(<String, dynamic>{
          'id': 'x',
          'title': 'T',
        });
        expect(r.markerIds, isEmpty);
        expect(r.note, '');
        expect(r.photo, isNull);
        expect(r.updatedAtEpochMs, r.createdAtEpochMs);
        expect(
          () => BlendRecipe.fromJson(<String, dynamic>{'id': 'x'}),
          throwsA(anything),
        );
      },
    );

    test('too many markers are cut and non-text markers ignored', () {
      final BlendRecipe r = BlendRecipe.fromJson(<String, dynamic>{
        'id': 'x',
        'title': 'T',
        'markers': <Object>[for (int i = 0; i < 40; i++) 'copic:C$i', 7],
      });
      expect(r.markerIds.length, BlendRecipe.maxMarkers);
    });
  });

  group('StoredBlendRecipeRepository', () {
    test('healthy startup leaves an identical recovery copy alone', () async {
      final storage = _FlakyStorage();
      final live = jsonEncode([recipe().toJson()]);
      await storage.write(live);
      await storage.write(live, backup: true);
      storage.backupWrites = 0;
      final repository = StoredBlendRecipeRepository(
        storage: storage,
        photos: InMemoryArtworkPhotoStore(),
        decodeJson: storage.decode,
      );

      await repository.load();

      expect(repository.recipes.single.id, 'r1');
      expect(storage.reads, [false, true]);
      expect(storage.decodes, 1);
      expect(storage.backupWrites, 0);
    });

    for (final (label, live, backup, held) in [
      ('a damaged copy of a whole document', true, false, false),
      ('a document recovered from its copy', false, true, true),
    ]) {
      test('$label ${held ? 'stays' : 'is not'} protected', () async {
        final storage = _FlakyStorage();
        final whole = jsonEncode([recipe().toJson()]);
        await storage.write(live ? whole : '[unfinished');
        await storage.write(backup ? whole : '[unfinished', backup: true);
        final recovery = UserDataRecovery(deferStartupWrites: true);
        final repository = StoredBlendRecipeRepository(
          storage: storage,
          photos: InMemoryArtworkPhotoStore(),
          recovery: recovery,
        );
        await repository.load();
        await recovery.finishStartup();
        expect(repository.recipes.single.id, 'r1');
        expect(recovery.unrecovered, isEmpty);
        expect(recovery.photoOwnersDamaged, held);
      });
    }

    for (final (label, contents, unreadable) in [
      ('missing', null, false),
      ('stale', '[]', false),
      ('corrupt', '[unfinished', false),
      ('unreadable', '[]', true),
    ]) {
      test('healthy startup repairs the $label recovery copy', () async {
        final storage = _FlakyStorage();
        final live = ' ${jsonEncode([recipe().toJson()])}\n';
        await storage.write(live);
        if (contents != null) await storage.write(contents, backup: true);
        storage.backupWrites = 0;
        storage.failNextBackupRead = unreadable;
        final repository = repo(storage: storage);

        await repository.load();

        expect(repository.recipes.single.id, 'r1');
        expect(storage.backupWrites, 1);
        expect(await storage.read(backup: true), live);
        if (label == 'corrupt') expect(storage.preserved, [contents]);
        // And the copy follows the next changes.
        await repository.save(recipe(id: 'later'));
        expect(await storage.read(backup: true), contains('later'));
      });
    }

    test('desktop benchmark', () async {
      final storage = _FlakyStorage();
      final live = jsonEncode([
        for (var index = 0; index < 100; index++)
          recipe(id: 'recipe-$index').toJson(),
      ]);
      await storage.write(live);
      await storage.write(live, backup: true);
      storage.backupWrites = 0;
      final repository = StoredBlendRecipeRepository(
        storage: storage,
        photos: InMemoryArtworkPhotoStore(),
        decodeJson: storage.decode,
      );
      final timer = Stopwatch()..start();
      for (var index = 0; index < 30; index++) {
        await repository.load();
      }
      timer.stop();
      stdout.writeln(
        'Recipe healthy loads: ${timer.elapsedMilliseconds} ms, '
        '${storage.reads.length} reads, ${storage.decodes} decodes, '
        '${storage.backupWrites} backup writes',
      );
      expect(storage.reads, hasLength(60));
      expect(storage.decodes, 30);
      expect(storage.backupWrites, 0);

      await storage.write('[]', backup: true);
      storage.backupWrites = 0;
      storage.decodes = 0;
      timer
        ..reset()
        ..start();
      await repository.load();
      timer.stop();
      stdout.writeln(
        'Recipe stale backup: ${timer.elapsedMicroseconds} µs, '
        '${storage.decodes} decodes, ${storage.backupWrites} backup writes',
      );
      expect(storage.backupWrites, 1);
    }, skip: !const bool.fromEnvironment('INK_LAB_BENCHMARK'));

    test('starts empty and saves, replaces and finds by id', () async {
      final StoredBlendRecipeRepository r = repo();
      await r.load();
      expect(r.recipes, isEmpty);
      await r.save(recipe());
      await r.save(recipe(id: 'r2', title: 'Other', updated: 5000));
      expect(r.recipes.map((BlendRecipe e) => e.id), <String>['r2', 'r1']);
      await r.save(recipe(title: 'Sunset v2', updated: 9000));
      expect(r.recipes.map((BlendRecipe e) => e.id), <String>[
        'r1',
        'r2',
      ], reason: 'the last one edited comes first');
      expect(r.byId('r1')?.title, 'Sunset v2');
      expect(r.byId('nope'), isNull);
      expect(r.recipes.length, 2);
    });

    test('markers are stored brand-scoped, order kept, junk dropped', () async {
      final StoredBlendRecipeRepository r = repo();
      await r.save(
        recipe(markers: <String>['b1', ' copic:r20 ', 'copic:', '']),
      );
      expect(r.byId('r1')!.markerIds, <String>['ohuhu_oahu:B1', 'copic:R20']);
    });

    test(
      'survives a restart: a second repository reads the same file',
      () async {
        final InMemoryArtworkDiaryStorage storage =
            InMemoryArtworkDiaryStorage();
        await repo(storage: storage).save(recipe());
        final StoredBlendRecipeRepository again = repo(storage: storage);
        await again.load();
        expect(again.recipes.single, recipe());
      },
    );

    test('changes replays the current list, then every change', () async {
      final StoredBlendRecipeRepository r = repo();
      await r.load();
      final List<int> counts = <int>[];
      final sub = r.changes.listen(
        (List<BlendRecipe> l) => counts.add(l.length),
      );
      await r.save(recipe());
      await r.delete('r1');
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(counts, <int>[0, 1, 0]);
    });

    test('delete removes the recipe and its photo', () async {
      final InMemoryArtworkPhotoStore photos = InMemoryArtworkPhotoStore();
      final StoredBlendRecipeRepository r = repo(photos: photos);
      final String name = await r.addPhoto(bytes());
      await r.save(recipe(photo: name));
      expect(photos.names, contains(name));
      await r.delete('r1');
      expect(r.recipes, isEmpty);
      expect(photos.names, isEmpty);
      await r.delete('r1'); // already gone: nothing happens
    });

    test(
      'replacing the photo deletes the old file, keeping the same one does not',
      () async {
        final InMemoryArtworkPhotoStore photos = InMemoryArtworkPhotoStore();
        final StoredBlendRecipeRepository r = repo(photos: photos);
        final String first = await r.addPhoto(bytes(1));
        await r.save(recipe(photo: first));
        await r.save(recipe(photo: first, title: 'renamed'));
        expect(photos.names, <String>{first});
        final String second = await r.addPhoto(bytes(2));
        await r.save(recipe(photo: second));
        expect(photos.names, <String>{second});
        await r.save(recipe());
        expect(photos.names, isEmpty, reason: 'photo removed from the recipe');
      },
    );

    test('photoBytes reads back what addPhoto stored', () async {
      final StoredBlendRecipeRepository r = repo();
      final String name = await r.addPhoto(bytes(7));
      expect(await r.photoBytes(name), bytes(7));
      expect(await r.photoBytes('missing.jpg'), isNull);
    });

    test(
      'it never deletes a photo of the artwork diary that shares the folder',
      () async {
        final InMemoryArtworkPhotoStore photos = InMemoryArtworkPhotoStore();
        photos.put('diary.jpg', bytes());
        final StoredBlendRecipeRepository r = repo(photos: photos);
        final String name = await r.addPhoto(bytes());
        await r.save(recipe(photo: name));
        await r.delete('r1');
        expect(photos.names, <String>{'diary.jpg'});
      },
    );

    test(
      'restore replaces everything and cleans the photos that go away',
      () async {
        final InMemoryArtworkPhotoStore photos = InMemoryArtworkPhotoStore();
        final StoredBlendRecipeRepository r = repo(photos: photos);
        final String old = await r.addPhoto(bytes(1));
        await r.save(recipe(photo: old));
        photos.put('kept.jpg', bytes(2));
        await r.restore(<BlendRecipe>[
          recipe(id: 'n1', photo: 'kept.jpg'),
          recipe(id: 'n2', title: 'Two'),
        ]);
        expect(r.recipes.map((BlendRecipe e) => e.id).toSet(), <String>{
          'n1',
          'n2',
        });
        expect(photos.names, <String>{'kept.jpg'});
      },
    );

    test('a damaged entry does not hide the others', () async {
      final InMemoryArtworkDiaryStorage storage = InMemoryArtworkDiaryStorage();
      await storage.write(
        jsonEncode(<Object>[
          recipe(id: 'good').toJson(),
          <String, Object>{'id': 'bad'},
          'not a map',
        ]),
      );
      final StoredBlendRecipeRepository r = repo(storage: storage);
      await r.load();
      expect(r.recipes.map((BlendRecipe e) => e.id), <String>['good']);
    });

    test(
      'a partial document preserves the good copy through the next save',
      () async {
        final storage = InMemoryArtworkDiaryStorage();
        final original = jsonEncode([recipe(id: 'deleted').toJson()]);
        final damaged = jsonEncode([
          recipe(id: 'good').toJson(),
          {'id': 'bad'},
        ]);
        await storage.write(original, backup: true);
        await storage.write(damaged);
        final repository = repo(storage: storage);
        await repository.load();
        expect(repository.recipes.map((recipe) => recipe.id), ['good']);
        expect(await storage.read(backup: true), original);
        await repository.save(recipe(id: 'next'));
        expect(await storage.read(backup: true), original);
        expect(
          repository.recipes.map((recipe) => recipe.id),
          containsAll(['good', 'next']),
        );
      },
    );

    test('a corrupt document falls back to the last verified copy', () async {
      final InMemoryArtworkDiaryStorage storage = InMemoryArtworkDiaryStorage();
      final StoredBlendRecipeRepository first = repo(storage: storage);
      await first.save(recipe());
      await storage.write('{ not json');
      final StoredBlendRecipeRepository r = repo(storage: storage);
      await r.load();
      expect(r.recipes.single.id, 'r1');
      expect(
        await storage.read(),
        isNot('{ not json'),
        reason: 'the good copy is written back',
      );
    });

    test(
      'a corrupt document with no copy starts empty and keeps the original',
      () async {
        final InMemoryArtworkDiaryStorage storage =
            InMemoryArtworkDiaryStorage();
        await storage.write('[1, 2');
        final StoredBlendRecipeRepository r = repo(storage: storage);
        await r.load();
        expect(r.recipes, isEmpty);
        expect(await storage.read(), '[1, 2');
      },
    );

    test('overlapping saves all land', () async {
      final StoredBlendRecipeRepository r = repo();
      await r.load();
      await Future.wait(<Future<void>>[
        for (int i = 0; i < 10; i++) r.save(recipe(id: 'r$i', title: 'T$i')),
      ]);
      expect(r.recipes.length, 10);
    });

    test('a failed write leaves the list as it was', () async {
      final _FlakyStorage storage = _FlakyStorage();
      final StoredBlendRecipeRepository r = repo(storage: storage);
      await r.save(recipe());
      storage.failNext = true;
      await expectLater(r.save(recipe(id: 'r2')), throwsA(anything));
      expect(r.recipes.map((BlendRecipe e) => e.id), <String>['r1']);
      await r.save(recipe(id: 'r3'));
      expect(r.recipes.length, 2, reason: 'the queue keeps working');
    });
  });

  group('FileArtworkDiaryStorage with its own file name', () {
    late Directory temp;
    setUp(() => temp = Directory.systemTemp.createTempSync('ink_lab_recipes'));
    tearDown(() => temp.deleteSync(recursive: true));

    ArtworkDiaryStorage file() => FileArtworkDiaryStorage(
      directory: () => temp,
      name: StoredBlendRecipeRepository.fileName,
    );

    test(
      'writes blend_recipes.json beside the diary, with a .bak copy',
      () async {
        final StoredBlendRecipeRepository r = repo(storage: file());
        await r.save(recipe());
        expect(File('${temp.path}/blend_recipes.json').existsSync(), isTrue);
        expect(
          File('${temp.path}/blend_recipes.json.bak').existsSync(),
          isTrue,
        );
        expect(File('${temp.path}/artwork_diary.json').existsSync(), isFalse);
        expect(
          temp.listSync().whereType<File>().where(
            (File f) => f.path.endsWith('.tmp'),
          ),
          isEmpty,
          reason: 'no temporary file is left behind',
        );
      },
    );

    test('a new repository reads what the first wrote, and repairs a lost live file', () async {
      await repo(storage: file()).save(recipe());
      File('${temp.path}/blend_recipes.json').deleteSync();
      final StoredBlendRecipeRepository again = repo(storage: file());
      await again.load();
      expect(again.recipes.single.title, 'Sunset');
      expect(File('${temp.path}/blend_recipes.json').existsSync(), isTrue);
    });

    test('the diary keeps its own file name by default', () async {
      final ArtworkDiaryStorage diary = FileArtworkDiaryStorage(
        directory: () => temp,
      );
      await diary.write('[]');
      expect(File('${temp.path}/artwork_diary.json').existsSync(), isTrue);
    });
  });
}

/// A storage whose next write can be made to fail.
class _FlakyStorage implements ArtworkDiaryStorage, ArtworkRecoveryCopies {
  final InMemoryArtworkDiaryStorage _inner = InMemoryArtworkDiaryStorage();
  final preserved = <String>[];
  final reads = <bool>[];
  int decodes = 0;
  int backupWrites = 0;
  bool failNext = false;
  bool failNextBackupRead = false;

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
      throw const FileSystemException('cannot read the recipe backup');
    }
    return _inner.read(backup: backup);
  }

  @override
  Future<void> write(String json, {bool backup = false}) async {
    if (backup) backupWrites++;
    if (failNext) {
      failNext = false;
      throw const FileSystemException('disk full');
    }
    await _inner.write(json, backup: backup);
  }

  @override
  Future<void> preserveDocument(List<int> bytes, {bool backup = false}) async {
    preserved.add(utf8.decode(bytes));
    await _inner.preserveDocument(bytes, backup: backup);
  }

  @override
  Future<List<String>> readPartialCopies() => _inner.readPartialCopies();
}
