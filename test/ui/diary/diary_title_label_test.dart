import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/ui/pages/diary/artwork_entry_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/l10n.dart';
import 'diary_test_support.dart';

/// The floating «Title» label of a new Diary entry sits half over the top
/// border of the field. With very large text it rises above the room the page
/// leaves there: it must not be cut by the top of the scroll view.

void main() {
  setUpAll(loadAppFonts);

  for (final Locale locale in testSupportedLocales) {
    for (final bool dark in <bool>[false, true]) {
      for (final double scale in <double>[1.0, 1.94, 3.12]) {
        testWidgets('the Title label is whole (${locale.languageCode}, '
            '${dark ? 'dark' : 'light'}, x$scale)', (
          WidgetTester tester,
        ) async {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            AppScope.inMemory(
              markers: diskMarkerRepository(),
              child: MaterialApp(
                locale: locale,
                localizationsDelegates: testLocalizationsDelegates,
                supportedLocales: testSupportedLocales,
                theme: dark ? AppTheme.dark() : AppTheme.light(),
                builder: (BuildContext context, Widget? child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: const ArtworkEntryPage(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final AppLocalizations t = lookupAppLocalizations(locale);
          // A new entry opens with the field focused: the label floats.
          final Finder label = find.descendant(
            of: find.byKey(const ValueKey<String>('diary-title')),
            matching: find.text(t.diaryTitleLabel),
          );
          expect(label, findsOneWidget);
          final Rect text = tester.getRect(label);
          final Rect view = tester.getRect(
            find.byKey(ArtworkEntryPage.pageKey),
          );
          expect(
            text.top,
            greaterThanOrEqualTo(view.top - 0.5),
            reason: 'the label is cut by the top of the page',
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
