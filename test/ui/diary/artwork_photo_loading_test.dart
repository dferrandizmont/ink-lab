import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/icons/ink_icons.dart';
import 'package:ink_lab/ui/pages/diary/artwork_diary_view.dart';
import 'package:ink_lab/ui/pages/diary/artwork_photo_viewer.dart';
import 'package:ink_lab/ui/pages/diary/diary_widgets.dart';

import '../../support/l10n.dart';
import 'diary_test_support.dart';

class _CountingPhotos implements ArtworkPhotoStore {
  final _store = InMemoryArtworkPhotoStore();
  final reads = <String>[];
  int outstanding = 0;
  int peakOutstanding = 0;
  Future<Uint8List?> Function(String)? delayedRead;

  @override
  Future<Uint8List?> read(String name) async {
    reads.add(name);
    outstanding++;
    if (outstanding > peakOutstanding) peakOutstanding = outstanding;
    try {
      return await (delayedRead?.call(name) ?? _store.read(name));
    } finally {
      outstanding--;
    }
  }

  @override
  Future<void> delete(String name) => _store.delete(name);

  @override
  Future<void> restore(String name, Uint8List bytes) =>
      _store.restore(name, bytes);

  @override
  Future<String> save(Uint8List bytes) => _store.save(bytes);
}

StoredArtworkDiaryRepository _diary(ArtworkPhotoStore photos) =>
    StoredArtworkDiaryRepository(
      InMemoryKeyValueStore(),
      photos: photos,
      storage: InMemoryArtworkDiaryStorage(),
    );

const _list = CustomScrollView(
  scrollCacheExtent: ScrollCacheExtent.pixels(100),
  slivers: [ArtworkDiaryView()],
);

Future<void> _seed(
  StoredArtworkDiaryRepository diary,
  _CountingPhotos photos,
  int count,
) async {
  final entries = <ArtworkEntry>[];
  for (var index = 0; index < count; index++) {
    final names = ['$index-first.png', '$index-second.png'];
    for (final name in names) {
      await photos.restore(name, tinyPng);
    }
    entries.add(
      entry(
        id: '$index',
        title: 'Entry $index',
        date: DateTime(2026, 10, 30).subtract(Duration(days: index)),
        photos: names,
      ),
    );
  }
  await diary.restore(entries);
}

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
  expect(ready(), isTrue);
}

int? _photoWidth(WidgetTester tester, Finder within) {
  final finder = find.descendant(of: within, matching: find.byType(RawImage));
  if (finder.evaluate().isEmpty) return null;
  return tester.widget<RawImage>(finder).image?.width;
}

void main() {
  testWidgets('a fixed viewport bounds photos across 10, 100 and 300 entries', (
    tester,
  ) async {
    final initial = <int>[];
    for (final count in [10, 100, 300]) {
      final photos = _CountingPhotos();
      final diary = _diary(photos);
      await _seed(diary, photos, count);
      await pumpDiaryPage(
        tester,
        _list,
        diary: diary,
        size: const Size(412, 660),
      );
      initial.add(photos.reads.length);
      expect(key('diary-thumb-0-first.png'), findsOneWidget);
      final first = tester.element(key('diary-thumb-0-first.png'));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1800));
      await tester.pumpAndSettle();
      expect(photos.reads.length, greaterThan(initial.last));
      expect(first.mounted, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    }
    expect(initial.first, inInclusiveRange(2, 12));
    expect(
      initial,
      everyElement(inInclusiveRange(initial.first - 2, initial.first + 2)),
    );
  });

  testWidgets('the viewer loads the selected photo and follows stored order', (
    tester,
  ) async {
    final photos = _CountingPhotos();
    final diary = _diary(photos);
    final names = ['a.png', 'b.png', 'c.png', 'd.png'];
    for (final name in names) {
      await photos.restore(name, tinyPng);
    }
    await diary.save(entry(photos: names));
    await pumpDiaryPage(
      tester,
      _list,
      diary: diary,
      size: const Size(412, 710),
    );
    photos.reads.clear();
    await tester.tap(key('diary-thumb-b.png'));
    await tester.pumpAndSettle();
    expect(find.byKey(ArtworkPhotoViewer.pageKey), findsOneWidget);
    expect(find.text(l10n.diaryPhotoSemantic(2, 4)), findsOneWidget);
    expect(
      tester.widget<InteractiveViewer>(find.byType(InteractiveViewer)).maxScale,
      5,
    );
    expect(photos.reads, ['b.png']);

    await tester.drag(find.byType(PageView), const Offset(-350, 0));
    await tester.pumpAndSettle();
    expect(find.text(l10n.diaryPhotoSemantic(3, 4)), findsOneWidget);
    expect(photos.reads, contains('c.png'));
    expect(photos.reads, isNot(contains('d.png')));
  });

  testWidgets('a late photo result is discarded after disposal', (
    tester,
  ) async {
    final pending = Completer<Uint8List?>();
    final photos = _CountingPhotos()..delayedRead = (_) => pending.future;
    final diary = _diary(photos);
    await diary.save(entry(photos: ['a.png']));
    await pumpDiaryPage(tester, _list, diary: diary);
    expect(photos.outstanding, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete(tinyPng);
    await tester.pumpAndSettle();
    expect(photos.outstanding, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rows keep their order and cell sizes after rotation and edits', (
    tester,
  ) async {
    final photos = _CountingPhotos();
    final diary = _diary(photos);
    await _seed(diary, photos, 3);
    await pumpDiaryPage(
      tester,
      _list,
      diary: diary,
      size: const Size(412, 900),
    );
    final first = key('diary-entry-0');
    final second = key('diary-entry-1');
    final last = key('diary-entry-2');
    final firstPhoto = tester.element(key('diary-thumb-0-first.png'));
    expect(tester.getTopLeft(first).dx, tester.getTopLeft(second).dx);
    expect(tester.getTopLeft(first).dy, lessThan(tester.getTopLeft(second).dy));

    await diary.save(
      entry(
        id: '1',
        date: DateTime(2026, 11, 1),
        onWhat: 'Paper',
        photos: ['1-first.png', '1-second.png'],
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(second).dy, lessThan(tester.getTopLeft(first).dy));
    expect(tester.element(key('diary-thumb-0-first.png')), same(firstPhoto));

    tester.view.physicalSize = const Size(1000, 900);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(second).dy, tester.getTopLeft(first).dy);
    expect(tester.getTopLeft(second).dx, lessThan(tester.getTopLeft(first).dx));
    expect(tester.getSize(second), tester.getSize(first));
    expect(tester.getTopLeft(last).dx, tester.getTopLeft(second).dx);
    expect(tester.getSize(last).width, tester.getSize(first).width);
    expect(
      tester.getTopLeft(last).dy,
      greaterThan(tester.getTopLeft(first).dy),
    );

    await diary.delete('1');
    await tester.pumpAndSettle();
    expect(second, findsNothing);
    expect(tester.getTopLeft(last).dy, tester.getTopLeft(first).dy);
    expect(tester.getTopLeft(first).dx, lessThan(tester.getTopLeft(last).dx));
    expect(key('diary-thumb-0-first.png'), findsOneWidget);
    expect(key('diary-thumb-2-first.png'), findsOneWidget);
  });

  testWidgets('mounted file images refresh on restore and rollback', (
    tester,
  ) async {
    final directory = (await tester.runAsync(Directory.systemTemp.createTemp))!;
    addTearDown(() => directory.delete(recursive: true));
    final photos = DirectoryArtworkPhotoStore(() => directory);
    final diary = _diary(photos);
    const name = 'same.png';
    await tester.runAsync(() => photos.restore(name, tinyPng));
    await diary.save(entry(photos: [name]));
    await pumpDiaryPage(
      tester,
      _list,
      diary: diary,
      size: const Size(412, 710),
    );
    final thumb = key('diary-thumb-$name');
    await _waitFor(tester, () => _photoWidth(tester, thumb) == 8);
    final resized =
        tester
                .widget<Image>(
                  find.descendant(of: thumb, matching: find.byType(Image)),
                )
                .image
            as ResizeImage;
    expect(resized.imageProvider, isA<FileImage>());
    expect(
      resized.width,
      (tester.widget<ArtworkPhoto>(thumb).size * tester.view.devicePixelRatio)
          .ceil(),
    );

    await tester.tap(thumb);
    final viewer = find.byKey(ArtworkPhotoViewer.pageKey);
    await _waitFor(tester, () => _photoWidth(tester, viewer) == 8);
    await tester.pumpAndSettle();
    final rollback = (await tester.runAsync(
      () => captureAttachmentRollback(photos, name),
    ))!;
    final replacement = img.encodePng(img.Image(width: 4, height: 2));
    await tester.runAsync(() => photos.restore(name, replacement));
    await _waitFor(tester, () => _photoWidth(tester, viewer) == 4);
    await tester.runAsync(rollback);
    await _waitFor(tester, () => _photoWidth(tester, viewer) == 8);

    final provider = tester
        .widget<Image>(
          find.descendant(of: viewer, matching: find.byType(Image)),
        )
        .image;
    final cache = PaintingBinding.instance.imageCache;
    expect(cache.containsKey(provider), isTrue);
    await tester.tap(key('diary-photo-close'));
    await tester.pumpAndSettle();
    expect(cache.containsKey(provider), isFalse);
    await _waitFor(tester, () => _photoWidth(tester, thumb) == 8);

    await tester.runAsync(() => photos.delete(name));
    await _waitFor(
      tester,
      () => find
          .descendant(of: thumb, matching: find.byType(Image))
          .evaluate()
          .isEmpty,
    );
  });

  testWidgets('missing pages are skipped and corrupt pages keep their label', (
    tester,
  ) async {
    final directory = (await tester.runAsync(Directory.systemTemp.createTemp))!;
    addTearDown(() => directory.delete(recursive: true));
    final photos = DirectoryArtworkPhotoStore(() => directory);
    final diary = _diary(photos);
    await tester.runAsync(() async {
      await photos.restore('good.png', tinyPng);
      await File('${directory.path}/broken.png').writeAsBytes([1, 2, 3]);
    });
    await diary.save(entry(photos: ['missing.png', 'good.png', 'broken.png']));
    await pumpDiaryPage(
      tester,
      _list,
      diary: diary,
      size: const Size(412, 710),
    );
    final broken = key('diary-thumb-broken.png');
    bool hasPlaceholder(Finder parent) => find
        .descendant(of: parent, matching: find.byType(InkIcon))
        .evaluate()
        .isNotEmpty;
    await _waitFor(tester, () => hasPlaceholder(broken));

    await tester.tap(broken);
    final viewer = find.byKey(ArtworkPhotoViewer.pageKey);
    await _waitFor(
      tester,
      () => hasPlaceholder(find.byType(InteractiveViewer)),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.diaryPhotoSemantic(2, 2)), findsOneWidget);
    expect(find.bySemanticsLabel(l10n.diaryPhotoSemantic(2, 2)), findsWidgets);

    await tester.drag(find.byType(PageView), const Offset(350, 0));
    await tester.pumpAndSettle();
    await _waitFor(tester, () => _photoWidth(tester, viewer) == 8);
    expect(find.text(l10n.diaryPhotoSemantic(1, 2)), findsOneWidget);
    await tester.runAsync(() => photos.delete('good.png'));
    await _waitFor(
      tester,
      () => hasPlaceholder(find.byType(InteractiveViewer)),
    );
    expect(find.text(l10n.diaryPhotoSemantic(1, 2)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop benchmark', (tester) async {
    for (final count in [10, 300]) {
      final photos = _CountingPhotos();
      final diary = _diary(photos);
      await _seed(diary, photos, count);
      final watch = Stopwatch()..start();
      await pumpDiaryPage(
        tester,
        _list,
        diary: diary,
        size: const Size(412, 660),
      );
      final openReads = photos.reads.length;
      final openCards = find.byType(ArtworkPhoto).evaluate().length ~/ 2;
      final openElapsed = watch.elapsedMilliseconds;
      final openPeak = photos.peakOutstanding;
      for (var scroll = 0; scroll < 2; scroll++) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -520));
        await tester.pumpAndSettle();
      }
      debugPrint(
        '$count entries: opened in ${openElapsed}ms, $openCards mounted cards, '
        '$openReads reads, $openPeak peak outstanding. After two scrolls: '
        '${watch.elapsedMilliseconds}ms, '
        '${find.byType(ArtworkPhoto).evaluate().length ~/ 2} mounted cards, '
        '${photos.reads.length} reads, ${photos.peakOutstanding} peak outstanding.',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    }
  }, skip: !const bool.fromEnvironment('INK_DIARY_BENCHMARK'));
}
