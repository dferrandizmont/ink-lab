import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/icons/ink_icons.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_colors.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_entry_card.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_page.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
import 'package:ink_lab/ui/pages/palette/palette_result_header.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_chip.dart';
import 'package:ink_lab/ui/widgets/ink_overflow_menu.dart';

import '../../support/l10n.dart';
import '../palette/palette_test_support.dart';
import 'page_try_test_support.dart';

const List<Locale> _locales = <Locale>[
  Locale('es'),
  Locale('en'),
  Locale('de'),
  Locale('fr'),
  Locale('it'),
  Locale('pt'),
];

Future<void> _pumpSwatches(
  WidgetTester tester,
  PageTrySession session, {
  Locale locale = const Locale('en'),
  double textScale = 1,
  bool dark = false,
  Size size = const Size(412, 915),
}) => pumpPageTry(
  tester,
  session,
  locale: locale,
  textScale: textScale,
  dark: dark,
  size: size,
  home: const Scaffold(body: SwatchesPage()),
);

Size _card(WidgetTester tester) =>
    tester.getSize(find.byKey(PageTryEntryCard.cardKey));

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  testWidgets('the Swatches card opens the page with the own markers', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = PageTrySession.shared = fakeSession();
    addTearDown(session.dispose);
    await _pumpSwatches(tester, session);
    // The first thing under the title block, at the top of the tab.
    expect(find.byKey(PageTryEntryCard.cardKey), findsOneWidget);
    expect(find.text(l10n.pageTryEntryTitle), findsOneWidget);
    expect(find.text(l10n.pageTryEntryButton), findsOneWidget);

    await tester.tap(find.byKey(PageTryEntryCard.buttonKey));
    await settle(tester, () => find.byType(PageTryPage).evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(session.source, PageTrySource.mine);
    expect(find.byType(PageTryPage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(PageTryPage), findsNothing);
  });

  group('the card has the same height whatever the language', () {
    for (final double scale in <double>[1, 1.3, 1.6]) {
      testWidgets('at ${scale}x', (WidgetTester tester) async {
        final Map<String, double> heights = <String, double>{};
        for (final Locale locale in _locales) {
          final PageTrySession session = fakeSession();
          addTearDown(session.dispose);
          await _pumpSwatches(
            tester,
            session,
            locale: locale,
            textScale: scale,
          );
          heights[locale.languageCode] = _card(tester).height;
          final double top = tester.getTopLeft(find.byType(SwatchesPage)).dy;
          expect(top, 0);
          // Nothing of the card is cut: the hint and the title fit the room
          // that is reserved for them.
          final Finder texts = find.descendant(
            of: find.byKey(PageTryEntryCard.cardKey),
            matching: find.byType(RichText),
          );
          for (final Element element in texts.evaluate()) {
            final RenderObject render = element.renderObject!;
            if (render is RenderParagraph) {
              expect(
                render.didExceedMaxLines,
                isFalse,
                reason:
                    '${locale.languageCode} at ${scale}x cuts '
                    '"${render.text.toPlainText()}"',
              );
            }
          }
          await tester.pumpWidget(const SizedBox());
        }
        expect(heights.values.toSet().length, 1, reason: '$heights');
      });
    }
  });

  testWidgets('the card keeps its height in the dark theme and in landscape', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await _pumpSwatches(tester, session, locale: const Locale('es'));
    final double portrait = _card(tester).height;
    await _pumpSwatches(
      tester,
      session,
      locale: const Locale('es'),
      dark: true,
    );
    expect(_card(tester).height, portrait);
    // Landscape: wide enough for the rail, and short.
    await _pumpSwatches(
      tester,
      session,
      locale: const Locale('es'),
      size: const Size(915, 412),
    );
    expect(find.byKey(PageTryEntryCard.cardKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the feature has one icon, the image, in the card and in Palette',
    (WidgetTester tester) async {
      final PageTrySession session = PageTrySession.shared = fakeSession();
      addTearDown(session.dispose);
      await _pumpSwatches(tester, session);
      InkIcons iconOf(Finder button) => tester
          .widget<InkIcon>(
            find.descendant(of: button, matching: find.byType(InkIcon)).first,
          )
          .icon;
      expect(iconOf(find.byKey(PageTryEntryCard.buttonKey)), InkIcons.image);
      await tester.pumpWidget(const SizedBox());
      await pumpPalette(tester);
      await chooseBase(tester, 'B08');
      expect(iconOf(key('palette-try-page')), InkIcons.image);
    },
  );

  testWidgets('there are 16 between the chips and the card', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = PageTrySession.shared = fakeSession();
    addTearDown(session.dispose);
    for (final double scale in <double>[1, 1.3]) {
      await _pumpSwatches(tester, session, textScale: scale);
      // The chips are 36 high inside their 44 hit area.
      final Rect chip = tester.getRect(
        find.widgetWithText(InkChip, l10n.swatchesAllFilter),
      );
      final double chipBottom = chip.center.dy + 18;
      expect(
        tester.getTopLeft(find.byKey(PageTryEntryCard.cardKey)).dy - chipBottom,
        moreOrLessEquals(16),
        reason: 'at ${scale}x',
      );
    }
  });

  group('the Palette title row is the same in every language', () {
    // The longest model name an AI result can carry, with the badge on.
    const String model = 'anthropic/claude-sonnet-long-model-name';
    for (final double scale in <double>[1, 1.3]) {
      testWidgets('at ${scale}x, with and without the AI badge', (
        WidgetTester tester,
      ) async {
        for (final bool ai in <bool>[false, true]) {
          final Map<String, Size> rows = <String, Size>{};
          final Map<String, Size> buttons = <String, Size>{};
          for (final Locale locale in _locales) {
            final AppLocalizations t = lookupAppLocalizations(locale);
            tester.view.physicalSize = const Size(360, 800);
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);
            await tester.pumpWidget(
              MaterialApp(
                locale: locale,
                localizationsDelegates: testLocalizationsDelegates,
                supportedLocales: testSupportedLocales,
                theme: AppTheme.light(),
                builder: (BuildContext context, Widget? child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: Scaffold(
                  body: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: PaletteResultHeader(
                      title: t.paletteResultTitle(5),
                      aiLabel: ai
                          ? t.aiResultLabel(model, aiCount: 3, total: 4)
                          : null,
                      menuItems: const <InkMenuItem>[],
                      onTryOnPage: () {},
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final String code = locale.languageCode;
            rows[code] = tester.getSize(find.byType(PaletteResultHeader));
            buttons[code] = tester.getSize(key('palette-try-page'));
            // The title is one line: its box is one line of `section` high.
            final Finder title = find.text(t.paletteResultTitle(5));
            expect(
              tester.getSize(title).height,
              lessThanOrEqualTo(24 * scale + 0.5),
              reason: '$code at ${scale}x wraps its title',
            );
            expect(tester.takeException(), isNull, reason: code);
          }
          for (final Locale locale in _locales) {
            final String code = locale.languageCode;
            expect(
              rows[code],
              rows['es'],
              reason: '$code at ${scale}x (AI badge: $ai): $rows',
            );
            expect(buttons[code], buttons['es'], reason: '$code: $buttons');
          }
        }
      });
    }
  });

  testWidgets('the Palette button is there with the result and opens it', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = PageTrySession.shared = fakeSession();
    addTearDown(session.dispose);
    await pumpPalette(tester);
    expect(key('palette-try-page'), findsNothing);
    final Offset baseBefore = tester.getTopLeft(key('palette-base-field'));

    await chooseBase(tester, 'B08');
    expect(key('palette-try-page'), findsOneWidget);
    expect(find.text(l10n.pageTryEntryButton), findsWidgets);
    // Nothing above the result moved when it came, and the button is in the
    // title row of the result, as high as the "⋯" beside it.
    expect(tester.getTopLeft(key('palette-base-field')), baseBefore);
    expect(
      tester.getRect(key('palette-try-page')).center.dy,
      moreOrLessEquals(tester.getRect(key('palette-overflow')).center.dy),
    );

    // It stays where it is while the result changes without changing size.
    final Rect buttonBefore = tester.getRect(key('palette-try-page'));
    final Offset saveBefore = tester.getTopLeft(key('palette-save-slot'));
    await tester.tap(key('palette-regenerate'));
    await tester.pumpAndSettle();
    expect(tester.getRect(key('palette-try-page')), buttonBefore);
    expect(tester.getTopLeft(key('palette-save-slot')), saveBefore);

    await tester.tap(key('palette-try-page'));
    await tester.pumpAndSettle();
    expect(find.byType(PageTryPage), findsOneWidget);
    expect(session.source, PageTrySource.palette);
    expect(session.palette!.colors.first.newCode, 'B08');
  });

  testWidgets('at large text the Palette button keeps its icon and its row', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = PageTrySession.shared = fakeSession();
    addTearDown(session.dispose);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await pumpPalette(tester);
    await chooseBase(tester, 'B08');
    final Finder button = key('palette-try-page');
    expect(button, findsOneWidget);
    expect(find.text(l10n.pageTryEntryButton), findsNothing);
    expect(
      tester.getRect(button).center.dy,
      moreOrLessEquals(tester.getRect(key('palette-overflow')).center.dy),
    );
    expect(tester.getSize(button).width, 44);
    expect(tester.takeException(), isNull);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(PageTryPage), findsOneWidget);
  });
}
