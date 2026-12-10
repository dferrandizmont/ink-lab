import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/ideas_engine.dart';
import 'package:ink_lab/core/ideas_sections.dart';
import 'package:ink_lab/ui/theme/app_typography.dart';
import 'package:ink_lab/ui/theme/tokens.dart';
import 'package:ink_lab/ui/widgets/ink_chip.dart';

import '../../support/l10n.dart';
import 'ideas_test_support.dart';

Finder _key(String key) => find.byKey(ValueKey<String>(key));

/// A tall phone, so the whole list of a category is built.
const Size _phone = Size(412, 9000);

final DateTime _november = DateTime(2026, 11, 8);
final DateTime _may = DateTime(2026, 5, 12);

Future<void> _chip(WidgetTester tester, String name) async {
  final Finder chip = _key('ideas-category-$name');
  await revealChip(tester, chip);
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

bool _selected(WidgetTester tester, String name) =>
    tester.widget<InkChip>(_key('ideas-category-$name')).selected;

/// The keys of the section headings on screen, top to bottom.
List<String> _heads(WidgetTester tester) {
  final List<Element> elements = find
      .byWidgetPredicate(
        (Widget w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('ideas-section-'),
      )
      .evaluate()
      .toList();
  elements.sort(
    (Element a, Element b) => tester
        .getTopLeft(find.byWidget(a.widget))
        .dy
        .compareTo(tester.getTopLeft(find.byWidget(b.widget)).dy),
  );
  return <String>[
    for (final Element e in elements)
      (e.widget.key! as ValueKey<String>).value.substring(
        'ideas-section-'.length,
      ),
  ];
}

/// The ids of the idea rows on screen, top to bottom.
List<String> _rowIds(WidgetTester tester) {
  final List<Element> elements = find
      .byWidgetPredicate(
        (Widget w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('ideas-preset-'),
      )
      .evaluate()
      .toList();
  elements.sort((Element a, Element b) {
    final Offset oa = tester.getTopLeft(find.byWidget(a.widget));
    final Offset ob = tester.getTopLeft(find.byWidget(b.widget));
    return oa.dy != ob.dy ? oa.dy.compareTo(ob.dy) : oa.dx.compareTo(ob.dx);
  });
  return <String>[
    for (final Element e in elements)
      (e.widget.key! as ValueKey<String>).value.substring(
        'ideas-preset-'.length,
      ),
  ];
}

void main() {
  group('sections of the catalogue', () {
    test('the season comes from the month, in the northern hemisphere', () {
      expect(ideaSeasonOf(DateTime(2026, 3, 1)), IdeaSeason.spring);
      expect(ideaSeasonOf(DateTime(2026, 5, 31)), IdeaSeason.spring);
      expect(ideaSeasonOf(DateTime(2026, 6, 1)), IdeaSeason.summer);
      expect(ideaSeasonOf(DateTime(2026, 8, 31)), IdeaSeason.summer);
      expect(ideaSeasonOf(DateTime(2026, 9, 1)), IdeaSeason.autumn);
      expect(ideaSeasonOf(DateTime(2026, 11, 30)), IdeaSeason.autumn);
      expect(ideaSeasonOf(DateTime(2026, 12, 1)), IdeaSeason.winter);
      expect(ideaSeasonOf(DateTime(2026, 2, 28)), IdeaSeason.winter);
    });

    test('the current season comes first, then the calendar order', () {
      expect(ideaSeasonOrder(_november), <IdeaSeason>[
        IdeaSeason.autumn,
        IdeaSeason.winter,
        IdeaSeason.spring,
        IdeaSeason.summer,
      ]);
      expect(ideaSeasonOrder(_may), <IdeaSeason>[
        IdeaSeason.spring,
        IdeaSeason.summer,
        IdeaSeason.autumn,
        IdeaSeason.winter,
      ]);
    });

    test('difficulty sections are easy, medium, hard, in catalogue order', () {
      for (final IdeaCategory category in <IdeaCategory>[
        IdeaCategory.technique,
        IdeaCategory.colorChallenge,
        IdeaCategory.mood,
      ]) {
        final List<IdeaPreset> all = <IdeaPreset>[
          for (final IdeaPreset p in IdeasEngine.presets)
            if (p.category == category) p,
        ];
        final List<IdeaSection> sections = ideaSectionsFor(
          category,
          all,
          today: _november,
        );
        expect(
          sections.map((IdeaSection s) => s.difficulty).toList(),
          <IdeaDifficulty>[
            for (final IdeaDifficulty d in IdeaDifficulty.values) d,
          ],
        );
        for (final IdeaSection s in sections) {
          expect(s.presets.every((p) => p.difficulty == s.difficulty), isTrue);
          final List<IdeaPreset> expected = <IdeaPreset>[
            for (final IdeaPreset p in all)
              if (p.difficulty == s.difficulty) p,
          ];
          expect(s.presets, expected);
        }
        expect(
          sections.fold<int>(0, (int n, IdeaSection s) => n + s.presets.length),
          all.length,
        );
      }
    });
  });

  group('the Ideas tab in sections', () {
    testWidgets('a category lists Easy, Medium and Hard in that order', (
      WidgetTester tester,
    ) async {
      await pumpIdeas(tester, size: _phone);
      await _chip(tester, 'technique');

      expect(_heads(tester), <String>['easy', 'medium', 'hard']);
      expect(find.text(l10n.ideasDifficultyEasy.toUpperCase()), findsOneWidget);
      expect(
        find.text(l10n.ideasDifficultyMedium.toUpperCase()),
        findsOneWidget,
      );
      expect(find.text(l10n.ideasDifficultyHard.toUpperCase()), findsOneWidget);

      // Every idea of the category is there, grouped by difficulty.
      final List<String> ids = _rowIds(tester);
      final List<IdeaPreset> shown = <IdeaPreset>[
        for (final String id in ids) IdeasEngine.byId(id)!,
      ];
      expect(
        shown.length,
        IdeasEngine.presets
            .where((IdeaPreset p) => p.category == IdeaCategory.technique)
            .length,
      );
      final List<int> order = <int>[
        for (final IdeaPreset p in shown) p.difficulty.index,
      ];
      expect(order, <int>[...order]..sort());
    });

    testWidgets('under a difficulty heading the rows do not repeat it', (
      WidgetTester tester,
    ) async {
      await pumpIdeas(tester, size: _phone);
      await _chip(tester, 'technique');

      expect(
        find.textContaining('${l10n.ideasDifficultyEasy.toUpperCase()} ·'),
        findsNothing,
      );
      expect(find.text(AppTypography.caps('10 min')), findsWidgets);
      // Seasons have no difficulty heading, so their rows keep it.
      await _chip(tester, 'season');
      expect(
        find.textContaining('${l10n.ideasDifficultyMedium.toUpperCase()} ·'),
        findsWidgets,
      );
    });

    testWidgets('Colour challenges and Moods are sectioned as well', (
      WidgetTester tester,
    ) async {
      await pumpIdeas(tester, size: _phone);
      for (final String name in <String>['colorChallenge', 'mood']) {
        await _chip(tester, name);
        expect(_heads(tester), <String>['easy', 'medium', 'hard']);
      }
    });

    testWidgets('Seasons start with the current one (November)', (
      WidgetTester tester,
    ) async {
      await pumpIdeas(tester, size: _phone, today: _november);
      await _chip(tester, 'season');

      expect(_heads(tester), <String>[
        'season-autumn',
        'season-winter',
        'season-spring',
        'season-summer',
        'any-time',
      ]);
      expect(find.text(l10n.ideasSeasonAutumn.toUpperCase()), findsOneWidget);
      expect(find.text(l10n.ideasSectionAnyTime.toUpperCase()), findsOneWidget);
    });

    testWidgets('Seasons start with the current one (May), Any time last', (
      WidgetTester tester,
    ) async {
      await pumpIdeas(tester, size: _phone, today: _may);
      await _chip(tester, 'season');

      expect(_heads(tester), <String>[
        'season-spring',
        'season-summer',
        'season-autumn',
        'season-winter',
        'any-time',
      ]);
      // The ideas without a season sit under "Any time".
      final List<String> ids = _rowIds(tester);
      expect(ids.last, 'eid_night');
    });

    testWidgets('All: four categories, three ideas each, then See all', (
      WidgetTester tester,
    ) async {
      await pumpIdeas(tester, size: _phone, today: _november);

      expect(_heads(tester), <String>[
        'category-technique',
        'category-colorChallenge',
        'category-mood',
        'category-season',
      ]);
      final List<String> ids = _rowIds(tester);
      expect(ids, hasLength(12));
      // The first three of each category tab; Seasons: the current season.
      expect(ids, <String>[
        'smooth_fill',
        'three_marker_blend',
        'flicking',
        'one_color',
        'two_markers',
        'random_colors',
        'sepia_photo',
        'fresh_citrus',
        'dusty_attic',
        'autumn',
        'halloween',
        'forest_mushrooms',
      ]);
      for (final IdeaCategory c in IdeaCategory.values) {
        expect(_key('ideas-see-all-${c.name}'), findsOneWidget);
        final int total = IdeasEngine.presets
            .where((IdeaPreset p) => p.category == c)
            .length;
        expect(
          find.descendant(
            of: _key('ideas-see-all-${c.name}'),
            matching: find.text(l10n.commonSeeAll(total)),
          ),
          findsOneWidget,
        );
      }
      // The idea of the day stays on top.
      expect(
        _key('ideas-featured-${IdeasEngine.featuredFor(_november).id}'),
        findsOneWidget,
      );
    });

    testWidgets('All: Seasons shows the first three of the current season', (
      WidgetTester tester,
    ) async {
      await pumpIdeas(tester, size: _phone, today: _may);

      final List<String> seasonal = _rowIds(tester).sublist(9);
      expect(seasonal, hasLength(3));
      for (final String id in seasonal) {
        expect(IdeasEngine.byId(id)!.season, IdeaSeason.spring);
      }
    });

    testWidgets('See all selects the chip and goes back to the top', (
      WidgetTester tester,
    ) async {
      await pumpIdeas(tester, size: const Size(412, 800), today: _november);
      expect(_selected(tester, 'all'), isTrue);

      final Finder seeAll = _key('ideas-see-all-mood');
      await tester.scrollUntilVisible(
        seeAll,
        300,
        scrollable: find
            .byWidgetPredicate(
              (Widget w) =>
                  w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .first,
      );
      await tester.tap(seeAll);
      await tester.pumpAndSettle();

      expect(_selected(tester, 'mood'), isTrue);
      expect(_selected(tester, 'all'), isFalse);
      final ScrollableState list = tester.state<ScrollableState>(
        find
            .byWidgetPredicate(
              (Widget w) =>
                  w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .first,
      );
      expect(list.position.pixels, 0);
      // The first section of the category is on view.
      expect(_key('ideas-section-easy'), findsOneWidget);
      expect(_key('ideas-section-category-mood'), findsNothing);
    });

    testWidgets('See all brings the selected chip into view', (
      WidgetTester tester,
    ) async {
      // Seasons is the last chip: on a phone it starts past the right edge.
      await pumpIdeas(tester, size: const Size(360, 800), today: _november);
      final Finder seeAll = _key('ideas-see-all-season');
      await tester.scrollUntilVisible(
        seeAll,
        300,
        scrollable: find
            .byWidgetPredicate(
              (Widget w) =>
                  w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .first,
      );
      await tester.tap(seeAll);
      await tester.pumpAndSettle();

      expect(_selected(tester, 'season'), isTrue);
      final Rect chip = tester.getRect(_key('ideas-category-season'));
      expect(chip.left, greaterThanOrEqualTo(0));
      expect(chip.right, lessThanOrEqualTo(360));
    });

    testWidgets('the See all row says what it opens, as a button', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await pumpIdeas(tester, size: _phone);

      final int moods = IdeasEngine.presets
          .where((IdeaPreset p) => p.category == IdeaCategory.mood)
          .length;
      expect(
        find.bySemanticsLabel(
          l10n.ideasSeeAllSemantic(moods, l10n.ideasCategoryMood),
        ),
        findsOneWidget,
      );
      final SemanticsNode node = tester.getSemantics(
        find.bySemanticsLabel(
          l10n.ideasSeeAllSemantic(moods, l10n.ideasCategoryMood),
        ),
      );
      // ignore: deprecated_member_use
      expect(node.hasFlag(SemanticsFlag.isButton), isTrue);
      handle.dispose();
    });

    testWidgets('section headings are headers for screen readers', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await pumpIdeas(tester, size: _phone);
      await _chip(tester, 'technique');

      final SemanticsNode head = tester.getSemantics(
        find.descendant(
          of: _key('ideas-section-medium'),
          matching: find.text(l10n.ideasDifficultyMedium.toUpperCase()),
        ),
      );
      // ignore: deprecated_member_use
      expect(head.hasFlag(SemanticsFlag.isHeader), isTrue);
      handle.dispose();
    });

    testWidgets('search stays a flat list across every category', (
      WidgetTester tester,
    ) async {
      await pumpIdeas(tester, size: _phone);
      await tester.enterText(_key('ideas-search'), 'a');
      await tester.pumpAndSettle();

      expect(_heads(tester), isEmpty);
      expect(
        find.byWidgetPredicate((Widget w) {
          final Key? k = w.key;
          return k is ValueKey<String> && k.value.startsWith('ideas-see-all-');
        }),
        findsNothing,
      );
      // Rows keep their category label.
      expect(
        find.textContaining(
          l10n.ideasCategoryTechnique.toUpperCase(),
          findRichText: true,
        ),
        findsWidgets,
      );
      expect(
        _rowIds(tester)
            .map((String id) => IdeasEngine.byId(id)!.category)
            .toSet(),
        hasLength(greaterThan(1)),
      );
    });

    testWidgets('favourites stay a flat list', (WidgetTester tester) async {
      final AppScope scope = await pumpIdeas(tester, size: _phone);
      for (final String id in <String>['neon', 'one_color', 'halloween']) {
        await scope.ideaFavorites.toggle(id);
      }
      await tester.pumpAndSettle();
      await _chip(tester, 'favorites');

      expect(_heads(tester), isEmpty);
      expect(_rowIds(tester).toSet(), <String>{
        'neon',
        'one_color',
        'halloween',
      });
    });
  });

  group('no layout shift', () {
    for (final Locale locale in const <Locale>[Locale('en'), Locale('de')]) {
      testWidgets(
        'switching chips keeps the header area, ${locale.languageCode}',
        (WidgetTester tester) async {
          await pumpIdeas(
            tester,
            size: const Size(412, 900),
            locale: locale,
            today: _november,
          );
          Rect rectOf(Finder f) => tester.getRect(f);
          final Finder vertical = find
              .byWidgetPredicate(
                (Widget w) =>
                    w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .first;
          final Rect search = rectOf(_key('ideas-search'));
          final Rect chips = rectOf(find.byType(InkChipRow));

          /// Where the list starts: its first box, which sits one block
          /// under the chips (the header ends with them).
          double firstBoxTop() {
            final RenderSliverList list = tester.renderObject(
              find.byType(SliverList).first,
            );
            return list.firstChild!.localToGlobal(Offset.zero).dy;
          }

          final List<String> names = <String>[
            'favorites',
            for (final IdeaCategory c in IdeaCategory.values) c.name,
            'all',
          ];
          for (final String name in names) {
            // Scrolled down, so the chip has something to bring back to 0.
            tester.state<ScrollableState>(vertical).position.jumpTo(120);
            await tester.pumpAndSettle();
            await _chip(tester, name);
            expect(rectOf(_key('ideas-search')), search, reason: name);
            expect(rectOf(find.byType(InkChipRow)), chips, reason: name);
            expect(
              tester.state<ScrollableState>(vertical).position.pixels,
              0,
              reason: name,
            );
            expect(
              firstBoxTop(),
              chips.bottom + InkSpacing.block,
              reason: name,
            );
          }
        },
      );

      testWidgets('every section heading has the same height, '
          '${locale.languageCode}', (WidgetTester tester) async {
        await pumpIdeas(tester, size: _phone, locale: locale, today: _november);
        final Set<double> heights = <double>{};
        void collect() {
          for (final Element e
              in find
                  .byWidgetPredicate(
                    (Widget w) =>
                        w.key is ValueKey<String> &&
                        (w.key! as ValueKey<String>).value.startsWith(
                          'ideas-section-',
                        ),
                  )
                  .evaluate()) {
            heights.add(tester.getSize(find.byWidget(e.widget)).height);
          }
        }

        collect();
        for (final String name in <String>[
          'technique',
          'colorChallenge',
          'mood',
          'season',
        ]) {
          await _chip(tester, name);
          collect();
        }
        expect(heights, hasLength(1));
      });
    }
  });
}
