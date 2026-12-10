import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/icons/ink_icons.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_entry_card.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_entry_slot.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_colors.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_page.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
import 'package:ink_lab/ui/pages/settings/settings_page.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/widgets/ink_chip.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

const List<Locale> _locales = <Locale>[
  Locale('es'),
  Locale('en'),
  Locale('de'),
  Locale('fr'),
  Locale('it'),
  Locale('pt'),
];

typedef _Case = ({String name, Size size, double scale});

const List<_Case> _cases = <_Case>[
  (name: 'phone 1.3x', size: Size(412, 915), scale: 1.3),
  (name: 'phone 1.6x', size: Size(412, 915), scale: 1.6),
  (name: 'small phone 1.3x', size: Size(320, 640), scale: 1.3),
  (name: 'landscape 1.3x', size: Size(915, 412), scale: 1.3),
  (name: 'tablet', size: Size(834, 1112), scale: 1),
  (name: 'tablet landscape 1.3x', size: Size(1112, 834), scale: 1.3),
];

Future<AppScope> _pumpSwatches(
  WidgetTester tester,
  PageTrySession session, {
  Locale locale = const Locale('en'),
  double textScale = 1,
  Size size = const Size(412, 915),
  bool hidden = false,
}) => pumpPageTry(
  tester,
  session,
  locale: locale,
  textScale: textScale,
  size: size,
  settingsState: AppSettingsState(pageTryEntryHidden: hidden),
  home: const Scaffold(body: SwatchesPage()),
);

Future<AppScope> _pumpSettings(
  WidgetTester tester,
  PageTrySession session, {
  Locale locale = const Locale('en'),
  double textScale = 1,
  Size size = const Size(412, 915),
}) => pumpPageTry(
  tester,
  session,
  locale: locale,
  textScale: textScale,
  size: size,
  home: const Scaffold(body: SettingsPage()),
);

Finder get _card => find.byKey(PageTryEntryCard.cardKey);
Finder get _close => find.byKey(PageTryEntryCard.closeKey);

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  group('closing the card on the Swatches tab', () {
    testWidgets('the card has a 48 dp close button with a tooltip', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = PageTrySession.shared = fakeSession();
      addTearDown(session.dispose);
      await _pumpSwatches(tester, session);
      expect(_card, findsOneWidget);
      expect(_close, findsOneWidget);
      expect(tester.getSize(_close), const Size(48, 48));
      expect(
        find.descendant(
          of: _close,
          matching: find.byWidgetPredicate(
            (Widget w) => w is InkIcon && w.icon == InkIcons.x,
          ),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip(l10n.pageTryEntryClose), findsOneWidget);
      // Inside the card, never over its button.
      final Rect card = tester.getRect(_card);
      final Rect close = tester.getRect(_close);
      expect(card.contains(close.topLeft), isTrue);
      expect(card.contains(close.bottomRight - const Offset(1, 1)), isTrue);
      expect(
        tester
            .getRect(_close)
            .overlaps(tester.getRect(find.byKey(PageTryEntryCard.buttonKey))),
        isFalse,
      );
    });

    testWidgets('X hides the card, saves it and says where to find it', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = PageTrySession.shared = fakeSession();
      addTearDown(session.dispose);
      final AppScope scope = await _pumpSwatches(tester, session);
      expect(scope.settings.pageTryEntryHidden, isFalse);

      await tester.tap(_close);
      await tester.pumpAndSettle();

      expect(_card, findsNothing);
      expect(scope.settings.pageTryEntryHidden, isTrue);
      expect(scope.settings.state.pageTryEntryHidden, isTrue);
      expect(
        find.text('You can find it in Settings › Try on a page'),
        findsOneWidget,
      );
      expect(find.text(l10n.pageTryUndo), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('the flag is stored, restored and survives a new launch', () async {
      final InMemoryKeyValueStore store = InMemoryKeyValueStore();
      final StoredAppSettingsRepository repo = StoredAppSettingsRepository(
        store,
      );
      await repo.load();
      expect(repo.pageTryEntryHidden, isFalse);
      await repo.setPageTryEntryHidden(true);
      expect(await store.getBool('page_try_entry_hidden'), isTrue);

      final StoredAppSettingsRepository reopened = StoredAppSettingsRepository(
        store,
      );
      await reopened.load();
      expect(reopened.pageTryEntryHidden, isTrue);

      await reopened.setPageTryEntryHidden(false);
      final StoredAppSettingsRepository again = StoredAppSettingsRepository(
        store,
      );
      await again.load();
      expect(again.pageTryEntryHidden, isFalse);
    });

    testWidgets('with the flag set at launch there is no card', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = PageTrySession.shared = fakeSession();
      addTearDown(session.dispose);
      await _pumpSwatches(tester, session, hidden: true);
      expect(_card, findsNothing);
      // A slot without a card has no height: the viewport counts it offstage.
      expect(
        find.byKey(PageTryEntrySlot.slotKey, skipOffstage: false),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Undo shows the card again and clears the flag', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = PageTrySession.shared = fakeSession();
      addTearDown(session.dispose);
      final AppScope scope = await _pumpSwatches(tester, session);
      await tester.tap(_close);
      await tester.pumpAndSettle();
      expect(_card, findsNothing);

      await tester.tap(find.text(l10n.pageTryUndo));
      await tester.pumpAndSettle();

      expect(_card, findsOneWidget);
      expect(scope.settings.pageTryEntryHidden, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('only the card and its room go: the chips do not move', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = PageTrySession.shared = fakeSession();
      addTearDown(session.dispose);
      await _pumpSwatches(tester, session);
      final Finder chip = find.widgetWithText(InkChip, l10n.swatchesAllFilter);
      final Rect chipBefore = tester.getRect(chip);
      await tester.tap(_close);
      await tester.pumpAndSettle();
      expect(tester.getRect(chip), chipBefore);
    });

    testWidgets('the card goes at once when the system asks for no motion', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = PageTrySession.shared = fakeSession();
      addTearDown(session.dispose);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await _pumpSwatches(tester, session);
      await tester.tap(_close);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(_card, findsNothing);
    });
  });

  group('the notice names the real screens in every language', () {
    for (final Locale locale in _locales) {
      testWidgets(locale.languageCode, (WidgetTester tester) async {
        final PageTrySession session = PageTrySession.shared = fakeSession();
        addTearDown(session.dispose);
        await _pumpSwatches(tester, session, locale: locale);
        final AppLocalizations t = lookupAppLocalizations(locale);
        await tester.tap(_close);
        await tester.pumpAndSettle();
        final String path = '${t.settingsTitle} › ${t.pageTryTitle}';
        expect(PageTryEntrySlot.settingsPath(t), path);
        expect(find.text(t.pageTryEntryHiddenNotice(path)), findsOneWidget);
        expect(find.byType(SnackBarAction), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    test('the paths in Spanish and English', () {
      final AppLocalizations es = lookupAppLocalizations(const Locale('es'));
      final AppLocalizations en = lookupAppLocalizations(const Locale('en'));
      expect(
        PageTryEntrySlot.settingsPath(es),
        'Ajustes › Probar en una página',
      );
      expect(PageTryEntrySlot.settingsPath(en), 'Settings › Try on a page');
      expect(
        es.pageTryEntryHiddenNotice(PageTryEntrySlot.settingsPath(es)),
        'Puedes encontrarlo en Ajustes › Probar en una página',
      );
    });
  });

  group('the card with its close button has the same height everywhere', () {
    for (final _Case c in _cases) {
      testWidgets('${c.name}: six languages, nothing overflows', (
        WidgetTester tester,
      ) async {
        final Map<String, double> heights = <String, double>{};
        for (final Locale locale in _locales) {
          final PageTrySession session = fakeSession();
          addTearDown(session.dispose);
          await _pumpSwatches(
            tester,
            session,
            locale: locale,
            textScale: c.scale,
            size: c.size,
          );
          expect(tester.takeException(), isNull, reason: locale.languageCode);
          heights[locale.languageCode] = tester.getSize(_card).height;
          expect(tester.getSize(_close), const Size(48, 48));
          // The title stops short of the close button.
          final Finder title = find.text(
            lookupAppLocalizations(locale).pageTryEntryTitle,
          );
          expect(
            tester.getRect(title).right,
            lessThanOrEqualTo(tester.getRect(_close).left + 0.5),
            reason: '${locale.languageCode}: ${c.name}',
          );
          await tester.pumpWidget(const SizedBox());
        }
        expect(heights.values.toSet().length, 1, reason: '${c.name}: $heights');
      });
    }

    testWidgets('the close button works at 1.3x', (WidgetTester tester) async {
      final PageTrySession session = fakeSession();
      addTearDown(session.dispose);
      await _pumpSwatches(tester, session, textScale: 1.3);
      await tester.tap(_close);
      await tester.pumpAndSettle();
      expect(_card, findsNothing);
    });
  });

  group('the row of Settings', () {
    testWidgets(
      'has no leading icon, like the rest of the group, and opens the page',
      (WidgetTester tester) async {
        final PageTrySession session = PageTrySession.shared = fakeSession();
        addTearDown(session.dispose);
        await _pumpSettings(tester, session);
        final Finder row = find.byKey(SettingsPage.tryPageRowKey);
        expect(row, findsOneWidget);
        expect(
          find.descendant(of: row, matching: find.text(l10n.pageTryTitle)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: row,
            matching: find.text(l10n.pageTryToolsRowHint),
          ),
          findsOneWidget,
        );
        // Only the chevron: no glyph before the text, like the rest of the group.
        final Iterable<InkIcons> icons = tester
            .widgetList<InkIcon>(
              find.descendant(of: row, matching: find.byType(InkIcon)),
            )
            .map((InkIcon i) => i.icon);
        expect(icons, <InkIcons>[InkIcons.chevronRight]);
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(find.byType(PageTryPage), findsOneWidget);
        expect(session.source, PageTrySource.mine);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(PageTryPage), findsNothing);
      },
    );

    for (final _Case c in _cases) {
      testWidgets('${c.name}: the row fits in six languages', (
        WidgetTester tester,
      ) async {
        for (final Locale locale in _locales) {
          final PageTrySession session = fakeSession();
          addTearDown(session.dispose);
          await _pumpSettings(
            tester,
            session,
            locale: locale,
            textScale: c.scale,
            size: c.size,
          );
          expect(tester.takeException(), isNull, reason: locale.languageCode);
          final Finder row = find.byKey(SettingsPage.tryPageRowKey);
          expect(row, findsOneWidget);
          // Same width as the row above it: it takes the whole group.
          expect(
            tester.getSize(row).width,
            tester
                .getSize(
                  find.byKey(const ValueKey<String>('settings-setup-again')),
                )
                .width,
          );
          await tester.pumpWidget(const SizedBox());
        }
      });
    }
  });
}
