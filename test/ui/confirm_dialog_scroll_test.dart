import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_sheets.dart';
import 'package:ink_lab/ui/pages/settings/dialogs.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../support/l10n.dart';

/// A question with a button for each answer scrolls when its words are larger
/// than the room (iOS AX5 on a 390 pt phone): the last line is never cut off
/// out of reach.

Future<void> _pump(
  WidgetTester tester,
  Locale locale,
  double scale,
  Future<void> Function(BuildContext) ask,
) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.dark(),
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) => TextButton(
            key: const ValueKey<String>('ask'),
            onPressed: () => ask(context),
            child: const Text('Ask'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey<String>('ask')));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  for (final Locale locale in testSupportedLocales) {
    for (final double scale in <double>[1.0, 3.12]) {
      testWidgets('"Start another page?" can be read to its last line '
          '(${locale.languageCode} x$scale)', (WidgetTester tester) async {
        final AppLocalizations t = lookupAppLocalizations(locale);
        await _pump(
          tester,
          locale,
          scale,
          (BuildContext context) => confirmAction(
            context,
            title: t.pageTryNewTitle,
            body: t.pageTryNewBody,
            confirmLabel: t.pageTryNewConfirm,
          ),
        );
        final Finder dialog = find.byType(AlertDialog);
        expect(dialog, findsOneWidget);
        expect(
          find.descendant(of: dialog, matching: find.byType(Scrollable)),
          findsWidgets,
          reason: 'the words scroll when they do not fit',
        );
        final Rect screen = tester.getRect(find.byType(Scaffold).first);
        expect(
          screen.inflate(0.5).expandToInclude(tester.getRect(dialog)),
          screen.inflate(0.5),
          reason: 'the dialog is on screen',
        );
        // Scrolled to the end, the last line is above the buttons.
        final Finder body = find.text(t.pageTryNewBody);
        await tester.ensureVisible(body);
        await tester.pumpAndSettle();
        final Rect last = tester.getRect(body);
        final Rect buttons = tester.getRect(
          find.widgetWithText(FilledButton, t.pageTryNewConfirm),
        );
        expect(last.bottom, lessThanOrEqualTo(buttons.top + 0.5));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('"You have an unfinished page" scrolls at AX5 '
        '(${locale.languageCode})', (WidgetTester tester) async {
      final AppLocalizations t = lookupAppLocalizations(locale);
      await _pump(
        tester,
        locale,
        3.12,
        (BuildContext context) => showPageTryDraftPrompt(context),
      );
      final Finder title = find.text(t.pageTryDraftTitle);
      expect(title, findsOneWidget);
      await tester.ensureVisible(title);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('page-try-resume-draft')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
