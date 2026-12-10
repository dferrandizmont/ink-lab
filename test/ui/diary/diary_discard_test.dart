import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/diary/artwork_entry_page.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/l10n.dart';
import 'diary_test_support.dart';

Future<void> _openNew(WidgetTester tester) async {
  await tester.tap(find.text(l10n.diaryAdd));
  await tester.pumpAndSettle();
  expect(find.byKey(ArtworkEntryPage.pageKey), findsOneWidget);
}

Future<void> _openEntry(WidgetTester tester, String id) async {
  await tester.tapAt(
    tester.getTopLeft(key('diary-entry-$id')) + const Offset(8, 8),
  );
  await tester.pumpAndSettle();
  expect(find.byKey(ArtworkEntryPage.pageKey), findsOneWidget);
}

/// The arrow of the app bar.
Future<void> _back(WidgetTester tester) async {
  // The typed text rebuilds the page on the next frame.
  await tester.pump();
  await tester.tap(find.byType(BackButton));
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String value) async {
  await tester.ensureVisible(key(value));
  await tester.pumpAndSettle();
  await tester.tap(key(value));
  await tester.pumpAndSettle();
}

void main() {
  group('leaving the entry form with something unsaved', () {
    testWidgets('a new entry with a title asks, and Keep editing stays', (
      WidgetTester tester,
    ) async {
      final d = newDiary();
      final AppScope scope = await pumpDiary(tester, diary: d.diary);
      await _openNew(tester);
      await tester.enterText(key('diary-title'), 'Autumn leaves');

      await _back(tester);
      expect(find.text(l10n.diaryDiscardTitle), findsOneWidget);
      expect(find.text(l10n.diaryDiscardBody), findsOneWidget);

      await tester.tap(find.text(l10n.diaryKeepEditing));
      await tester.pumpAndSettle();
      expect(find.text(l10n.diaryDiscardTitle), findsNothing);
      expect(find.byKey(ArtworkEntryPage.pageKey), findsOneWidget);
      expect(
        tester.widget<TextField>(key('diary-title')).controller!.text,
        'Autumn leaves',
      );
      expect(scope.artworkDiary.entries, isEmpty);
    });

    testWidgets(
      'the system back asks too, and Discard leaves and keeps nothing',
      (WidgetTester tester) async {
        final d = newDiary();
        final AppScope scope = await pumpDiary(
          tester,
          diary: d.diary,
          picker: FakeImagePickerService(PhotoPicked(tinyPng)),
        );
        await _openNew(tester);
        await tester.enterText(key('diary-title'), 'Draft');
        await _tapKey(tester, 'diary-photo-gallery');
        expect(key('diary-photo-0'), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text(l10n.diaryDiscardTitle), findsOneWidget);

        await tester.tap(find.text(l10n.diaryDiscardConfirm));
        await tester.pumpAndSettle();
        expect(find.byKey(ArtworkEntryPage.pageKey), findsNothing);
        expect(find.text(l10n.diaryDiscardTitle), findsNothing);
        expect(scope.artworkDiary.entries, isEmpty);
        expect(d.photos.names, isEmpty);
      },
    );

    testWidgets('a photo alone, with no title, asks', (
      WidgetTester tester,
    ) async {
      final d = newDiary();
      await pumpDiary(
        tester,
        diary: d.diary,
        picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      );
      await _openNew(tester);
      await _tapKey(tester, 'diary-photo-gallery');

      await _back(tester);
      expect(find.text(l10n.diaryDiscardTitle), findsOneWidget);
    });

    testWidgets('notes typed in More details ask', (WidgetTester tester) async {
      await pumpDiary(tester);
      await _openNew(tester);
      await _tapKey(tester, 'diary-details');
      await tester.enterText(key('diary-notes'), 'Wet blending');
      await tester.pumpAndSettle();

      await _back(tester);
      expect(find.text(l10n.diaryDiscardTitle), findsOneWidget);
    });

    testWidgets('an untouched new entry leaves at once', (
      WidgetTester tester,
    ) async {
      await pumpDiary(tester);
      await _openNew(tester);

      await _back(tester);
      expect(find.text(l10n.diaryDiscardTitle), findsNothing);
      expect(find.byKey(ArtworkEntryPage.pageKey), findsNothing);
    });

    testWidgets('typing and then clearing the title leaves at once', (
      WidgetTester tester,
    ) async {
      await pumpDiary(tester);
      await _openNew(tester);
      await tester.enterText(key('diary-title'), 'Oops');
      await tester.enterText(key('diary-title'), '');
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(l10n.diaryDiscardTitle), findsNothing);
      expect(find.byKey(ArtworkEntryPage.pageKey), findsNothing);
    });

    testWidgets('a saved entry leaves without asking', (
      WidgetTester tester,
    ) async {
      final d = newDiary();
      final AppScope scope = await pumpDiary(tester, diary: d.diary);
      await _openNew(tester);
      await tester.enterText(key('diary-title'), 'Saved one');
      await _tapKey(tester, 'diary-save');

      expect(find.byKey(ArtworkEntryPage.pageKey), findsNothing);
      expect(find.text(l10n.diaryDiscardTitle), findsNothing);
      expect(scope.artworkDiary.entries, hasLength(1));
    });
  });

  group('editing an existing entry', () {
    Future<StoredArtworkDiaryRepository> open(WidgetTester tester) async {
      final d = newDiary();
      final String photo = await d.diary.addPhoto(tinyPng);
      await pumpDiary(
        tester,
        diary: d.diary,
        picker: FakeImagePickerService(PhotoPicked(tinyPng)),
        setup: (AppScope s) => d.diary.save(
          entry(
            title: 'Forest page',
            onWhat: 'Colouring book',
            notes: 'First layer',
            photos: <String>[photo],
          ),
        ),
      );
      await _openEntry(tester, 'e1');
      // The stored photo is read a moment after the form opens.
      expect(key('diary-photo-0'), findsOneWidget);
      return d.diary;
    }

    testWidgets('without changes it leaves at once', (
      WidgetTester tester,
    ) async {
      await open(tester);

      await _back(tester);
      expect(find.text(l10n.diaryDiscardTitle), findsNothing);
      expect(find.byKey(ArtworkEntryPage.pageKey), findsNothing);
    });

    testWidgets('a title change asks; Discard keeps what was saved', (
      WidgetTester tester,
    ) async {
      final StoredArtworkDiaryRepository diary = await open(tester);
      await tester.enterText(key('diary-title'), 'Forest page, finished');

      await _back(tester);
      expect(find.text(l10n.diaryDiscardTitle), findsOneWidget);
      await tester.tap(find.text(l10n.diaryDiscardConfirm));
      await tester.pumpAndSettle();

      expect(find.byKey(ArtworkEntryPage.pageKey), findsNothing);
      expect(diary.entries.single.title, 'Forest page');
    });

    testWidgets('a note change asks', (WidgetTester tester) async {
      await open(tester);
      await tester.enterText(key('diary-notes'), 'Second layer');
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(l10n.diaryDiscardTitle), findsOneWidget);
    });

    testWidgets('a photo added or removed asks', (WidgetTester tester) async {
      await open(tester);
      await _tapKey(tester, 'diary-photo-gallery');
      expect(key('diary-photo-1'), findsOneWidget);

      await _back(tester);
      expect(find.text(l10n.diaryDiscardTitle), findsOneWidget);
      await tester.tap(find.text(l10n.diaryKeepEditing));
      await tester.pumpAndSettle();

      // Back to what was saved: nothing left to lose.
      await _tapKey(tester, 'diary-photo-remove-1');
      await _back(tester);
      expect(find.text(l10n.diaryDiscardTitle), findsNothing);
      expect(find.byKey(ArtworkEntryPage.pageKey), findsNothing);
    });
  });

  group('while the stored photos load', () {
    testWidgets('Camera and Gallery wait, so a new photo is never lost', (
      WidgetTester tester,
    ) async {
      final _HeldPhotoStore store = _HeldPhotoStore();
      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: store,
        storage: InMemoryArtworkDiaryStorage(),
      );
      final String photo = await diary.addPhoto(tinyPng);
      await pumpDiary(
        tester,
        diary: diary,
        picker: FakeImagePickerService(PhotoPicked(tinyPng)),
        setup: (AppScope s) => diary.save(entry(photos: <String>[photo])),
      );
      store.hold = Completer<void>();
      await _openEntry(tester, 'e1');

      bool enabled(String id) =>
          tester.widget<InkButton>(key(id)).onPressed != null;
      expect(key('diary-photo-0'), findsNothing);
      expect(enabled('diary-photo-camera'), isFalse);
      expect(enabled('diary-photo-gallery'), isFalse);

      store.hold!.complete();
      await tester.pumpAndSettle();
      expect(key('diary-photo-0'), findsOneWidget);
      expect(enabled('diary-photo-camera'), isTrue);
      expect(enabled('diary-photo-gallery'), isTrue);

      // Now a new photo counts as a change.
      await _tapKey(tester, 'diary-photo-gallery');
      expect(key('diary-photo-1'), findsOneWidget);
      await _back(tester);
      expect(find.text(l10n.diaryDiscardTitle), findsOneWidget);
    });
  });

  group('the iOS swipe back', () {
    testWidgets('stays blocked with unsaved changes; the form keeps its data', (
      WidgetTester tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await pumpDiary(tester);
        await _openNew(tester);
        await tester.enterText(key('diary-title'), 'Autumn leaves');
        await tester.pump();

        await tester.dragFrom(const Offset(2, 300), const Offset(600, 0));
        await tester.pumpAndSettle();

        expect(find.byKey(ArtworkEntryPage.pageKey), findsOneWidget);
        expect(
          tester.widget<TextField>(key('diary-title')).controller!.text,
          'Autumn leaves',
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('still works without changes', (WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await pumpDiary(tester);
        await _openNew(tester);

        await tester.dragFrom(const Offset(2, 300), const Offset(600, 0));
        await tester.pumpAndSettle();

        expect(find.byKey(ArtworkEntryPage.pageKey), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}

/// A photo store whose reads wait for [hold] while it is set.
final class _HeldPhotoStore implements ArtworkPhotoStore {
  final InMemoryArtworkPhotoStore _inner = InMemoryArtworkPhotoStore();
  Completer<void>? hold;

  @override
  Future<String> save(Uint8List bytes) => _inner.save(bytes);

  @override
  Future<Uint8List?> read(String name) async {
    await hold?.future;
    return _inner.read(name);
  }

  @override
  Future<void> delete(String name) => _inner.delete(name);

  @override
  Future<void> restore(String name, Uint8List bytes) =>
      _inner.restore(name, bytes);
}
