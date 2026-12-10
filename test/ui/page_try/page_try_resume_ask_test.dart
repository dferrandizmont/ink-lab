import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_page.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

/// "Try on a page" with a page still in it asks, every time, whether to go on
/// with it or throw it away: the same question whether the page is waiting in
/// the app (the user went back and came in again) or was found in storage
/// after the app was closed.

Widget _launcher(PageTrySession session, {bool ask = true}) => Scaffold(
  body: Builder(
    builder: (BuildContext context) => TextButton(
      key: const ValueKey<String>('open-page-try'),
      onPressed: () =>
          PageTryPage.open(context, session: session, askToResume: ask),
      child: const Text('Open'),
    ),
  ),
);

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  Future<void> asked(WidgetTester tester) =>
      settle(tester, () => key('page-try-resume-draft').evaluate().isNotEmpty);

  testWidgets('a page kept in the app asks, and Continue keeps it', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(tester, session, home: _launcher(session));
    await openPaintStage(tester, session);

    await tester.tap(key('open-page-try'));
    await asked(tester);
    expect(find.text(l10n.pageTryDraftTitle), findsOneWidget);
    expect(find.text(l10n.pageTryResumeDraft), findsOneWidget);
    expect(find.text(l10n.pageTryDiscardDraft), findsOneWidget);
    // The page waits under the question, out of reach.
    expect(session.stage, PageTryStage.paint);

    await tester.tap(key('page-try-resume-draft'));
    await tester.pumpAndSettle();
    expect(key('page-try-resume-draft'), findsNothing);
    expect(session.stage, PageTryStage.paint);
    expect(find.byKey(PageTryPage.pageKey), findsOneWidget);
    expect(key('page-try-overflow'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => !session.busy);
  });

  testWidgets('Discard starts again with no page', (WidgetTester tester) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(tester, session, home: _launcher(session));
    await openPaintStage(tester, session);

    await tester.tap(key('open-page-try'));
    await asked(tester);
    await tester.tap(key('page-try-discard-draft'));
    await settle(tester, () => session.stage == PageTryStage.capture);
    await tester.pumpAndSettle();
    expect(session.hasPage, isFalse);
    expect(key('page-try-capture'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('it asks again each time the page is opened', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(tester, session, home: _launcher(session));
    await openPaintStage(tester, session);

    for (int visit = 0; visit < 2; visit++) {
      await tester.tap(key('open-page-try'));
      await asked(tester);
      await tester.tap(key('page-try-resume-draft'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await settle(tester, () => !session.busy);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a new page, with nothing in it, asks nothing', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(tester, session, home: _launcher(session));

    await tester.tap(key('open-page-try'));
    await tester.pumpAndSettle();
    expect(find.byKey(PageTryPage.pageKey), findsOneWidget);
    expect(key('page-try-resume-draft'), findsNothing);
    expect(key('page-try-capture'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('opening a page of the Diary is the answer: no question', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(tester, session, home: _launcher(session, ask: false));
    await openPaintStage(tester, session);

    await tester.tap(key('open-page-try'));
    await tester.pumpAndSettle();
    expect(find.byKey(PageTryPage.pageKey), findsOneWidget);
    expect(key('page-try-resume-draft'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => !session.busy);
  });

  testWidgets('Back on the question leaves the page and keeps it', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(tester, session, home: _launcher(session));
    await openPaintStage(tester, session);

    await tester.tap(key('open-page-try'));
    await asked(tester);
    // The system's Back closes the question: not an answer to it.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(key('page-try-resume-draft'), findsNothing);
    expect(find.byKey(PageTryPage.pageKey), findsNothing);
    expect(key('open-page-try'), findsOneWidget);
    expect(session.stage, PageTryStage.paint);

    // The next visit asks again, as nothing was decided.
    await tester.tap(key('open-page-try'));
    await asked(tester);
    await tester.tap(key('page-try-resume-draft'));
    await tester.pumpAndSettle();
    expect(find.byKey(PageTryPage.pageKey), findsOneWidget);
    expect(session.stage, PageTryStage.paint);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => !session.busy);
  });
}
