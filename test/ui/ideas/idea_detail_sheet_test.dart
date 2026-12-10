import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/ideas_engine.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/widgets/ink_sheet.dart';

import '../../support/l10n.dart';
import 'ideas_test_support.dart';

Finder _key(String key) => find.byKey(ValueKey<String>(key));

/// The idea whose summary is the longest in [t]'s language.
IdeaPreset _longestSummary(AppLocalizations t) => IdeasEngine.presets.reduce(
  (IdeaPreset a, IdeaPreset b) =>
      t.ideaSummary(a).length >= t.ideaSummary(b).length ? a : b,
);

/// Opens the sheet of idea [id]: the category chips scroll sideways on a
/// phone, so the chip is brought on screen before it is tapped.
Future<void> _openIdea(WidgetTester tester, String id) async {
  if (_key('ideas-preset-$id').evaluate().isEmpty) {
    final IdeaCategory category = IdeasEngine.byId(id)!.category;
    final Finder chip = _key('ideas-category-${category.name}');
    await revealChip(tester, chip);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
  }
  await showIdeaRow(tester, id);
  await tester.tap(_key('ideas-preset-$id'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  // The summary is the idea's description: it wraps, it is never cut with «…».
  for (final (Locale, AppLocalizations) lang in <(Locale, AppLocalizations)>[
    (const Locale('en'), l10n),
    (const Locale('es'), l10nEs),
    (const Locale('de'), l10nDe),
  ]) {
    for (final double scale in const <double>[1.0, 1.5]) {
      testWidgets(
        'the idea sheet shows the whole summary (${lang.$1}, text x$scale)',
        (WidgetTester tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pumpIdeas(tester, size: const Size(360, 740), locale: lang.$1);
          final IdeaPreset preset = _longestSummary(lang.$2);
          final String summary = lang.$2.ideaSummary(preset);

          await _openIdea(tester, preset.id);

          final Finder text = find.descendant(
            of: _key('ideas-detail-${preset.id}'),
            matching: find.text(summary),
          );
          expect(text, findsOneWidget);
          final Text widget = tester.widget<Text>(text);
          expect(widget.maxLines, isNull);
          expect(widget.overflow, isNot(TextOverflow.ellipsis));
          final RenderParagraph paragraph = tester
              .renderObject<RenderParagraph>(text);
          expect(paragraph.didExceedMaxLines, isFalse);
          // Nothing overflowed on the way (a failure would throw here).
          expect(tester.takeException(), isNull);
          // The sheet scrolls, so the end of the sheet is reachable.
          await tester.drag(
            _key('ideas-detail-${preset.id}'),
            const Offset(0, -600),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('the idea of the day shows its whole description', (
    WidgetTester tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpIdeas(
      tester,
      size: const Size(360, 740),
      locale: const Locale('de'),
    );
    final IdeaPreset featured = IdeasEngine.featuredFor(DateTime(2026, 10, 29));
    final Finder text = find.descendant(
      of: _key('ideas-featured-${featured.id}'),
      matching: find.text(l10nDe.ideaSummary(featured)),
    );
    expect(text, findsOneWidget);
    expect(tester.widget<Text>(text).maxLines, isNull);
    expect(
      tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'closing an idea sheet does not give the search field focus back',
    (WidgetTester tester) async {
      await pumpIdeas(tester, size: const Size(360, 740));
      final Finder field = find.descendant(
        of: _key('ideas-search'),
        matching: find.byType(EditableText),
      );

      // The field has the focus (and the keyboard) before an idea is opened.
      await tester.tap(_key('ideas-search'));
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);

      await _openIdea(tester, 'one_color');
      expect(_key('ideas-detail-one_color'), findsOneWidget);

      // Close the sheet.
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      expect(_key('ideas-detail-one_color'), findsNothing);

      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    },
  );

  // The sheet opens high enough for "Use in Palette" to be on view without
  // dragging, even for the idea with the longest title and summary.
  for (final (Locale, AppLocalizations) lang in <(Locale, AppLocalizations)>[
    (const Locale('en'), l10n),
    (const Locale('es'), l10nEs),
    (const Locale('de'), l10nDe),
    (const Locale('fr'), l10nFr),
    (const Locale('it'), l10nIt),
    (const Locale('pt'), l10nPt),
  ]) {
    testWidgets(
      '"Use in Palette" is on view when the sheet opens (${lang.$1})',
      (WidgetTester tester) async {
        await pumpIdeas(tester, size: const Size(360, 740), locale: lang.$1);
        final AppLocalizations t = lang.$2;
        int weight(IdeaPreset p) =>
            t.ideaTitle(p).length * 2 + t.ideaSummary(p).length;
        final IdeaPreset preset = IdeasEngine.presets.reduce(
          (IdeaPreset a, IdeaPreset b) => weight(a) >= weight(b) ? a : b,
        );

        await _openIdea(tester, preset.id);

        final Rect sheet = tester.getRect(find.byType(InkSheet));
        final Rect button = tester.getRect(_key('ideas-apply-${preset.id}'));
        expect(button.bottom, lessThanOrEqualTo(sheet.bottom + 0.5));
        expect(button.top, greaterThanOrEqualTo(sheet.top));
      },
    );
  }

  // The title has the whole row: no word of it breaks inside (the heart and
  // the "⋯" menu sit below it, on the meta line's row).
  for (final (Locale, AppLocalizations) lang in <(Locale, AppLocalizations)>[
    (const Locale('en'), l10n),
    (const Locale('es'), l10nEs),
    (const Locale('de'), l10nDe),
    (const Locale('fr'), l10nFr),
    (const Locale('it'), l10nIt),
    (const Locale('pt'), l10nPt),
  ]) {
    for (final double scale in const <double>[1.0, 1.5]) {
      testWidgets(
        'the idea title never breaks inside a word (${lang.$1}, text x$scale)',
        (WidgetTester tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pumpIdeas(tester, size: const Size(360, 740), locale: lang.$1);
          final AppLocalizations t = lang.$2;
          double longestWord(IdeaPreset p) => t
              .ideaTitle(p)
              .split(RegExp(r'(?<=-)|\s+'))
              .map((String w) => w.length)
              .reduce((int a, int b) => a > b ? a : b)
              .toDouble();
          final IdeaPreset preset = IdeasEngine.presets.reduce(
            (IdeaPreset a, IdeaPreset b) =>
                longestWord(a) >= longestWord(b) ? a : b,
          );

          await _openIdea(tester, preset.id);

          final Finder title = find.descendant(
            of: _key('ideas-detail-${preset.id}'),
            matching: find.text(t.ideaTitle(preset)),
          );
          expect(title, findsOneWidget);
          final RenderParagraph paragraph = tester
              .renderObject<RenderParagraph>(title);
          final Rect titleRect = tester.getRect(title);
          // Every word fits in a line of the title on its own.
          for (final String word
              in t.ideaTitle(preset).split(RegExp(r'(?<=-)|\s+'))) {
            final TextPainter painter = TextPainter(
              text: TextSpan(text: word, style: paragraph.text.style),
              textDirection: TextDirection.ltr,
              textScaler: paragraph.textScaler,
            )..layout();
            expect(
              painter.width,
              lessThanOrEqualTo(titleRect.width + 0.5),
              reason: '"$word" must fit in the title width',
            );
          }
          // The heart and the menu are below the title, not beside it.
          final Rect menu = tester.getRect(_key('ideas-overflow-${preset.id}'));
          expect(menu.top, greaterThanOrEqualTo(titleRect.bottom - 0.5));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  // The same concept has one name in Ideas and in the palette type picker.
  for (final (Locale, AppLocalizations) lang in <(Locale, AppLocalizations)>[
    (const Locale('en'), l10n),
    (const Locale('es'), l10nEs),
    (const Locale('de'), l10nDe),
    (const Locale('fr'), l10nFr),
    (const Locale('it'), l10nIt),
    (const Locale('pt'), l10nPt),
  ]) {
    test('split complement has one name in Ideas and Palette (${lang.$1})', () {
      expect(
        lang.$2.ideasSplitComplementTitle,
        lang.$2.modeLabel(PaletteMode.splitComplementary),
      );
    });
  }
}
