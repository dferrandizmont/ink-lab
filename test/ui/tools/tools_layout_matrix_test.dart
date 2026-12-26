import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/blend_chart.dart';
import 'package:ink_lab/core/collection_wheel.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/collection/collection_page.dart';
import 'package:ink_lab/ui/pages/tools/blend_chart_page.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/pages/tools/blend_recipe_page.dart';
import 'package:ink_lab/ui/pages/tools/blend_recipes_page.dart';
import 'package:ink_lab/ui/pages/tools/collection_snapshot.dart';
import 'package:ink_lab/ui/pages/tools/collection_transfer_page.dart';
import 'package:ink_lab/ui/pages/tools/colour_map_page.dart';
import 'package:ink_lab/ui/pages/tools/colour_map_painter.dart';
import 'package:ink_lab/ui/pages/tools/recipe_translate_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/section_card.dart';

import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';
import '../../support/pill_shapes.dart';
import '../../support/tap_targets.dart';
import '../../support/truncation.dart';
import '../match/match_test_support.dart' show FakeImagePickerService, tinyPng;
import 'tools_test_support.dart';

// The layout matrix of the collection tools: every page is pumped in the six
// languages of the app, on a 360, 412 and 768 dp wide screen, at normal and
// 1.3x text, in the light and the dark theme, and checked after every step
// for the rules of the app:
//
//  * no layout error and no truncated text;
//  * no tap target under 44 x 44 and no pill-shaped control;
//  * a button, chip, row title or heading is exactly one line;
//  * nothing moves when a switch is flipped or text is typed: the controls
//    above and around what changes keep their top and their height.

const List<double> _widths = <double>[360, 412, 768];
const List<double> _scales = <double>[1.0, 1.3];

Iterable<ToolsEnv> _envs() sync* {
  for (final Locale locale in AppLocalizations.supportedLocales) {
    for (final double width in _widths) {
      for (final double scale in _scales) {
        yield ToolsEnv(locale, width, scale);
      }
    }
  }
}

/// Registers [body] once per language x width x text scale; [body] runs the
/// light and the dark theme itself through [inBothThemes].
void matrixTest(
  String description,
  Future<void> Function(WidgetTester tester, ToolsEnv env, bool dark) body,
) {
  group(description, () {
    setUpAll(loadAppFonts);
    for (final ToolsEnv env in _envs()) {
      testWidgets(env.tag, (WidgetTester tester) async {
        for (final bool dark in <bool>[false, true]) {
          // A clean tree for each theme: the scroll position and the state of
          // the pages of the first run must not leak into the second.
          await tester.pumpWidget(const SizedBox.shrink());
          await body(
            tester,
            ToolsEnv(env.locale, env.width, env.scale, dark: dark),
            dark,
          );
        }
      });
    }
  });
}

/// Closes the sheet on top, in the language of [env].
Future<void> closeSheet(WidgetTester tester, ToolsEnv env) async {
  await tester.tap(find.byTooltip(env.t.commonClose).first);
  await tester.pumpAndSettle();
}

Future<void> scrollRules(WidgetTester tester, String where) async {
  await scrollThrough(
    tester,
    find.byType(Scrollable).first,
    (int step) => expectLayoutRules(tester, '$where, scroll $step'),
  );
}

void expectSameRect(WidgetTester tester, String id, Rect before, String why) {
  expect(
    tester.getRect(key(id)),
    before,
    reason: '$why: "$id" moved or changed size',
  );
}

void main() {
  group('the checks are not vacuous', () {
    testWidgets(
      'they catch a cut text, a small target, a wrapped row title and a pill',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(200, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Column(
                children: <Widget>[
                  const SizedBox(
                    width: 80,
                    child: Text(
                      'A text that is far too long for its box',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  InkWell(
                    onTap: () {},
                    child: const SizedBox(width: 20, height: 20),
                  ),
                  const InkListRow(
                    label:
                        'A row title that is far too long to fit on one line',
                  ),
                  const DecoratedBox(
                    decoration: ShapeDecoration(
                      color: Colors.red,
                      shape: StadiumBorder(),
                    ),
                    child: SizedBox(width: 120, height: 40),
                  ),
                ],
              ),
            ),
          ),
        );
        expect(truncatedTexts(tester), isNotEmpty);
        expect(smallTapTargets(tester), isNotEmpty);
        expect(wrappedControlLabels(tester), isNotEmpty);
        expect(pillShapes(tester), isNotEmpty);
        expect(() => expectLayoutRules(tester, 'bad page'), throwsA(anything));
      },
    );
  });

  matrixTest('colour map', (
    WidgetTester tester,
    ToolsEnv env,
    bool dark,
  ) async {
    final String where = 'colour map ${env.tag}';
    final AppScope scope = await pumpTools(
      tester,
      const ColourMapPage(),
      env: env,
      height: 900,
    );
    expectLayoutRules(tester, where);

    // The range switch repaints the map and nothing else.
    final Rect chart = tester.getRect(key('colour-map-chart'));
    final Rect greys = tester.getRect(key('colour-map-greys'));
    final Rect red = tester.getRect(key('colour-map-family-red'));
    await tester.tap(key('colour-map-range-switch'));
    await tester.pumpAndSettle();
    expectLayoutRules(tester, '$where, range on');
    expectSameRect(tester, 'colour-map-chart', chart, where);
    expectSameRect(tester, 'colour-map-greys', greys, where);
    expectSameRect(tester, 'colour-map-family-red', red, where);

    // A dot opens its card.
    final CollectionSnapshot snapshot = (await tester.runAsync(
      () => CollectionSnapshot.load(scope),
    ))!;
    final CollectionWheel wheel = CollectionWheel.of(snapshot.usable);
    final Size size = tester.getSize(key('colour-map-chart'));
    final Offset at = ColourMapLayout(size).position(wheel.coloured.first);
    await tester.tapAt(tester.getTopLeft(key('colour-map-chart')) + at);
    await tester.pumpAndSettle();
    expect(key('tools-marker-info'), findsOneWidget, reason: where);
    expectLayoutRules(tester, '$where, dot card');
    await closeSheet(tester, env);

    // A hue band opens the list of its markers.
    await tester.ensureVisible(key('colour-map-family-red'));
    await tester.pumpAndSettle();
    await tester.tap(key('colour-map-family-red'));
    await tester.pumpAndSettle();
    expect(key('tools-marker-list'), findsOneWidget, reason: where);
    expectLayoutRules(tester, '$where, band list');
    await closeSheet(tester, env);

    await scrollRules(tester, where);
  });

  matrixTest('translate a recipe', (
    WidgetTester tester,
    ToolsEnv env,
    bool dark,
  ) async {
    final String where = 'translate ${env.tag}';
    await pumpTools(
      tester,
      RecipeTranslatePage(shareSink: FakeShareSink()),
      env: env,
    );
    expectLayoutRules(tester, where);
    final Rect brand = tester.getRect(key('recipe-brand'));
    final Rect field = tester.getRect(key('recipe-codes'));
    final Rect copy = tester.getRect(key('recipe-copy'));
    final Rect share = tester.getRect(key('recipe-share'));

    // Every kind of line: a close match, an owned marker, a code that does not
    // exist, a colour with no stand-in and one with a better marker to buy.
    await tester.enterText(
      key('recipe-codes'),
      'E00, E21, R20, ZZ99, C-3, 100, B39, B69',
    );
    await tester.pumpAndSettle();
    expectLayoutRules(tester, '$where, results');
    expectSameRect(tester, 'recipe-brand', brand, where);
    expectSameRect(tester, 'recipe-codes', field, where);
    expectSameRect(tester, 'recipe-copy', copy, where);
    expectSameRect(tester, 'recipe-share', share, where);

    await tester.tap(key('recipe-brand'));
    await tester.pumpAndSettle();
    expectLayoutRules(tester, '$where, brand sheet');
    await tester.tap(key('tools-brand-ohuhu_oahu'));
    await tester.pumpAndSettle();
    expectLayoutRules(tester, '$where, Ohuhu recipe');

    await scrollRules(tester, where);
  });

  matrixTest('my recipes', (
    WidgetTester tester,
    ToolsEnv env,
    bool dark,
  ) async {
    final String where = 'recipes ${env.tag}';
    // The empty list.
    await pumpTools(tester, const BlendRecipesPage(), env: env);
    expectLayoutRules(tester, '$where, empty');
    final Rect add = tester.getRect(key('recipes-add'));

    // A list with a recipe with a long name and many markers.
    final AppScope scope = await pumpTools(
      tester,
      BlendRecipesPage(picker: FakeImagePickerService(PhotoPicked(tinyPng))),
      env: env,
      settingsState: mixOffSettings(),
      setup: (AppScope s) async {
        await s.blendRecipes.save(
          BlendRecipe(
            id: 'r1',
            title:
                'A rather long recipe name for the sunset over the mountains',
            markerIds: const <String>[
              'copic:B00',
              'copic:E00',
              'copic:R20',
              'copic:E21',
              'copic:B01',
              'copic:C-3',
              'copic:100',
              'decotime:01',
              'decotime:02',
              'ohuhu_oahu:BV04',
              'ohuhu_oahu:B114',
              'ohuhu_oahu:G07',
              'ohuhu_oahu:R29',
            ],
            note: 'B000 → B01 → B04, E40 on the edges',
            createdAtEpochMs: 1,
          ),
        );
        await s.blendRecipes.save(
          BlendRecipe(
            id: 'r2',
            title: 'Short',
            createdAtEpochMs: 2,
            updatedAtEpochMs: 2,
          ),
        );
      },
    );
    expect(scope.blendRecipes.recipes.length, 2);
    expectLayoutRules(tester, '$where, list');
    expectSameRect(tester, 'recipes-add', add, '$where, empty to list');

    // The form, with the markers, a note and a photo.
    await tester.tap(key('recipe-card-r1'));
    await tester.pumpAndSettle();
    expectLayoutRules(tester, '$where, form');
    await scrollRules(tester, '$where, form');

    await tester.ensureVisible(key('recipe-markers-choose'));
    await tester.pumpAndSettle();
    await tester.tap(key('recipe-markers-choose'));
    await tester.pumpAndSettle();
    expect(key('diary-marker-picker'), findsOneWidget, reason: where);
    expectLayoutRules(tester, '$where, picker');
    await closeSheet(tester, env);

    await tester.ensureVisible(key('recipe-photo-gallery'));
    await tester.pumpAndSettle();
    await tester.tap(key('recipe-photo-gallery'));
    await tester.pumpAndSettle();
    expect(key('recipe-photo'), findsOneWidget, reason: where);
    expectLayoutRules(tester, '$where, photo');

    // A new, empty form.
    await pumpTools(tester, const BlendRecipePage(), env: env);
    expectLayoutRules(tester, '$where, new form');
    await scrollRules(tester, '$where, new form');
  });

  matrixTest('export and import', (
    WidgetTester tester,
    ToolsEnv env,
    bool dark,
  ) async {
    final String where = 'transfer ${env.tag}';
    await pumpTools(
      tester,
      CollectionTransferPage(shareSink: FakeShareSink()),
      env: env,
    );
    expectLayoutRules(tester, where);
    await tester.ensureVisible(key('transfer-codes'));
    await tester.pumpAndSettle();
    final Rect brand = tester.getRect(key('transfer-brand'));
    final Rect field = tester.getRect(key('transfer-codes'));
    final Rect added = tester.getRect(key('transfer-new'));
    final Rect add = tester.getRect(key('transfer-add'));

    await tester.enterText(
      key('transfer-codes'),
      'B114, BV35, BV37, ZZ9\nG07 R29 QQ1',
    );
    await tester.pumpAndSettle();
    expectLayoutRules(tester, '$where, preview');
    expectSameRect(tester, 'transfer-brand', brand, where);
    expectSameRect(tester, 'transfer-codes', field, where);
    expectSameRect(tester, 'transfer-new', added, where);
    expectSameRect(tester, 'transfer-add', add, where);

    for (final String group in <String>[
      'transfer-new',
      'transfer-owned',
      'transfer-unknown',
    ]) {
      await tester.ensureVisible(key(group));
      await tester.pumpAndSettle();
      await tester.tap(key(group));
      await tester.pumpAndSettle();
    }
    expectLayoutRules(tester, '$where, groups open');

    await tester.ensureVisible(key('transfer-brand'));
    await tester.pumpAndSettle();
    await tester.tap(key('transfer-brand'));
    await tester.pumpAndSettle();
    expectLayoutRules(tester, '$where, brand sheet');
    await tester.tap(key('tools-brand-copic'));
    await tester.pumpAndSettle();
    expectLayoutRules(tester, '$where, Copic');

    await scrollRules(tester, where);
  });

  matrixTest('blend chart', (
    WidgetTester tester,
    ToolsEnv env,
    bool dark,
  ) async {
    final String where = 'blend chart ${env.tag}';
    // An isolate never finishes under the fake clock.
    BlendChartPage.debugBuilder = (List<MarkerColor> markers) async =>
        buildBlendChart(markers);
    addTearDown(() => BlendChartPage.debugBuilder = null);
    await pumpTools(
      tester,
      const BlendChartPage(),
      env: env,
      settingsState: mixOnSettings(),
    );
    expectLayoutRules(tester, where);
    final double top = tester.getTopLeft(key('blend-chart-family')).dy;

    final Finder tile = find.byWidgetPredicate((Widget w) {
      final Key? k = w.key;
      return k is ValueKey<String> && k.value.startsWith('blend-chart-tile-');
    }).first;
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expectLayoutRules(tester, '$where, sheet');
    final Rect save = tester.getRect(key('blend-chart-save'));
    await tester.ensureVisible(key('blend-chart-save'));
    await tester.tap(key('blend-chart-save'));
    await tester.pumpAndSettle();
    expectLayoutRules(tester, '$where, saved');
    expect(
      tester.getRect(key('blend-chart-saved')),
      save,
      reason: '$where: the button moved',
    );
    await closeSheet(tester, env);

    await tester.tap(key('blend-chart-family'));
    await tester.pumpAndSettle();
    expectLayoutRules(tester, '$where, families');
    await closeSheet(tester, env);

    await tester.tap(find.text(env.t.blendChartBrand));
    await tester.pumpAndSettle();
    expectLayoutRules(tester, '$where, whole brand');
    expect(tester.getTopLeft(key('blend-chart-family')).dy, top, reason: where);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpTools(
      tester,
      const BlendChartPage(),
      env: env,
      settingsState: emptySettings(),
    );
    expectLayoutRules(tester, '$where, nothing owned');
  });

  matrixTest('My collection, Tools group', (
    WidgetTester tester,
    ToolsEnv env,
    bool dark,
  ) async {
    final String where = 'collection tools ${env.tag}';
    await pumpTools(
      tester,
      CollectionPage(shareSink: FakeShareSink()),
      env: env,
      height: 1400,
    );
    await tester.ensureVisible(key('tools-transfer'));
    await tester.pumpAndSettle();
    expectLayoutRules(tester, where);
    // The entries open pages that pop back without a trace.
    for (final String row in <String>[
      'tools-map',
      'tools-blend-chart',
      'tools-translate',
      'tools-recipes',
      'tools-transfer',
    ]) {
      await tester.ensureVisible(key(row));
      await tester.pumpAndSettle();
      await tester.tap(key(row));
      await tester.pumpAndSettle();
      expectLayoutRules(tester, '$where, $row');
      // pageBack looks for the English tooltip; the button is the same.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
    }
  });
}
