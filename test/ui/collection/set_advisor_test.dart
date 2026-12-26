import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/set_advisor.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/collection/collection_page.dart';
import 'package:ink_lab/ui/pages/collection/set_advisor_detail.dart';
import 'package:ink_lab/ui/pages/collection/set_advisor_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/l10n.dart';
import '../../support/layout_stability.dart';
import '../../support/tap_targets.dart';
import '../../support/truncation.dart';

const MarkerBrand _ohuhu = MarkerBrand.ohuhuOahu;

MarkerRepository _markers([String? ohuhu]) => MarkerRepository(
  loadAsset: (String path) =>
      ohuhu != null && path.endsWith('ohuhu_colors.json')
      ? ohuhu
      : File(path).readAsStringSync(),
);

/// A catalogue of three markers with editions that hold the same ones: a
/// current set and a community box, and two community boxes.
String _editions() => jsonEncode(<Map<String, Object>>[
  for (final (String code, String hex, List<String> sets)
      in <(String, String, List<String>)>[
        ('R1', 'e04040', <String>['classic_40', 'white_24']),
        ('G1', '40e040', <String>['classic_40', 'white_24']),
        ('B1', '4040e0', <String>['white_48', 'white_72']),
      ])
    <String, Object>{
      'newCode': code,
      'newName': code,
      'oldCode': code,
      'oldName': code,
      'hex': hex,
      'lines': <String>['oahu'],
      'sets': sets,
    },
]);

Future<List<MarkerColor>> _catalogue() => _markers().loadColors(_ohuhu);

Finder _key(String key) => find.byKey(ValueKey<String>(key));

AppSettingsState _state({
  Set<String> sets = const <String>{'classic_120'},
  Set<String> extras = const <String>{},
  MarkerBrand brand = _ohuhu,
}) => AppSettingsState(
  onboardingCompleted: true,
  brand: brand,
  settings: AppSettings(ownedSetIds: sets, extraMarkerIds: extras),
);

Future<AppScope> _pump(
  WidgetTester tester, {
  AppSettingsState? state,
  Widget home = const SetAdvisorPage(),
  Size size = const Size(412, 900),
  double textScale = 1,
  String locale = 'en',
  bool dark = false,
  String? catalogue,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: _markers(catalogue),
    settingsState: state ?? _state(),
    child: MaterialApp(
      locale: Locale(locale),
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openSet(WidgetTester tester, String setId) =>
    _tap(tester, _key('set-advisor-row-$setId'));

/// The ids of the sets of the rows on screen (or built off it), in order.
List<String> _rows(WidgetTester tester) => <String>[
  for (final Element element
      in find
          .byWidgetPredicate(
            (Widget w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'set-advisor-row-',
                ),
            skipOffstage: false,
          )
          .evaluate())
    (element.widget.key! as ValueKey<String>).value.substring(
      'set-advisor-row-'.length,
    ),
];

void main() {
  setUpAll(loadAppFonts);

  testWidgets('My collection opens the advisor above "what to buy next"', (
    WidgetTester tester,
  ) async {
    await _pump(tester, home: const CollectionPage());
    final Finder row = _key('collection-set-advisor');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(row).dy,
      lessThan(tester.getTopLeft(_key('collection-buy-next')).dy),
    );
    await _tap(tester, row);
    expect(find.byKey(SetAdvisorPage.pageKey), findsOneWidget);
    expect(find.text(l10n.setAdvisorTitle), findsOneWidget);
  });

  testWidgets('your own markers have no advisor unless Ohuhu is owned', (
    WidgetTester tester,
  ) async {
    await _pump(
      tester,
      home: const CollectionPage(),
      state: _state(sets: const <String>{}, brand: MarkerBrand.custom),
    );
    expect(_key('collection-set-advisor'), findsNothing);
    await _pump(
      tester,
      home: const CollectionPage(),
      state: _state(brand: MarkerBrand.custom),
    );
    expect(_key('collection-set-advisor'), findsOneWidget);
  });

  testWidgets('ranks the current sets and keeps community ones apart', (
    WidgetTester tester,
  ) async {
    final SetAdvice advice = adviseSets(
      colors: await _catalogue(),
      brand: _ohuhu,
      ownedSetIds: const <String>{'classic_120'},
    );
    await _pump(tester);

    final List<String> rows = _rows(tester);
    final List<SetAdviceEntry> current = <SetAdviceEntry>[
      for (final SetAdviceEntry e in advice.ranked)
        if (!e.set.isCommunity) e,
    ];
    expect(rows.first, current.first.set.id);
    expect(rows.where((String id) => OahuSet.byId[id]!.isCommunity), isEmpty);
    final Finder first = _key('set-advisor-row-${rows.first}');
    expect(
      find.descendant(
        of: first,
        matching: find.text('${current.first.freshColors}'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: first,
        matching: find.text(
          l10n.setAdvisorRowCounts(
            current.first.similarMarkers.length,
            current.first.ownedCount,
          ),
        ),
      ),
      findsOneWidget,
    );

    await _tap(tester, _key('set-advisor-older'));
    expect(
      _rows(tester).where((String id) => OahuSet.byId[id]!.isCommunity),
      isNotEmpty,
    );
  });

  testWidgets('sets with the same markers are one row that names the rest', (
    WidgetTester tester,
  ) async {
    await _pump(
      tester,
      state: _state(sets: const <String>{}),
      catalogue: _editions(),
    );
    // The current set stands for the community box with its markers.
    expect(_rows(tester), <String>['classic_40']);
    expect(
      find.text(l10n.setAdvisorSameAs('Oahu White Case 24')),
      findsOneWidget,
    );
    await _tap(tester, _key('set-advisor-older'));
    expect(_rows(tester), <String>['classic_40', 'white_48']);
    expect(
      find.text(l10n.setAdvisorSameAs('Oahu White Case 72')),
      findsOneWidget,
    );
    await _openSet(tester, 'classic_40');
    expect(
      find.text(l10n.setAdvisorSameAs('Oahu White Case 24')),
      findsOneWidget,
    );
  });

  testWidgets('the line segments narrow the list and move nothing', (
    WidgetTester tester,
  ) async {
    await _pump(tester);
    final Finder control = _key('set-advisor-lines');
    final Rect at = tester.getRect(control);
    for (final MarkerLine line in MarkerLine.values) {
      await tester.tap(
        find.descendant(of: control, matching: find.text(line.label)),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(control), at);
      final List<String> rows = _rows(tester);
      expect(rows, isNotEmpty);
      expect(
        rows.map((String id) => OahuSet.byId[id]!.line).toSet(),
        <MarkerLine>{line},
      );
    }
  });

  testWidgets('lists the sets that add nothing in a folded group', (
    WidgetTester tester,
  ) async {
    await _pump(tester);
    expect(_key('set-advisor-none-classic_40'), findsNothing);
    await _tap(tester, _key('set-advisor-none'));
    expect(_key('set-advisor-none-classic_40'), findsOneWidget);
    expect(find.text(l10n.setAdvisorOwnedCount(40)), findsOneWidget);
  });

  testWidgets('the set page shows the colours and adds only the new ones, '
      'and takes back only those', (WidgetTester tester) async {
    final SetAdvice advice = adviseSets(
      colors: await _catalogue(),
      brand: _ohuhu,
      ownedSetIds: const <String>{'classic_120'},
    );
    final SetAdviceEntry entry = advice.ranked.firstWhere(
      (SetAdviceEntry e) => e.set == OhuhuSet.pastel48,
    );
    final String before = entry.freshMarkers.first.colorId;

    final AppScope scope = await _pump(tester, size: const Size(412, 1600));
    await scope.wishlist.add(before);
    await _openSet(tester, 'pastel_48');

    expect(
      find.text(l10n.setAdvisorFreshHeading(entry.freshColors)),
      findsOneWidget,
    );
    expect(
      find.text(l10n.setAdvisorSimilarHeading(entry.similarMarkers.length)),
      findsOneWidget,
    );
    expect(find.text(l10n.setAdvisorAlreadyWished(1)), findsOneWidget);
    final Rect dock = tester.getRect(_key('set-advisor-add'));

    await _tap(tester, _key('set-advisor-add'));
    final Set<String> fresh = <String>{
      for (final MarkerColor c in entry.freshMarkers) c.colorId,
    };
    expect(scope.wishlist.ids, fresh);
    expect(find.text(l10n.setAdvisorAdded(fresh.length - 1)), findsOneWidget);
    expect(tester.getRect(_key('set-advisor-remove')), dock);

    // The undo survives leaving the page.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _openSet(tester, 'pastel_48');
    await _tap(tester, _key('set-advisor-remove'));
    expect(scope.wishlist.ids, <String>{before});
    expect(_key('set-advisor-add'), findsOneWidget);
  });

  testWidgets('everything already wished: nothing to add, nothing to remove', (
    WidgetTester tester,
  ) async {
    final SetAdvice advice = adviseSets(
      colors: await _catalogue(),
      brand: _ohuhu,
      ownedSetIds: const <String>{'classic_120'},
    );
    final SetAdviceEntry entry = advice.ranked.firstWhere(
      (SetAdviceEntry e) => e.set == OhuhuSet.pastel48,
    );
    final AppScope scope = await _pump(tester);
    await scope.wishlist.update(
      add: <String>[for (final MarkerColor c in entry.freshMarkers) c.colorId],
    );
    await _openSet(tester, 'pastel_48');
    expect(_key('set-advisor-add'), findsNothing);
    expect(_key('set-advisor-remove'), findsNothing);
    expect(_key('set-advisor-wished'), findsOneWidget);
    expect(find.text(l10n.swatchesStatusWished), findsOneWidget);
  });

  testWidgets('shows the dried-out markers the set would replace', (
    WidgetTester tester,
  ) async {
    final MarkerColor owned = (await _catalogue()).firstWhere(
      (MarkerColor c) =>
          c.sets.contains('pastel_48') &&
          c.sets.contains('classic_120') &&
          c.newCode != '0',
    );
    final AppScope scope = await _pump(tester, size: const Size(412, 1600));
    await _openSet(tester, 'pastel_48');
    expect(find.text(l10n.setAdvisorDriedHeading(1)), findsNothing);
    await scope.dried.add(owned.colorId);
    await tester.pumpAndSettle();
    await tester.drag(
      _key('set-advisor-detail-pastel_48'),
      const Offset(0, -2000),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.setAdvisorDriedHeading(1)), findsOneWidget);
    expect(_key('set-advisor-dried-${owned.colorId}'), findsOneWidget);
  });

  testWidgets('nothing owned: sets by size, in words that make sense', (
    WidgetTester tester,
  ) async {
    await _pump(tester, state: _state(sets: const <String>{}));
    expect(_key('set-advisor-nothing-owned'), findsOneWidget);
    expect(find.text(l10n.setAdvisorLegendSimilar), findsNothing);
    expect(find.text(l10n.setAdvisorColoursUnit(320)), findsWidgets);
    expect(find.text(l10n.setAdvisorDifferentUnit(320)), findsNothing);
    await _openSet(tester, _rows(tester).first);
    expect(find.text(l10n.setAdvisorColoursHeading(320)), findsOneWidget);
  });

  testWidgets('every set owned: an explanation, no list', (
    WidgetTester tester,
  ) async {
    await _pump(
      tester,
      state: _state(
        sets: <String>{for (final OhuhuSet set in OhuhuSet.values) set.id},
      ),
    );
    expect(_key('set-advisor-all-owned'), findsOneWidget);
    expect(_key('set-advisor-lines'), findsNothing);
  });

  testWidgets('a brand without sets offers to change the brand', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await _pump(
      tester,
      state: _state(sets: const <String>{}, brand: MarkerBrand.copic),
    );
    expect(find.text(l10n.setAdvisorNoSetsTitle('Copic')), findsOneWidget);
    await _tap(tester, find.text(l10n.setAdvisorChangeBrand));
    expect(find.text(l10n.settingsBrandTitle), findsWidgets);
    await scope.settings.setBrand(_ohuhu);
    await tester.pumpAndSettle();
    expect(_key('set-advisor-no-sets'), findsNothing);
    expect(_rows(tester), isNotEmpty);
  });

  testWidgets('with another brand active, owned Ohuhu keeps the advisor', (
    WidgetTester tester,
  ) async {
    await _pump(tester, state: _state(brand: MarkerBrand.copic));
    expect(find.text(l10n.setAdvisorOhuhuSets), findsOneWidget);
    expect(_rows(tester), isNotEmpty);
  });

  testWidgets('follows the collection and the dried-out markers', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await _pump(tester);
    final String first = _rows(tester).first;
    await scope.settings.setOwnedSetIds(<String>{'classic_120', first});
    await tester.pumpAndSettle();
    expect(_rows(tester), isNot(contains(first)));
  });

  testWidgets('an open set that joins the collection says so', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await _pump(tester);
    await _openSet(tester, 'pastel_48');
    await scope.settings.setOwnedSetIds(<String>{'classic_120', 'pastel_48'});
    await tester.pumpAndSettle();
    expect(find.text(l10n.setAdvisorSetOwned), findsOneWidget);
    expect(_key('set-advisor-add'), findsNothing);
  });

  testWidgets('tablet landscape keeps the chosen set next to the list', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await _pump(tester, size: const Size(1280, 800));
    expect(_key('set-advisor-pane'), findsOneWidget);
    // The first set of the list is already open.
    final String first = _rows(tester).first;
    expect(_key('set-advisor-detail-$first'), findsOneWidget);

    await _openSet(tester, 'classic_200');
    expect(find.byType(SetAdvisorSetPage), findsNothing);
    expect(_key('set-advisor-detail-classic_200'), findsOneWidget);
    await _tap(tester, _key('set-advisor-add'));
    expect(scope.wishlist.ids, isNotEmpty);
    await _tap(tester, _key('set-advisor-remove'));
    expect(scope.wishlist.ids, isEmpty);

    // A line without the chosen set opens its own first one.
    await tester.tap(
      find.descendant(
        of: _key('set-advisor-lines'),
        matching: find.text(MarkerLine.kaala.label),
      ),
    );
    await tester.pumpAndSettle();
    expect(_key('set-advisor-detail-${_rows(tester).first}'), findsOneWidget);
  });

  testWidgets('tablet portrait opens the set on its own page', (
    WidgetTester tester,
  ) async {
    await _pump(tester, size: const Size(800, 1280));
    expect(_key('set-advisor-pane'), findsNothing);
    await _openSet(tester, 'classic_200');
    expect(find.byType(SetAdvisorSetPage), findsOneWidget);
  });

  for (final (String locale, bool dark, double scale, Size size)
      in <(String, bool, double, Size)>[
        ('de', false, 1.3, const Size(360, 740)),
        ('de', true, 1, const Size(412, 900)),
        ('es', false, 1, const Size(360, 740)),
        ('es', true, 1.3, const Size(412, 900)),
        ('fr', false, 1.3, const Size(360, 740)),
        ('pt', false, 1.3, const Size(360, 740)),
        ('it', false, 1.3, const Size(360, 740)),
        ('de', false, 1.3, const Size(1280, 800)),
        ('es', true, 1, const Size(1376, 1032)),
      ]) {
    testWidgets('fits $locale ${size.width.toInt()} x$scale '
        '${dark ? 'dark' : 'light'}', (WidgetTester tester) async {
      await _pump(
        tester,
        locale: locale,
        dark: dark,
        textScale: scale,
        size: size,
      );
      void check(String where) {
        expect(tester.takeException(), isNull, reason: where);
        expect(smallTapTargets(tester), isEmpty, reason: where);
        expect(truncatedTexts(tester), isEmpty, reason: where);
      }

      check('list');
      for (final String group in <String>['none', 'older']) {
        if (_key('set-advisor-$group').evaluate().isNotEmpty) {
          await _tap(tester, _key('set-advisor-$group'));
          check(group);
        }
      }
      await _openSet(tester, 'pastel_48');
      check('set');
      final Finder add = _key('set-advisor-add');
      final Rect dock = tester.getRect(add);
      await _tap(tester, add);
      check('added');
      expect(tester.getRect(_key('set-advisor-remove')), dock);
    });
  }

  stabilityTest('switching line moves nothing above the list', (
    WidgetTester tester,
    StabilityEnv env,
  ) async {
    await pumpStability(tester, env, const SetAdvisorPage());
    Future<void> line(String label) async => tester.tap(
      find.descendant(
        of: _key('set-advisor-lines'),
        matching: find.text(label),
      ),
    );
    await expectStableAcrossSegments(
      tester,
      env: env,
      anchors: <String, Finder>{
        'segments': _key('set-advisor-lines'),
        'legend': find.text(env.t.setAdvisorLegendOwned),
      },
      segments: <StabilitySegment>[
        for (final MarkerLine value in MarkerLine.values)
          (name: value.label, activate: () => line(value.label)),
        (name: 'all', activate: () => line(env.t.setAdvisorAllLines)),
      ],
    );
  });
}
