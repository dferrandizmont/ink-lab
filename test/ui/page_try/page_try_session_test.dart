import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/color_vision.dart';
import 'package:ink_lab/core/line_art/line_art_engine.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/value_view.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/data/page_try_draft.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_colors.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_page.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_view.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

/// A marker that is not grey, to see the views change it.
final MarkerColor _orange = MarkerColor(
  newCode: 'T2',
  newName: 'Test orange',
  oldCode: 'T2',
  oldName: 'Test orange',
  hex: 'f08a24',
  sets: const <String>[],
);

Future<PageTrySession> _painted(WidgetTester tester) async {
  final PageTrySession session = fakeSession();
  await openPaintStage(tester, session);
  session.selectColor(_orange);
  await tester.runAsync(() => session.tapAt(leftZonePixel.x, leftZonePixel.y));
  await settle(tester, () => session.revision > 0);
  return session;
}

List<int> _rgb(String hex) {
  final RgbColor c = hexToRgb(hex);
  return <int>[c.r, c.g, c.b];
}

PageTrySession _prefilledSession({PageTryDraftStore? store}) {
  final page = syntheticPage();
  for (var y = 26; y < page.height - 26; y++) {
    for (var x = 26; x < page.width - 26; x++) {
      final i = (y * page.width + x) * 4;
      if (page.rgba[i] != 250) continue;
      page.rgba.setAll(i, x < page.width ~/ 2 ? [119, 27, 73] : [24, 59, 97]);
    }
  }
  return fakeSession(page: page, draftStore: store);
}

Future<void> _openPrefilledPage(PageTrySession session) async {
  await session.loadPhoto(Uint8List(4));
  await session.processCrop();
  await session.startPainting();
  expect(session.stage, PageTryStage.paint);
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  testWidgets('export captures a queued marker-only edit with its history', (
    tester,
  ) async {
    final session = await _painted(tester);
    addTearDown(session.dispose);
    final replacement = _orange.copyWith(newCode: 'T10');
    await tester.runAsync(() async {
      final before = (await session.exportPage(includeSnapshot: true))!;
      session.selectColor(replacement);
      final edit = session.tapAt(leftZonePixel.x, leftZonePixel.y);
      final pending = session.exportPage(includeSnapshot: true);
      await edit;
      final after = (await pending)!;
      expect(after.png, before.png);
      expect(
        after.draft!.snapshot.paintState['revision'],
        before.draft!.snapshot.paintState['revision'],
      );
      expect(after.draft!.markerIds, [replacement.colorId]);
      await session.undo();
      expect(
        (await session.exportPage(includeSnapshot: true))!.draft!.markerIds,
        [_orange.colorId],
      );
      await session.redo();
      expect(
        (await session.exportPage(includeSnapshot: true))!.draft!.markerIds,
        [replacement.colorId],
      );
      await session.restoreDraft(after.draft!);
      await session.undo();
      expect(session.usedMarkers.single.markerId, _orange.colorId);
    });
  });

  testWidgets('suspension skips queued exports and discards active results', (
    tester,
  ) async {
    final session = await _painted(tester);
    addTearDown(session.dispose);
    await tester.runAsync(() async {
      final started = Completer<void>();
      final active = session.exportPage(
        includeSnapshot: true,
        wanted: () {
          if (!started.isCompleted) started.complete();
          return true;
        },
      );
      await started.future;
      final queued = session.exportPage(
        includeSnapshot: false,
        wanted: () => throw StateError('A stale request should be skipped'),
      );
      await session.suspend();
      expect(await active, isNull);
      expect(await queued, isNull);
      await session.resume();
      expect(session.usedMarkers.single.markerId, _orange.colorId);
      expect(await session.exportPage(includeSnapshot: false), isNotNull);
    });
  });

  testWidgets('desktop session benchmark', (tester) async {
    final starts = LineArtEngine.debugStartCount;
    final session = fakeSession(page: syntheticPage(width: 1600, height: 1600));
    addTearDown(session.dispose);
    await openPaintStage(tester, session);
    await tester.runAsync(() async {
      session.selectColor(_orange);
      await session.tapAt(200, 600);
      final timer = Stopwatch()..start();
      for (final type in ColorVisionType.values) {
        await session.setView(PageTryView(vision: type));
      }
      timer.stop();
      final exportTimer = Stopwatch()..start();
      final result = (await session.exportPage(includeSnapshot: true))!;
      exportTimer.stop();
      final engineStarts = LineArtEngine.debugStartCount - starts;
      final snapshotBytes = result.draft!.snapshot.toBytes().length;
      // ignore: avoid_print
      print(
        'P09 session 1600×1600: $engineStarts engine start, '
        '${result.png.length} PNG bytes, $snapshotBytes snapshot bytes, '
        '${timer.elapsedMilliseconds} ms for four views and texture uploads, '
        '${exportTimer.elapsedMilliseconds} ms for Diary capture',
      );
      expect(engineStarts, 1);
    });
  }, skip: !const bool.fromEnvironment('PAGE_TRY_BENCHMARK'));

  testWidgets('marker usage and highlight follow paint and marker-only edits', (
    WidgetTester tester,
  ) async {
    final session = fakeSession();
    addTearDown(session.dispose);
    await openPaintStage(tester, session);
    final MarkerColor sameRgb = _orange.copyWith(newCode: 'T10');
    List<String> ids() =>
        session.usedMarkers.map((entry) => entry.markerId).toList();
    expect(session.usedMarkers, isEmpty);
    await tester.runAsync(() async {
      session.selectColor(sameRgb);
      await session.tapAt(260, 240);
      expect(ids(), [sameRgb.colorId]);
      expect(session.usedMarkers.single.areaShare, 1);
      await session.tapAt(100, 240);
      expect(session.usedMarkers.single.zoneCount, 2);
      session.selectColor(_orange);
      await session.tapAt(100, 240);
      expect(ids(), [_orange.colorId, sameRgb.colorId]);
      expect(session.usedMarkers.map((entry) => entry.areaShare), [0.5, 0.5]);
      await session.setHighlight(_orange.colorId);
    });
    expect(await tilePixel(tester, session, 100, 240), _rgb(_orange.hex));
    expect(await tilePixel(tester, session, 260, 240), [251, 226, 200]);
    await tester.runAsync(() async {
      await session.undo();
      expect(session.usedMarkers.single.zoneCount, 2);
      expect(session.highlightedMarkerId, isNull);
      await session.redo();
      expect(ids(), [_orange.colorId, sameRgb.colorId]);
      expect(session.highlightedMarkerId, isNull);
      await session.setHighlight(_orange.colorId);
      session.setTool(PageTryTool.erase);
      await session.tapAt(100, 240);
      expect(ids(), [sameRgb.colorId]);
      expect(session.highlightedMarkerId, isNull);
      await session.undo();
      expect(ids(), [_orange.colorId, sameRgb.colorId]);
      await session.redo();
      expect(ids(), [sameRgb.colorId]);
      await session.setHighlight(sameRgb.colorId);
      await session.setHighlight('custom:UNKNOWN');
      expect(session.highlightedMarkerId, isNull);
      await session.fillBackground();
      expect(ids(), [sameRgb.colorId, _orange.colorId]);
      expect(session.usedMarkers.first.areaShare, greaterThan(0.5));
    });
  });

  testWidgets(
    'highlight combines with views and stays out of exports and drafts',
    (WidgetTester tester) async {
      final session = await _painted(tester);
      addTearDown(session.dispose);
      final MarkerColor green = _orange.copyWith(newCode: 'T4', hex: '238b45');
      final PageTryDraft draft = (await tester.runAsync<PageTryDraft?>(
        () async {
          await session.setHighlight(_orange.colorId);
          session.selectColor(green);
          await session.tapAt(260, 240);
          return session.capturePage();
        },
      ))!;
      expect(await tilePixel(tester, session, 260, 240), [200, 226, 209]);
      for (final view in [
        const PageTryView(values: true),
        const PageTryView(vision: ColorVisionType.deuteranopia),
      ]) {
        await tester.runAsync(() => session.setView(view));
        expect(session.highlightedMarkerId, _orange.colorId);
        expect(
          await tilePixel(tester, session, 100, 240),
          _rgb(ColorVision.simulate(_orange.hex, view.simulation!)),
        );
        expect(
          await tilePixel(tester, session, 260, 240),
          _rgb(ColorVision.simulate('c8e2d1', view.simulation!)),
        );
        await tester.runAsync(() async {
          session.selectColor(_orange);
          await session.tapAt(260, 240);
        });
        expect(
          await tilePixel(tester, session, 260, 240),
          _rgb(ColorVision.simulate(_orange.hex, view.simulation!)),
        );
        await tester.runAsync(session.undo);
        expect(
          await tilePixel(tester, session, 260, 240),
          _rgb(ColorVision.simulate('c8e2d1', view.simulation!)),
        );
      }

      final exported = (await tester.runAsync(
        () => session.exportPage(includeSnapshot: false),
      ))!;
      expect(exported.draft, isNull);
      final png = exported.png;
      final output = image.decodePng(png)!;
      final pixel = output.getPixel(260, 240);
      expect([pixel.r, pixel.g, pixel.b], _rgb(green.hex));
      final ink = output.getPixel(338, 240);
      expect([ink.r, ink.g, ink.b], [0, 0, 0]);

      await tester.runAsync(() => session.restoreDraft(draft));
      expect(session.highlightedMarkerId, isNull);
      expect(session.usedMarkers.map((entry) => entry.markerId), [
        _orange.colorId,
        green.colorId,
      ]);
      expect(
        session.usedMarkers.every((entry) => entry.marker == null),
        isTrue,
      );
      expect(await tilePixel(tester, session, 260, 240), _rgb(green.hex));
    },
  );

  testWidgets(
    'superseded highlights release staged tiles during edits and lifecycle changes',
    (WidgetTester tester) async {
      Completer<void>? release;
      late Completer<void> started;
      final discarded = <ui.Image>[];
      final session = PageTrySession(
        decoder: (_) async => syntheticPage(),
        detectCorners: false,
        uploadTile: (rgba, width, height) async {
          final gate = release;
          if (gate != null) {
            release = null;
            started.complete();
            await gate.future;
          }
          final image = Completer<ui.Image>();
          ui.decodeImageFromPixels(
            rgba,
            width,
            height,
            ui.PixelFormat.rgba8888,
            image.complete,
          );
          final ui.Image uploaded = await image.future;
          if (gate != null) discarded.add(uploaded);
          return uploaded;
        },
      );
      bool disposed = false;
      addTearDown(() {
        if (!disposed) session.dispose();
      });
      Completer<void> pauseUpload() {
        started = Completer<void>();
        return release = Completer<void>();
      }

      await openPaintStage(tester, session);
      final MarkerColor green = _orange.copyWith(newCode: 'T4', hex: '238b45');
      await tester.runAsync(() async {
        session.selectColor(_orange);
        await session.tapAt(100, 240);
        session.selectColor(green);
        await session.tapAt(260, 240);
        final original = Map.of(session.tiles);
        final gate = pauseUpload();
        final first = session.setHighlight(_orange.colorId);
        await started.future;
        try {
          expect(session.tiles, original);
          final second = session.setHighlight(green.colorId);
          session.selectColor(_orange);
          final paint = session.tapAt(5, 5);
          gate.complete();
          await Future.wait([first, second, paint]);
        } finally {
          if (!gate.isCompleted) gate.complete();
        }
        expect(discarded.single.debugDisposed, isTrue);
        expect(session.highlightedMarkerId, green.colorId);
      });
      expect(await tilePixel(tester, session, 260, 240), _rgb(green.hex));
      expect(await tilePixel(tester, session, 5, 5), [251, 226, 200]);
      await tester.runAsync(() async {
        final gate = pauseUpload();
        final load = session.setHighlight(_orange.colorId);
        await started.future;
        final suspend = session.suspend();
        await Future<void>.delayed(Duration.zero);
        gate.complete();
        await Future.wait([load, suspend]);
        expect(session.highlightedMarkerId, isNull);
        expect(session.tiles, isEmpty);
        expect(discarded.last.debugDisposed, isTrue);
        await session.resume();
        expect(session.highlightedMarkerId, isNull);
        expect(session.usedMarkers.first.zoneCount, 2);
      });
      expect(await tilePixel(tester, session, 5, 5), _rgb(_orange.hex));
      await tester.runAsync(() async {
        final gate = pauseUpload();
        final load = session.setHighlight(green.colorId);
        await started.future;
        final live = session.tiles.values.toList();
        session.dispose();
        disposed = true;
        gate.complete();
        await load;
        expect(session.tiles, isEmpty);
        expect(
          [...live, ...discarded].every((image) => image.debugDisposed),
          isTrue,
        );
      });
    },
  );

  test(
    'keeps owned markers in one undo and persists through the Diary',
    () async {
      final session = _prefilledSession();
      addTearDown(session.dispose);
      final owned = _orange.copyWith(newCode: 'OWN', hex: '6C1B44');
      final sameRgb = owned.copyWith(newCode: 'SAME');
      final closer = owned.copyWith(newCode: 'CAT', hex: '771B49');
      final scope = AppScope.inMemory(
        child: const SizedBox(),
        markers: MarkerRepository(
          loadAsset: (path) async => path.endsWith('ohuhu_colors.json')
              ? jsonEncode([
                  for (final c in [owned, sameRgb, closer]) c.toJson(),
                ])
              : '[]',
        ),
        settingsState: AppSettingsState(
          settings: AppSettings(
            extraMarkerIds: {'ohuhu_oahu:OWN', 'ohuhu_oahu:SAME'},
          ),
        ),
      );
      await session.loadCollection(scope);
      session.setSource(PageTrySource.range);
      await _openPrefilledPage(session);
      expect(session.prefilledZoneCount, 2);
      expect(session.hasPrefilledZones, isTrue);
      expect(session.prefillDecisionPending, isTrue);
      await session.keepColors();
      final left = await session.markerAt(100, 240);
      final right = await session.markerAt(260, 240);
      expect(left?.markerId, owned.colorId);
      expect(right?.automaticallyMatched, isTrue);
      expect(session.prefillDecisionPending, isFalse);
      expect(session.usedMarkers.single.markerId, owned.colorId);
      expect(session.usedMarkers.single.zoneCount, 2);
      await session.undo();
      expect(session.hasPaint, isFalse);
      expect(session.usedMarkers, isEmpty);
      expect(session.canUndo, isFalse);
      expect(session.prefillDecisionPending, isFalse);
      await session.redo();
      await session.replaceMarkerAt(left!, sameRgb);
      final replacement = await session.markerAt(100, 240);
      expect(replacement?.markerId, sameRgb.colorId);
      expect(replacement?.automaticallyMatched, isFalse);
      await session.undo();
      expect(await session.markerAt(100, 240), left);
      final page = (await session.capturePage())!;
      final diary = scope.artworkDiary;
      final photo = await diary.photoStore.save(
        Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]),
      );
      await diary.save(
        ArtworkEntry(
          id: 'prefilled',
          title: 'Prefilled page',
          date: DateTime(2026, 12, 1),
          status: ArtworkStatus.inProgress,
          markerIds: page.markerIds,
          photos: [photo],
          paintedPhoto: photo,
          createdAtEpochMs: 1,
        ),
        editablePage: page,
      );
      final restored = (await diary.editablePage('prefilled'))!;
      expect(restored.prefillDecision, PageTryColorDecision.keepColors);
      expect(restored.markerIds, [owned.colorId]);
      await session.openDiaryPage('prefilled', photo, restored);
      expect(session.prefillDecisionPending, isFalse);
      expect((await session.markerAt(100, 240))?.automaticallyMatched, isTrue);
      await session.redo();
      expect((await session.markerAt(100, 240))?.markerId, sameRgb.colorId);
      expect((await session.markerAt(100, 240))?.automaticallyMatched, isFalse);
    },
  );

  for (final changeId in [true, false]) {
    test('marker replacement is stale after a change of '
        '${changeId ? 'marker ID' : 'automatic assignment'}', () async {
      final session = _prefilledSession();
      addTearDown(session.dispose);
      session.loadPalette(PageTryPalette(name: 'Test', colors: [_orange]));
      await session.loadCollection(
        AppScope.inMemory(
          child: const SizedBox(),
          markers: MarkerRepository(loadAsset: (_) => '[]'),
        ),
      );
      await _openPrefilledPage(session);
      expect(await session.keepColors(), PageTryColorResult.applied);
      if (changeId) {
        session.selectColor(_orange);
        await session.tapAt(100, 240);
      }
      final inspected = (await session.markerAt(100, 240))!;
      expect(inspected.markerId, _orange.colorId);
      expect(inspected.automaticallyMatched, !changeId);

      final later = changeId ? _orange.copyWith(newCode: 'LATER') : _orange;
      session.selectColor(later);
      final edit = session.tapAt(100, 240);
      final replacement = session.replaceMarkerAt(
        inspected,
        _orange.copyWith(newCode: 'REPLACEMENT'),
      );
      await edit;
      expect(await replacement, PageTryColorResult.stale);
      expect(session.notice, PageTryNotice.markerReplacementStale);
      final current = (await session.markerAt(100, 240))!;
      expect(current.markerId, later.colorId);
      expect(current.automaticallyMatched, isFalse);
    });
  }

  test(
    'keeping colors waits for an in-flight collection before using a palette',
    () async {
      final session = _prefilledSession();
      addTearDown(session.dispose);
      final owned = _orange.copyWith(newCode: 'OWN', hex: '6C1B44');
      final catalogue = Completer<String>();
      final scope = AppScope.inMemory(
        child: const SizedBox(),
        markers: MarkerRepository(
          loadAsset: (path) =>
              path.endsWith('ohuhu_colors.json') ? catalogue.future : '[]',
        ),
        settingsState: AppSettingsState(
          settings: AppSettings(extraMarkerIds: {'ohuhu_oahu:OWN'}),
        ),
      );
      session.loadPalette(PageTryPalette(name: 'Test', colors: [_orange]));
      await _openPrefilledPage(session);
      final loading = session.loadCollection(scope);
      var completed = false;
      final keeping = session.keepColors().then((result) {
        completed = true;
        return result;
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(completed, isFalse);
      expect(session.prefillDecisionPending, isTrue);
      expect(session.hasPaint, isFalse);
      catalogue.complete(jsonEncode([owned.toJson()]));
      await loading;
      expect(await keeping, PageTryColorResult.applied);
      expect((await session.markerAt(100, 240))?.markerId, owned.colorId);
    },
  );

  test(
    'without owned markers uses the active palette and saves blank',
    () async {
      final directory = Directory.systemTemp.createTempSync('page-try-prefill');
      addTearDown(() => directory.deleteSync(recursive: true));
      final store = PageTryDraftStore(directory: () async => directory);
      final session = _prefilledSession(store: store);
      addTearDown(session.dispose);
      session.loadPalette(PageTryPalette(name: 'Test', colors: [_orange]));
      await session.loadCollection(
        AppScope.inMemory(
          child: const SizedBox(),
          markers: MarkerRepository(loadAsset: (_) => '[]'),
        ),
      );
      await _openPrefilledPage(session);
      expect(await session.keepColors(), PageTryColorResult.applied);
      final matched = await session.markerAt(100, 240);
      expect(matched?.marker, _orange);
      expect(matched?.automaticallyMatched, isTrue);
      await session.discard();
      await _openPrefilledPage(session);
      await session.suspend();
      final pending = (await store.read())!;
      expect(pending.prefillDecision, PageTryColorDecision.pending);
      await session.restoreDraft(pending);
      expect(session.prefillDecisionPending, isTrue);
      await session.startBlank();
      expect(session.canUndo, isFalse);
      expect(session.hasPaint, isFalse);
      await session.suspend();
      final blank = (await store.read())!;
      expect(blank.prefillDecision, PageTryColorDecision.startBlank);
      await session.restoreDraft(blank);
      expect(session.prefillDecisionPending, isFalse);
      expect(await session.markerAt(100, 240), isNull);
    },
  );

  testWidgets('leaving frees the photo and the textures and keeps the page', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _painted(tester);
    expect(session.tiles, isNotEmpty);
    await tester.runAsync(session.suspend);
    expect(session.suspended, isTrue);
    expect(session.tiles, isEmpty);
    expect(session.photo, isNull);
    expect(session.previewImage, isNull);
    // What rebuilds the page is the snapshot of the engine, ready for the
    // draft of phase 2b.
    expect(await tester.runAsync(session.captureSnapshot), isNotNull);

    await tester.runAsync(session.resume);
    await settle(tester, () => !session.suspended && !session.loadingTiles);
    expect(session.stage, PageTryStage.paint);
    expect(session.tiles, isNotEmpty);
    expect(await tilePixel(tester, session, 100, 240), _rgb(_orange.hex));
    // The history came back with the page.
    expect(session.canUndo, isTrue);
    final int revision = session.revision;
    await tester.runAsync(session.undo);
    await settle(tester, () => session.revision > revision);
    expect(await tilePixel(tester, session, 100, 240), <int>[255, 255, 255]);
  });

  testWidgets('the page opens again with its paint after leaving it', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    await pumpPageTry(tester, session);
    await settle(tester, () => session.collection != null);
    await openPaintStage(tester, session);
    await tester.pumpAndSettle();
    session.selectColor(_orange);
    await tester.runAsync(
      () => session.tapAt(leftZonePixel.x, leftZonePixel.y),
    );
    await settle(tester, () => session.revision > 0);

    // The page is closed: the session lets go of the textures.
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => session.suspended);
    expect(session.tiles, isEmpty);

    // And opened again from where the user left it.
    await pumpPageTry(tester, session);
    await settle(tester, () => !session.suspended && !session.loadingTiles);
    expect(key('page-try-canvas'), findsOneWidget);
    expect(session.stage, PageTryStage.paint);
    expect(await tilePixel(tester, session, 100, 240), _rgb(_orange.hex));
  });

  testWidgets(
    'a photo that is not a page yet is dropped on leaving, and said',
    (WidgetTester tester) async {
      final PageTrySession session = fakeSession();
      await pumpPageTry(tester, session);
      await tester.tap(key('page-try-camera'));
      await settle(tester, () => session.stage == PageTryStage.crop);
      expect(session.photo, isNotNull);

      await tester.pumpWidget(const SizedBox());
      await settle(tester, () => session.stage == PageTryStage.capture);
      expect(session.photo, isNull);

      await pumpPageTry(tester, session);
      expect(find.text(l10n.pageTryPhotoDiscarded), findsOneWidget);
    },
  );

  testWidgets('the camera sending the app to the background keeps the pick', (
    WidgetTester tester,
  ) async {
    final Completer<PhotoPickResult> answer = Completer<PhotoPickResult>();
    final PageTrySession session = PageTrySession(
      picker: _SlowPicker(answer.future),
      decoder: (Uint8List _) async => syntheticPage(),
    );
    addTearDown(session.dispose);
    final Future<void> picking = session.pick(PhotoSource.camera);
    // The app is paused while the camera is open.
    await session.suspend();
    expect(session.busy, isTrue);
    answer.complete(PhotoPicked(Uint8List(3)));
    bool finished = false;
    unawaited(picking.then((_) => finished = true));
    await settle(tester, () => finished);
    expect(session.stage, PageTryStage.crop);
    expect(session.photo, isNotNull);
  });

  testWidgets('closing the route ignores a pending picker result', (
    WidgetTester tester,
  ) async {
    final answer = Completer<PhotoPickResult>();
    bool decoded = false;
    final session = PageTrySession(
      picker: _SlowPicker(answer.future),
      decoder: (_) async {
        decoded = true;
        return syntheticPage();
      },
    );
    addTearDown(session.dispose);
    await pumpPageTry(tester, session);
    await settle(tester, () => session.collection != null);
    final Future<void> pick = session.pick(PhotoSource.gallery);
    await session.suspend(); // The picker itself can background the app.
    expect(session.busy, isTrue);

    await tester.pumpWidget(const SizedBox());
    await session.resume(); // Wait for the route's disposal to finish.
    expect(session.busy, isFalse);
    answer.complete(PhotoPicked(Uint8List(3)));
    await pick;
    expect(decoded, isFalse);
    expect(session.photo, isNull);
    expect(session.stage, PageTryStage.capture);
  });

  testWidgets(
    'undo waits for a delayed view upload and updates canvas and draft',
    (WidgetTester tester) async {
      late Completer<void> started;
      late Completer<void> release;
      late LineArtEngine engine;
      bool delayUpload = false;
      final session = PageTrySession(
        decoder: (_) async => syntheticPage(),
        startEngine: () async => engine = await LineArtEngine.start(),
        uploadTile: (rgba, width, height) async {
          if (delayUpload) {
            delayUpload = false;
            started.complete();
            await release.future;
          }
          final image = Completer<ui.Image>();
          ui.decodeImageFromPixels(
            rgba,
            width,
            height,
            ui.PixelFormat.rgba8888,
            image.complete,
          );
          return image.future;
        },
      );
      addTearDown(session.dispose);
      await openPaintStage(tester, session);
      session.selectColor(_orange);
      await tester.runAsync(() async {
        await session.tapAt(100, 240);
        final int revision = session.revision;
        started = Completer<void>();
        release = Completer<void>();
        delayUpload = true;
        final Future<void> load = session.setView(
          const PageTryView(values: true),
        );
        await started.future;
        final Future<void> undo = session.undo();
        try {
          // An isolate barrier proves the undo did not overtake this batch.
          expect((await engine.snapshot()).paintState['revision'], revision);
        } finally {
          release.complete();
          await Future.wait([load, undo]);
        }
      });
      expect(await tilePixel(tester, session, 100, 240), [255, 255, 255]);
      final saved = (await tester.runAsync(session.capturePage))!;
      expect(saved.snapshot.paintState['colors'], isEmpty);
      expect(saved.markerIds, isEmpty);
      await tester.runAsync(session.redo);
      expect(
        await tilePixel(tester, session, 100, 240),
        _rgb(ValueView.greyHex(_orange.hex)),
      );
      await tester.runAsync(session.suspend);
    },
  );

  testWidgets(
    'repeating a tap after both tile uploads fail refreshes the draft pixels',
    (WidgetTester tester) async {
      int failuresLeft = 0;
      Uint8List? rejectedTile;
      final session = PageTrySession(
        decoder: (_) async => syntheticPage(),
        uploadTile: (rgba, width, height) async {
          if (failuresLeft > 0 && identical(rejectedTile ??= rgba, rgba)) {
            failuresLeft--;
            throw StateError('simulated codec failure');
          }
          final image = Completer<ui.Image>();
          ui.decodeImageFromPixels(
            rgba,
            width,
            height,
            ui.PixelFormat.rgba8888,
            image.complete,
          );
          return image.future;
        },
      );
      addTearDown(session.dispose);
      await openPaintStage(tester, session);
      final (:x, :y) = leftZonePixel;
      session.selectColor(_orange);
      failuresLeft = 2;
      await tester.runAsync(() => session.tapAt(x, y));
      expect(failuresLeft, 0);
      expect(session.notice, PageTryNotice.paintFailed);
      expect(await tilePixel(tester, session, x, y), [255, 255, 255]);
      final PageTryDraft before = (await tester.runAsync<PageTryDraft?>(
        session.capturePage,
      ))!;
      expect(before.markerIds, [_orange.colorId]);
      expect(before.undoMarkers, hasLength(1));
      final int painted =
          (before.snapshot.paintState['colors']! as Map<String, int>)
              .values
              .single;
      expect(painted, pageTryColorInt(_orange));

      await tester.runAsync(() => session.tapAt(x, y));

      expect(session.notice, isNull);
      expect(await tilePixel(tester, session, x, y), [
        painted >> 16 & 255,
        painted >> 8 & 255,
        painted & 255,
      ]);
      expect(session.revision, before.snapshot.paintState['revision']);
      final PageTryDraft after = (await tester.runAsync<PageTryDraft?>(
        session.capturePage,
      ))!;
      expect(after.snapshot.paintState, before.snapshot.paintState);
      expect(after.undoMarkers, before.undoMarkers);
      await tester.runAsync(session.suspend);
    },
  );

  testWidgets(
    'a failed tile upload recovers and the next edit reaches the draft',
    (WidgetTester tester) async {
      final support = Directory.systemTemp.createTempSync('failed-tile');
      addTearDown(() => support.deleteSync(recursive: true));
      final store = PageTryDraftStore(directory: () async => support);
      bool failNext = false;
      final session = PageTrySession(
        decoder: (_) async => syntheticPage(),
        draftStore: store,
        uploadTile: (rgba, width, height) async {
          if (failNext) {
            failNext = false;
            throw StateError('simulated codec failure');
          }
          final image = Completer<ui.Image>();
          ui.decodeImageFromPixels(
            rgba,
            width,
            height,
            ui.PixelFormat.rgba8888,
            image.complete,
          );
          return image.future;
        },
      );
      addTearDown(session.dispose);
      await openPaintStage(tester, session);
      final MarkerColor green = _orange.copyWith(newCode: 'T4', hex: '238b45');
      await tester.runAsync(() async {
        failNext = true;
        session.selectColor(_orange);
        await session.tapAt(100, 240);
      });
      expect(failNext, isFalse);
      expect(session.notice, isNull);
      final List<int> left = await tilePixel(tester, session, 100, 240);
      expect(left, _rgb(_orange.hex));
      session.selectColor(green);
      await tester.runAsync(() => session.tapAt(260, 240));
      final List<int> right = await tilePixel(tester, session, 260, 240);
      expect(right, _rgb(green.hex));
      await tester.runAsync(session.suspend);
      final PageTryDraft draft = (await tester.runAsync<PageTryDraft?>(
        store.read,
      ))!;
      expect(
        draft.markerIds,
        unorderedEquals([_orange.colorId, green.colorId]),
      );
      expect(draft.snapshot.paintState['revision'], session.revision);

      final restored = fakeSession();
      addTearDown(restored.dispose);
      await tester.runAsync(() => restored.restoreDraft(draft));
      expect(await tilePixel(tester, restored, 100, 240), left);
      expect(await tilePixel(tester, restored, 260, 240), right);
      await tester.runAsync(restored.suspend);
    },
  );

  testWidgets('the views are explicit, change the pixels, and never stay', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    await pumpPageTry(tester, session);
    await settle(tester, () => session.collection != null);
    await openPaintStage(tester, session);
    session.selectColor(_orange);
    await tester.runAsync(
      () => session.tapAt(leftZonePixel.x, leftZonePixel.y),
    );
    await settle(tester, () => session.revision > 0);
    await tester.pumpAndSettle();
    expect(session.view.active, isFalse);
    expect(key('page-try-view-badge'), findsNothing);

    await tester.tap(key('page-try-view-open'));
    await tester.pumpAndSettle();
    // Both switches are labelled, and off.
    expect(find.text(l10n.pageTryViewValues), findsOneWidget);
    expect(find.text(l10n.pageTryViewVision), findsOneWidget);
    expect(find.text(l10n.pageTryBrightness), findsOneWidget);

    await tester.tap(key('page-try-view-values'));
    await settle(tester, () => session.view.values && !session.loadingTiles);
    await tester.pumpAndSettle();
    final List<int> grey = _rgb(ValueView.greyHex(_orange.hex));
    expect(await tilePixel(tester, session, 100, 240), grey);
    expect(grey[0], grey[1]);
    expect(key('page-try-view-badge'), findsOneWidget);

    // Colour blindness replaces the greys.
    await tester.tap(key('page-try-view-vision'));
    await settle(
      tester,
      () => session.view.vision != null && !session.loadingTiles,
    );
    await tester.pumpAndSettle();
    expect(session.view.values, isFalse);
    final List<int> seen = _rgb(
      ColorVision.simulate(_orange.hex, session.view.vision!),
    );
    expect(await tilePixel(tester, session, 100, 240), seen);

    // Turned off, the markers' own colour is back.
    await tester.tap(key('page-try-view-vision'));
    await settle(tester, () => !session.view.active && !session.loadingTiles);
    expect(await tilePixel(tester, session, 100, 240), _rgb(_orange.hex));

    // Left on, it is off again when the page is left.
    await tester.tap(key('page-try-view-values'));
    await settle(tester, () => session.view.values && !session.loadingTiles);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => session.suspended);
    expect(session.view, PageTryView.normal);
    await pumpPageTry(tester, session);
    await settle(tester, () => !session.suspended && !session.loadingTiles);
    expect(session.view.active, isFalse);
    expect(await tilePixel(tester, session, 100, 240), _rgb(_orange.hex));
  });

  testWidgets('another photo asks first when something is painted', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    await pumpPageTry(tester, session);
    await settle(tester, () => session.collection != null);
    await openPaintStage(tester, session);
    session.selectColor(_orange);
    await tester.runAsync(
      () => session.tapAt(leftZonePixel.x, leftZonePixel.y),
    );
    await settle(tester, () => session.revision > 0);
    await tester.pumpAndSettle();

    await tester.tap(key('page-try-overflow'));
    await tester.pumpAndSettle();
    await tester.tap(key('page-try-new'));
    await settle(
      tester,
      () => find.text(l10n.pageTryNewTitle).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageTryNewTitle), findsOneWidget);
    await tester.runAsync(() => session.tapAt(260, 240));
    expect(await tilePixel(tester, session, 260, 240), [255, 255, 255]);
    await tester.tap(find.text(l10n.settingsCancel));
    await tester.pumpAndSettle();
    expect(session.stage, PageTryStage.paint);

    await tester.tap(key('page-try-overflow'));
    await tester.pumpAndSettle();
    await tester.tap(key('page-try-new'));
    await settle(
      tester,
      () => find.text(l10n.pageTryNewTitle).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.pageTryNewConfirm));
    await settle(tester, () => session.stage == PageTryStage.capture);
    await tester.pumpAndSettle();
    expect(key('page-try-camera'), findsOneWidget);
    expect(session.tiles, isEmpty);
    // The markers stay for the next page.
    expect(session.recents, isNotEmpty);
  });

  testWidgets('another photo does not prompt on a fresh page', (tester) async {
    final session = fakeSession();
    await pumpPageTry(tester, session);
    await settle(tester, () => session.collection != null);
    await openPaintStage(tester, session);
    expect(session.hasUnsavedPage, isFalse);
    await tester.pumpAndSettle();
    await tester.tap(key('page-try-overflow'));
    await tester.pumpAndSettle();
    await tester.tap(key('page-try-new'));
    await settle(tester, () => session.stage == PageTryStage.capture);
    expect(find.text(l10n.pageTryNewTitle), findsNothing);
  });

  testWidgets('another photo skips confirmation for a saved painted page', (
    tester,
  ) async {
    final PageTrySession session = fakeSession();
    await pumpPageTry(tester, session);
    await settle(tester, () => session.collection != null);
    await openPaintStage(tester, session);
    session.selectColor(_orange);
    await tester.runAsync(
      () => session.tapAt(leftZonePixel.x, leftZonePixel.y),
    );
    await settle(tester, () => session.hasPaint);
    await tester.runAsync(() => session.markDiarySaved('diary-entry', 'rev-1'));
    expect(session.hasUnsavedPage, isFalse);
    await tester.pumpAndSettle();

    await tester.tap(key('page-try-overflow'));
    await tester.pumpAndSettle();
    await tester.tap(key('page-try-new'));
    await settle(tester, () => session.stage == PageTryStage.capture);
    expect(find.text(l10n.pageTryNewTitle), findsNothing);
  });

  testWidgets('Back cancels another photo while the clean check is pending', (
    tester,
  ) async {
    final uploadStarted = Completer<void>();
    final releaseUpload = Completer<void>();
    bool delayUpload = false;
    final session = PageTrySession(
      decoder: (_) async => syntheticPage(),
      detectCorners: false,
      uploadTile: (rgba, width, height) async {
        if (delayUpload) {
          if (!uploadStarted.isCompleted) uploadStarted.complete();
          await releaseUpload.future;
        }
        final image = Completer<ui.Image>();
        ui.decodeImageFromPixels(
          rgba,
          width,
          height,
          ui.PixelFormat.rgba8888,
          image.complete,
        );
        return image.future;
      },
    );
    addTearDown(session.dispose);
    await openPaintStage(tester, session);
    session.selectColor(_orange);
    await tester.runAsync(() async {
      await session.tapAt(100, 240);
      await session.markDiarySaved('diary-entry', 'rev-1');
    });
    await pumpPageTry(
      tester,
      session,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () =>
              AppScope.push(context, PageTryPage(session: session)),
          child: const Text('Open painting'),
        ),
      ),
    );
    await tester.tap(find.text('Open painting'));
    await tester.pumpAndSettle();
    final paintContext = tester.element(find.byType(PageTryPage));
    delayUpload = true;
    unawaited(session.setView(const PageTryView(values: true)));
    await settle(tester, () => uploadStarted.isCompleted);
    await tester.tap(key('page-try-overflow'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(key('page-try-new'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(session.hasPage, isTrue);

    Navigator.of(paintContext).pop();
    releaseUpload.complete();
    bool captured = false;
    unawaited(session.capturePage().then((_) => captured = true));
    await settle(tester, () => captured);
    expect(paintContext.mounted, isTrue);
    expect(ModalRoute.of(paintContext)?.isCurrent, isFalse);
    expect(session.entryId, 'diary-entry');
    expect(find.text(l10n.pageTryNewTitle), findsNothing);

    await tester.pumpAndSettle();
    await settle(tester, () => session.suspended);
    expect(session.hasPaint, isTrue);
  });

  testWidgets('another photo confirms edits made after saving', (tester) async {
    final PageTrySession session = fakeSession();
    await pumpPageTry(tester, session);
    await settle(tester, () => session.collection != null);
    await openPaintStage(tester, session);
    await tester.pumpAndSettle();
    session.selectColor(_orange);
    await tester.runAsync(
      () => session.tapAt(leftZonePixel.x, leftZonePixel.y),
    );
    await settle(tester, () => session.hasPaint);
    await tester.runAsync(() => session.markDiarySaved('diary-entry', 'rev-1'));
    await tester.pumpAndSettle();
    session.selectColor(_orange.copyWith(newCode: 'T3', hex: '3355aa'));
    await tester.runAsync(() => session.tapAt(260, 240));
    await settle(tester, () => session.hasUnsavedPage);

    await tester.tap(key('page-try-overflow'));
    await tester.pumpAndSettle();
    await tester.tap(key('page-try-new'));
    await settle(
      tester,
      () => find.text(l10n.pageTryNewTitle).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageTryNewTitle), findsOneWidget);
    await tester.tap(find.text(l10n.settingsCancel));
    await tester.pumpAndSettle();
    expect(session.entryId, 'diary-entry');
    expect(session.hasUnsavedPage, isTrue);
  });

  testWidgets('a palette loaded into an open page keeps its photo and paint', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _painted(tester);
    final int revision = session.revision;
    final List<MarkerColor> colors = <MarkerColor>[_orange];
    session.loadPalette(PageTryPalette(name: 'x', colors: colors));
    expect(session.stage, PageTryStage.paint);
    expect(session.revision, revision);
    expect(session.selected, _orange);
    expect(session.source, PageTrySource.palette);
    expect(session.tiles, isNotEmpty);
  });

  testWidgets('a draft taken from a page opens it again in a new session', (
    WidgetTester tester,
  ) async {
    final PageTrySession first = await _painted(tester);
    final PageTrySession second = fakeSession();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    try {
      final snapshot = (await tester.runAsync(first.captureSnapshot))!;
      await tester.runAsync(() => second.restoreFrom(snapshot));
      await settle(
        tester,
        () => second.stage == PageTryStage.paint && !second.loadingTiles,
      );
      expect(await tilePixel(tester, second, 100, 240), _rgb(_orange.hex));
      expect(second.canUndo, isTrue);
    } finally {
      await tester.runAsync(() async {
        await Future.wait([first.suspend(), second.suspend()]);
      });
    }
  });
}

final class _SlowPicker implements ImagePickerService {
  _SlowPicker(this.answer);

  final Future<PhotoPickResult> answer;

  @override
  Future<PhotoPickResult> pick(PhotoSource source) => answer;
}
