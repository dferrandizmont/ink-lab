import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/page_try_draft.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_page.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

/// The draft of the painted page cannot be written: the page says so, keeps
/// trying, and does not let the work go without asking.

MarkerColor _marker(String code, String hex) => MarkerColor(
  newCode: code,
  newName: code,
  oldCode: code,
  oldName: code,
  hex: hex,
  sets: const <String>[],
);

final MarkerColor _orange = _marker('T2', 'f08a24');
final MarkerColor _green = _marker('G1', '238b45');

/// Runs [action] under the clock of the test, so its timers are fake ones.
Future<T> _drive<T>(WidgetTester tester, Future<T> Function() action) async {
  late T result;
  bool done = false;
  unawaited(
    action().then((T value) => result = value).whenComplete(() => done = true),
  );
  await settle(tester, () => done);
  return result;
}

Widget _launcher(PageTrySession session) => Scaffold(
  body: Builder(
    builder: (BuildContext context) => TextButton(
      key: const ValueKey<String>('open-page-try'),
      onPressed: () =>
          PageTryPage.open(context, session: session, askToResume: false),
      child: const Text('Open'),
    ),
  ),
);

void main() {
  setUpAll(loadAppFonts);

  late Directory root;
  late File file;
  late bool failing;
  late int attempts;
  late PageTryDraftStore reader;
  late PageTrySession session;

  setUp(() {
    root = Directory.systemTemp.createTempSync('ink_lab_draft_failure');
    file = File(
      '${root.path}/${PageTryDraftStore.folderName}/'
      '${PageTryDraftStore.fileName}',
    );
    failing = false;
    attempts = 0;
    reader = PageTryDraftStore(directory: () async => root);
    session = fakeSession(
      draftStore: PageTryDraftStore(
        directory: () async {
          attempts++;
          if (failing) throw const FileSystemException('No space left');
          return root;
        },
      ),
    );
    PageTrySession.shared = session;
  });
  tearDown(() {
    PageTrySession.shared = null;
    session.dispose();
    root.deleteSync(recursive: true);
  });

  final Finder notice = key('page-try-notice');

  Future<void> paint(WidgetTester tester, MarkerColor marker) =>
      _drive(tester, () async {
        session.selectColor(marker);
        await session.tapAt(100, 240);
      });

  /// Opens the page with a first stroke, in the store already.
  Future<void> openPainted(WidgetTester tester) async {
    await tester.tap(key('open-page-try'));
    await tester.pumpAndSettle();
    await settle(tester, () => session.collection != null);
    await _drive(tester, () async {
      await session.loadPhoto(Uint8List(4));
      await session.processCrop();
      await session.startPainting();
    });
    await paint(tester, _orange);
    await tester.pump(const Duration(milliseconds: 1500));
    await settle(tester, () => file.existsSync() && session.hasStoredDraft);
    await tester.pumpAndSettle();
    attempts = 0;
  }

  /// Lets [wait] pass and expects exactly one more attempt at the end of it.
  Future<void> expectAttemptAfter(WidgetTester tester, Duration wait) async {
    final int before = attempts;
    await tester.pump(wait - const Duration(milliseconds: 100));
    await settle(tester, () => true);
    expect(attempts, before, reason: 'tried before $wait');
    await tester.pump(const Duration(milliseconds: 100));
    await settle(tester, () => attempts > before);
    // The failure is told a moment after the attempt.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    expect(attempts, before + 1);
  }

  Future<List<String>> stored(WidgetTester tester) async =>
      (await _drive(tester, reader.read))!.markerIds;

  void lifecycle(WidgetTester tester, List<AppLifecycleState> states) =>
      states.forEach(tester.binding.handleAppLifecycleStateChanged);

  testWidgets('a draft that fails twice is said, retried and then saved', (
    WidgetTester tester,
  ) async {
    await pumpPageTry(tester, session, home: _launcher(session));
    await openPainted(tester);
    final Uint8List previous = file.readAsBytesSync();
    final Rect canvas = tester.getRect(key('page-try-canvas'));
    final Rect tools = tester.getRect(key('page-try-tool'));

    failing = true;
    await paint(tester, _green);
    await expectAttemptAfter(tester, const Duration(milliseconds: 1500));
    expect(session.draftState, PageTryDraftState.failed);
    expect(notice, findsNothing, reason: 'the quick retry may fix it');
    await expectAttemptAfter(tester, const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageTryDraftSaveFailed), findsOneWidget);
    expect(tester.getRect(key('page-try-canvas')), canvas);
    expect(tester.getRect(key('page-try-tool')), tools);
    final SemanticsHandle semantics = tester.ensureSemantics();
    await tester.pump();
    expect(
      tester.getSemantics(notice),
      isSemantics(label: l10n.pageTryDraftSaveFailed, isLiveRegion: true),
    );
    semantics.dispose();

    await expectAttemptAfter(tester, const Duration(seconds: 15));
    await expectAttemptAfter(tester, const Duration(seconds: 30));
    await expectAttemptAfter(tester, const Duration(seconds: 60));
    expect(notice, findsOneWidget);
    expect(file.readAsBytesSync(), previous);

    // It works again, with no other stroke.
    failing = false;
    await expectAttemptAfter(tester, const Duration(seconds: 60));
    await settle(tester, () => notice.evaluate().isEmpty);
    expect(await stored(tester), <String>[_green.colorId]);
    expect(tester.getRect(key('page-try-canvas')), canvas);
    await tester.pump(const Duration(minutes: 5));
    await settle(tester, () => true);
    expect(attempts, 6, reason: 'nothing left to retry');

    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => session.suspended);
  });

  testWidgets('a session closed while it replaces the page leaves no timer', (
    WidgetTester tester,
  ) async {
    Future<void> wait() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }

    Completer<void>? gate;
    final PageTrySession closing = fakeSession(
      draftStore: PageTryDraftStore(
        directory: () async {
          await gate?.future;
          return root;
        },
      ),
    );
    await _drive(tester, () async {
      await closing.loadPhoto(Uint8List(4));
      await closing.processCrop();
      await closing.startPainting();
      closing.selectColor(_orange);
      await closing.tapAt(100, 240);
    });
    await tester.pump(const Duration(milliseconds: 1500));
    await settle(tester, () => closing.hasStoredDraft);

    final Completer<void> clearing = gate = Completer<void>();
    final Future<void> loading = closing.loadPhoto(Uint8List(4));
    await wait();
    closing.dispose();
    clearing.complete();
    await _drive(tester, () => loading);
    await wait();
    // The binding fails the test when a timer is still pending.
  });

  testWidgets('a single failure fixed by the first retry is not said', (
    WidgetTester tester,
  ) async {
    await pumpPageTry(tester, session, home: _launcher(session));
    await openPainted(tester);
    failing = true;
    await paint(tester, _green);
    await expectAttemptAfter(tester, const Duration(milliseconds: 1500));
    failing = false;
    await expectAttemptAfter(tester, const Duration(seconds: 5));
    await settle(tester, () => session.draftState == PageTryDraftState.saved);
    expect(notice, findsNothing);
    expect(await stored(tester), <String>[_green.colorId]);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => session.suspended);
  });

  testWidgets('a failure in the background is said and retried on return', (
    WidgetTester tester,
  ) async {
    await pumpPageTry(tester, session, home: _launcher(session));
    await openPainted(tester);
    addTearDown(
      () => lifecycle(tester, <AppLifecycleState>[AppLifecycleState.resumed]),
    );
    failing = true;
    await paint(tester, _green);
    lifecycle(tester, <AppLifecycleState>[
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
    ]);
    await settle(tester, () => session.suspended && attempts == 1);
    // No timer wakes the app up while it is away.
    await tester.pump(const Duration(minutes: 2));
    await settle(tester, () => true);
    expect(attempts, 1);

    lifecycle(tester, <AppLifecycleState>[
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    await settle(tester, () => !session.suspended && attempts == 2);
    await settle(tester, () => notice.evaluate().isNotEmpty);
    expect(find.text(l10n.pageTryDraftSaveFailed), findsOneWidget);

    failing = false;
    lifecycle(tester, <AppLifecycleState>[
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    await settle(tester, () => notice.evaluate().isEmpty);
    expect(await stored(tester), <String>[_green.colorId]);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => session.suspended);
  });

  testWidgets('leaving with work only in memory asks, and the work stays', (
    WidgetTester tester,
  ) async {
    await pumpPageTry(tester, session, home: _launcher(session));
    await openPainted(tester);
    failing = true;
    await paint(tester, _green);
    final Finder question = find.text(l10n.pageTryLeaveTitle);

    await tester.pageBack();
    await settle(tester, () => question.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(attempts, 1, reason: 'one try before asking');
    expect(find.text(l10n.pageTryLeaveBody), findsOneWidget);
    await tester.tap(find.text(l10n.pageTryResumeDraft));
    await tester.pumpAndSettle();
    expect(find.byKey(PageTryPage.pageKey), findsOneWidget);
    expect(find.text(l10n.pageTryDraftSaveFailed), findsOneWidget);

    await tester.binding.handlePopRoute();
    await settle(tester, () => question.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.pageTryLeaveConfirm));
    await tester.pumpAndSettle();
    expect(find.byKey(PageTryPage.pageKey), findsNothing);
    await settle(tester, () => session.suspended);
    expect(session.hasPage, isTrue);
    expect(await stored(tester), <String>[_orange.colorId]);

    // Coming back finds the page as it was and saves it at once.
    failing = false;
    await tester.tap(key('open-page-try'));
    await tester.pumpAndSettle();
    await settle(tester, () => !session.suspended && !session.loadingTiles);
    await settle(tester, () => notice.evaluate().isEmpty);
    expect(await tilePixel(tester, session, 100, 240), <int>[35, 139, 69]);
    expect(await stored(tester), <String>[_green.colorId]);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => session.suspended);
  });

  testWidgets('leaving right after a stroke saves it and asks nothing', (
    WidgetTester tester,
  ) async {
    await pumpPageTry(tester, session, home: _launcher(session));
    await openPainted(tester);
    await paint(tester, _green);
    await tester.pageBack();
    final Finder home = find.byKey(
      const ValueKey<String>('open-page-try'),
      skipOffstage: false,
    );
    await settle(tester, () => ModalRoute.of(tester.element(home))!.isCurrent);
    await tester.pumpAndSettle();
    expect(find.byKey(PageTryPage.pageKey), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(await stored(tester), <String>[_green.colorId]);
    await settle(tester, () => session.suspended);
  });

  testWidgets('a write that never ends does not trap the user in the page', (
    WidgetTester tester,
  ) async {
    final stuck = Completer<Directory>();
    bool hang = false;
    final PageTrySession slow = fakeSession(
      draftStore: PageTryDraftStore(
        directory: () => hang ? stuck.future : Future<Directory>.value(root),
      ),
    );
    final PageTrySession unused = session;
    addTearDown(unused.dispose);
    PageTrySession.shared = session = slow;
    await pumpPageTry(tester, session, home: _launcher(session));
    await openPainted(tester);
    hang = true;
    await paint(tester, _green);
    await tester.pageBack();
    await settle(tester, () => true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageTryLeaveTitle), findsOneWidget);
    await tester.tap(find.text(l10n.pageTryLeaveConfirm));
    await tester.pumpAndSettle();
    expect(find.byKey(PageTryPage.pageKey), findsNothing);
    stuck.complete(root);
    await settle(tester, () => session.suspended);
  });

  for (final bool dark in <bool>[false, true]) {
    testWidgets('the notice fits at 320 wide and x1.3 in every language '
        '(${dark ? 'dark' : 'light'})', (WidgetTester tester) async {
      Future<void> show(Locale locale) => pumpPageTry(
        tester,
        session,
        home: _launcher(session),
        size: const Size(320, 640),
        textScale: 1.3,
        locale: locale,
        dark: dark,
      );
      await show(const Locale('en'));
      await openPainted(tester);
      final Map<Locale, Rect> canvases = <Locale, Rect>{};
      for (final Locale locale in testSupportedLocales) {
        await show(locale);
        canvases[locale] = tester.getRect(key('page-try-canvas'));
      }
      failing = true;
      await paint(tester, _green);
      await expectAttemptAfter(tester, const Duration(milliseconds: 1500));
      await expectAttemptAfter(tester, const Duration(seconds: 5));
      for (final Locale locale in testSupportedLocales) {
        await show(locale);
        final t = lookupAppLocalizations(locale);
        expect(tester.takeException(), isNull, reason: '$locale');
        final Finder text = find.text(t.pageTryDraftSaveFailed);
        expect(text, findsOneWidget, reason: '$locale');
        expect(
          tester.getRect(key('page-try-canvas')),
          canvases[locale],
          reason: '$locale: the notice moved the canvas',
        );
        final Rect line = tester.getRect(text);
        expect(line.left, greaterThanOrEqualTo(0), reason: '$locale');
        expect(line.right, lessThanOrEqualTo(320), reason: '$locale');
        // Whole, over the tools: nothing of it is a scroll away.
        expect(text.hitTestable(), findsOneWidget, reason: '$locale');
        expect(
          line.bottom,
          lessThan(tester.getRect(key('page-try-tool')).top),
          reason: '$locale',
        );
        final Finder scroll = key('page-try-notice-scroll');
        if (scroll.evaluate().isNotEmpty) {
          final ScrollableState inside = tester.state(
            find.descendant(of: scroll, matching: find.byType(Scrollable)),
          );
          expect(inside.position.maxScrollExtent, 0, reason: '$locale');
        }
      }
      await tester.pumpWidget(const SizedBox());
      await settle(tester, () => session.suspended);
    });
  }
}
