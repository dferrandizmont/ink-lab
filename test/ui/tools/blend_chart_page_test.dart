import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/blend_chart.dart';
import 'package:ink_lab/core/blending_chain.dart' show isColourlessBlender;
import 'package:ink_lab/core/compact_chart_layout.dart' show CompactFamily;
import 'package:ink_lab/core/gradient_preview.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/palette/palette_draft.dart';
import 'package:ink_lab/ui/pages/palette/palette_page.dart';
import 'package:ink_lab/ui/pages/tools/blend_chart_detail.dart';
import 'package:ink_lab/ui/pages/tools/blend_chart_page.dart';
import 'package:ink_lab/ui/pages/tools/collection_snapshot.dart';
import 'package:ink_lab/ui/shell/app_shell.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/palette_strip.dart';

import '../../support/l10n.dart';
import '../../support/tap_targets.dart';
import 'tools_test_support.dart';

/// The chart is computed in an isolate in the app; a widget test computes it
/// at once.
Future<BlendChart> _now(List<MarkerColor> markers) async =>
    buildBlendChart(markers);

Future<BlendChart> _mine(AppScope scope) async => buildBlendChart(
  (await CollectionSnapshot.load(scope, respectScope: true)).usable,
);

Future<BlendChart> _brand(AppScope scope) async =>
    buildBlendChart(await scope.markers.loadColors(scope.settings.brand));

/// Three of the user's own markers that make exactly one blend.
Future<List<MarkerColor>> _oneBlend(AppScope scope) async =>
    (await _brand(scope)).blends.first.colors;

AppSettingsState _only(Iterable<String> codes) => AppSettingsState(
  onboardingCompleted: true,
  settings: AppSettings(
    extraMarkerIds: <String>{for (final String c in codes) 'ohuhu:$c'},
  ),
);

/// The first [count] codes of the Ohuhu range.
Future<List<String>> _codes(int count) async => <String>[
  for (final MarkerColor c in (await diskMarkers().loadColors(
    MarkerBrand.ohuhuOahu,
  )).where((MarkerColor c) => !isColourlessBlender(c)).take(count))
    c.newCode,
];

Finder _tiles() => find.byWidgetPredicate((Widget w) {
  final Key? k = w.key;
  return k is ValueKey<String> && k.value.startsWith('blend-chart-tile-');
});

Finder _tile(BlendChartEntry entry) =>
    key('blend-chart-tile-${blendKey(entry)}');

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

String _count(WidgetTester tester) =>
    tester.widget<Text>(key('blend-chart-count')).data!;

void main() {
  setUpAll(loadAppFonts);
  setUp(() {
    BlendChartPage.debugBuilder = _now;
    BlendChartPage.debugClearCache();
  });
  tearDown(() {
    BlendChartPage.debugBuilder = null;
    paletteDraft.value = null;
  });

  test('the stops of a blend strip keep the three colours where they are', () {
    final List<String> stops = gradientStopsThrough(<String>[
      '#F9C5C0',
      '#FF8FCB',
      '#005297',
    ]);
    expect(stops.first, '#F9C5C0');
    expect(stops[stops.length ~/ 2], '#FF8FCB');
    expect(stops.last, '#005297');
    expect(stops.length, 2 * GradientRules.samples - 1);
  });

  testWidgets('lists the blends of the user\'s markers by family', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpTools(tester, const BlendChartPage());
    final BlendChart chart = await _mine(scope);
    expect(chart.families.length, greaterThan(1));
    expect(_count(tester), l10n.blendChartCount(chart.length));
    expect(
      find.text(l10n.compactFamilyLabel(chart.families.first).toUpperCase()),
      findsOneWidget,
    );
    final BlendChartEntry first = chart.blends.first;
    expect(_tile(first), findsOneWidget);
    // Built lazily: the last blend is not there yet.
    expect(_tile(chart.blends.last), findsNothing);
    expect(
      find.descendant(
        of: _tile(first),
        matching: find.text(first.dark.newCode),
      ),
      findsOneWidget,
    );
    expect(smallTapTargets(tester), isEmpty);
    expect(tester.getSize(_tile(first)).height, greaterThanOrEqualTo(48));
  });

  testWidgets('the screen reader hears the three markers in order', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    final AppScope scope = await pumpTools(tester, const BlendChartPage());
    final BlendChartEntry e = (await _mine(scope)).blends.first;
    String say(MarkerColor c) => '${c.newCode} ${c.newName}';
    expect(
      tester.getSemantics(_tile(e)),
      matchesSemantics(
        label: l10n.blendChartStripSemantics(
          say(e.light),
          say(e.middle),
          say(e.dark),
        ),
        isButton: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('a tap opens the sheet; saving makes one recipe only', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpTools(tester, const BlendChartPage());
    final BlendChartEntry e = (await _mine(scope)).blends.first;
    await _tap(tester, _tile(e));
    expect(key('blend-chart-detail'), findsOneWidget);
    for (final MarkerColor c in e.colors) {
      expect(key('blend-chart-marker-${c.colorId}'), findsOneWidget);
    }
    final Rect before = tester.getRect(key('blend-chart-save'));
    final Rect palette = tester.getRect(key('blend-chart-open-palette'));

    // Two taps before anything settles.
    await tester.tap(key('blend-chart-save'));
    await tester.tap(key('blend-chart-save'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(scope.blendRecipes.recipes, hasLength(1));
    final BlendRecipe recipe = scope.blendRecipes.recipes.single;
    expect(recipe.markerIds, <String>[for (final c in e.colors) c.colorId]);
    expect(
      recipe.title,
      l10n.blendChartRecipeName(e.colors.map((c) => c.newCode).join(' → ')),
    );
    expect(find.text(l10n.blendChartSaved), findsOneWidget);
    expect(tester.getRect(key('blend-chart-saved')), before);
    expect(tester.getRect(key('blend-chart-open-palette')), palette);

    // The saved state opens the recipe; no second copy is ever made.
    await _tap(tester, key('blend-chart-saved'));
    expect(find.text(l10n.toolsBlendsEditTitle), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(scope.blendRecipes.recipes, hasLength(1));

    // Deleted elsewhere: it can be saved again.
    await scope.blendRecipes.delete(recipe.id);
    await tester.pumpAndSettle();
    expect(key('blend-chart-save'), findsOneWidget);
  });

  testWidgets('a marker of the sheet opens its detail', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpTools(tester, const BlendChartPage());
    final BlendChartEntry e = (await _mine(scope)).blends.first;
    await _tap(tester, _tile(e));
    await _tap(tester, key('blend-chart-marker-${e.middle.colorId}'));
    expect(key('tools-marker-info'), findsOneWidget);
    expect(find.text(l10n.toolsMarkerOwned), findsOneWidget);
  });

  testWidgets('the family picker filters, and the source keeps the family', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpTools(tester, const BlendChartPage());
    final BlendChart mine = await _mine(scope);
    final BlendChart brand = await _brand(scope);
    final CompactFamily family = mine.families.first;
    final double top = tester.getTopLeft(key('blend-chart-source')).dy;
    final Rect field = tester.getRect(key('blend-chart-family'));

    await _tap(tester, key('blend-chart-family'));
    expect(key('blend-chart-family-all'), findsOneWidget);
    await _tap(tester, key('blend-chart-family-${family.name}'));
    expect(_count(tester), l10n.blendChartCount(mine.countFor(family)));
    expect(
      find.text(l10n.compactFamilyLabel(family).toUpperCase()),
      findsNothing,
      reason: 'one family needs no heading',
    );

    await _tap(tester, find.text(l10n.blendChartBrand));
    expect(_count(tester), l10n.blendChartCount(brand.countFor(family)));
    expect(tester.getTopLeft(key('blend-chart-source')).dy, top);
    expect(tester.getRect(key('blend-chart-family')), field);
  });

  testWidgets('a family with no blend says so and offers all of them', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpTools(
      tester,
      const BlendChartPage(),
      settingsState: _only(<String>[]),
    );
    final List<MarkerColor> three = await _oneBlend(scope);
    await scope.settings.setCollection(
      _only(three.map((c) => c.newCode)).settings,
    );
    await tester.pumpAndSettle();
    final BlendChart mine = await _mine(scope);
    expect(mine.length, 1);
    final CompactFamily none = CompactFamily.values.firstWhere(
      (CompactFamily f) => mine.countFor(f) == 0,
    );

    await _tap(tester, key('blend-chart-family'));
    await _tap(tester, key('blend-chart-family-${none.name}'));
    expect(_count(tester), l10n.blendChartCount(0));
    expect(
      find.text(l10n.blendChartFamilyEmptyTitle(l10n.compactFamilyLabel(none))),
      findsOneWidget,
    );
    await _tap(tester, key('blend-chart-see-all'));
    expect(_tiles(), findsOneWidget);
  });

  testWidgets('no collection at all: the collection or the whole brand', (
    WidgetTester tester,
  ) async {
    await pumpTools(
      tester,
      const BlendChartPage(),
      settingsState: emptySettings(),
    );
    expect(
      find.text(l10n.missingMarkersTitle(MarkerBrand.ohuhuOahu.label)),
      findsOneWidget,
    );
    expect(key('blend-chart-to-collection'), findsOneWidget);
    await _tap(tester, key('blend-chart-see-brand'));
    expect(_tiles(), findsWidgets);
  });

  testWidgets('fewer than three usable markers', (WidgetTester tester) async {
    await pumpTools(
      tester,
      const BlendChartPage(),
      settingsState: _only(await _codes(2)),
    );
    expect(find.text(l10n.blendChartFewTitle), findsOneWidget);
    expect(find.text(l10n.blendChartFewBody(2)), findsOneWidget);
    expect(_count(tester), l10n.blendChartCount(0));
    await _tap(tester, key('blend-chart-see-brand'));
    expect(_tiles(), findsWidgets);
  });

  testWidgets('dried-out markers are never offered, and the chart follows', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpTools(tester, const BlendChartPage());
    final BlendChartEntry e = (await _mine(scope)).blends.first;
    expect(_tile(e), findsOneWidget);
    await scope.dried.add(e.middle.colorId);
    await tester.pumpAndSettle();
    final BlendChart after = await _mine(scope);
    expect(
      after.blends.expand((b) => b.colors).map((c) => c.colorId),
      isNot(contains(e.middle.colorId)),
    );
    expect(_tile(e), findsNothing);
    expect(_count(tester), l10n.blendChartCount(after.length));
  });

  testWidgets('every marker dried out says so', (WidgetTester tester) async {
    final String code = (await _codes(1)).single;
    final AppScope scope = await pumpTools(
      tester,
      const BlendChartPage(),
      settingsState: _only(<String>[code]),
    );
    await scope.dried.add('ohuhu:${code.toUpperCase()}');
    await tester.pumpAndSettle();
    expect(find.text(l10n.allMarkersDried), findsOneWidget);
  });

  testWidgets('loading moves nothing', (WidgetTester tester) async {
    final Completer<BlendChart> done = Completer<BlendChart>();
    List<MarkerColor>? asked;
    BlendChartPage.debugBuilder = (List<MarkerColor> markers) {
      asked = markers;
      return done.future;
    };
    await pumpTools(tester, const BlendChartPage());
    expect(key('blend-chart-loading'), findsOneWidget);
    final Rect source = tester.getRect(key('blend-chart-source'));
    final Rect field = tester.getRect(key('blend-chart-family'));
    final Rect count = tester.getRect(find.text(l10n.blendChartOrder));
    done.complete(buildBlendChart(asked!));
    await tester.pumpAndSettle();
    expect(key('blend-chart-list'), findsOneWidget);
    expect(tester.getRect(key('blend-chart-source')), source);
    expect(tester.getRect(key('blend-chart-family')), field);
    expect(tester.getRect(find.text(l10n.blendChartOrder)), count);
  });

  testWidgets('the chart computed in the background reaches the screen', (
    WidgetTester tester,
  ) async {
    // The real path: what goes to the isolate and back must be sendable.
    BlendChartPage.debugBuilder = null;
    final List<MarkerColor> markers = (await tester.runAsync(
      () => diskMarkers().loadColors(MarkerBrand.ohuhuOahu),
    ))!;
    await pumpTools(tester, const BlendChartPage());
    for (int i = 0; i < 100 && _tiles().evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    expect(markers, isNotEmpty);
    expect(_tiles(), findsWidgets);
  });

  testWidgets('tablet landscape: a fixed pane, no sheet', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpTools(
      tester,
      const BlendChartPage(),
      env: const ToolsEnv(Locale('en'), 1280, 1.0),
      height: 800,
    );
    final BlendChart chart = await _mine(scope);
    final BlendChartEntry first = chart.blends[0];
    final BlendChartEntry second = chart.blends[1];
    expect(key('blend-chart-pane'), findsOneWidget);
    expect(
      key('blend-chart-marker-${first.light.colorId}'),
      findsOneWidget,
      reason: 'the first blend is shown until another is chosen',
    );
    // Two strips side by side.
    expect(
      tester.getTopLeft(_tile(first)).dy,
      tester.getTopLeft(_tile(second)).dy,
    );
    final Rect at = tester.getRect(_tile(first));
    await tester.tap(_tile(second));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(key('blend-chart-detail'), findsOneWidget);
    expect(key('blend-chart-marker-${second.dark.colorId}'), findsOneWidget);
    expect(tester.getRect(_tile(first)), at, reason: 'selection moves nothing');
  });

  testWidgets('tablet upright: the sheet, as on a phone', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpTools(
      tester,
      const BlendChartPage(),
      env: const ToolsEnv(Locale('en'), 800, 1.0),
      height: 1280,
    );
    expect(key('blend-chart-pane'), findsNothing);
    await _tap(tester, _tile((await _mine(scope)).blends.first));
    expect(key('blend-chart-detail'), findsOneWidget);
  });

  testWidgets('turning the tablet moves the open blend to the pane', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpTools(
      tester,
      const BlendChartPage(),
      env: const ToolsEnv(Locale('en'), 800, 1.0),
      height: 1280,
    );
    final BlendChartEntry third = (await _mine(scope)).blends[2];
    await _tap(tester, _tile(third));
    expect(find.byType(BottomSheet), findsOneWidget);
    tester.view.physicalSize = Size(
      tester.view.physicalSize.height,
      tester.view.physicalSize.width,
    );
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(key('blend-chart-pane'), findsOneWidget);
    expect(key('blend-chart-detail'), findsOneWidget);
    expect(key('blend-chart-marker-${third.dark.colorId}'), findsOneWidget);
    expect(find.byType(BlendChartPage), findsOneWidget);
  });

  for (final (double width, double height) in const <(double, double)>[
    (1280, 800),
    (960, 600),
  ]) {
    testWidgets(
      'tablet landscape ${width.round()}: German at 1.3x and dark fit',
      (WidgetTester tester) async {
        final String where = 'blend chart ${width.round()}';
        final ToolsEnv env = ToolsEnv(
          const Locale('de'),
          width,
          1.3,
          dark: true,
        );
        await pumpTools(
          tester,
          const BlendChartPage(),
          env: env,
          height: height,
          settingsState: mixOnSettings(),
        );
        expect(key('blend-chart-pane'), findsOneWidget);
        expectLayoutRules(tester, where);
        await tester.ensureVisible(key('blend-chart-save'));
        await tester.tap(key('blend-chart-save'));
        await tester.pumpAndSettle();
        expectLayoutRules(tester, '$where, saved');

        await tester.pumpWidget(const SizedBox.shrink());
        await pumpTools(
          tester,
          const BlendChartPage(),
          env: env,
          height: height,
          settingsState: emptySettings(),
        );
        expect(key('blend-chart-see-brand'), findsOneWidget);
        expectLayoutRules(tester, '$where, nothing owned');
      },
    );
  }

  for (final (String size, Size screen) in const <(String, Size)>[
    ('phone', Size(390, 844)),
    ('tablet', Size(1280, 800)),
  ]) {
    testWidgets('Open in Palette loads the three markers ($size)', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      Future<void> showSave() async {
        if (key('palette-save').evaluate().isNotEmpty) return;
        await tester.scrollUntilVisible(
          key('palette-save'),
          250,
          scrollable: find
              .descendant(
                of: find.byType(PalettePage),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
      }

      final AppScope scope = AppScope.inMemory(
        markers: diskMarkers(),
        settingsState: mixOffSettings(),
        child: MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          locale: const Locale('en'),
          theme: AppTheme.light(),
          home: const AppShell(),
        ),
      );
      await tester.pumpWidget(scope);
      await tester.pumpAndSettle();
      unawaited(BlendChartPage.open(tester.element(find.byType(AppShell))));
      // Above the scope: the pushed page gets it from the context.
      await tester.pumpAndSettle();
      final BlendChartEntry e = (await _mine(scope)).blends.first;
      if (screen.width < 600) await _tap(tester, _tile(e));
      await _tap(tester, key('blend-chart-open-palette'));

      expect(find.byType(BlendChartPage), findsNothing);
      expect(find.byType(PalettePage), findsOneWidget);
      expect(paletteDraft.value, isNull, reason: 'consumed');
      expect(
        find.text(l10n.paletteIdeaApplied(l10n.blendChartTitle, 3)),
        findsOneWidget,
      );
      for (final MarkerColor c in e.colors) {
        expect(
          find.descendant(
            of: find.byType(PalettePage),
            matching: find.text(c.newCode),
          ),
          findsWidgets,
          reason: c.newCode,
        );
      }
      await showSave();
      await _tap(tester, key('palette-save'));
      final Finder name = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(name, findsOneWidget);
      expect(
        tester.widget<TextField>(name).controller!.text,
        l10n.modeCustomPalette,
      );
      await _tap(tester, key('palette-save-confirm'));
      final SavedPalette saved = scope.savedPalettes.all.single;
      expect(saved.name, l10n.modeCustomPalette);
      expect(saved.paletteSize, 3);
      expect(saved.baseColorId, e.colors.first.colorId);
      expect(saved.colorIds, e.colors.map((c) => c.colorId).toList());
      expect(find.text(l10n.paletteSavedButton), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        scope.wrap(
          MaterialApp(
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            locale: const Locale('en'),
            theme: AppTheme.light(),
            home: const Scaffold(body: PalettePage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, key('palette-saved-palettes'));
      await _tap(tester, find.text(saved.name));
      expect(
        tester.widget<PaletteStrip>(find.byType(PaletteStrip)).colors,
        e.colors.map((c) => c.hex).toList(),
      );
      await showSave();
      expect(find.text(l10n.paletteSavedButton), findsOneWidget);
    });
  }
}
