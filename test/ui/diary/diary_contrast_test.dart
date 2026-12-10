import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/diary/diary_stats_page.dart';
import 'package:ink_lab/ui/theme/tokens.dart';

import 'diary_test_support.dart';

// The "finished / in progress" bar of the Diary numbers is two fills side by
// side. WCAG 1.4.11 asks 3:1 for the graphics that carry information (against
// each other and against the page) and 1.4.3 asks 4.5:1 for text. With
// `action` for the finished share the two fills were 2.9:1 in the light theme.

const double _graphic = 3.0;
const double _text = 4.5;

void main() {
  final Map<String, InkColors> themes = <String, InkColors>{
    'light': InkColors.light,
    'dark': InkColors.dark,
  };

  for (final MapEntry<String, InkColors> theme in themes.entries) {
    final InkColors ink = theme.value;
    group('the status bar colours in the ${theme.key} theme', () {
      final Color finished = DiaryStatsPage.finishedFill(ink);
      final Color inProgress = DiaryStatsPage.inProgressFill(ink);

      test('the two fills are 3:1 apart', () {
        expect(
          contrastRatio(finished, inProgress),
          greaterThanOrEqualTo(_graphic),
        );
      });

      test('each fill is 3:1 against the page and the card', () {
        for (final Color fill in <Color>[finished, inProgress]) {
          expect(contrastRatio(fill, ink.bg), greaterThanOrEqualTo(_graphic));
          expect(
            contrastRatio(fill, ink.surface),
            greaterThanOrEqualTo(_graphic),
          );
        }
      });

      test('the legend text and the bar track read at 4.5:1 and 3:1', () {
        // Legend and counts: fg on the page, fg2 for the secondary lines.
        for (final Color background in <Color>[ink.bg, ink.surface]) {
          expect(
            contrastRatio(ink.fg, background),
            greaterThanOrEqualTo(_text),
          );
          expect(
            contrastRatio(ink.fg2, background),
            greaterThanOrEqualTo(_text),
          );
        }
        // The month bars fill with `action` over a `line` track.
        expect(
          contrastRatio(ink.action, ink.line),
          greaterThanOrEqualTo(_graphic),
        );
        expect(
          contrastRatio(ink.action, ink.surface),
          greaterThanOrEqualTo(_graphic),
        );
      });
    });
  }

  test('the old pair (action and strong) was under 3:1 in the light theme', () {
    // Why `action` is not used for the finished share: this is the failure
    // the fix removes.
    expect(
      contrastRatio(InkColors.light.action, InkColors.light.strong),
      lessThan(_graphic),
    );
  });

  for (final Brightness brightness in Brightness.values) {
    testWidgets(
      'the bar draws the fills the test measures (${brightness.name})',
      (WidgetTester tester) async {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        await pumpDiaryPage(
          tester,
          const DiaryStatsPage(),
          setup: (AppScope scope) async {
            await scope.artworkDiary.save(entry(id: 'a'));
            await scope.artworkDiary.save(
              entry(id: 'b', status: ArtworkStatus.inProgress),
            );
          },
        );
        final InkColors ink = brightness == Brightness.dark
            ? InkColors.dark
            : InkColors.light;
        final Color finished = DiaryStatsPage.finishedFill(ink);
        final Color inProgress = DiaryStatsPage.inProgressFill(ink);
        int boxesOf(Color color) => find
            .byWidgetPredicate(
              (Widget w) => w is ColoredBox && w.color == color,
            )
            .evaluate()
            .length;
        // One block of the bar for each share.
        expect(boxesOf(finished), greaterThanOrEqualTo(1));
        expect(boxesOf(inProgress), greaterThanOrEqualTo(1));
        // And one legend dot for each, drawn in the same colours.
        int dotsOf(Color color) => find
            .byWidgetPredicate(
              (Widget w) =>
                  w is DecoratedBox &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).color == color,
            )
            .evaluate()
            .length;
        expect(dotsOf(finished), greaterThanOrEqualTo(1));
        expect(dotsOf(inProgress), greaterThanOrEqualTo(1));
      },
    );
  }
}
