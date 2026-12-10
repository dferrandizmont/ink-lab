import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/data/page_try_draft.dart' show PageTryDraftStore;
import 'package:ink_lab/ui/pages/page_try/page_try_page.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
import 'package:ink_lab/ui/pages/settings/dialogs.dart' show showMessage;

import '../../support/l10n.dart';
import '../../support/truncation.dart';
import '../tools/tools_test_support.dart' show mixOnSettings;
import 'page_try_test_support.dart';

/// The snackbars of the paint step ("Saved in the Diary.", "Painting saved")
/// cover no control: not the tools, not the colour dock and not the Colours
/// button, at the usual text size, at the largest and with a phone's bottom
/// inset. A tablet held wide keeps them beside its column of controls.

typedef _Env = ({String name, Size size, double scale, double inset});

const List<_Env> _envs = <_Env>[
  (name: 'phone 390x844', size: Size(390, 844), scale: 1, inset: 0),
  (name: 'phone 390x844, inset 34', size: Size(390, 844), scale: 1, inset: 34),
  (name: 'phone 412x892, x1.5', size: Size(412, 892), scale: 1.5, inset: 0),
  (name: 'phone 412x892, x2', size: Size(412, 892), scale: 2, inset: 0),
  (
    name: 'phone 390x844, AX5, inset 34',
    size: Size(390, 844),
    scale: 3.12,
    inset: 34,
  ),
  (name: 'iPad landscape 1180x820', size: Size(1180, 820), scale: 1, inset: 0),
  (name: 'phone landscape 844x390', size: Size(844, 390), scale: 1, inset: 0),
];

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  for (final _Env env in _envs) {
    for (final bool saved in <bool>[false, true]) {
      testWidgets(
        '${saved ? '"Painting saved"' : 'a message'} covers no control '
        '(${env.name})',
        (WidgetTester tester) async {
          final PageTrySession session = fakeSession();
          addTearDown(session.dispose);
          await pumpPageTry(
            tester,
            session,
            size: env.size,
            textScale: env.scale,
            settingsState: mixOnSettings(),
          );
          if (env.inset > 0) {
            tester.view.viewPadding = FakeViewPadding(bottom: env.inset);
            tester.view.padding = FakeViewPadding(bottom: env.inset);
          }
          addTearDown(tester.view.resetPadding);
          await settle(tester, () => session.collection != null);
          await openPaintStage(tester, session);
          await tester.pumpAndSettle();

          final BuildContext inside = tester.element(key('page-try-canvas'));
          if (saved) {
            PageTryPage.debugSaySaved(inside);
          } else {
            PageTryPage.debugSay(inside, l10n.pageTrySavedInDiary);
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));

          // The surface of the snackbar, not the margin around it.
          final Rect snack = tester.getRect(
            find
                .descendant(
                  of: find.byType(SnackBar),
                  matching: find.byType(Material),
                )
                .first,
          );
          final Rect screen = Offset.zero & env.size;
          expect(
            screen.inflate(0.5).contains(snack.topLeft) &&
                screen.inflate(0.5).contains(snack.bottomRight),
            isTrue,
            reason: 'the snackbar is on screen: $snack',
          );
          for (final String control in <String>[
            'page-try-tool',
            'page-try-undo',
            'page-try-redo',
            'page-try-open-colours',
          ]) {
            final Rect rect = tester.getRect(key(control));
            expect(
              snack.overlaps(rect),
              isFalse,
              reason: '$control $rect is under the snackbar $snack',
            );
          }
          expect(tester.takeException(), isNull);
          // It goes by itself and the page is as it was.
          await tester.pump(const Duration(seconds: 6));
          await tester.pumpAndSettle();
          expect(find.byType(SnackBar), findsNothing);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  Rect surfaceOfSnack(WidgetTester tester) => tester.getRect(
    find
        .descendant(of: find.byType(SnackBar), matching: find.byType(Material))
        .first,
  );

  Future<PageTrySession> paintStage(
    WidgetTester tester, {
    required Size size,
    double scale = 1,
    bool rtl = false,
    PageTrySession? session,
  }) async {
    final PageTrySession s = session ?? fakeSession();
    addTearDown(s.dispose);
    await pumpPageTry(
      tester,
      s,
      size: size,
      textScale: scale,
      settingsState: mixOnSettings(),
      home: rtl
          ? Directionality(
              textDirection: TextDirection.rtl,
              child: PageTryPage(session: s),
            )
          : null,
    );
    await settle(tester, () => s.collection != null);
    await openPaintStage(tester, s);
    await tester.pumpAndSettle();
    return s;
  }

  for (final bool rtl in <bool>[false, true]) {
    for (final Size size in const <Size>[Size(844, 390), Size(1180, 820)]) {
      testWidgets(
        'a message in landscape at AX5 keeps room for its words '
        '(${size.width.toInt()}x${size.height.toInt()}, ${rtl ? 'rtl' : 'ltr'})',
        (WidgetTester tester) async {
          await paintStage(tester, size: size, scale: 3.12, rtl: rtl);
          final BuildContext inside = tester.element(key('page-try-canvas'));
          PageTryPage.debugSay(inside, l10n.pageTrySavedInDiary);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));

          final Rect snack = surfaceOfSnack(tester);
          expect(snack.width, greaterThan(size.width * 0.3));
          // The words are inside the snackbar, whole, not cut.
          final Rect words = tester.getRect(
            find.text(l10n.pageTrySavedInDiary),
          );
          expect(snack.inflate(0.5).expandToInclude(words), snack.inflate(0.5));
          expect(
            truncatedTexts(tester),
            isNot(contains(l10n.pageTrySavedInDiary)),
          );
          for (final String control in <String>[
            'page-try-tool',
            'page-try-open-colours',
          ]) {
            expect(snack.overlaps(tester.getRect(key(control))), isFalse);
          }
          await tester.pump(const Duration(seconds: 6));
          await tester.pumpAndSettle();
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  testWidgets(
    'turning the phone while a message is up leaves no stale margin',
    (WidgetTester tester) async {
      await paintStage(tester, size: const Size(390, 844));
      final BuildContext inside = tester.element(key('page-try-canvas'));
      PageTryPage.debugSay(inside, l10n.pageTrySavedInDiary);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(SnackBar), findsOneWidget);

      tester.view.physicalSize = const Size(844, 390);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      // Gone, or placed again for the new layout: never over a control.
      if (find.byType(SnackBar).evaluate().isNotEmpty) {
        final Rect snack = surfaceOfSnack(tester);
        for (final String control in <String>[
          'page-try-tool',
          'page-try-open-colours',
        ]) {
          expect(snack.overlaps(tester.getRect(key(control))), isFalse);
        }
      }
      // A message said now fits the new layout.
      final BuildContext after = tester.element(key('page-try-canvas'));
      PageTryPage.debugSay(after, l10n.pageTrySavedInDiary);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final Rect snack = surfaceOfSnack(tester);
      expect(
        snack.overlaps(tester.getRect(key('page-try-open-colours'))),
        isFalse,
      );
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('turning the phone dismisses queued page messages', (
    WidgetTester tester,
  ) async {
    await paintStage(tester, size: const Size(390, 844));
    final inside = tester.element(key('page-try-canvas'));
    showMessage(inside, 'Earlier message');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    PageTryPage.debugSay(inside, l10n.pageTrySavedInDiary);
    PageTryPage.debugSaySaved(inside);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Earlier message'), findsOneWidget);
    expect(find.text(l10n.pageTrySavedInDiary), findsNothing);
    expect(find.text(l10n.diaryPaintingSaved), findsNothing);

    tester.view.physicalSize = const Size(844, 390);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsNothing);

    final after = tester.element(key('page-try-canvas'));
    PageTryPage.debugSay(after, 'Message after rotation');
    await tester.pumpAndSettle();
    expect(find.text('Message after rotation'), findsOneWidget);
    expect(
      surfaceOfSnack(tester).overlaps(tester.getRect(key('page-try-tool'))),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a draft that cannot be cleared says so clear of the controls', (
    WidgetTester tester,
  ) async {
    final Directory support = Directory.systemTemp.createTempSync('ink_snack');
    addTearDown(() => support.deleteSync(recursive: true));
    bool failing = false;
    final PageTrySession session = fakeSession(
      draftStore: PageTryDraftStore(
        directory: () async {
          if (failing) throw const FileSystemException('storage unavailable');
          return support;
        },
      ),
    );
    addTearDown(session.dispose);
    // The page opens from a button: its draft is read in real time.
    await pumpPageTry(
      tester,
      session,
      size: const Size(390, 844),
      textScale: 2,
      settingsState: mixOnSettings(),
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) => TextButton(
            key: const ValueKey<String>('open-page-try'),
            onPressed: () => PageTryPage.open(context, session: session),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(key('open-page-try'));
    await settle(tester, () => key('page-try-capture').evaluate().isNotEmpty);
    await settle(tester, () => session.collection != null);
    await openPaintStage(tester, session);
    await tester.runAsync(() async {
      await session.tapAt(leftZonePixel.x, leftZonePixel.y);
      await session.suspend();
      await session.resume();
    });
    await tester.pumpAndSettle();
    expect(session.hasStoredDraft, isTrue);

    failing = true;
    await tester.tap(key('page-try-overflow'));
    await tester.pumpAndSettle();
    await tester.tap(key('page-try-new'));
    final confirm = find.text(l10n.pageTryNewConfirm);
    await settle(tester, () => confirm.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await settle(
      tester,
      () => find.text(l10n.pageTryDraftDeleteFailed).evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(milliseconds: 400));
    final Rect snack = surfaceOfSnack(tester);
    for (final String control in <String>[
      'page-try-tool',
      'page-try-undo',
      'page-try-open-colours',
    ]) {
      expect(snack.overlaps(tester.getRect(key(control))), isFalse);
    }
    failing = false;
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => !session.busy);
  });
}
