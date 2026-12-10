import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/page_try_draft.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/editable_page.dart';
import '../../support/l10n.dart';
import 'page_try_test_support.dart';

/// "Is there something of the user's to lose?" is answered from what is on
/// the page, never from how long the undo history is.

final MarkerColor _orange = MarkerColor(
  newCode: 'T2',
  newName: 'Orange',
  oldCode: 'T2',
  oldName: 'Orange',
  hex: 'f08a24',
  sets: const <String>[],
);
final MarkerColor _green = _orange.copyWith(
  newCode: 'G1',
  newName: 'Green',
  oldCode: 'G1',
  oldName: 'Green',
  hex: '238b45',
);

SampledImage _colouredPage() {
  final SampledImage page = syntheticPage();
  for (var y = 26; y < page.height - 26; y++) {
    for (var x = 26; x < page.width - 26; x++) {
      final int i = (y * page.width + x) * 4;
      if (page.rgba[i] != 250) continue;
      page.rgba.setAll(
        i,
        x < page.width ~/ 2 ? <int>[119, 27, 73] : <int>[24, 59, 97],
      );
    }
  }
  return page;
}

/// Runs [action] while the tester keeps frames moving: restoring a page
/// uploads textures, which a fake clock never finishes.
Future<void> _drive(WidgetTester tester, Future<void> Function() action) async {
  Object? failure;
  bool done = false;
  unawaited(
    action()
        .catchError((Object e) => failure = e)
        .whenComplete(() => done = true),
  );
  await settle(tester, () => done);
  if (failure != null) throw failure!;
}

Future<void> _run(WidgetTester tester, Future<void> Function() action) async {
  await tester.runAsync(action);
  await tester.pump();
}

/// The coloured page, on screen, kept with its own colours.
Future<PageTrySession> _kept(
  WidgetTester tester, {
  PageTryDraftStore? draftStore,
}) async {
  final PageTrySession session = fakeSession(
    page: _colouredPage(),
    draftStore: draftStore,
  );
  addTearDown(session.dispose);
  await pumpPageTry(tester, session);
  await settle(tester, () => session.collection != null);
  await _drive(tester, () => session.loadPhoto(Uint8List(4)));
  await settle(tester, () => session.stage == PageTryStage.crop);
  await _drive(tester, session.processCrop);
  await settle(tester, () => session.stage == PageTryStage.preview);
  await _drive(tester, session.startPainting);
  await settle(
    tester,
    () => session.stage == PageTryStage.paint && !session.loadingTiles,
  );
  await tester.pumpAndSettle();
  await tester.tap(key('page-try-prefill-keep'));
  await settle(tester, () => session.revision > 0);
  await tester.pumpAndSettle();
  expect(session.hasPaint, isTrue);
  return session;
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  testWidgets('after more edits than the history keeps, it still asks', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await openPaintStage(tester, session);
    // 201 edits (the history keeps 200): orange, green, orange...
    for (var i = 0; i < 201; i++) {
      session.selectColor(i.isEven ? _orange : _green);
      await tester.runAsync(
        () => session.tapAt(leftZonePixel.x, leftZonePixel.y),
      );
    }
    await tester.pump();
    var undone = 0;
    while (session.canUndo) {
      await tester.runAsync(session.undo);
      undone++;
    }
    expect(undone, 200);
    // The first edit is still on the page: undo has nothing left to take.
    expect(session.hasPaint, isTrue);
    expect(session.hasWorkToLose, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a new page with nothing painted asks nothing', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await openPaintStage(tester, session);
    expect(session.hasWorkToLose, isFalse);
    session.selectColor(_orange);
    await _run(tester, () => session.tapAt(leftZonePixel.x, leftZonePixel.y));
    expect(session.hasWorkToLose, isTrue);
    await _run(tester, session.undo);
    expect(session.hasWorkToLose, isFalse);
    await _run(tester, session.redo);
    expect(session.hasWorkToLose, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the discard check waits for the first queued stroke', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await openPaintStage(tester, session);
    session.selectColor(_orange);
    await tester.runAsync(() async {
      final stroke = session.tapAt(leftZonePixel.x, leftZonePixel.y);
      expect(session.hasPaint, isFalse);
      expect(await session.checkWorkToLose(), isTrue);
      await stroke;
    });
  });

  testWidgets('colours kept from the page: undone and redone, still nothing', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _kept(tester);
    expect(session.hasWorkToLose, isFalse);
    await _run(tester, session.undo);
    expect(session.hasPaint, isFalse);
    expect(session.hasWorkToLose, isFalse);
    await _run(tester, session.redo);
    expect(session.hasPaint, isTrue);
    expect(session.hasWorkToLose, isFalse);

    // Paint of the user over them is work; taken back, it is not.
    session.selectColor(_orange);
    await _run(tester, () => session.tapAt(leftZonePixel.x, leftZonePixel.y));
    expect(session.hasWorkToLose, isTrue);
    await _run(tester, session.undo);
    expect(session.hasWorkToLose, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a Diary page: clean as saved, changed when edited or erased', (
    WidgetTester tester,
  ) async {
    final PageTryDraft page = (await tester.runAsync(editablePageFixture))!;
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(tester, session);
    await _drive(tester, () => session.openDiaryPage('e1', 'rev.jpg', page));
    await settle(
      tester,
      () => session.stage == PageTryStage.paint && !session.loadingTiles,
    );
    expect(session.hasWorkToLose, isFalse);

    // Another marker on the saved zone, and back again.
    session.selectColor(_green);
    await _run(tester, () => session.tapAt(16, 16));
    expect(session.hasWorkToLose, isTrue);
    await _run(tester, session.undo);
    expect(session.hasWorkToLose, isFalse);

    // Erasing the paint of a saved page is a change, even to a blank page.
    session.setTool(PageTryTool.erase);
    await _run(tester, () => session.tapAt(16, 16));
    expect(session.hasPaint, isFalse);
    expect(session.hasWorkToLose, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the same marker in another colour is a change', (
    WidgetTester tester,
  ) async {
    // A saved page; then the own colour of its marker is changed and the same
    // zone painted again with it: same marker id, other pixels.
    final PageTryDraft page = (await tester.runAsync(editablePageFixture))!;
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(tester, session);
    await _drive(tester, () => session.openDiaryPage('e1', 'rev.jpg', page));
    await settle(
      tester,
      () => session.stage == PageTryStage.paint && !session.loadingTiles,
    );
    final String saved = page.markers.values.single;
    final MarkerColor recoloured = _orange.copyWith(hex: '1020ff');
    expect(recoloured.colorId, saved);
    expect(
      await tester.runAsync<bool>(() => session.checkWorkToLose()),
      isFalse,
    );

    session.selectColor(recoloured);
    await _run(tester, () => session.tapAt(16, 16));
    // The ids say nothing changed...
    expect(session.hasWorkToLose, isFalse);
    // ...the page does.
    expect(
      await tester.runAsync<bool>(() => session.checkWorkToLose()),
      isTrue,
    );
    // The same in a draft of it, read back from its bytes.
    final PageTryDraft draft = (await tester.runAsync<PageTryDraft?>(
      () => session.capturePage(),
    ))!;
    expect(draft.markers.values.single, saved);
    final PageTryDraft back = (await tester.runAsync<PageTryDraft>(
      () async => PageTryDraft.decode(await draft.encode()),
    ))!;
    expect(back.hasWorkToLose, isTrue);

    // Taken back, it is the saved page again.
    await _run(tester, session.undo);
    expect(
      await tester.runAsync<bool>(() => session.checkWorkToLose()),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the discard check includes a queued marker-only edit', (
    WidgetTester tester,
  ) async {
    final PageTryDraft page = (await tester.runAsync(editablePageFixture))!;
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await _drive(tester, () => session.openDiaryPage('e1', 'rev.jpg', page));
    session.selectColor(_green.copyWith(hex: 'ee8710'));
    await tester.runAsync(() async {
      final replacement = session.tapAt(16, 16);
      expect(session.hasWorkToLose, isFalse);
      expect(await session.checkWorkToLose(), isTrue);
      await replacement;
      final changed = (await session.capturePage())!;
      expect(changed.colors, page.colors);
      expect(changed.markers.values, [_green.colorId]);
    });
  });

  testWidgets('the starting point survives leaving and coming back', (
    WidgetTester tester,
  ) async {
    final Directory root = Directory.systemTemp.createTempSync('ink_lab_wtl');
    addTearDown(() => root.deleteSync(recursive: true));
    final PageTryDraftStore store = PageTryDraftStore(
      directory: () async => root,
    );
    final PageTrySession first = await _kept(tester, draftStore: store);
    expect(first.hasWorkToLose, isFalse);

    // The page leaves the screen and the session lets go of it...
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => first.suspended);
    expect(first.hasWorkToLose, isFalse);
    // ...and comes back from memory.
    await _drive(tester, first.resume);
    await settle(tester, () => !first.suspended && !first.loadingTiles);
    expect(first.hasWorkToLose, isFalse);

    // From the draft on disk after a restart.
    await _drive(tester, first.suspend);
    final PageTryDraft? draft = await tester.runAsync<PageTryDraft?>(
      () => store.read(),
    );
    expect(draft, isNotNull);
    expect(draft!.hasWorkToLose, isFalse);
    final PageTrySession second = fakeSession(draftStore: store);
    addTearDown(second.dispose);
    await _drive(tester, () => second.restoreDraft(draft));
    await settle(
      tester,
      () => second.stage == PageTryStage.paint && !second.loadingTiles,
    );
    expect(second.hasPaint, isTrue);
    expect(second.hasWorkToLose, isFalse);

    // Painted on top, the restored page has work in it.
    second.selectColor(_orange);
    await _run(tester, () => second.tapAt(leftZonePixel.x, leftZonePixel.y));
    expect(second.hasWorkToLose, isTrue);
  });
}
