import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/ui/pages/collection/collection_page.dart';
import 'package:ink_lab/ui/pages/collection/loose_markers_page.dart';
import 'package:ink_lab/ui/pages/settings/settings_page.dart';
import 'package:ink_lab/ui/pages/tools/blend_recipes_page.dart';
import 'package:ink_lab/ui/pages/tools/collection_transfer_page.dart';
import 'package:ink_lab/ui/pages/tools/colour_map_page.dart';
import 'package:ink_lab/ui/pages/tools/recipe_translate_page.dart';
import 'package:ink_lab/ui/widgets/ink_adaptive.dart';

import '../support/l10n.dart';
import 'tools/tools_test_support.dart';

// Android draws edge to edge, so a page without the app's navigation bar
// (a pushed page, a tablet page beside the rail, the detail pane) has its last
// row under the system navigation bar unless it keeps clear of it. Each test
// pumps the same page with and without a 48 dp bar and checks that the page
// scrolls exactly 48 dp further: the end of its content sits above the bar.

/// A three-button navigation bar [bar] dp tall (0 removes it).
void _navigationBar(WidgetTester tester, double bar) {
  final double ratio = tester.view.devicePixelRatio;
  tester.view.padding = FakeViewPadding(bottom: bar * ratio);
  tester.view.viewPadding = FakeViewPadding(bottom: bar * ratio);
  addTearDown(tester.view.resetPadding);
  addTearDown(tester.view.resetViewPadding);
}

/// How far the scrollable inside [page] can scroll.
double _maxExtent(WidgetTester tester, Finder page) {
  final ScrollableState state = tester.state(
    find.descendant(of: page, matching: find.byType(Scrollable)).first,
  );
  return state.position.maxScrollExtent;
}

const double _bar = 48;

/// The app shell at [size] on the Settings tab, with a scope of its own.
Future<void> _pumpSettingsTab(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  useEnglishDevice(tester);
  await tester.pumpWidget(
    AppScope.inMemory(
      markers: MarkerRepository(
        loadAsset: (String path) => File(path).readAsStringSync(),
      ),
      child: const InkLabApp(),
    ),
  );
  await tester.pumpAndSettle();
  // A second pump in the same test keeps the tab the first one chose.
  if (find.byKey(SettingsPage.pageKey).evaluate().isEmpty) {
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
  }
}

void main() {
  setUpAll(loadAppFonts);

  // Pushed pages: no bottom bar of the app under them.
  final Map<String, (Widget, Key)> pushed = <String, (Widget, Key)>{
    // SingleChildScrollView with an explicit padding.
    'Collection': (const CollectionPage(), CollectionPage.pageKey),
    'Export and import': (
      const CollectionTransferPage(),
      CollectionTransferPage.pageKey,
    ),
    'Colour map': (const ColourMapPage(), ColourMapPage.pageKey),
    'Recipe translator': (
      const RecipeTranslatePage(),
      RecipeTranslatePage.pageKey,
    ),
    // ListView with an explicit padding.
    'Blend recipes': (const BlendRecipesPage(), BlendRecipesPage.pageKey),
    // CustomScrollView with a sliver padding.
    'Loose markers': (const LooseMarkersPage(), LooseMarkersPage.pageKey),
  };
  for (final MapEntry<String, (Widget, Key)> page in pushed.entries) {
    testWidgets('${page.key} keeps its end above a $_bar dp navigation bar', (
      WidgetTester tester,
    ) async {
      await pumpTools(tester, page.value.$1, height: 300);
      final Finder scrollable = find.byKey(page.value.$2);
      final double without = _maxExtent(tester, scrollable);

      _navigationBar(tester, _bar);
      await pumpTools(tester, page.value.$1, height: 300);
      final double with_ = _maxExtent(tester, scrollable);

      expect(with_ - without, closeTo(_bar, 0.5));
    });
  }

  testWidgets('a tablet tab beside the rail keeps its end above the bar', (
    WidgetTester tester,
  ) async {
    await _pumpSettingsTab(tester, const Size(1280, 600));
    final Finder page = find.byKey(SettingsPage.pageKey);
    final double without = _maxExtent(tester, page);

    _navigationBar(tester, _bar);
    await _pumpSettingsTab(tester, const Size(1280, 600));
    expect(_maxExtent(tester, page) - without, closeTo(_bar, 0.5));
  });

  testWidgets('the phone tab leaves the bar to the navigation bar of the app', (
    WidgetTester tester,
  ) async {
    await _pumpSettingsTab(tester, const Size(390, 600));
    final Finder page = find.byKey(SettingsPage.pageKey);
    final double without = _maxExtent(tester, page);

    _navigationBar(tester, _bar);
    await _pumpSettingsTab(tester, const Size(390, 600));
    // The bar of the app sits above the system bar, so the page is 48 dp
    // shorter and scrolls 48 dp further. The page adds no padding of its own
    // on top of that (that would be 96).
    expect(_maxExtent(tester, page) - without, closeTo(_bar, 0.5));
  });

  testWidgets('the detail pane keeps its content above the bar', (
    WidgetTester tester,
  ) async {
    Future<double> extent() async {
      tester.view.physicalSize = const Size(1280, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          home: Scaffold(
            body: InkDetailPane(
              child: ListView(
                key: const ValueKey<String>('pane-list'),
                padding: EdgeInsets.zero,
                children: const <Widget>[SizedBox(height: 2000)],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return _maxExtent(
        tester,
        find.byKey(const ValueKey<String>('pane-list')),
      );
    }

    final double without = await extent();
    _navigationBar(tester, _bar);
    expect(await extent() - without, closeTo(_bar, 0.5));
  });
}
