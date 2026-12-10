import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/match/match_page.dart';
import 'package:ink_lab/ui/pages/onboarding/onboarding_page.dart';
import 'package:ink_lab/ui/pages/palette/palette_page.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/shell/app_shell.dart';
import 'package:ink_lab/ui/shell/app_shortcuts.dart';
import 'package:quick_actions/quick_actions.dart';

import '../../support/l10n.dart';

/// A stand-in for the platform plugin: records what the app publishes and lets
/// a test play the user using a shortcut.
class FakeQuickActions implements QuickActions {
  FakeQuickActions({this.launchType, this.fail = false});

  /// The shortcut that launched the app: handed over from `initialize`, as the
  /// plugin does on a cold start.
  final String? launchType;

  /// Makes every call throw, like a platform without shortcuts.
  final bool fail;

  QuickActionHandler? handler;
  final List<List<ShortcutItem>> published = <List<ShortcutItem>>[];
  int clears = 0;

  /// The titles of the last published list, or `null` before any.
  List<String>? get lastTitles => published.isEmpty
      ? null
      : <String>[for (final ShortcutItem i in published.last) i.localizedTitle];

  /// The user taps a shortcut while the app runs.
  void tap(String type) => handler!(type);

  @override
  Future<void> initialize(QuickActionHandler handler) async {
    if (fail) throw StateError('no plugin');
    this.handler = handler;
    if (launchType != null) handler(launchType!);
  }

  @override
  Future<void> setShortcutItems(List<ShortcutItem> items) async {
    if (fail) throw StateError('no plugin');
    published.add(items);
  }

  @override
  Future<void> clearShortcutItems() async {
    if (fail) throw StateError('no plugin');
    clears++;
  }
}

AppScope _scope(FakeQuickActions fake, {AppSettingsState? settingsState}) =>
    AppScope.inMemory(
      markers: MarkerRepository(
        loadAsset: (String path) => File(path).readAsStringSync(),
      ),
      settingsState: settingsState,
      child: InkLabApp(
        shortcutsService: AppShortcutsService(quickActions: fake),
      ),
    );

Future<AppScope> _pump(
  WidgetTester tester,
  FakeQuickActions fake, {
  AppSettingsState? settingsState,
  List<Locale> device = const <Locale>[Locale('en', 'US')],
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  useDeviceLocales(tester, device);
  final AppScope scope = _scope(fake, settingsState: settingsState);
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

void main() {
  setUp(() => appShortcutRequest.value = null);
  tearDown(() {
    appShortcutRequest.value = null;
    swatchesSearchFocus.unfocus();
  });

  group('the shortcut types', () {
    test('each type maps to its shortcut and its tab', () {
      expect(AppShortcut.fromType('match_colour'), AppShortcut.match);
      expect(AppShortcut.fromType('new_palette'), AppShortcut.newPalette);
      expect(
        AppShortcut.fromType('search_swatches'),
        AppShortcut.searchSwatches,
      );
      expect(AppShortcut.match.destinationId, 'Match');
      expect(AppShortcut.newPalette.destinationId, 'Palette');
      expect(AppShortcut.searchSwatches.destinationId, 'Swatches');
    });

    test('every shortcut names a destination of the shell', () {
      final Set<String> ids = <String>{
        for (final AppDestination d in appDestinations) d.id,
      };
      for (final AppShortcut shortcut in AppShortcut.values) {
        expect(ids, contains(shortcut.destinationId));
      }
    });

    test('types are unique and an unknown one maps to nothing', () {
      expect(
        AppShortcut.values.map((AppShortcut s) => s.type).toSet(),
        hasLength(AppShortcut.values.length),
      );
      expect(AppShortcut.fromType('old_shortcut'), isNull);
      expect(AppShortcut.fromType(''), isNull);
      expect(AppShortcut.fromType(null), isNull);
    });
  });

  group('the service', () {
    test('publishes the three shortcuts in the given language', () async {
      final Map<String, List<String>> expected = <String, List<String>>{
        'en': <String>['Match a colour', 'New palette', 'Search swatches'],
        'es': <String>['Emparejar un color', 'Nueva paleta', 'Buscar muestras'],
        'de': <String>['Farbe abgleichen', 'Neue Palette', 'Farbmuster suchen'],
        'fr': <String>[
          'Associer une couleur',
          'Nouvelle palette',
          'Chercher un nuancier',
        ],
        'pt': <String>['Comparar uma cor', 'Nova paleta', 'Pesquisar amostras'],
        'it': <String>['Abbina un colore', 'Nuova palette', 'Cerca campioni'],
      };
      for (final MapEntry<String, List<String>> e in expected.entries) {
        final FakeQuickActions fake = FakeQuickActions();
        await AppShortcutsService(quickActions: fake)
            .publish(lookupAppLocalizations(Locale(e.key)));
        expect(fake.lastTitles, e.value, reason: e.key);
        expect(fake.published.single.map((ShortcutItem i) => i.type), <String>[
          'match_colour',
          'new_palette',
          'search_swatches',
        ]);
      }
    });

    test('the icons are Android drawables; iOS gets none', () async {
      final FakeQuickActions android = FakeQuickActions();
      await AppShortcutsService(
        quickActions: android,
        useIcons: true,
      ).publish(l10n);
      expect(android.published.single.map((ShortcutItem i) => i.icon), <String>[
        'ic_shortcut_match',
        'ic_shortcut_palette',
        'ic_shortcut_search',
      ]);
      final FakeQuickActions ios = FakeQuickActions();
      await AppShortcutsService(
        quickActions: ios,
        useIcons: false,
      ).publish(l10n);
      expect(
        ios.published.single.map((ShortcutItem i) => i.icon),
        everyElement(isNull),
      );
    });

    test('every Android icon exists as a drawable', () {
      for (final AppShortcut shortcut in AppShortcut.values) {
        expect(
          File('android/app/src/main/res/drawable/${shortcut.androidIcon}.xml')
              .existsSync(),
          isTrue,
          reason: shortcut.androidIcon,
        );
      }
    });

    test('unknown types from the platform are dropped', () async {
      final FakeQuickActions fake = FakeQuickActions();
      final List<AppShortcut> seen = <AppShortcut>[];
      await AppShortcutsService(quickActions: fake).start(seen.add);
      fake.tap('old_shortcut');
      fake.tap('new_palette');
      expect(seen, <AppShortcut>[AppShortcut.newPalette]);
    });

    test('a failing plugin is swallowed', () async {
      final AppShortcutsService service = AppShortcutsService(
        quickActions: FakeQuickActions(fail: true),
      );
      await service.start((AppShortcut _) {});
      await service.publish(l10n);
      await service.clear();
    });

    test('with no plugin (desktop, tests) it does nothing', () async {
      final AppShortcutsService service = AppShortcutsService();
      expect(service.enabled, isFalse);
      await service.start((AppShortcut _) {});
      await service.publish(l10n);
      await service.clear();
    });
  });

  group('the app', () {
    testWidgets('publishes the labels in the language of the device', (
      WidgetTester tester,
    ) async {
      final FakeQuickActions fake = FakeQuickActions();
      await _pump(tester, fake, device: const <Locale>[Locale('es', 'ES')]);
      expect(fake.published, hasLength(1));
      expect(fake.lastTitles, <String>[
        'Emparejar un color',
        'Nueva paleta',
        'Buscar muestras',
      ]);
    });

    testWidgets('publishes again when the user changes the language', (
      WidgetTester tester,
    ) async {
      final FakeQuickActions fake = FakeQuickActions();
      final AppScope scope = await _pump(tester, fake);
      expect(fake.lastTitles?.first, 'Match a colour');
      expect(fake.published, hasLength(1));

      await scope.settings.setLanguage(AppLanguage.german);
      await tester.pumpAndSettle();
      expect(fake.published, hasLength(2));
      expect(fake.lastTitles, <String>[
        'Farbe abgleichen',
        'Neue Palette',
        'Farbmuster suchen',
      ]);

      // A change that is not the language leaves the shortcuts alone.
      await scope.settings.setLanguage(AppLanguage.german);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abgleich').first);
      await tester.pumpAndSettle();
      expect(fake.published, hasLength(2));

      await scope.settings.setLanguage(AppLanguage.system);
      await tester.pumpAndSettle();
      expect(fake.published, hasLength(3));
      expect(fake.lastTitles?.first, 'Match a colour');
    });

    testWidgets('"Match a colour" opens the Match tab', (
      WidgetTester tester,
    ) async {
      final FakeQuickActions fake = FakeQuickActions();
      await _pump(tester, fake);
      expect(find.byKey(MatchPage.pageKey), findsNothing);

      fake.tap('match_colour');
      await tester.pumpAndSettle();
      expect(find.byKey(MatchPage.pageKey), findsOneWidget);
      expect(find.byKey(SwatchesPage.pageKey), findsNothing);
      expect(appShortcutRequest.value, isNull);
    });

    testWidgets('"New palette" opens the Palette tab', (
      WidgetTester tester,
    ) async {
      final FakeQuickActions fake = FakeQuickActions();
      await _pump(tester, fake);

      fake.tap('new_palette');
      await tester.pumpAndSettle();
      expect(find.byKey(PalettePage.pageKey), findsOneWidget);
      expect(find.byKey(SwatchesPage.pageKey), findsNothing);
    });

    testWidgets('"Search swatches" opens Swatches with the search focused', (
      WidgetTester tester,
    ) async {
      final FakeQuickActions fake = FakeQuickActions();
      await _pump(tester, fake);
      fake.tap('match_colour');
      await tester.pumpAndSettle();
      expect(find.byKey(MatchPage.pageKey), findsOneWidget);
      expect(swatchesSearchFocus.hasFocus, isFalse);

      fake.tap('search_swatches');
      await tester.pumpAndSettle();
      expect(find.byKey(SwatchesPage.pageKey), findsOneWidget);
      expect(find.byKey(MatchPage.pageKey), findsNothing);
      expect(swatchesSearchFocus.hasFocus, isTrue);
    });

    testWidgets('"Search swatches" works when Swatches is already open', (
      WidgetTester tester,
    ) async {
      final FakeQuickActions fake = FakeQuickActions();
      await _pump(tester, fake);
      expect(find.byKey(SwatchesPage.pageKey), findsOneWidget);
      expect(swatchesSearchFocus.hasFocus, isFalse);

      fake.tap('search_swatches');
      await tester.pumpAndSettle();
      expect(swatchesSearchFocus.hasFocus, isTrue);
    });

    testWidgets('a cold start opens the tab of the launching shortcut', (
      WidgetTester tester,
    ) async {
      await _pump(tester, FakeQuickActions(launchType: 'new_palette'));
      expect(find.byKey(PalettePage.pageKey), findsOneWidget);
      expect(find.byKey(SwatchesPage.pageKey), findsNothing);
      expect(appShortcutRequest.value, isNull);
    });

    testWidgets('a cold start can focus the swatches search', (
      WidgetTester tester,
    ) async {
      await _pump(tester, FakeQuickActions(launchType: 'search_swatches'));
      expect(find.byKey(SwatchesPage.pageKey), findsOneWidget);
      expect(swatchesSearchFocus.hasFocus, isTrue);
    });

    testWidgets('a shortcut that reaches the app late is still honoured', (
      WidgetTester tester,
    ) async {
      // The Android plugin answers after the first frame.
      final FakeQuickActions fake = FakeQuickActions();
      await _pump(tester, fake);
      await tester.pump(const Duration(seconds: 1));
      fake.tap('match_colour');
      await tester.pumpAndSettle();
      expect(find.byKey(MatchPage.pageKey), findsOneWidget);
    });

    testWidgets('an unknown shortcut changes nothing', (
      WidgetTester tester,
    ) async {
      final FakeQuickActions fake = FakeQuickActions();
      await _pump(tester, fake);
      fake.tap('old_shortcut');
      await tester.pumpAndSettle();
      expect(find.byKey(SwatchesPage.pageKey), findsOneWidget);
      expect(appShortcutRequest.value, isNull);
    });

    testWidgets('it closes the page on top and goes to the tab', (
      WidgetTester tester,
    ) async {
      final FakeQuickActions fake = FakeQuickActions();
      await _pump(tester, fake);
      final NavigatorState navigator = tester.state(find.byType(Navigator));
      navigator.push(
        MaterialPageRoute<void>(
          builder: (BuildContext _) => const Scaffold(body: Text('on top')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('on top'), findsOneWidget);

      fake.tap('new_palette');
      await tester.pumpAndSettle();
      expect(find.text('on top'), findsNothing);
      expect(find.byKey(PalettePage.pageKey), findsOneWidget);
    });
  });

  group('before the first-run setup is done', () {
    testWidgets('no shortcut is published and a tap is ignored', (
      WidgetTester tester,
    ) async {
      final FakeQuickActions fake = FakeQuickActions();
      await _pump(tester, fake, settingsState: AppSettingsState());
      expect(find.byType(OnboardingPage), findsOneWidget);
      expect(fake.published, isEmpty);
      expect(fake.clears, 1);

      fake.tap('match_colour');
      await tester.pumpAndSettle();
      expect(appShortcutRequest.value, isNull);
      expect(find.byType(OnboardingPage), findsOneWidget);
    });

    testWidgets('a launch shortcut is ignored and does not wait for later', (
      WidgetTester tester,
    ) async {
      final FakeQuickActions fake = FakeQuickActions(launchType: 'new_palette');
      final AppScope scope = await _pump(
        tester,
        fake,
        settingsState: AppSettingsState(),
      );
      expect(find.byType(OnboardingPage), findsOneWidget);
      expect(appShortcutRequest.value, isNull);

      // The setup ends: the shortcuts appear, the app opens on its first tab.
      await scope.settings.setOnboardingCompleted(true);
      await tester.pumpAndSettle();
      expect(find.byType(AppShell), findsOneWidget);
      expect(find.byKey(SwatchesPage.pageKey), findsOneWidget);
      expect(find.byKey(PalettePage.pageKey), findsNothing);
      expect(fake.published, hasLength(1));
      expect(fake.lastTitles?.first, 'Match a colour');
    });
  });
}
