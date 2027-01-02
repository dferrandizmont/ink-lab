import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/line_art/line_art.dart'
    show PaintState, pageTryMaxSide;
import 'package:ink_lab/core/line_art/line_art_engine.dart' show LineArtEngine;
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/data/page_try_draft.dart';
import 'package:ink_lab/ui/pages/diary/artwork_entry_page.dart';
import 'package:ink_lab/ui/pages/diary/artwork_photo_viewer.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_export.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_page.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
import 'package:ink_lab/ui/pages/settings/dialogs.dart' show showMessage;
import 'package:ink_lab/ui/widgets/ink_button.dart';
import 'package:ink_lab/ui/widgets/ink_segmented.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

final MarkerColor _orange = MarkerColor(
  newCode: 'T2',
  newName: 'Orange',
  oldCode: 'T2',
  oldName: 'Orange',
  hex: 'f08a24',
  sets: const <String>[],
);

void main() {
  setUpAll(loadAppFonts);
  late Directory root;
  late Directory support;
  late Directory documents;
  late File file;
  late PageTryDraftStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('ink_lab_page_try');
    support = Directory('${root.path}/support');
    documents = Directory('${root.path}/documents');
    file = File(
      '${support.path}/${PageTryDraftStore.folderName}/${PageTryDraftStore.fileName}',
    );
    store = PageTryDraftStore(directory: () async => support);
  });
  tearDown(() => root.deleteSync(recursive: true));

  testWidgets('a backgrounded page reopens from cleaned ink, paint and undo', (
    WidgetTester tester,
  ) async {
    const int width = 320;
    const int height = 420;
    final page = syntheticPage(width: width, height: height);
    final photo = image.Image(width: width, height: height);
    for (final image.Pixel pixel in photo) {
      final bool ink = page.rgba[(pixel.y * width + pixel.x) * 4] < 64;
      pixel.setRgb(ink ? 28 : 245, ink ? 22 : 219, ink ? 16 : 162);
    }
    final Uint8List original = image.encodeJpg(photo, quality: 100);
    final PageTrySession first = PageTrySession(
      draftStore: store,
      detectCorners: false,
    );
    await _drive(tester, () async {
      await first.loadPhoto(original);
      await first.processCrop();
      await first.startPainting();
      first.selectColor(_orange);
      await first.tapAt(100, 240);
      // Two different marker ids can have the exact same sRGB colour.
      first.selectColor(_orange.copyWith(newCode: 'T3'));
      await first.tapAt(260, 240);
      await first.suspend();
    });
    expect(first.tiles, isEmpty);
    expect(first.photo, isNull);
    final PageTryDraft before = (await _drive<PageTryDraft?>(
      tester,
      first.capturePage,
    ))!;
    expect(file.existsSync(), isTrue);
    final Uint8List bytes = file.readAsBytesSync();
    expect(bytes.length, lessThan(before.snapshot.toBytes().length + 512));
    expect(_containsBytes(bytes, original), isFalse);
    expect(file.parent.listSync(), hasLength(1));

    final PageTrySession second = PageTrySession(draftStore: store);
    await pumpPageTry(tester, second);
    await settle(
      tester,
      () => key('page-try-resume-draft').evaluate().isNotEmpty,
    );
    await tester.tap(key('page-try-resume-draft'));
    await settle(tester, () => second.hasPage && !second.loadingTiles);
    final PageTryDraft after = (await _drive<PageTryDraft?>(
      tester,
      second.capturePage,
    ))!;
    expect((after.snapshot.width, after.snapshot.height), (width, height));
    expect(await tilePixel(tester, second, 8, 240), [255, 255, 255]);
    expect(
      await tilePixel(tester, second, 22, 240),
      everyElement(lessThan(50)),
    );
    final image.Image png = image.decodePng(
      (await _drive(tester, () => encodePageTryPng(after.snapshot)))!,
    )!;
    expect((png.width, png.height), (width, height));
    final image.Pixel paper = png.getPixel(8, 240);
    final image.Pixel ink = png.getPixel(22, 240);
    expect([paper.r, paper.g, paper.b], [255, 255, 255]);
    expect([ink.r, ink.g, ink.b], everyElement(lessThan(50)));
    expect(after.snapshot.paintState, before.snapshot.paintState);
    expect(
      after.markerIds,
      unorderedEquals(<String>['ohuhu_oahu:T2', 'ohuhu_oahu:T3']),
    );
    await _drive(tester, second.undo);
    expect(await tilePixel(tester, second, 100, 240), <int>[240, 138, 36]);
    expect(await tilePixel(tester, second, 260, 240), <int>[255, 255, 255]);
    expect(
      (await _drive<PageTryDraft?>(tester, second.capturePage))!.markerIds,
      <String>[_orange.colorId],
    );

    // The next photo clears the previous draft before it reaches crop.
    await _drive(tester, () => second.loadPhoto(original));
    expect(second.stage, PageTryStage.crop);
    expect(file.existsSync(), isFalse);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => second.stage == PageTryStage.capture);
    first.dispose();
    second.dispose();
  });

  testWidgets('a failed draft deletion keeps the painted page and retries', (
    WidgetTester tester,
  ) async {
    final entered = Completer<void>();
    final failClear = Completer<Directory>();
    bool blockClear = false;
    final session = fakeSession(
      draftStore: PageTryDraftStore(
        directory: () async {
          if (!blockClear) return support;
          entered.complete();
          return failClear.future;
        },
      ),
    );
    addTearDown(session.dispose);
    await _openPaint(tester, session);
    await _drive(tester, () async {
      session.selectColor(_orange);
      await session.tapAt(100, 240);
      await session.suspend();
      await session.resume();
    });
    final Uint8List old = file.readAsBytesSync();
    final MarkerColor nextMarker = _orange.copyWith(
      newCode: 'T4',
      hex: '238b45',
    );
    await _drive(tester, () async {
      session.selectColor(nextMarker);
      await session.tapAt(100, 240);
    });
    blockClear = true;
    final Future<void> next = session.loadPhoto(Uint8List(4));
    await entered.future;
    expect(session.stage, PageTryStage.paint);
    failClear.completeError(const FileSystemException('draft deletion failed'));
    await next;
    expect(session.notice, PageTryNotice.draftDeleteFailed);
    expect(session.stage, PageTryStage.paint);
    expect(session.busy, isFalse);
    expect(file.readAsBytesSync(), old);
    expect(await tilePixel(tester, session, 100, 240), [35, 139, 69]);

    blockClear = false;
    await _drive(tester, session.suspend);
    final PageTryDraft retained = (await _drive(tester, store.read))!;
    expect(retained.markerIds, [nextMarker.colorId]);
    await _drive(tester, () => session.loadPhoto(Uint8List(4)));
    expect(session.stage, PageTryStage.crop);
    expect(file.existsSync(), isFalse);
  });

  testWidgets(
    'pausing during a successful draft clear saves the old page again',
    (WidgetTester tester) async {
      final entered = Completer<void>();
      final releaseClear = Completer<Directory>();
      bool blockClear = false;
      final first = fakeSession(
        draftStore: PageTryDraftStore(
          directory: () async {
            if (!blockClear) return support;
            blockClear = false;
            entered.complete();
            return releaseClear.future;
          },
        ),
      );
      final second = fakeSession(draftStore: store);
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      await _openPaint(tester, first);
      await _drive(tester, () async {
        await first.markDiarySaved('entry', 'old.jpg');
        first.selectColor(_orange);
        await first.tapAt(100, 240);
        await first.suspend();
        await first.resume();
      });
      expect(file.existsSync(), isTrue);
      blockClear = true;
      bool retriedDeletes = false;
      final Future<void> replacement = first.loadPhoto(
        Uint8List(4),
        retryPendingDeletes: () async => retriedDeletes = true,
      );
      await entered.future;
      final Future<void> pause = first.suspend();
      releaseClear.complete(support);
      await _drive(tester, () => Future.wait([replacement, pause]));
      expect(first.suspended, isTrue);
      expect(retriedDeletes, isFalse);

      final PageTryDraft? retained = await _drive(tester, store.read);
      expect(retained?.basePaintedPhoto, 'old.jpg');
      await _drive(tester, () => second.restoreDraft(retained!));
      expect((await _drive(tester, second.capturePage))!.markerIds, [
        _orange.colorId,
      ]);
      expect(await tilePixel(tester, second, 100, 240), [240, 138, 36]);
      await _drive(tester, second.suspend);
    },
  );

  testWidgets(
    'repainting the same zone tracks marker identity across a draft',
    (WidgetTester tester) async {
      final first = fakeSession(draftStore: store);
      final MarkerColor twin = _orange.copyWith(newCode: 'T3');
      final MarkerColor other = _orange.copyWith(newCode: 'T4', hex: '238b45');
      addTearDown(first.dispose);
      await _openPaint(tester, first);
      await _drive(tester, () async {
        first.selectColor(_orange);
        await first.tapAt(100, 240);
        first.selectColor(other);
        await first.tapAt(100, 240);
        await first.undo();
        expectSync(first.canRedo, isTrue);
        final int revision = first.revision;
        first.selectColor(twin);
        await first.tapAt(100, 240);
        expectSync(first.canRedo, isFalse);
        expectSync(first.revision, revision);
        expectSync((await first.capturePage())!.markerIds, [twin.colorId]);
        await first.suspend();
      });

      final second = fakeSession(draftStore: store);
      addTearDown(second.dispose);
      await _drive(tester, () async {
        await second.restoreDraft((await store.read())!);
        expectSync((await second.capturePage())!.markerIds, [twin.colorId]);
        expectSync(second.canRedo, isFalse);
        await second.undo();
        expectSync((await second.capturePage())!.markerIds, [_orange.colorId]);
        await second.undo();
        expectSync(second.hasPaint, isFalse);
        await second.redo();
        expectSync((await second.capturePage())!.markerIds, [_orange.colorId]);
        await second.redo();
        expectSync((await second.capturePage())!.markerIds, [twin.colorId]);
        expectSync(second.canRedo, isFalse);
      });
      expect(await tilePixel(tester, second, 100, 240), [240, 138, 36]);
      await _drive(tester, second.suspend);
    },
  );

  for (final forDiary in [false, true]) {
    testWidgets('a background fill preserves grouped undo and redo in '
        '${forDiary ? 'a Diary page' : 'a draft'}', (
      WidgetTester tester,
    ) async {
      const width = 300;
      const height = 100;
      final rgba = Uint8List(width * height * 4)
        ..fillRange(0, width * height * 4, 255);
      for (var y = 0; y < height; y++) {
        for (var x = 145; x < 155; x++) {
          final i = (y * width + x) * 4;
          rgba.fillRange(i, i + 3, 0);
        }
      }
      final first = fakeSession(
        page: SampledImage(width: width, height: height, rgba: rgba),
        draftStore: forDiary ? null : store,
      );
      final twin = _orange.copyWith(newCode: 'T3');
      final green = _orange.copyWith(newCode: 'T4', hex: '238b45');
      addTearDown(first.dispose);
      await _openPaint(tester, first);
      await _drive(tester, () async {
        first.selectColor(_orange);
        await first.tapAt(10, 50);
        first.selectColor(twin);
        await first.fillBackground();
        first.selectColor(green);
        await first.fillBackground();
        await first.undo();
        await first.suspend();
      });

      final second = fakeSession(draftStore: forDiary ? null : store);
      addTearDown(second.dispose);
      if (forDiary) {
        final diary = StoredArtworkDiaryRepository(
          InMemoryKeyValueStore(),
          photos: InMemoryArtworkPhotoStore(),
          storage: InMemoryArtworkDiaryStorage(),
        );
        PageTrySession.shared = second;
        addTearDown(() => PageTrySession.shared = null);
        final entry = await _drive(tester, () async {
          final page = (await first.capturePage())!;
          final name = await diary.addPhoto(
            await encodePageTryPng(page.snapshot),
          );
          final entry = ArtworkEntry(
            id: 'grouped',
            title: 'Painted background',
            date: DateTime(2026, 12, 1),
            createdAtEpochMs: 1,
            markerIds: page.markerIds,
            photos: [name],
            paintedPhoto: name,
          );
          await diary.save(entry, editablePage: page);
          return entry;
        });
        await pumpPageTry(
          tester,
          second,
          artworkDiary: diary,
          home: _diaryLauncher(diary),
        );
        await tester.tap(key('open-diary-entry'));
        final button = key('diary-continue-painting');
        await settle(tester, () => button.evaluate().isNotEmpty);
        await tester.ensureVisible(button);
        await tester.tap(button);
        await settle(
          tester,
          () =>
              find.byKey(PageTryPage.pageKey).evaluate().isNotEmpty &&
              !second.loadingTiles,
        );
        await tester.pumpAndSettle();
        expect(second.entryId, entry.id);
        expect(second.basePaintedPhoto, entry.paintedPhoto);
        expect(second.hasUnsavedPage, isFalse);
      } else {
        await _drive(
          tester,
          () async => second.restoreDraft((await store.read())!),
        );
      }
      expect(second.hasBackground, isTrue);
      expect(await tilePixel(tester, second, 10, 50), [240, 138, 36]);
      expect(await tilePixel(tester, second, 280, 50), [240, 138, 36]);
      expect((await _drive(tester, second.capturePage))!.markerIds, [
        twin.colorId,
      ]);
      await _drive(tester, second.undo);
      expect(await tilePixel(tester, second, 10, 50), [240, 138, 36]);
      expect(await tilePixel(tester, second, 280, 50), [255, 255, 255]);
      expect((await _drive(tester, second.capturePage))!.markerIds, [
        _orange.colorId,
      ]);
      await _drive(tester, second.redo);
      await _drive(tester, second.redo);
      expect(await tilePixel(tester, second, 10, 50), [35, 139, 69]);
      expect(await tilePixel(tester, second, 280, 50), [35, 139, 69]);
      expect((await _drive(tester, second.capturePage))!.markerIds, [
        green.colorId,
      ]);
      await tester.pumpWidget(const SizedBox());
      await _drive(tester, second.suspend);
    });
  }

  testWidgets('mixed history keeps the latest 200 edits across a draft', (
    WidgetTester tester,
  ) async {
    final first = fakeSession(draftStore: store);
    final second = fakeSession(draftStore: store);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final MarkerColor orangeTwin = _orange.copyWith(newCode: 'T3');
    final MarkerColor green = _orange.copyWith(newCode: 'T4', hex: '238b45');
    final MarkerColor greenTwin = green.copyWith(newCode: 'T5');
    final MarkerColor blue = _orange.copyWith(newCode: 'T6', hex: '2255aa');
    const int limit = PaintState.maxHistory;
    await openPaintStage(tester, first);
    await tester.runAsync(() async {
      first.selectColor(_orange);
      await first.tapAt(100, 240);
      first.selectColor(orangeTwin);
      await first.tapAt(100, 240);
      first.selectColor(green);
      await first.tapAt(260, 240);
      for (var i = 0; i <= limit; i++) {
        first.selectColor(i.isEven ? greenTwin : green);
        await first.tapAt(260, 240);
      }
      first.selectColor(blue);
      await first.tapAt(100, 240);
      await first.suspend();
    });
    final PageTryDraft draft = (await tester.runAsync<PageTryDraft?>(
      store.read,
    ))!;
    expect(draft.undoMarkers, hasLength(limit));
    expect(draft.snapshot.paintState['undo'], hasLength(1));
    expect(draft.markerIds, unorderedEquals([blue.colorId, greenTwin.colorId]));

    await tester.runAsync(() async {
      await second.restoreDraft(draft);
      await second.undo();
      expectSync(
        (await second.capturePage())!.markerIds,
        unorderedEquals([orangeTwin.colorId, greenTwin.colorId]),
      );
      for (var i = 1; i < limit; i++) {
        await second.undo();
      }
      expectSync(second.canUndo, isFalse);
      expectSync(
        (await second.capturePage())!.markerIds,
        unorderedEquals([orangeTwin.colorId, green.colorId]),
      );
    });
    expect(await tilePixel(tester, second, 100, 240), [240, 138, 36]);
    await tester.runAsync(() async {
      for (var i = 0; i < limit; i++) {
        await second.redo();
      }
      expectSync(second.canRedo, isFalse);
      expectSync(
        (await second.capturePage())!.markerIds,
        unorderedEquals([blue.colorId, greenTwin.colorId]),
      );
    });
    expect(await tilePixel(tester, second, 100, 240), [34, 85, 170]);
    await tester.runAsync(second.suspend);
  });

  testWidgets('suspending writes the snapshot before closing its engine', (
    tester,
  ) async {
    late LineArtEngine engine;
    bool? closedAtWrite;
    final session = PageTrySession(
      decoder: (_) async => syntheticPage(),
      detectCorners: false,
      startEngine: () async => engine = await LineArtEngine.start(),
      draftStore: PageTryDraftStore(
        directory: () async {
          closedAtWrite = engine.isClosed;
          return support;
        },
      ),
    );
    addTearDown(session.dispose);
    await _openPaint(tester, session);
    session.selectColor(_orange);
    await _drive(tester, () => session.tapAt(100, 240));
    await _drive(tester, session.suspend);
    expect(closedAtWrite, isFalse);
    expect(engine.isClosed, isTrue);
    expect((await _drive(tester, store.read))?.markerIds, [_orange.colorId]);
  });

  test('large painting draft encoding time', () async {
    const side = pageTryMaxSide;
    final rgba = Uint8List(side * side * 4)..fillRange(0, side * side * 4, 255);
    for (var y = 32; y < side - 32; y += 32) {
      for (var x = 32; x < side - 32; x++) {
        final offset = (y * side + x + (x % 28 ~/ 7) * side) * 4;
        rgba.fillRange(offset, offset + 3, 0);
      }
    }
    final engine = await LineArtEngine.start();
    addTearDown(engine.dispose);
    await engine.preview(rgba, side, side);
    await engine.commit();
    await engine.tap(16, 16, 0xfff08a24);
    final capture = Stopwatch()..start();
    final draft = PageTryDraft.fromSnapshot(await engine.snapshot());
    capture.stop();
    final encoding = Stopwatch()..start();
    final pending = draft.encode();
    final dispatchUs = encoding.elapsedMicroseconds;
    var paintFinishedDuringEncoding = false;
    final paint = engine.tap(16, 16, 0xff224466).then((_) {
      paintFinishedDuringEncoding = encoding.isRunning;
    });
    final bytes = await pending;
    encoding.stop();
    await paint;
    // Measure instead of asserting wall-clock thresholds on shared CI hosts.
    debugPrint(
      'Draft ${side}x$side, ${bytes.length} bytes: '
      'capture ${capture.elapsedMicroseconds} us, '
      'encode ${encoding.elapsedMicroseconds} us, dispatch $dispatchUs us, '
      'paint completed during encoding: $paintFinishedDuringEncoding',
    );
    expect((await PageTryDraft.decode(bytes)).snapshot.width, side);
  });

  testWidgets('continuous edits are written within eight seconds', (
    tester,
  ) async {
    final session = fakeSession(draftStore: store);
    addTearDown(session.dispose);
    await _openPaint(tester, session);
    session.selectColor(_orange);
    for (var second = 0; second < 8; second++) {
      if (second.isEven) {
        await _drive(tester, () => session.tapAt(100, 240));
      } else {
        await _drive(tester, session.undo);
      }
      expect(file.existsSync(), isFalse);
      await tester.pump(const Duration(seconds: 1));
    }
    await settle(tester, file.existsSync, tries: 80);
    final draft = (await _drive(tester, store.read))!;
    expect(draft.redoMarkers, isNotEmpty);
  });

  testWidgets('an edit during a draft write is flushed without overlap', (
    tester,
  ) async {
    final releaseWrite = Completer<void>();
    var writes = 0;
    final session = fakeSession(
      draftStore: PageTryDraftStore(
        directory: () async {
          writes++;
          if (writes == 1) await releaseWrite.future;
          return support;
        },
      ),
    );
    addTearDown(session.dispose);
    await _openPaint(tester, session);
    session.selectColor(_orange);
    await _drive(tester, () => session.tapAt(100, 240));
    await tester.pump(const Duration(milliseconds: 1500));
    await settle(tester, () => writes == 1);

    await _drive(tester, session.undo);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(writes, 1);
    releaseWrite.complete();
    await _drive(tester, session.suspend);
    expect(writes, 2);
    final draft = (await _drive(tester, store.read))!;
    expect(draft.redoMarkers, isNotEmpty);
  });

  testWidgets('idle edits are written and the draft can be discarded on open', (
    WidgetTester tester,
  ) async {
    final PageTrySession first = fakeSession(draftStore: store);
    await pumpPageTry(tester, first);
    await settle(tester, () => first.collection != null);
    await _openPaint(tester, first);
    first.selectColor(_orange);
    await tester.tapAt(canvasPoint(tester, first, 100, 240));
    await settle(tester, () => first.hasPaint);
    expect(file.existsSync(), isFalse);
    await tester.pump(const Duration(milliseconds: 1500));
    await settle(tester, file.existsSync);
    final PageTryDraft persisted = (await _drive<PageTryDraft?>(
      tester,
      store.read,
    ))!;
    expect(persisted.markerIds, <String>[_orange.colorId]);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => first.suspended);

    final PageTrySession second = fakeSession(draftStore: store);
    await pumpPageTry(tester, second);
    await settle(
      tester,
      () => key('page-try-discard-draft').evaluate().isNotEmpty,
    );
    await tester.tap(key('page-try-discard-draft'));
    await settle(tester, () => !file.existsSync());
    expect(second.hasPage, isFalse);
    await tester.pumpWidget(const SizedBox());
    first.dispose();
    second.dispose();
  });

  testWidgets('corrupt or version-mismatched drafts stay on disk when opened', (
    WidgetTester tester,
  ) async {
    final PageTrySession first = fakeSession(draftStore: store);
    await _openPaint(tester, first);
    await _drive(tester, first.suspend);
    final Uint8List valid = file.readAsBytesSync();
    final Uint8List corruption = Uint8List.fromList(valid)
      ..[valid.length - 1] ^= 1;
    final Uint8List wrongVersion = Uint8List.fromList(valid)..[3] = 0x32;
    for (final Uint8List content in <Uint8List>[corruption, wrongVersion]) {
      file.writeAsBytesSync(content);
      final PageTrySession next = fakeSession(draftStore: store);
      await tester.pumpWidget(const SizedBox());
      await pumpPageTry(tester, next);
      await settle(
        tester,
        () =>
            tester.widget<InkButton>(key('page-try-camera')).onPressed != null,
      );
      expect(next.stage, PageTryStage.capture);
      expect(key('page-try-resume-draft'), findsNothing);
      expect(next.notice, isNull);
      expect(file.readAsBytesSync(), content);
      await tester.pumpWidget(const SizedBox());
      await _drive(tester, next.suspend);
      next.dispose();
    }
    first.dispose();
  });

  testWidgets('Another photo clears an autosaved blank page', (tester) async {
    final session = fakeSession(draftStore: store);
    addTearDown(session.dispose);
    await pumpPageTry(tester, session, home: _toolsLauncher(session));
    await tester.tap(key('open-page-try'));
    await tester.pumpAndSettle();
    await settle(tester, () => session.collection != null);
    await _openPaint(tester, session);
    expect(session.hasWorkToLose, isFalse);
    await tester.pump(const Duration(seconds: 3));
    await settle(tester, () => session.hasStoredDraft);
    expect(file.existsSync(), isTrue);

    await _openMenu(tester);
    await tester.tap(key('page-try-new'));
    await settle(tester, () => session.stage == PageTryStage.capture);
    expect(find.text(l10n.pageTryNewTitle), findsNothing);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(key('open-page-try'));
    await tester.pumpAndSettle();

    expect(await _drive(tester, session.readDraft), isNull);
    expect(key('page-try-resume-draft'), findsNothing);
    expect(key('page-try-gallery'), findsOneWidget);
    expect(file.existsSync(), isFalse);
    await tester.pumpWidget(const SizedBox());
    await _drive(tester, session.suspend);
  });

  testWidgets('Another photo confirms discarding a fully erased Diary page', (
    WidgetTester tester,
  ) async {
    final diary = StoredArtworkDiaryRepository(
      InMemoryKeyValueStore(),
      photos: InMemoryArtworkPhotoStore(),
      storage: InMemoryArtworkDiaryStorage(),
    );
    final session = fakeSession(draftStore: store);
    final entry = await _drive(tester, () async {
      final saved = await _saveDiaryFixture(diary, session);
      final page = (await diary.editablePage(saved.id))!;
      await session.openDiaryPage(saved.id, saved.paintedPhoto!, page);
      return saved;
    });
    await pumpPageTry(tester, session, artworkDiary: diary);
    expect(session.hasUnsavedPage, isFalse);

    session.setTool(PageTryTool.erase);
    await _drive(tester, () => session.tapAt(100, 240));
    expect(session.hasPaint, isFalse);
    expect(session.hasUnsavedPage, isTrue);
    expect(session.canUndo, isTrue);
    await tester.pump(const Duration(seconds: 3));
    await settle(tester, file.existsSync);

    await _openMenu(tester);
    await tester.tap(key('page-try-new'));
    await settle(
      tester,
      () => find.text(l10n.pageTryNewTitle).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageTryNewTitle), findsOneWidget);
    await tester.tap(find.text(l10n.settingsCancel));
    await tester.pumpAndSettle();
    expect(session.entryId, entry.id);
    expect(session.hasUnsavedPage, isTrue);
    expect(session.canUndo, isTrue);
    expect(file.existsSync(), isTrue);

    await _openMenu(tester);
    await tester.tap(key('page-try-new'));
    await settle(
      tester,
      () => find.text(l10n.pageTryNewTitle).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.pageTryNewConfirm));
    await settle(tester, () => session.stage == PageTryStage.capture);
    expect(file.existsSync(), isFalse);
    expect(diary.byId(entry.id), entry);
    await tester.pumpWidget(const SizedBox());
    await _drive(tester, session.suspend);
    session.dispose();
  });

  for (final action in ['warm Discard', 'Another photo', 'Save']) {
    testWidgets('$action on a clean Diary page preserves an unreadable draft', (
      WidgetTester tester,
    ) async {
      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: InMemoryArtworkPhotoStore(),
        storage: InMemoryArtworkDiaryStorage(),
      );
      final original = fakeSession();
      final session = fakeSession(draftStore: store);
      PageTrySession.shared = session;
      addTearDown(() {
        PageTrySession.shared = null;
        original.dispose();
        session.dispose();
      });
      final entry = await _drive(
        tester,
        () => _saveDiaryFixture(diary, original),
      );
      final unreadable = (await _drive(tester, () async {
        final page = (await diary.editablePage(entry.id))!;
        return page
            .forEntry(entry.id, basePaintedPhoto: entry.paintedPhoto)
            .encode();
      }))..[3] = 0x32;
      file.createSync(recursive: true);
      file.writeAsBytesSync(unreadable);
      await pumpPageTry(
        tester,
        session,
        artworkDiary: diary,
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => PageTryPage.openDiary(context, entry.id),
                  child: const Text('Open saved page'),
                ),
                TextButton(
                  key: const ValueKey<String>('open-page-try'),
                  onPressed: () => PageTryPage.open(context, session: session),
                  child: const Text('Try it'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open saved page'));
      await settle(tester, () => session.entryId == entry.id);
      await tester.pumpAndSettle();
      expect(find.text(l10n.pageTryNewTitle), findsNothing);
      expect(file.readAsBytesSync(), unreadable);

      switch (action) {
        case 'warm Discard':
          await tester.pageBack();
          await tester.pumpAndSettle();
          await tester.tap(key('open-page-try'));
          final discard = key('page-try-discard-draft');
          await settle(tester, () => discard.evaluate().isNotEmpty);
          await tester.pumpAndSettle();
          await tester.tap(discard);
          await settle(tester, () => session.stage == PageTryStage.capture);
        case 'Another photo':
          await _openMenu(tester);
          await tester.tap(key('page-try-new'));
          await settle(tester, () => session.stage == PageTryStage.capture);
          expect(find.text(l10n.pageTryNewTitle), findsNothing);
          expect(file.readAsBytesSync(), unreadable);
          await tester.pumpAndSettle();
          await tester.tap(key('page-try-gallery'));
          await settle(tester, () => session.stage == PageTryStage.crop);
        case 'Save':
          await _openMenu(tester);
          await tester.tap(key('page-try-save'));
          await settle(
            tester,
            () => find.text(l10n.diaryPaintingSaved).evaluate().isNotEmpty,
          );
          expect(diary.byId(entry.id)?.paintedPhoto, isNot(entry.paintedPhoto));
          expect(session.hasUnsavedPage, isFalse);
      }
      await tester.pumpAndSettle();
      expect(file.existsSync(), isTrue);
      expect(file.readAsBytesSync(), unreadable);
      await tester.pumpWidget(const SizedBox());
      await _drive(tester, session.suspend);
    });
  }

  testWidgets('discarding the waiting page deletes the draft that is its own', (
    WidgetTester tester,
  ) async {
    final session = fakeSession(draftStore: store);
    PageTrySession.shared = session;
    addTearDown(() {
      PageTrySession.shared = null;
      session.dispose();
    });
    await pumpPageTry(tester, session, home: _toolsLauncher(session));
    await _openPaint(tester, session);
    session.selectColor(_orange);
    await _drive(tester, () => session.tapAt(100, 240));
    await _drive(tester, session.suspend);
    await _drive(tester, session.resume);
    expect(file.existsSync(), isTrue);

    await tester.tap(key('open-page-try'));
    await settle(
      tester,
      () => key('page-try-discard-draft').evaluate().isNotEmpty,
    );
    await tester.tap(key('page-try-discard-draft'));
    await settle(tester, () => session.stage == PageTryStage.capture);
    await tester.pumpAndSettle();
    expect(file.existsSync(), isFalse);
    await tester.pumpWidget(const SizedBox());
    await _drive(tester, session.suspend);
  });

  testWidgets('quick reopen and Discard waits for the first draft write', (
    WidgetTester tester,
  ) async {
    final writeStarted = Completer<void>();
    final releaseWrite = Completer<void>();
    bool holdNextWrite = false;
    final session = fakeSession(
      draftStore: PageTryDraftStore(
        directory: () async {
          if (holdNextWrite) {
            holdNextWrite = false;
            writeStarted.complete();
            await releaseWrite.future;
          }
          return support;
        },
      ),
    );
    addTearDown(session.dispose);
    await pumpPageTry(tester, session, home: _toolsLauncher(session));
    await tester.tap(key('open-page-try'));
    await settle(tester, () => key('page-try-capture').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    await _openPaint(tester, session);
    session.selectColor(_orange);
    await _drive(tester, () => session.tapAt(100, 240));

    holdNextWrite = true;
    await tester.pageBack();
    await tester.pumpAndSettle();
    await settle(tester, () => writeStarted.isCompleted);
    // The write takes too long to wait for it: the user leaves anyway.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.pageTryLeaveConfirm));
    await tester.pumpAndSettle();
    expect(session.hasStoredDraft, isFalse);
    expect(file.existsSync(), isFalse);

    await tester.tap(key('open-page-try'));
    final discard = key('page-try-discard-draft');
    await settle(tester, () => discard.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    await tester.tap(discard);
    await tester.pumpAndSettle();
    expect(discard, findsNothing);
    expect(session.hasStoredDraft, isFalse);

    releaseWrite.complete();
    await settle(tester, () => session.stage == PageTryStage.capture);
    expect(file.existsSync(), isFalse);
    expect(session.hasStoredDraft, isFalse);
    await tester.pumpWidget(const SizedBox());
    await _drive(tester, session.suspend);
  });

  testWidgets('share is disabled on blank and fully erased pages', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    await pumpPageTry(tester, session);
    await _openPaint(tester, session);
    Future<void> checkShare({required bool enabled}) async {
      await _openMenu(tester);
      expect(
        tester.widget<PopupMenuItem<int>>(key('page-try-share')).enabled,
        enabled,
      );
      Navigator.of(tester.element(key('page-try-share'))).pop();
      await tester.pumpAndSettle();
    }

    await checkShare(enabled: false);
    session.selectColor(_orange);
    await _drive(tester, () => session.tapAt(100, 240));
    await checkShare(enabled: true);
    await _openMenu(tester);
    await tester.tap(key('page-try-share'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageTryShareNotice), findsOneWidget);
    await tester.tap(find.text(l10n.settingsCancel));
    await tester.pumpAndSettle();
    session.setTool(PageTryTool.erase);
    await _drive(tester, () => session.tapAt(100, 240));
    expect(session.canUndo, isTrue);
    await checkShare(enabled: false);
    await _drive(tester, session.undo);
    expect(session.hasPaint, isTrue);
    await checkShare(enabled: true);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => session.suspended);
    session.dispose();
  });

  testWidgets('First Diary save blocks form navigation', (
    WidgetTester tester,
  ) async {
    final ArtworkPhotoStore photos = DirectoryArtworkPhotoStore(
      () => Directory('${documents.path}/artworks'),
    );
    final storage = _DelayedDiaryStorage(
      FileArtworkDiaryStorage(directory: () => documents),
    );
    final ArtworkDiaryRepository diary = StoredArtworkDiaryRepository(
      InMemoryKeyValueStore(),
      photos: photos,
      storage: storage,
    );
    Completer<void>? releaseDraftClear;
    bool clearingDraft = false;
    final PageTrySession session = fakeSession(
      draftStore: PageTryDraftStore(
        directory: () async {
          if (releaseDraftClear case final gate?) {
            clearingDraft = true;
            await gate.future;
          }
          return support;
        },
      ),
    );
    bool copicUnavailable = true;
    final MarkerRepository markers = MarkerRepository(
      loadAsset: (path) {
        if (copicUnavailable && path == MarkerBrand.copic.assetPath) {
          throw const FileSystemException('catalogue temporarily unavailable');
        }
        return File(path).readAsStringSync();
      },
    );
    final AppScope scope = await pumpPageTry(
      tester,
      session,
      artworkDiary: diary,
      markers: markers,
    );
    await settle(tester, () => session.collection != null);
    await _openPaint(tester, session);
    final MarkerColor owned = session.collection!.mine.first;
    final Set<String> mine = session.collection!.mine
        .map((c) => c.colorId)
        .toSet();
    final MarkerColor missing = (await diskMarkers().loadColors(
      MarkerBrand.copic,
    )).firstWhere((c) => !mine.contains(c.colorId));
    final MarkerColor unknown = owned.copyWith(newCode: 'NOT-IN-CATALOGUE');
    await scope.ownColors.set(owned.colorId, owned.hex);
    expect(markers.ownColors!.activeOwnColors, contains(owned.colorId));
    await _drive(tester, () async {
      session.selectColor(owned);
      await session.tapAt(100, 240);
      session.selectColor(missing);
      await session.tapAt(260, 240);
      session.selectColor(unknown);
      await session.fillBackground();
      await session.suspend();
      await session.resume();
    });
    expect(file.existsSync(), isTrue);
    expect(file.absolute.path.startsWith(documents.absolute.path), isFalse);
    final BackupArchiveService backup = _backup(scope);
    final Archive empty = ZipDecoder().decodeBytes(
      (await _drive(tester, backup.exportArchive))!,
    );
    expect(
      empty.files.map((entry) => entry.name),
      unorderedEquals(<String>['manifest.json', 'backup.json']),
    );
    expect(
      _containsBytes(
        empty.find('backup.json')!.content,
        file.readAsBytesSync(),
      ),
      isFalse,
    );

    final Uint8List pendingDraft = file.readAsBytesSync();
    await _openMenu(tester);
    await tester.tap(key('page-try-save'));
    final Finder failed = find.text(l10n.pageTryExportFailed);
    await settle(
      tester,
      () =>
          failed.evaluate().isNotEmpty ||
          find.byKey(ArtworkEntryPage.pageKey).evaluate().isNotEmpty,
    );
    expect(failed, findsOneWidget);
    expect(find.byKey(ArtworkEntryPage.pageKey), findsNothing);
    expect(diary.entries, isEmpty);
    expect(file.readAsBytesSync(), pendingDraft);

    copicUnavailable = false;
    await _openMenu(tester);
    final engineStarts = LineArtEngine.debugStartCount;
    await tester.tap(key('page-try-save'));
    await settle(
      tester,
      () => find.byKey(ArtworkEntryPage.pageKey).evaluate().isNotEmpty,
    );
    expect(LineArtEngine.debugStartCount, engineStarts);
    await tester.pumpAndSettle();
    expect(key('diary-photo-0'), findsOneWidget);
    expect(
      tester.widget<InkSegmented<ArtworkStatus>>(key('diary-status')).selected,
      ArtworkStatus.inProgress,
    );
    expect(key('diary-marker-chip-${owned.colorId}'), findsOneWidget);
    expect(key('diary-marker-chip-${missing.colorId}'), findsOneWidget);
    expect(key('diary-marker-chip-${unknown.colorId}'), findsNothing);
    expect(diary.entries, isEmpty);
    expect(documents.existsSync(), isFalse);
    await tester.enterText(key('diary-title'), 'Test painting');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.ensureVisible(key('diary-save'));
    await tester.pumpAndSettle();
    storage.holdNextWrite();
    await tester.tap(key('diary-save'));
    await settle(tester, () => storage.writeBlocked);
    expect(tester.widget<InkButton>(key('diary-save')).loading, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byKey(ArtworkEntryPage.pageKey), findsOneWidget);
    expect(diary.entries, isEmpty);

    await tester.ensureVisible(key('diary-photo-0'));
    await tester.pump();
    await tester.tap(key('diary-photo-0'), warnIfMissed: false);
    await tester.tap(key('diary-overflow'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(ArtworkPhotoViewer), findsNothing);
    expect(key('diary-share'), findsNothing);

    releaseDraftClear = Completer<void>();
    storage.resumeWrite();
    await settle(tester, () => clearingDraft);
    await tester.tap(find.byType(BackButton), warnIfMissed: false);
    await tester.pump();
    expect(find.byKey(ArtworkEntryPage.pageKey), findsOneWidget);
    expect(diary.entries, hasLength(1));
    await tester.tap(key('diary-photo-0'), warnIfMissed: false);
    await tester.pump();
    expect(find.byType(ArtworkPhotoViewer), findsNothing);

    final formContext = tester.element(find.byKey(ArtworkEntryPage.pageKey));
    final formRoute = ModalRoute.of(formContext)!;
    final navigator = Navigator.of(formContext);
    final cover = DialogRoute<void>(
      context: formContext,
      builder: (_) => const AlertDialog(title: Text('External prompt')),
    );
    unawaited(navigator.push(cover));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    releaseDraftClear.complete();
    await settle(tester, () => !formRoute.isActive);
    expect(diary.entries.single.status, ArtworkStatus.inProgress);
    expect(cover.isActive, isTrue);
    navigator.removeRoute(cover);
    await settle(
      tester,
      () => key('page-try-wishlist-add').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(file.existsSync(), isFalse);
    expect(key('page-try-wish-${owned.colorId}'), findsNothing);
    expect(scope.wishlist.ids, isEmpty);
    expect(
      tester.widget<InkButton>(key('page-try-wishlist-add')).onPressed,
      isNull,
    );
    await tester.tap(key('page-try-wish-${missing.colorId}'));
    await tester.pumpAndSettle();
    await tester.tap(key('page-try-wishlist-add'));
    await settle(tester, () => scope.wishlist.contains(missing.colorId));
    await tester.pumpAndSettle();
    await settle(
      tester,
      () => find.text(l10n.pageTrySavedInDiary).evaluate().isNotEmpty,
    );

    final ArtworkEntry entry = diary.entries.single;
    expect(entry.markerIds, <String>[owned.colorId, missing.colorId]);
    final String name = entry.photos.single;
    expect(entry.paintedPhoto, name);
    expect(session.entryId, entry.id);
    expect(session.basePaintedPhoto, name);
    final editable = (await _drive(
      tester,
      () => diary.editablePage(entry.id),
    ))!;
    final reopened = fakeSession();
    addTearDown(reopened.dispose);
    await _drive(
      tester,
      () => reopened.openDiaryPage(entry.id, name, editable),
    );
    final exported = (await _drive(
      tester,
      () => reopened.exportPage(includeSnapshot: true),
    ))!;
    expect(
      exported.draft!.markerIds,
      unorderedEquals([owned.colorId, missing.colorId, unknown.colorId]),
    );
    expect(exported.draft!.entryId, entry.id);
    expect(exported.draft!.basePaintedPhoto, name);
    final actualImage = image.decodePng(exported.png)!;
    final savedImage = image.decodePng(
      (await _drive(tester, () => photos.read(name)))!,
    )!;
    expect(
      (actualImage.width, actualImage.height),
      (savedImage.width, savedImage.height),
    );
    expect(
      actualImage.getBytes(order: image.ChannelOrder.rgba),
      savedImage.getBytes(order: image.ChannelOrder.rgba),
    );
    expect(isSafePhotoName(name), isTrue);
    expect(name, endsWith('.png'));
    final Uint8List archiveBytes = (await _drive(
      tester,
      backup.exportArchive,
    ))!;
    expect(
      archiveBytes.length,
      lessThan(BackupArchiveService.defaultMaxArchiveBytes),
    );
    final Archive zip = ZipDecoder().decodeBytes(archiveBytes);
    expect(
      zip.files.map((entry) => entry.name),
      unorderedEquals(<String>[
        'manifest.json',
        'backup.json',
        'photos/$name',
        'pages/$name',
      ]),
    );
    expect(
      zip.find('photos/$name')!.content,
      await _drive(tester, () => photos.read(name)),
    );
    expect(image.decodePng(zip.find('photos/$name')!.content), isNotNull);
    final Map<String, Object?> document = jsonDecode(
      utf8.decode(zip.find('backup.json')!.content),
    ) as Map<String, Object?>;
    expect(document['artworkDiary'], <Object>[entry.toJson()]);
    final File journal = File(
      '${documents.path}/${FileArtworkDiaryStorage.fileName}',
    );
    expect(jsonDecode(journal.readAsStringSync()), <Object>[entry.toJson()]);
    await _drive(tester, session.suspend);
    expect(
      file.existsSync(),
      isFalse,
      reason: 'Backgrounding after save does not recreate it',
    );
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets(
    'Continue painting deletes the draft of a page left with nothing to lose',
    (WidgetTester tester) async {
      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: InMemoryArtworkPhotoStore(),
        storage: InMemoryArtworkDiaryStorage(),
        draftStore: store,
      );
      // The entry is saved from another page, so this one is only started.
      final saver = fakeSession();
      addTearDown(saver.dispose);
      final entry = await _drive(tester, () => _saveDiaryFixture(diary, saver));
      final session = fakeSession(draftStore: store);
      PageTrySession.shared = session;
      addTearDown(() {
        PageTrySession.shared = null;
        session.dispose();
      });
      // A page started and left: nothing painted, nothing unsaved, but its
      // draft is written when the page leaves.
      await _openPaint(tester, session);
      await _drive(tester, session.suspend);
      expect(file.existsSync(), isTrue);
      expect(session.hasUnsavedPage, isFalse);
      expect(session.hasWorkToLose, isFalse);
      expect(session.hasStoredDraft, isTrue);
      await pumpPageTry(
        tester,
        session,
        artworkDiary: diary,
        home: _diaryLauncher(diary),
      );
      await tester.tap(key('open-diary-entry'));
      final button = key('diary-continue-painting');
      await settle(tester, () => button.evaluate().isNotEmpty);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await settle(
        tester,
        () =>
            find.byKey(PageTryPage.pageKey).evaluate().isNotEmpty &&
            session.hasPage &&
            !session.loadingTiles,
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.pageTryNewTitle), findsNothing);
      expect(session.entryId, entry.id);
      // Gone from the store, so it cannot come back after a restart.
      expect(file.existsSync(), isFalse);
      final fresh = fakeSession(draftStore: store);
      addTearDown(fresh.dispose);
      expect(await _drive(tester, fresh.readDraft), isNull);
      await tester.pumpWidget(const SizedBox());
      await settle(tester, () => session.suspended);
    },
  );

  for (final bool restored in <bool>[false, true]) {
    testWidgets(
      'Continue painting does not ask about a page with all its paint undone '
      '(${restored ? 'a draft in the store' : 'the page in memory'})',
      (WidgetTester tester) async {
        final diary = StoredArtworkDiaryRepository(
          InMemoryKeyValueStore(),
          photos: InMemoryArtworkPhotoStore(),
          storage: InMemoryArtworkDiaryStorage(),
          draftStore: store,
        );
        final first = fakeSession(draftStore: store);
        final session = restored ? fakeSession(draftStore: store) : first;
        addTearDown(() {
          PageTrySession.shared = null;
          first.dispose();
          if (restored) session.dispose();
        });
        final entry = await _drive(
          tester,
          () => _saveDiaryFixture(diary, first),
        );
        // Strokes made and every one of them undone: nothing on the page.
        await _drive(tester, () async {
          await first.tapAt(260, 240);
          await first.undo();
          await first.undo();
          if (restored) await first.suspend();
        });
        expect(first.hasPaint, isFalse);
        expect(first.hasUnsavedPage, isTrue);
        expect(first.hasWorkToLose, isFalse);
        final draftBytes = restored ? file.readAsBytesSync() : null;
        if (restored) expect(session.canOfferDraft, isTrue);
        PageTrySession.shared = session;
        await pumpPageTry(
          tester,
          session,
          artworkDiary: diary,
          home: _diaryLauncher(diary),
        );
        await tester.tap(key('open-diary-entry'));
        final button = key('diary-continue-painting');
        await settle(tester, () => button.evaluate().isNotEmpty);
        await tester.ensureVisible(button);
        await tester.tap(button);
        await settle(
          tester,
          () =>
              find.byKey(PageTryPage.pageKey).evaluate().isNotEmpty &&
              session.hasPage &&
              !session.loadingTiles,
        );
        await tester.pumpAndSettle();
        expect(find.text(l10n.pageTryNewTitle), findsNothing);
        expect(session.entryId, entry.id);
        expect(file.existsSync(), restored);
        if (draftBytes != null) expect(file.readAsBytesSync(), draftBytes);
        await tester.pumpWidget(const SizedBox());
        await settle(tester, () => session.suspended);
      },
    );
  }

  group('the "Painting saved" snackbar belongs to the paint page', () {
    late BuildContext context;
    late ScaffoldMessengerState messenger;

    Future<void> pumpHost(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (BuildContext c) {
                context = c;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      messenger = ScaffoldMessenger.of(context);
    }

    testWidgets('taken down when it is on screen', (WidgetTester tester) async {
      await pumpHost(tester);
      showPageTryPaintingSaved(context);
      await tester.pump();
      expect(find.text(l10n.diaryPaintingSaved), findsOneWidget);
      dismissPageTryPaintingSaved(messenger);
      await tester.pump();
      expect(find.text(l10n.diaryPaintingSaved), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text(l10n.diaryPaintingSaved), findsNothing);
    });

    testWidgets('Back while another snackbar is leaving never shows it', (
      WidgetTester tester,
    ) async {
      await pumpHost(tester);
      showMessage(context, 'Something said before');
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('Something said before'), findsOneWidget);
      // The earlier one starts to leave and "saved" waits behind it...
      showPageTryPaintingSaved(context);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(l10n.diaryPaintingSaved), findsNothing);
      // ...and the user goes back before it came up.
      dismissPageTryPaintingSaved(messenger);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        // It may be built for a frame, never left on screen.
      }
      expect(find.text(l10n.diaryPaintingSaved), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text(l10n.diaryPaintingSaved), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('an error said after it stays, however soon', (
      WidgetTester tester,
    ) async {
      await pumpHost(tester);
      showPageTryPaintingSaved(context);
      await tester.pump();
      showMessage(context, l10n.pageTryDraftDeleteFailed);
      // (The error is said, then the page returns: some time passes.)
      await tester.pump(const Duration(milliseconds: 20));
      dismissPageTryPaintingSaved(messenger);
      // Not settled: a snackbar goes by itself after a few seconds.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(l10n.pageTryDraftDeleteFailed), findsOneWidget);
      expect(find.text(l10n.diaryPaintingSaved), findsNothing);
    });

    testWidgets('an error with no "saved" before it stays', (
      WidgetTester tester,
    ) async {
      await pumpHost(tester);
      showMessage(context, l10n.pageTryDraftDeleteFailed);
      await tester.pump();
      dismissPageTryPaintingSaved(messenger);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(l10n.pageTryDraftDeleteFailed), findsOneWidget);
    });
  });

  testWidgets(
    'Back waits for a repaint and the entry form keeps the new attachments',
    (WidgetTester tester) async {
      final photos = InMemoryArtworkPhotoStore();
      final storage = _DelayedDiaryStorage(InMemoryArtworkDiaryStorage());
      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: photos,
        storage: storage,
        draftStore: store,
      );
      final session = fakeSession(draftStore: store);
      PageTrySession.shared = session;
      addTearDown(() {
        PageTrySession.shared = null;
        session.dispose();
      });
      final entry = await _drive(
        tester,
        () => _saveDiaryFixture(diary, session),
      );
      await _drive(tester, () async {
        await session.tapAt(260, 240);
        await session.suspend();
      });
      await pumpPageTry(
        tester,
        session,
        artworkDiary: diary,
        home: _diaryLauncher(diary),
      );
      await tester.tap(key('open-diary-entry'));
      final button = key('diary-continue-painting');
      await settle(tester, () => button.evaluate().isNotEmpty);
      expect(find.text('Continue painting'), findsOneWidget);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await settle(
        tester,
        () => find.text(l10n.pageTryNewTitle).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.pageTryNewTitle), findsOneWidget);
      await tester.tap(find.text(l10n.settingsCancel));
      await tester.pumpAndSettle();
      expect(find.byKey(PageTryPage.pageKey), findsNothing);
      expect(file.existsSync(), isTrue);
      await tester.tap(button);
      await settle(
        tester,
        () => find.text(l10n.pageTryNewTitle).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.pageTryNewConfirm));
      await settle(
        tester,
        () =>
            find.byKey(PageTryPage.pageKey).evaluate().isNotEmpty &&
            session.hasPage &&
            !session.loadingTiles,
      );
      await tester.pumpAndSettle();
      expect(session.entryId, entry.id);
      expect(session.canUndo, isTrue);
      expect(file.existsSync(), isFalse);
      expect(await tilePixel(tester, session, 100, 240), [240, 138, 36]);
      expect(await tilePixel(tester, session, 260, 240), [255, 255, 255]);

      await settle(tester, () => session.collection != null);
      final marker = session.collection!.mine.firstWhere(
        (color) => !entry.markerIds.contains(color.colorId),
      );
      await _drive(tester, () async {
        session.selectColor(marker);
        await session.tapAt(260, 240);
      });
      await tester.pump(const Duration(seconds: 3));
      await settle(tester, () => session.draftState == PageTryDraftState.saved);
      expect(await _drive(tester, store.referencedNames), {entry.paintedPhoto});
      await _openMenu(tester);
      storage.holdNextWrite();
      await tester.tap(key('page-try-save'));
      await settle(tester, () => storage.writeBlocked);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byKey(PageTryPage.pageKey), findsOneWidget);
      expect(diary.byId(entry.id)?.paintedPhoto, entry.paintedPhoto);
      storage.resumeWrite();
      await settle(
        tester,
        () => find.text(l10n.diaryPaintingSaved).evaluate().isNotEmpty,
      );
      expect(diary.entries.single.id, entry.id);
      expect(diary.entries.single.paintedPhoto, isNot(entry.paintedPhoto));
      expect(diary.entries.single.markerIds, contains(marker.colorId));
      expect(photos.names, {diary.entries.single.paintedPhoto});
      expect(file.existsSync(), isFalse);
      expect(
        await _drive(
          tester,
          () => diary.editablePageStore.read(entry.paintedPhoto!),
        ),
        isNull,
      );
      expect(find.byKey(ArtworkEntryPage.pageKey), findsNothing);
      final String? revision = diary.entries.single.paintedPhoto;
      expect(session.basePaintedPhoto, revision);
      // The confirmation said on the page does not follow it to the form: it
      // would cover the form's Save button.
      await tester.binding.handlePopRoute();
      await settle(
        tester,
        () => key('diary-marker-chip-${marker.colorId}').evaluate().isNotEmpty,
      );
      expect(find.text(l10n.diaryPaintingSaved), findsNothing);
      final save = key('diary-save');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      expect(tester.widget<InkButton>(save).onPressed, isNotNull);
      expect(save.hitTestable(), findsOneWidget);
      await tester.tap(save);
      await settle(tester, () => key('open-diary-entry').evaluate().isNotEmpty);
      expect(diary.entries.single.paintedPhoto, revision);
      expect(photos.names, {revision});
      expect(
        await _drive(tester, () => diary.editablePage(entry.id)),
        isNotNull,
      );
      await tester.pumpWidget(const SizedBox());
      await settle(tester, () => session.suspended);
    },
  );

  testWidgets('a restored Diary draft updates the original entry on save', (
    WidgetTester tester,
  ) async {
    final photos = InMemoryArtworkPhotoStore();
    final diary = StoredArtworkDiaryRepository(
      InMemoryKeyValueStore(),
      photos: photos,
      storage: InMemoryArtworkDiaryStorage(),
    );
    final original = fakeSession();
    final first = fakeSession(draftStore: store);
    final second = fakeSession(draftStore: store);
    addTearDown(original.dispose);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final entry = await _drive(
      tester,
      () => _saveDiaryFixture(diary, original),
    );
    final newMarker = _orange.copyWith(newCode: 'G1', hex: '238b45');
    await _drive(tester, () async {
      await first.openDiaryPage(
        entry.id,
        entry.paintedPhoto!,
        (await diary.editablePage(entry.id))!,
      );
      first.selectColor(newMarker);
      await first.tapAt(260, 240);
      await first.suspend();
    });
    final draft = (await _drive(tester, second.readDraft))!;
    expect(draft.entryId, entry.id);
    bool? draftExistedDuringRetry;
    await _drive(tester, () async {
      await second.restoreDraft(draft);
      final updated = (await second.capturePage())!;
      final png = await encodePageTryPng(updated.snapshot);
      final revision = await second.updateDiaryPage(
        diary,
        updated,
        png,
        updated.markerIds,
      );
      await second.markDiarySaved(
        entry.id,
        revision,
        retryPendingDeletes: () async {
          draftExistedDuringRetry = file.existsSync();
          throw const FileSystemException('attachment cleanup failed');
        },
      );
    });
    expect(draftExistedDuringRetry, isFalse);
    final updated = diary.entries.single;
    expect(updated.id, entry.id);
    expect(updated.markerIds, [
      _orange.colorId,
      'ohuhu_oahu:R1',
      newMarker.colorId,
    ]);
    expect(updated.paintedPhoto, isNot(entry.paintedPhoto));
    expect(photos.names, {updated.paintedPhoto});
    expect(file.existsSync(), isFalse);
    expect(await tilePixel(tester, second, 260, 240), [35, 139, 69]);
  });

  test(
    'discard retries pending deletes only after the draft is cleared',
    () async {
      file.createSync(recursive: true);
      bool failClear = true;
      final session = fakeSession(
        draftStore: PageTryDraftStore(
          directory: () async {
            if (failClear) {
              throw const FileSystemException('draft deletion failed');
            }
            return support;
          },
        ),
      );
      addTearDown(session.dispose);
      final draftExistedDuringRetry = <bool>[];
      Future<void> retryPendingDeletes() async {
        draftExistedDuringRetry.add(file.existsSync());
        throw const FileSystemException('attachment cleanup failed');
      }

      await session.discard(
        draftCleanup: PageTryDraftCleanup.owned,
        retryPendingDeletes: retryPendingDeletes,
      );
      await expectLater(
        session.discard(
          draftCleanup: PageTryDraftCleanup.confirmed,
          retryPendingDeletes: retryPendingDeletes,
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(file.existsSync(), isTrue);
      expect(draftExistedDuringRetry, isEmpty);

      failClear = false;
      await session.discard(
        draftCleanup: PageTryDraftCleanup.confirmed,
        retryPendingDeletes: retryPendingDeletes,
      );
      expect(draftExistedDuringRetry, [false]);
    },
  );

  for (final (label, openDiary, cold) in [
    ('discarding the shared page', false, false),
    ('replacing the shared page from the Diary', true, false),
    ('discarding a disk-only draft', false, true),
  ]) {
    testWidgets('Back during draft cleanup cancels $label', (tester) async {
      final session = fakeSession(draftStore: store);
      addTearDown(session.dispose);
      await _openPaint(tester, session);
      await _drive(tester, () async {
        session.selectColor(_orange);
        await session.tapAt(100, 240);
        await session.suspend();
      });
      final draft = (await _drive(tester, store.read))!;
      if (cold) {
        await _drive(
          tester,
          () => session.discard(draftCleanup: PageTryDraftCleanup.keep),
        );
      }

      await pumpPageTry(tester, session, home: const Scaffold());
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      final route = MaterialPageRoute<void>(builder: (_) => const Scaffold());
      unawaited(navigator.push(route));
      await tester.pumpAndSettle();

      final cleanupStarted = Completer<void>();
      final releaseCleanup = Completer<void>();
      Future<void> retryPendingDeletes() async {
        cleanupStarted.complete();
        await releaseCleanup.future;
      }

      bool canReplace() => route.isCurrent;
      final replacement = openDiary
          ? session.openDiaryPage(
              'other-entry',
              'other.jpg',
              draft,
              retryPendingDeletes: retryPendingDeletes,
              canReplace: canReplace,
            )
          : session.discard(
              draftCleanup: cold
                  ? PageTryDraftCleanup.confirmed
                  : PageTryDraftCleanup.owned,
              retryPendingDeletes: retryPendingDeletes,
              canReplace: canReplace,
            );
      await settle(tester, () => cleanupStarted.isCompleted);
      expect(file.existsSync(), isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(route.isCurrent, isFalse);
      releaseCleanup.complete();
      await _drive(tester, () => replacement);

      expect(session.hasPage, !cold);
      expect(session.entryId, draft.entryId);
      expect(session.hasStoredDraft, !cold);
      final restored = (await _drive(tester, store.read))!;
      expect(restored.colors, draft.colors);
      expect(restored.undoMarkers, draft.undoMarkers);
      if (!cold) {
        expect((await session.capturePage())?.colors, draft.colors);
      }
    });
  }

  for (final rebase in [true, false]) {
    testWidgets('Back cancels queued draft ${rebase ? 'rebase' : 'detach'}', (
      tester,
    ) async {
      final writeStarted = Completer<void>();
      final releaseWrite = Completer<void>();
      bool holdWrite = false;
      final session = fakeSession(
        draftStore: PageTryDraftStore(
          directory: () async {
            if (holdWrite) {
              holdWrite = false;
              writeStarted.complete();
              await releaseWrite.future;
            }
            return support;
          },
        ),
      );
      addTearDown(session.dispose);
      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: InMemoryArtworkPhotoStore(),
        storage: InMemoryArtworkDiaryStorage(),
      );
      const oldRevision = 'old.jpg';
      final entry = await _drive(tester, () async {
        final entry = await _saveDiaryFixture(diary, session);
        await session.markDiarySaved(entry.id, oldRevision);
        await session.tapAt(260, 240);
        if (!rebase) await diary.delete(entry.id);
        return entry;
      });
      if (rebase) {
        expect(
          await _drive(tester, () => diary.editablePage(entry.id)),
          isNotNull,
        );
      }

      await pumpPageTry(
        tester,
        session,
        artworkDiary: diary,
        home: const Scaffold(),
      );
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      final route = MaterialPageRoute<void>(
        builder: (_) => _toolsLauncher(session),
      );
      unawaited(navigator.push(route));
      await tester.pumpAndSettle();

      holdWrite = true;
      final suspending = session.suspend();
      await settle(tester, () => writeStarted.isCompleted);
      await tester.tap(key('open-page-try'));
      final keepDraft = key('page-try-resume-draft');
      await settle(tester, () => keepDraft.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(keepDraft);
      await tester.pumpAndSettle();
      expect(keepDraft, findsNothing);
      expect(route.isCurrent, isTrue);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(route.isCurrent, isFalse);
      releaseWrite.complete();
      await _drive(tester, () async {
        await suspending;
        await session.resume();
      });

      expect(find.byKey(PageTryPage.pageKey), findsNothing);
      expect(session.entryId, entry.id);
      expect(session.basePaintedPhoto, oldRevision);
      final draft = (await _drive(tester, store.read))!;
      expect(draft.entryId, entry.id);
      expect(draft.basePaintedPhoto, oldRevision);
      expect(await tilePixel(tester, session, 260, 240), [240, 138, 36]);
    });
  }

  for (final useDiary in [true, false]) {
    testWidgets(
      useDiary
          ? 'Choosing the Diary revision deletes attachments held by the draft'
          : 'Back from the cold Diary conflict keeps the draft until Discard',
      (WidgetTester tester) async {
        final photos = InMemoryArtworkPhotoStore();
        final pages = InMemoryArtworkPhotoStore();
        final diary = StoredArtworkDiaryRepository(
          InMemoryKeyValueStore(),
          photos: photos,
          storage: InMemoryArtworkDiaryStorage(),
          editablePages: pages,
          draftStore: store,
        );
        final original = fakeSession();
        final session = fakeSession(draftStore: store);
        addTearDown(original.dispose);
        addTearDown(session.dispose);
        final entry = await _drive(
          tester,
          () => _saveDiaryFixture(diary, original),
        );
        final oldName = entry.paintedPhoto!;
        final newName = await _drive(tester, () async {
          final page = (await diary.editablePage(entry.id))!;
          await store.write(page.forEntry(entry.id, basePaintedPhoto: oldName));
          return diary.repaint(
            entry.id,
            await encodePageTryPng(page.snapshot),
            page,
            page.markerIds,
          );
        });
        expect(file.existsSync(), isTrue);
        expect(photos.names, {oldName, newName});
        expect(pages.names, {oldName, newName});

        final draftBytes = file.readAsBytesSync();
        await pumpPageTry(
          tester,
          session,
          artworkDiary: diary,
          home: _toolsLauncher(session),
        );
        await tester.tap(key('open-page-try'));
        final discard = key('page-try-discard-draft');
        await settle(tester, () => discard.evaluate().isNotEmpty);
        await tester.pumpAndSettle();
        if (!useDiary) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byKey(PageTryPage.pageKey), findsNothing);
          expect(key('page-try-gallery'), findsNothing);
          expect(key('open-page-try'), findsOneWidget);
          expect(file.readAsBytesSync(), draftBytes);
          expect(photos.names, {oldName, newName});
          expect(pages.names, {oldName, newName});

          await tester.tap(key('open-page-try'));
          await settle(tester, () => discard.evaluate().isNotEmpty);
          await tester.pumpAndSettle();
          expect(file.readAsBytesSync(), draftBytes);
        }
        await tester.tap(discard);
        await settle(tester, () => session.basePaintedPhoto == newName);
        expect(file.existsSync(), isFalse);
        expect(photos.names, {newName});
        expect(pages.names, {newName});
        if (!useDiary) {
          await _openMenu(tester);
          await tester.tap(key('page-try-new'));
          await settle(tester, () => session.stage == PageTryStage.capture);
          await tester.pumpAndSettle();
          await tester.tap(key('page-try-gallery'));
          await settle(tester, () => session.stage == PageTryStage.crop);
        }
        await tester.pumpWidget(const SizedBox());
        await _drive(tester, session.suspend);
      },
    );
  }

  testWidgets('Cold Try it clears the clean draft after a Diary ZIP restore', (
    tester,
  ) async {
    final diary = StoredArtworkDiaryRepository(
      InMemoryKeyValueStore(),
      photos: InMemoryArtworkPhotoStore(),
      storage: InMemoryArtworkDiaryStorage(),
      draftStore: store,
    );
    bool failNextClear = false;
    final first = fakeSession(
      draftStore: PageTryDraftStore(
        directory: () async {
          if (failNextClear) {
            failNextClear = false;
            throw const FileSystemException('Draft clear failed');
          }
          return support;
        },
      ),
    );
    final cold = fakeSession(draftStore: store);
    final restarted = fakeSession(draftStore: store);
    addTearDown(first.dispose);
    addTearDown(cold.dispose);
    addTearDown(restarted.dispose);
    final scope = await pumpPageTry(
      tester,
      cold,
      artworkDiary: diary,
      home: _toolsLauncher(cold),
    );
    final backup = _backup(scope);
    final entry = await _drive(tester, () => _saveDiaryFixture(diary, first));
    final olderZip = await _drive(tester, backup.exportArchive);
    final savedRevision = await _drive(tester, () async {
      await first.openDiaryPage(
        entry.id,
        entry.paintedPhoto!,
        (await diary.editablePage(entry.id))!,
      );
      await first.tapAt(260, 240);
      await first.suspend();
      final page = (await first.capturePage())!;
      return first.updateDiaryPage(
        diary,
        page,
        await encodePageTryPng(page.snapshot),
        page.markerIds,
      );
    });
    expect(savedRevision, isNot(entry.paintedPhoto));
    failNextClear = true;
    await expectLater(
      _drive(tester, () => first.markDiarySaved(entry.id, savedRevision)),
      throwsA(isA<FileSystemException>()),
    );
    final retained = (await _drive(tester, store.read))!;
    expect(retained.entryId, entry.id);
    expect(retained.basePaintedPhoto, savedRevision);
    expect(retained.hasUnsavedChanges, isFalse);
    expect(retained.hasWorkToLose, isFalse);
    await _drive(tester, () => backup.importArchive(olderZip));
    expect(diary.byId(entry.id)?.paintedPhoto, entry.paintedPhoto);
    expect(cold.hasStoredDraft, isFalse);

    await tester.tap(key('open-page-try'));
    await settle(tester, () => cold.hasPage && !cold.loadingTiles);
    expect(cold.entryId, entry.id);
    expect(cold.basePaintedPhoto, entry.paintedPhoto);
    expect(await tilePixel(tester, cold, 260, 240), [255, 255, 255]);
    expect(key('page-try-resume-draft'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => cold.suspended);

    await pumpPageTry(
      tester,
      restarted,
      artworkDiary: diary,
      home: _toolsLauncher(restarted),
    );
    await tester.tap(key('open-page-try'));
    final gallery = key('page-try-gallery');
    await settle(
      tester,
      () =>
          restarted.hasPage ||
          (gallery.evaluate().isNotEmpty &&
              tester.widget<InkButton>(gallery).onPressed != null),
    );
    expect(restarted.stage, PageTryStage.capture);
    expect(file.existsSync(), isFalse);
    await tester.pumpWidget(const SizedBox());
    await _drive(tester, restarted.suspend);
  });

  for (final restart in [false, true]) {
    testWidgets(
      restart
          ? 'Continue painting asks before using a conflicting draft after restart'
          : 'Continue painting clears a retained clean draft after ZIP restore',
      (WidgetTester tester) async {
        final diary = StoredArtworkDiaryRepository(
          InMemoryKeyValueStore(),
          photos: InMemoryArtworkPhotoStore(),
          storage: InMemoryArtworkDiaryStorage(),
        );
        bool failNextDraftClear = false;
        final first = fakeSession(
          draftStore: PageTryDraftStore(
            directory: () async {
              if (failNextDraftClear) {
                failNextDraftClear = false;
                throw const FileSystemException('Draft clear failed');
              }
              return support;
            },
          ),
        );
        final active = restart ? fakeSession(draftStore: store) : first;
        PageTrySession.shared = active;
        addTearDown(() {
          PageTrySession.shared = null;
          first.dispose();
          if (restart) active.dispose();
        });
        final scope = await pumpPageTry(
          tester,
          active,
          artworkDiary: diary,
          home: _diaryLauncher(diary),
        );
        final backup = _backup(scope);
        final entry = await _drive(
          tester,
          () => _saveDiaryFixture(diary, first),
        );
        final olderZip = await _drive(tester, backup.exportArchive);
        final green = _orange.copyWith(newCode: 'G1', hex: '238b45');
        FileSystemException? failedClear;
        await _drive(tester, () async {
          await first.openDiaryPage(
            entry.id,
            entry.paintedPhoto!,
            (await diary.editablePage(entry.id))!,
          );
          first.selectColor(green);
          await first.tapAt(260, 240);
          final page = (await first.capturePage())!;
          final png = await encodePageTryPng(page.snapshot);
          final revision = await first.updateDiaryPage(
            diary,
            page,
            png,
            page.markerIds,
          );
          if (restart) {
            await first.markDiarySaved(entry.id, revision);
            await first.tapAt(100, 240);
          } else {
            await first.suspend();
            await first.resume();
            failNextDraftClear = true;
            try {
              await first.markDiarySaved(entry.id, revision);
            } on FileSystemException catch (error) {
              failedClear = error;
            }
          }
          await first.suspend();
        });
        if (!restart) {
          expect(failedClear, isNotNull);
          expect(first.hasUnsavedPage, isFalse);
          expect(first.hasStoredDraft, isTrue);
        }
        expect(diary.byId(entry.id)?.paintedPhoto, isNot(entry.paintedPhoto));
        expect(file.existsSync(), isTrue);
        await _drive(tester, () => backup.importArchive(olderZip));
        expect(diary.byId(entry.id)?.paintedPhoto, entry.paintedPhoto);

        await tester.tap(key('open-diary-entry'));
        final button = key('diary-continue-painting');
        await settle(tester, () => button.evaluate().isNotEmpty);
        await tester.ensureVisible(button);
        await tester.tap(button);
        if (restart) {
          await settle(
            tester,
            () => key('page-try-resume-draft').evaluate().isNotEmpty,
          );
          expect(find.byKey(PageTryPage.pageKey), findsNothing);
          expect(active.hasPage, isFalse);
          await tester.pumpAndSettle();
          await tester.tap(key('page-try-resume-draft'));
        }
        await settle(
          tester,
          () =>
              find.byKey(PageTryPage.pageKey).evaluate().isNotEmpty &&
              !active.suspended &&
              !active.loadingTiles,
        );
        await tester.pumpAndSettle();
        expect(find.text(l10n.pageTryDraftTitle), findsNothing);
        expect(active.entryId, entry.id);
        expect(active.basePaintedPhoto, entry.paintedPhoto);
        expect(active.hasUnsavedPage, restart);
        expect(file.existsSync(), restart);
        expect(
          await tilePixel(tester, active, 100, 240),
          restart ? [35, 139, 69] : [240, 138, 36],
        );
        expect(
          await tilePixel(tester, active, 260, 240),
          restart ? [35, 139, 69] : [255, 255, 255],
        );
        await _drive(tester, active.undo);
        expect(
          await tilePixel(tester, active, 100, 240),
          restart ? [240, 138, 36] : [255, 255, 255],
        );
        expect(diary.byId(entry.id)?.paintedPhoto, entry.paintedPhoto);
        // Still not the entry as it is now (the right half differs), so
        // leaving it would lose something: what it started from belonged to
        // the older revision, and was dropped with the conflict.
        expect(active.hasWorkToLose, isTrue);
        await tester.pumpWidget(const SizedBox());
        await settle(tester, () => active.suspended);
      },
    );
  }

  testWidgets('an old JPG diary photo renders and survives a ZIP round trip', (
    tester,
  ) async {
    final photos = InMemoryArtworkPhotoStore();
    final diary = StoredArtworkDiaryRepository(
      InMemoryKeyValueStore(),
      photos: photos,
      storage: InMemoryArtworkDiaryStorage(),
    );
    final session = fakeSession();
    addTearDown(session.dispose);
    final scope = await pumpPageTry(
      tester,
      session,
      artworkDiary: diary,
      home: _diaryLauncher(diary),
    );
    const name = 'legacy.jpg';
    final jpeg = image.encodeJpg(image.Image(width: 8, height: 8));
    photos.put(name, jpeg);
    final entry = ArtworkEntry(
      id: 'legacy',
      title: 'Old photo',
      date: DateTime(2026),
      createdAtEpochMs: 1,
      photos: [name],
    );
    await _drive(tester, () => diary.save(entry));
    final backup = _backup(scope);
    final zip = await _drive(tester, backup.exportArchive);
    expect(ZipDecoder().decodeBytes(zip).find('photos/$name')!.content, jpeg);
    await _drive(tester, () async {
      await photos.delete(name);
      await backup.importArchive(zip);
    });
    expect(await _drive(tester, () => diary.photoBytes(name)), jpeg);
    await tester.tap(key('open-diary-entry'));
    await settle(tester, () => key('diary-photo-0').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(key('diary-photo-0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'ZIP without the editable page keeps the PNG and hides Continue painting',
    (WidgetTester tester) async {
      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: InMemoryArtworkPhotoStore(),
        storage: InMemoryArtworkDiaryStorage(),
      );
      final session = fakeSession();
      addTearDown(session.dispose);
      final scope = await pumpPageTry(
        tester,
        session,
        artworkDiary: diary,
        home: _diaryLauncher(diary),
      );
      final entry = await _drive(
        tester,
        () => _saveDiaryFixture(diary, session),
      );
      final name = entry.paintedPhoto!;
      final pages = diary.editablePageStore;
      final originalPage = (await _drive(tester, () => pages.read(name)))!;
      final originalPhoto = await _drive(tester, () => diary.photoBytes(name));
      await tester.tap(key('open-diary-entry'));
      await settle(
        tester,
        () => key('diary-continue-painting').evaluate().isNotEmpty,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      final archive = await _drive(tester, () async {
        final backup = _backup(scope);
        await pages.delete(name);
        final photoOnlyZip = await backup.exportArchive();
        await pages.restore(name, originalPage);
        final archive = await backup.inspectArchive(photoOnlyZip);
        await backup.importArchive(photoOnlyZip);
        return archive;
      });
      // The confirmation has to say that the local page goes.
      expect(archive.missingPages, 1);
      expect(archive.lostLocalPages, 1);
      expect(archive.missingPhotos, 0);
      expect(diary.byId(entry.id)?.paintedPhoto, isNull);
      expect(await _drive(tester, () => diary.photoBytes(name)), originalPhoto);
      expect(await _drive(tester, () => diary.editablePage(entry.id)), isNull);
      await tester.tap(key('open-diary-entry'));
      await settle(tester, () => key('diary-photo-0').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(key('diary-continue-painting'), findsNothing);
    },
  );

  for (final (restart, keep) in [(false, true), (true, true), (true, false)]) {
    testWidgets(
      'Photo-only ZIP offers a dirty ${restart ? 'disk' : 'warm'} draft '
      '(${keep ? 'continue as new' : 'discard'})',
      (WidgetTester tester) async {
        final diary = StoredArtworkDiaryRepository(
          InMemoryKeyValueStore(),
          photos: InMemoryArtworkPhotoStore(),
          storage: InMemoryArtworkDiaryStorage(),
        );
        final first = fakeSession(draftStore: store);
        final active = restart ? fakeSession(draftStore: store) : first;
        addTearDown(() {
          first.dispose();
          if (restart) active.dispose();
        });
        final scope = await pumpPageTry(
          tester,
          active,
          artworkDiary: diary,
          home: _toolsLauncher(active),
        );
        final entry = await _drive(
          tester,
          () => _saveDiaryFixture(diary, first),
        );
        final originalPhoto = entry.paintedPhoto!;
        await _drive(tester, () async {
          await first.markDiarySaved(entry.id, originalPhoto);
          first.selectColor(_orange);
          await first.tapAt(260, 240);
          await first.suspend();
          final backup = _backup(scope);
          await diary.editablePageStore.delete(originalPhoto);
          await backup.importArchive(await backup.exportArchive());
        });
        expect(diary.byId(entry.id)?.paintedPhoto, isNull);
        expect(file.existsSync(), isTrue);

        await tester.tap(key('open-page-try'));
        final resume = key('page-try-resume-draft');
        await settle(tester, () => resume.evaluate().isNotEmpty);
        await tester.pumpAndSettle();
        expect(file.existsSync(), isTrue);
        await tester.tap(keep ? resume : key('page-try-discard-draft'));
        if (keep) {
          await settle(
            tester,
            () =>
                key('page-try-overflow').evaluate().isNotEmpty &&
                active.hasPage &&
                !active.suspended &&
                !active.loadingTiles,
          );
          await tester.pumpAndSettle();
          expect(active.entryId, isNull);
          expect(active.basePaintedPhoto, isNull);
          expect(active.hasUnsavedPage, isTrue);
          expect((await _drive(tester, store.read))?.entryId, isNull);
          expect(await tilePixel(tester, active, 260, 240), [240, 138, 36]);

          await _openMenu(tester);
          await tester.tap(key('page-try-save'));
          await settle(
            tester,
            () => find.byKey(ArtworkEntryPage.pageKey).evaluate().isNotEmpty,
          );
          await tester.pumpAndSettle();
          await tester.enterText(key('diary-title'), 'Recovered painting');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.ensureVisible(key('diary-save'));
          await tester.pumpAndSettle();
          await tester.tap(key('diary-save'));
          await settle(
            tester,
            () => diary.entries.length == 2 && !active.hasUnsavedPage,
          );
          final saved = diary.entries.singleWhere((e) => e.id != entry.id);
          expect(saved.id, active.entryId);
          expect(saved.title, 'Recovered painting');
          expect(
            await _drive(tester, () => diary.editablePage(saved.id)),
            isNotNull,
          );
        } else {
          await settle(tester, () => !file.existsSync());
          await tester.pumpAndSettle();
          expect(key('page-try-capture'), findsOneWidget);
        }
        expect(diary.byId(entry.id)?.paintedPhoto, isNull);
        expect(diary.byId(entry.id)?.photos, [originalPhoto]);
        await tester.pumpWidget(const SizedBox());
        await _drive(tester, active.suspend);
      },
    );
  }

  testWidgets('an unreadable clipboard revision opens the warm page as new', (
    WidgetTester tester,
  ) async {
    final diary = StoredArtworkDiaryRepository(
      InMemoryKeyValueStore(),
      photos: InMemoryArtworkPhotoStore(),
      storage: InMemoryArtworkDiaryStorage(),
    );
    final session = fakeSession(draftStore: store);
    addTearDown(session.dispose);
    final scope = await pumpPageTry(
      tester,
      session,
      artworkDiary: diary,
      home: _toolsLauncher(session),
    );
    final entry = await _drive(tester, () => _saveDiaryFixture(diary, session));
    final backup = _backup(scope).backup;
    final olderDocument = backup.exportJson();
    await _drive(tester, () async {
      await session.markDiarySaved(entry.id, entry.paintedPhoto!);
      session.selectColor(_orange);
      await session.tapAt(260, 240);
      final page = (await session.capturePage())!;
      final revision = await session.updateDiaryPage(
        diary,
        page,
        await encodePageTryPng(page.snapshot),
        page.markerIds,
      );
      await session.markDiarySaved(entry.id, revision);
      await session.suspend();
      await backup.importJson(olderDocument);
    });
    expect(session.basePaintedPhoto, isNot(entry.paintedPhoto));
    expect(diary.byId(entry.id)?.paintedPhoto, entry.paintedPhoto);
    expect(await _drive(tester, () => diary.editablePage(entry.id)), isNull);

    await tester.tap(key('open-page-try'));
    await settle(
      tester,
      () =>
          find.byKey(PageTryPage.pageKey).evaluate().isNotEmpty &&
          !session.suspended &&
          !session.loadingTiles,
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageTryDiaryPageUnavailable), findsOneWidget);
    expect(session.entryId, isNull);
    expect(await tilePixel(tester, session, 260, 240), [240, 138, 36]);
    await tester.pumpWidget(const SizedBox());
    await _drive(tester, session.suspend);
  });
}

Widget _toolsLauncher(PageTrySession session) => Scaffold(
  body: Builder(
    builder: (context) => TextButton(
      key: const ValueKey<String>('open-page-try'),
      onPressed: () => PageTryPage.open(context, session: session),
      child: const Text('Open painting tool'),
    ),
  ),
);

Widget _diaryLauncher(ArtworkDiaryRepository diary) => Scaffold(
  body: Builder(
    builder: (context) => TextButton(
      key: const ValueKey<String>('open-diary-entry'),
      onPressed: () =>
          ArtworkEntryPage.open(context, entry: diary.entries.single),
      child: const Text('Open entry'),
    ),
  ),
);

final class _DelayedDiaryStorage implements ArtworkDiaryStorage {
  _DelayedDiaryStorage(this._storage);

  final ArtworkDiaryStorage _storage;
  Completer<void>? _release;
  bool writeBlocked = false;

  void holdNextWrite() => _release = Completer<void>();
  void resumeWrite() => _release!.complete();

  @override
  Future<String?> read({bool backup = false}) => _storage.read(backup: backup);

  @override
  Future<void> write(String json, {bool backup = false}) async {
    if (!backup && _release != null) {
      writeBlocked = true;
      await _release!.future;
      _release = null;
      writeBlocked = false;
    }
    await _storage.write(json, backup: backup);
  }
}

Future<ArtworkEntry> _saveDiaryFixture(
  ArtworkDiaryRepository diary,
  PageTrySession session,
) async {
  await session.loadPhoto(Uint8List(4));
  await session.processCrop();
  await session.startPainting();
  session.selectColor(_orange);
  await session.tapAt(100, 240);
  final page = (await session.capturePage())!;
  final photo = await diary.addPhoto(await encodePageTryPng(page.snapshot));
  final entry = ArtworkEntry(
    id: 'existing',
    title: 'Coloring page',
    date: DateTime(2026, 12, 1),
    createdAtEpochMs: 1,
    markerIds: [_orange.colorId, 'ohuhu_oahu:R1'],
    photos: [photo],
    paintedPhoto: photo,
  );
  await diary.save(entry, editablePage: page);
  return entry;
}

Future<void> _openMenu(WidgetTester tester) async {
  await tester.pump();
  await tester.tap(key('page-try-overflow'));
  await tester.pumpAndSettle();
}

Future<void> _openPaint(WidgetTester tester, PageTrySession session) =>
    _drive(tester, () async {
      await session.loadPhoto(Uint8List(4));
      await session.processCrop();
      await session.startPainting();
    });

Future<T> _drive<T>(WidgetTester tester, Future<T> Function() action) async {
  late T result;
  AsyncError? failure;
  bool done = false;
  unawaited(
    action()
        .then<void>(
          (T value) => result = value,
          onError: (Object error, StackTrace stack) =>
              failure = AsyncError(error, stack),
        )
        .whenComplete(() => done = true),
  );
  await settle(tester, () => done);
  if (failure case final AsyncError error) {
    Error.throwWithStackTrace(error.error, error.stackTrace);
  }
  return result;
}

bool _containsBytes(List<int> bytes, List<int> needle) {
  for (var start = 0; start <= bytes.length - needle.length; start++) {
    var i = 0;
    while (i < needle.length && bytes[start + i] == needle[i]) {
      i++;
    }
    if (i == needle.length) return true;
  }
  return false;
}

BackupArchiveService _backup(AppScope scope) => BackupArchiveService(
  photos: scope.artworkDiary.photoStore,
  backup: BackupService(
    appSettings: scope.settings,
    savedPalettes: scope.savedPalettes,
    history: scope.matchHistory,
    aiSettings: scope.aiSettings,
    ownColors: scope.ownColors,
    wishlist: scope.wishlist,
    dried: scope.dried,
    artworkDiary: scope.artworkDiary,
    ideaFavorites: scope.ideaFavorites,
    recipes: scope.blendRecipes,
    markerExtras: scope.markerExtras,
  ),
);
