import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/ideas_engine.dart';
import 'package:ink_lab/ui/pages/ideas/idea_detail_sheet.dart';
import 'package:ink_lab/ui/widgets/palette_strip.dart';

import '../../support/l10n.dart';
import 'ideas_test_support.dart';

Finder _key(String key) => find.byKey(ValueKey<String>(key));

/// The keys of the idea rows on screen, top to bottom.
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

/// The ideas of one difficulty of Techniques, in the order of the tab.
List<IdeaPreset> _techniques(IdeaDifficulty difficulty) => IdeasEngine.presets
    .where(
      (IdeaPreset p) =>
          p.category == IdeaCategory.technique && p.difficulty == difficulty,
    )
    .toList();

Future<void> _openCategory(WidgetTester tester, String name) async {
  final Finder chip = _key('ideas-category-$name');
  await revealChip(tester, chip);
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('a category builds only the rows about to be shown', (
    WidgetTester tester,
  ) async {
    await pumpIdeas(tester, size: const Size(360, 740));
    await _openCategory(tester, 'technique');

    // The first section (Easy) holds 18 ideas: a phone shows a handful of
    // them, and the rest of the section is far below the fold.
    final List<IdeaPreset> easy = _techniques(IdeaDifficulty.easy);
    expect(easy.length, greaterThan(12));
    final String lastOfTheSection = easy.last.id;

    final List<String> ids = _rowIds(tester);
    expect(ids, isNotEmpty);
    expect(ids.first, 'smooth_fill');
    expect(
      ids,
      isNot(contains(lastOfTheSection)),
      reason: 'the rows below the screen are not built',
    );
    expect(ids.length, lessThan(easy.length));
  });

  testWidgets('scrolling down builds the rows below, in order', (
    WidgetTester tester,
  ) async {
    await pumpIdeas(tester, size: const Size(360, 740));
    await _openCategory(tester, 'technique');

    final List<IdeaPreset> easy = _techniques(IdeaDifficulty.easy);
    final String last = easy.last.id;
    expect(_key('ideas-preset-$last'), findsNothing);

    await tester.scrollUntilVisible(
      _key('ideas-preset-$last'),
      300,
      scrollable: find
          .byWidgetPredicate(
            (Widget w) =>
                w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.pumpAndSettle();

    expect(_key('ideas-preset-$last'), findsOneWidget);
    // Still the same order: what is on screen is a run of the tab.
    final List<IdeaPreset> tab = <IdeaPreset>[
      for (final IdeaDifficulty difficulty in IdeaDifficulty.values)
        ..._techniques(difficulty),
    ];
    final List<String> ids = _rowIds(tester);
    final List<int> positions = <int>[
      for (final String id in ids) tab.indexWhere((p) => p.id == id),
    ];
    expect(positions, everyElement(greaterThanOrEqualTo(0)));
    expect(positions, <int>[...positions]..sort());
  });

  testWidgets('a tablet still lays the rows out in columns', (
    WidgetTester tester,
  ) async {
    await pumpIdeas(tester, size: const Size(1280, 900));
    await _openCategory(tester, 'technique');

    final List<String> ids = _rowIds(tester);
    expect(ids.length, greaterThanOrEqualTo(2));
    final Rect first = tester.getRect(_key('ideas-preset-${ids[0]}'));
    final Rect second = tester.getRect(_key('ideas-preset-${ids[1]}'));
    // Two columns: the second row sits beside the first, not under it.
    expect(second.top, moreOrLessEquals(first.top, epsilon: 0.5));
    expect(second.left, greaterThan(first.left));
  });

  testWidgets('the sheet of a row shows the markers of its strip', (
    WidgetTester tester,
  ) async {
    await pumpIdeas(tester, size: const Size(360, 740));
    await _openCategory(tester, 'technique');

    final String id = _rowIds(tester).first;
    final List<String> strip = tester
        .widget<PaletteStrip>(
          find.descendant(
            of: _key('ideas-preset-$id'),
            matching: find.byType(PaletteStrip),
          ),
        )
        .colors;

    await tester.tap(_key('ideas-preset-$id'));
    await tester.pumpAndSettle();

    final IdeaDetailSheet sheet = tester.widget<IdeaDetailSheet>(
      find.byType(IdeaDetailSheet),
    );
    expect(
      <String>[for (final s in sheet.initial.palette) s.color.hex],
      strip,
      reason: 'the plan of a row already shown is kept',
    );
  });
}
