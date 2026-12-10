import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/ideas_engine.dart';
import 'package:ink_lab/ui/pages/ideas/ideas_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/l10n.dart';
import 'ideas_test_support.dart';

// Rule: the cards of "Recently viewed" are all the same height and their
// palette strips sit at the same offset, whatever the title length, language
// or text size.

Finder _card(String id) => find.byKey(ValueKey<String>('ideas-recent-$id'));

/// The ideas with the shortest and the longest title in [t]'s language,
/// among those that come with a palette, plus one that does not.
({String shortest, String longest, String? noPalette}) _extremes(
  AppLocalizations t,
) {
  final List<IdeaPreset> withPalette = <IdeaPreset>[
    for (final IdeaPreset p in IdeasEngine.presets)
      if (p.hasPalette) p,
  ]..sort((a, b) => t.ideaTitle(a).length.compareTo(t.ideaTitle(b).length));
  String? noPalette;
  for (final IdeaPreset p in IdeasEngine.presets) {
    if (!p.hasPalette) {
      noPalette = p.id;
      break;
    }
  }
  return (
    shortest: withPalette.first.id,
    longest: withPalette.last.id,
    noPalette: noPalette,
  );
}

Future<void> _pumpRecent(
  WidgetTester tester, {
  required Locale locale,
  required double width,
  required double scale,
  required List<String> ids,
}) async {
  tester.view.physicalSize = Size(width, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final AppScope scope = AppScope.inMemory(
    markers: diskMarkerRepository(),
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(body: IdeasPage(today: DateTime(2026, 10, 29))),
    ),
  );
  for (final String id in ids) {
    await scope.ideaFavorites.recordViewed(id);
  }
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();

  final Finder section = find.byKey(const ValueKey<String>('ideas-recent'));
  expect(section, findsOneWidget);
  await tester.ensureVisible(section);
  await tester.pumpAndSettle();
  await tester.tap(section);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  const List<Locale> locales = <Locale>[
    Locale('en'),
    Locale('es'),
    Locale('de'),
    Locale('fr'),
    Locale('pt'),
    Locale('it'),
  ];

  // The card reserves a fixed number of title lines, so the longest titles of
  // every language must still fit them without an ellipsis.
  for (final Locale locale in locales) {
    for (final double scale in <double>[1.0, 1.3, 1.5]) {
      testWidgets('recent cards: the longest titles are not cut, '
          '${locale.languageCode}, text x$scale', (WidgetTester tester) async {
        final AppLocalizations t = lookupAppLocalizations(locale);
        final List<IdeaPreset> longest = <IdeaPreset>[...IdeasEngine.presets]
          ..sort(
            (a, b) => t.ideaTitle(b).length.compareTo(t.ideaTitle(a).length),
          );
        final List<String> ids = <String>[
          for (final IdeaPreset p in longest.take(6)) p.id,
        ];
        await _pumpRecent(
          tester,
          locale: locale,
          width: 360,
          scale: scale,
          ids: ids,
        );
        for (final String id in ids) {
          final String title = t.ideaTitle(IdeasEngine.byId(id)!);
          final RenderParagraph paragraph = tester
              .renderObject<RenderParagraph>(
                find.descendant(of: _card(id), matching: find.text(title)),
              );
          expect(
            paragraph.didExceedMaxLines,
            isFalse,
            reason: '"$title" is cut',
          );
        }
      });
    }
  }

  for (final Locale locale in locales) {
    for (final double width in <double>[360, 800]) {
      for (final double scale in <double>[1.0, 1.3, 1.5]) {
        testWidgets('recent cards: equal height and strip offset, '
            '${locale.languageCode}, ${width.toInt()} wide, text x$scale', (
          WidgetTester tester,
        ) async {
          final ex = _extremes(lookupAppLocalizations(locale));
          // Newest first in the row: the recording order is the reverse.
          final List<String> ids = <String>[
            ex.shortest,
            ex.longest,
            ?ex.noPalette,
          ];
          await _pumpRecent(
            tester,
            locale: locale,
            width: width,
            scale: scale,
            ids: ids,
          );

          final Set<double> heights = <double>{};
          final Set<double> stripOffsets = <double>{};
          for (final String id in ids) {
            final Finder card = _card(id);
            expect(card, findsOneWidget, reason: id);
            final Rect rect = tester.getRect(card);
            final Rect strip = tester.getRect(
              find.descendant(
                of: card,
                matching: find.byKey(
                  const ValueKey<String>('ideas-recent-strip'),
                ),
              ),
            );
            heights.add(rect.height);
            stripOffsets.add(strip.top - rect.top);
          }
          expect(heights, hasLength(1), reason: 'card heights $heights');
          expect(
            stripOffsets,
            hasLength(1),
            reason: 'strip offsets $stripOffsets',
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
