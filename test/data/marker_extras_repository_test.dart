import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/data/data.dart';

import '../support/photo_fixture.dart';
import 'fixtures.dart';

Uint8List jpeg([int fill = 0]) => sampleJpeg(fill);

void main() {
  group('ink level', () {
    late Harness h;
    setUp(() async => h = await harness());

    test('every marker starts full and nothing is stored', () {
      expect(h.markerExtras.levelOf('B08'), InkLevel.full);
      expect(h.markerExtras.runningOutIds, isEmpty);
      expect(h.dried.ids, isEmpty);
    });

    test('running out is stored apart and keeps the marker usable', () async {
      await h.markerExtras.setLevel('b08', InkLevel.runningOut);
      expect(h.markerExtras.levelOf('B08'), InkLevel.runningOut);
      expect(h.markerExtras.runningOutIds, <String>{'ohuhu_oahu:B08'});
      // Match, Palette and Ideas read the dried-out set: it is untouched.
      expect(h.dried.ids, isEmpty);
      expect(
        await h.store.getString(StoredMarkerExtrasRepository.runningOutKey),
        jsonEncode(<String>['ohuhu_oahu:B08']),
      );
    });

    test('dried out keeps its old storage and semantics', () async {
      await h.markerExtras.setLevel('B08', InkLevel.dried);
      expect(h.markerExtras.levelOf('B08'), InkLevel.dried);
      expect(h.dried.ids, <String>{'ohuhu_oahu:B08'});
      expect(
        await h.store.getString(StoredDriedMarkerRepository.storageKey),
        jsonEncode(<String>['ohuhu_oahu:B08']),
      );
    });

    test('a marker is in one level at a time', () async {
      await h.markerExtras.setLevel('B08', InkLevel.runningOut);
      await h.markerExtras.setLevel('B08', InkLevel.dried);
      expect(h.markerExtras.runningOutIds, isEmpty);
      expect(h.dried.contains('B08'), isTrue);
      await h.markerExtras.setLevel('B08', InkLevel.runningOut);
      expect(h.dried.contains('B08'), isFalse);
      expect(h.markerExtras.levelOf('B08'), InkLevel.runningOut);
      await h.markerExtras.setLevel('B08', InkLevel.full);
      expect(h.markerExtras.levelOf('B08'), InkLevel.full);
      expect(h.markerExtras.runningOutIds, isEmpty);
      expect(
        await h.store.containsKey(StoredMarkerExtrasRepository.runningOutKey),
        isFalse,
        reason: 'no key is left behind while the set is empty',
      );
    });

    test('dried out wins when a stored set has the marker in both', () async {
      final Harness other = await harness(<String, Object>{
        StoredMarkerExtrasRepository.runningOutKey: jsonEncode(<String>[
          'ohuhu_oahu:B08',
          'ohuhu_oahu:B09',
        ]),
        StoredDriedMarkerRepository.storageKey: jsonEncode(<String>[
          'ohuhu_oahu:B08',
        ]),
      });
      expect(other.markerExtras.levelOf('B08'), InkLevel.dried);
      expect(other.markerExtras.levelOf('B09'), InkLevel.runningOut);
      expect(other.markerExtras.runningOutIds, <String>{'ohuhu_oahu:B09'});
    });

    test('survives a reopen and tells its listeners', () async {
      final List<int> seen = <int>[];
      final sub = h.markerExtras.changes.listen(seen.add);
      await h.markerExtras.setLevel('B08', InkLevel.runningOut);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(seen.length, greaterThanOrEqualTo(2));

      final StoredMarkerExtrasRepository reopened =
          StoredMarkerExtrasRepository(
            h.store,
            dried: h.dried,
            photos: h.photos,
          );
      await reopened.load();
      expect(reopened.levelOf('B08'), InkLevel.runningOut);
    });
  });

  group('refill note', () {
    late Harness h;
    setUp(() async => h = await harness());

    test('is stored, read back and survives a reopen', () async {
      await h.markerExtras.setNote('b08', '  Refilled 3 Nov ');
      expect(h.markerExtras.noteOf('B08'), 'Refilled 3 Nov');
      expect(h.markerExtras.notes, <String, String>{
        'ohuhu_oahu:B08': 'Refilled 3 Nov',
      });
      final StoredMarkerExtrasRepository reopened =
          StoredMarkerExtrasRepository(
            h.store,
            dried: h.dried,
            photos: h.photos,
          );
      await reopened.load();
      expect(reopened.noteOf('ohuhu_oahu:B08'), 'Refilled 3 Nov');
    });

    test('is one line of at most 80 characters', () async {
      await h.markerExtras.setNote(
        'B08',
        'line one\n\n  line two\t${'x' * 200}',
      );
      final String note = h.markerExtras.noteOf('B08')!;
      expect(
        note.length,
        lessThanOrEqualTo(MarkerExtrasRepository.maxNoteLength),
      );
      expect(note, startsWith('line one line two x'));
      expect(note, isNot(contains('\n')));
      expect(cleanRefillNote('é' * 100)!.runes.length, 80);
    });

    test('a blank note removes it and its key', () async {
      await h.markerExtras.setNote('B08', 'x');
      await h.markerExtras.setNote('B08', '   ');
      expect(h.markerExtras.noteOf('B08'), isNull);
      expect(
        await h.store.containsKey(StoredMarkerExtrasRepository.notesKey),
        isFalse,
      );
      await h.markerExtras.setNote('B08', null);
      expect(h.markerExtras.notes, isEmpty);
    });

    test('a note for something that is not a marker id is ignored', () async {
      await h.markerExtras.setNote(':', 'x');
      await h.markerExtras.setNote('   ', 'x');
      expect(h.markerExtras.notes, isEmpty);
    });
  });

  group('swatch photo', () {
    late Harness h;
    setUp(() async => h = await harness());

    test('is kept under a random safe name in the private store', () async {
      expect(await h.markerExtras.setPhoto('B08', jpeg()), isTrue);
      final String name = h.markerExtras.photoNameOf('B08')!;
      expect(isSwatchPhotoName(name), isTrue);
      expect(name, endsWith('.jpg'));
      expect(h.photos.names, <String>{name});
      expect(await h.markerExtras.photoBytes('ohuhu_oahu:B08'), jpeg());
      expect(h.markerExtras.photoBytes('B09'), completion(isNull));
    });

    test('a second photo replaces the first and deletes its file', () async {
      await h.markerExtras.setPhoto('B08', jpeg(1));
      final String first = h.markerExtras.photoNameOf('B08')!;
      await h.markerExtras.setPhoto('B08', jpeg(2));
      final String second = h.markerExtras.photoNameOf('B08')!;
      expect(second, isNot(first));
      expect(h.photos.names, <String>{second});
    });

    test('can be removed, with its file and its key', () async {
      await h.markerExtras.setPhoto('B08', jpeg());
      await h.markerExtras.removePhoto('B08');
      expect(h.markerExtras.photoNameOf('B08'), isNull);
      expect(h.photos.names, isEmpty);
      expect(
        await h.store.containsKey(StoredMarkerExtrasRepository.photosKey),
        isFalse,
      );
      // Removing again is harmless.
      await h.markerExtras.removePhoto('B08');
    });

    test(
      'what is not a photo, or is too big, is refused and changes nothing',
      () async {
        await h.markerExtras.setPhoto('B08', jpeg());
        final String kept = h.markerExtras.photoNameOf('B08')!;
        expect(await h.markerExtras.setPhoto('B08', Uint8List(0)), isFalse);
        expect(
          await h.markerExtras.setPhoto(
            'B08',
            Uint8List.fromList(<int>[1, 2, 3, 4, 5]),
          ),
          isFalse,
        );
        expect(
          await h.markerExtras.setPhoto(
            'B08',
            Uint8List(MarkerExtrasRepository.maxPhotoBytes + 1),
          ),
          isFalse,
        );
        expect(h.markerExtras.photoNameOf('B08'), kept);
        expect(h.photos.names, <String>{kept});
      },
    );

    test('survives a reopen', () async {
      await h.markerExtras.setPhoto('B08', jpeg());
      final StoredMarkerExtrasRepository reopened =
          StoredMarkerExtrasRepository(
            h.store,
            dried: h.dried,
            photos: h.photos,
          );
      await reopened.load();
      expect(reopened.photoNameOf('B08'), h.markerExtras.photoNameOf('B08'));
      expect(await reopened.photoBytes('B08'), jpeg());
    });

    test('two quick photos never interleave', () async {
      await Future.wait(<Future<bool>>[
        h.markerExtras.setPhoto('B08', jpeg(1)),
        h.markerExtras.setPhoto('B08', jpeg(2)),
      ]);
      expect(h.photos.names, hasLength(1));
      expect(h.photos.names.single, h.markerExtras.photoNameOf('B08'));
    });
  });

  group('backup', () {
    test('export, import and export again is byte-identical', () async {
      final Harness a = await harness();
      await a.markerExtras.setLevel('B08', InkLevel.runningOut);
      await a.markerExtras.setLevel('B09', InkLevel.dried);
      await a.markerExtras.setNote('B08', 'Refilled 3 Nov');
      await a.markerExtras.setPhoto('B08', jpeg());
      final String json = a.backup().exportJson();
      final Map<String, dynamic> document =
          jsonDecode(json) as Map<String, dynamic>;
      expect(document['runningOutMarkers'], <String>['ohuhu_oahu:B08']);
      expect(document['driedMarkers'], <String>['ohuhu_oahu:B09']);
      expect(document['refillNotes'], <String, String>{
        'ohuhu_oahu:B08': 'Refilled 3 Nov',
      });
      expect((document['swatchPhotos'] as Map).keys, <String>[
        'ohuhu_oahu:B08',
      ]);

      final Harness b = await harness();
      b.photos.put(a.markerExtras.photoNameOf('B08')!, jpeg());
      await b.backup().importJson(json);
      expect(b.markerExtras.levelOf('B08'), InkLevel.runningOut);
      expect(b.markerExtras.levelOf('B09'), InkLevel.dried);
      expect(b.markerExtras.noteOf('B08'), 'Refilled 3 Nov');
      expect(
        b.markerExtras.photoNameOf('B08'),
        a.markerExtras.photoNameOf('B08'),
      );
      expect(b.backup().exportJson(), json);
    });

    test(
      'an old backup without the sections leaves everything as it is',
      () async {
        final Harness h = await harness();
        await h.markerExtras.setLevel('B08', InkLevel.runningOut);
        await h.markerExtras.setNote('B08', 'keep me');
        await h.markerExtras.setPhoto('B08', jpeg());
        final String photo = h.markerExtras.photoNameOf('B08')!;
        await h.backup().importJson(jsonEncode(<String, Object>{'version': 1}));
        expect(h.markerExtras.levelOf('B08'), InkLevel.runningOut);
        expect(h.markerExtras.noteOf('B08'), 'keep me');
        expect(h.markerExtras.photoNameOf('B08'), photo);
        expect(h.photos.names, <String>{photo});
      },
    );

    test(
      'restoring replaces the sections and deletes the photos that go away',
      () async {
        final Harness h = await harness();
        await h.markerExtras.setPhoto('B08', jpeg());
        final String old = h.markerExtras.photoNameOf('B08')!;
        await h.backup().importJson(
          jsonEncode(<String, Object>{
            'version': 1,
            'runningOutMarkers': <String>['ohuhu_oahu:B10'],
            'refillNotes': <String, String>{'ohuhu_oahu:B10': 'new'},
            'swatchPhotos': <String, String>{},
          }),
        );
        expect(h.markerExtras.runningOutIds, <String>{'ohuhu_oahu:B10'});
        expect(h.markerExtras.notes, <String, String>{'ohuhu_oahu:B10': 'new'});
        expect(h.markerExtras.photoNames, isEmpty);
        expect(h.photos.names, isNot(contains(old)));
      },
    );

    test(
      'a marker both dried and running out in the document is dried',
      () async {
        final Harness h = await harness();
        await h.backup().importJson(
          jsonEncode(<String, Object>{
            'version': 1,
            'driedMarkers': <String>['ohuhu_oahu:B08'],
            'runningOutMarkers': <String>['ohuhu_oahu:B08', 'ohuhu_oahu:B09'],
          }),
        );
        expect(h.markerExtras.levelOf('B08'), InkLevel.dried);
        expect(h.markerExtras.runningOutIds, <String>{'ohuhu_oahu:B09'});
      },
    );

    test(
      'hostile photo names and long notes are cleaned, bad types refused',
      () async {
        final Harness h = await harness();
        await h.backup().importJson(
          jsonEncode(<String, Object>{
            'version': 1,
            'refillNotes': <String, String>{'ohuhu_oahu:B08': 'z' * 500},
            'swatchPhotos': <String, String>{
              'ohuhu_oahu:B08': '../../etc/passwd',
              'ohuhu_oahu:B09': 'artwork-photo.jpg',
              'ohuhu_oahu:B10': 'sw-ok.jpg',
            },
          }),
        );
        expect(h.markerExtras.noteOf('B08')!.length, 80);
        expect(h.markerExtras.photoNames, <String, String>{
          'ohuhu_oahu:B10': 'sw-ok.jpg',
        });
        expect(
          () => h.backup().importJson(
            jsonEncode(<String, Object>{
              'version': 1,
              'refillNotes': <String, Object>{'ohuhu_oahu:B08': 3},
            }),
          ),
          throwsA(isA<BackupFormatException>()),
        );
        expect(
          () => h.backup().importJson(
            jsonEncode(<String, Object>{
              'version': 1,
              'runningOutMarkers': 'B08',
            }),
          ),
          throwsA(isA<BackupFormatException>()),
        );
      },
    );

    test('readPhotoNames covers the diary and the swatch photos', () async {
      final Harness h = await harness();
      final BackupService backup = h.backup();
      expect(
        backup.readPhotoNames(jsonEncode(<String, Object>{'version': 1})),
        isNull,
      );
      expect(
        backup.readPhotoNames(
          jsonEncode(<String, Object>{
            'version': 1,
            'swatchPhotos': <String, String>{'ohuhu_oahu:B08': 'sw-a.jpg'},
            'artworkDiary': <Object>[
              <String, Object>{
                'id': 'e1',
                'title': 'T',
                'date': '2026-10-30',
                'photos': <String>['d.jpg', '../x'],
                'createdAtEpochMs': 1,
              },
            ],
          }),
        ),
        <String>{'sw-a.jpg', 'd.jpg'},
      );
    });
  });

  group('backup archive', () {
    test('carries the swatch photos and writes them back', () async {
      final Harness a = await harness();
      await a.markerExtras.setPhoto('B08', jpegWithExif(jpeg(7)));
      await a.markerExtras.setLevel('B08', InkLevel.runningOut);
      await a.markerExtras.setNote('B08', 'Refilled 3 Nov');
      final String name = a.markerExtras.photoNameOf('B08')!;
      final Uint8List zip = await BackupArchiveService(
        backup: a.backup(),
        photos: a.photos,
      ).exportArchive();

      final Archive archive = ZipDecoder().decodeBytes(zip);
      expect(archive.find('photos/$name'), isNotNull);
      final Map<String, dynamic> manifest = jsonDecode(
        utf8.decode(archive.find('manifest.json')!.content),
      ) as Map<String, dynamic>;
      expect(manifest['photos'], 1);

      final Harness b = await harness();
      await BackupArchiveService(
        backup: b.backup(),
        photos: b.photos,
      ).importArchive(zip);
      expect(b.markerExtras.photoNameOf('B08'), name);
      expect(await a.markerExtras.photoBytes('B08'), jpeg(7));
      expect(await b.markerExtras.photoBytes('B08'), jpeg(7));
      expect(b.markerExtras.levelOf('B08'), InkLevel.runningOut);
      expect(b.markerExtras.noteOf('B08'), 'Refilled 3 Nov');
    });

    test(
      'a swatch photo whose file is missing is left out, not an error',
      () async {
        final Harness a = await harness();
        await a.markerExtras.setPhoto('B08', jpeg());
        await a.photos.delete(a.markerExtras.photoNameOf('B08')!);
        final Uint8List zip = await BackupArchiveService(
          backup: a.backup(),
          photos: a.photos,
        ).exportArchive();
        final Archive archive = ZipDecoder().decodeBytes(zip);
        expect(
          archive.files.where((ArchiveFile f) => f.name.startsWith('photos/')),
          isEmpty,
        );
      },
    );

    test('a photo the document does not refer to is not written', () async {
      final Harness a = await harness();
      await a.markerExtras.setPhoto('B08', jpeg());
      final Uint8List zip = await BackupArchiveService(
        backup: a.backup(),
        photos: a.photos,
      ).exportArchive();
      // Import into a device where the document drops the photo.
      final Archive archive = ZipDecoder().decodeBytes(zip);
      final Archive edited = Archive();
      for (final ArchiveFile f in archive.files) {
        if (f.name == 'backup.json') {
          final Map<String, dynamic> doc =
              jsonDecode(utf8.decode(f.content)) as Map<String, dynamic>;
          doc['swatchPhotos'] = <String, String>{};
          edited.addFile(ArchiveFile.string(f.name, jsonEncode(doc)));
        } else {
          edited.addFile(ArchiveFile.bytes(f.name, f.content));
        }
      }
      final Harness b = await harness();
      await BackupArchiveService(
        backup: b.backup(),
        photos: b.photos,
      ).importArchive(ZipEncoder().encodeBytes(edited));
      expect(b.photos.names, isEmpty);
    });
  });
}
