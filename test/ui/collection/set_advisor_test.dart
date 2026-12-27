import 'dart:async';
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
import 'package:ink_lab/ui/widgets/ink_overflow_menu.dart';

import '../../support/l10n.dart';
import '../../support/layout_stability.dart';
import '../../support/tap_targets.dart';
import '../../support/truncation.dart';

const MarkerBrand _ohuhu = MarkerBrand.ohuhuOahu;

/// A store whose writes wait for [gate], when there is one.
class _GatedStore implements KeyValueStore {
  final InMemoryKeyValueStore _inner = InMemoryKeyValueStore();
  Completer<void>? gate;

  @override
  Future<String?> getString(String key) => _inner.getString(key);

  @override
  Future<void> setString(String key, String value) async {
    await gate?.future;
    await _inner.setString(key, value);
  }

  @override
  Future<void> remove(String key) => _inner.remove(key);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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

/// The dock keeps its line: only the "⋯" box of a partial set takes width.
void _expectSameLine(Rect actual, Rect dock) {
  expect(actual.topLeft, dock.topLeft);
  expect(actual.height, dock.height);
}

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
  WishlistRepository? wishlist,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope base = AppScope.inMemory(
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
  final AppScope scope = wishlist == null
      ? base
      : AppScope(
          settings: base.settings,
          savedPalettes: base.savedPalettes,
          matchHistory: base.matchHistory,
          ownColors: base.ownColors,
          wishlist: wishlist,
          dried: base.dried,
          markerExtras: base.markerExtras,
          artworkDiary: base.artworkDiary,
          blendRecipes: base.blendRecipes,
          aiSettings: base.aiSettings,
          ideaFavorites: base.ideaFavorites,
          secrets: base.secrets,
          markers: base.markers,
          aiService: base.aiService,
          child: base.child,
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
    _expectSameLine(tester.getRect(_key('set-advisor-remove')), dock);

    // The undo survives leaving the page.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _openSet(tester, 'pastel_48');
    await _tap(tester, _key('set-advisor-remove'));
    expect(scope.wishlist.ids, <String>{before});
    expect(_key('set-advisor-add'), findsOneWidget);
  });

  test('a queued restore invalidates removal even with the same IDs', () async {
    final wishlist = StoredWishlistRepository(InMemoryKeyValueStore());
    const id = 'ohuhu_oahu:B08';
    await wishlist.add(id);
    final revision = wishlist.revision;
    final restore = wishlist.restore([id]);
    final removal = wishlist.update(remove: [id], expectedRevision: revision);
    await restore;
    expect((await removal).removed, isEmpty);
    expect(wishlist.ids, {id});
  });

  testWidgets('re-adding a wish expires the advisor removal', (tester) async {
    final scope = await _pump(tester, size: const Size(412, 1600));
    await _openSet(tester, 'pastel_48');
    await _tap(tester, _key('set-advisor-add'));
    final id = scope.wishlist.ids.first;
    await tester.pageBack();
    await tester.pumpAndSettle();
    await scope.wishlist.remove(id);
    await scope.wishlist.add(id);
    await _openSet(tester, 'pastel_48');
    await _tap(tester, _key('set-advisor-remove'));
    expect(
      find.text(l10n.setAdvisorRemoveCount(scope.wishlist.ids.length)),
      findsOneWidget,
    );
    expect(scope.wishlist.ids, contains(id));
  });

  testWidgets('all wished after restart: confirm the counted removal', (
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
    final fresh = entry.freshMarkers.map((color) => color.colorId).toSet();
    final store = InMemoryKeyValueStore();
    final previous = StoredWishlistRepository(store);
    final scope = await _pump(tester, wishlist: previous);
    await scope.wishlist.add(fresh.first);
    await _openSet(tester, 'pastel_48');
    final dock = tester.getRect(_key('set-advisor-add'));
    await _tap(tester, _key('set-advisor-add'));
    const unrelated = 'decotime:91';
    await previous.add(unrelated);

    final reopened = StoredWishlistRepository(store);
    await reopened.load();
    await _pump(
      tester,
      wishlist: reopened,
      home: const SetAdvisorSetPage(set: OhuhuSet.pastel48),
    );
    final remove = _key('set-advisor-remove');
    _expectSameLine(tester.getRect(remove), dock);
    await _tap(tester, remove);
    expect(find.text(l10n.setAdvisorRemoveCount(fresh.length)), findsOneWidget);
    expect(find.text(l10n.setAdvisorRemoveOverlap), findsOneWidget);
    await _tap(tester, find.text(l10n.settingsCancel));
    expect(reopened.ids, {...fresh, unrelated});
    await _tap(tester, remove);
    final confirm = find.text(l10n.collectionRemoveConfirm);
    await tester.tap(confirm);
    await tester.tap(confirm, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(reopened.ids, {unrelated});
    _expectSameLine(tester.getRect(_key('set-advisor-add')), dock);
  });

  testWidgets('partial removal intersects with fresh wishes at confirmation', (
    tester,
  ) async {
    final advice = adviseSets(
      colors: await _catalogue(),
      brand: _ohuhu,
      ownedSetIds: const {'classic_120'},
    );
    final entry = advice.ranked.firstWhere((e) => e.set == OhuhuSet.pastel48);
    final [acquired, remove, later, ...] = entry.freshMarkers
        .map((color) => color.colorId)
        .toList();
    final scope = await _pump(tester);
    await scope.wishlist.update(add: [acquired, remove]);
    await _openSet(tester, 'pastel_48');
    final dock = tester.getRect(_key('set-advisor-add'));
    await _tap(tester, find.byTooltip(l10n.commonMoreActions));
    await _tap(tester, find.text(l10n.wishlistRemove));
    expect(find.text(l10n.setAdvisorRemoveCount(2)), findsOneWidget);

    await scope.settings.addExtraMarkerIds({acquired});
    await tester.pumpAndSettle();
    expect(scope.wishlist.ids, isNot(contains(acquired)));
    await scope.dried.add(acquired);
    await scope.wishlist.update(add: [acquired, later, 'ohuhu_oahu:0']);
    await tester.pumpAndSettle();
    await _tap(tester, find.text(l10n.collectionRemoveConfirm));
    expect(scope.wishlist.ids, {acquired, later, 'ohuhu_oahu:0'});
    expect(tester.getRect(_key('set-advisor-add')), dock);
  });

  testWidgets(
    'overlapping set undos keep earlier wishes and double taps write once',
    (tester) async {
      final catalog = jsonEncode([
        for (final (code, hex, sets) in [
          ('R1', 'e04040', ['classic_40', 'classic_80']),
          ('G1', '40e040', ['classic_40']),
          ('B1', '4040e0', ['classic_80']),
        ])
          {
            'newCode': code,
            'newName': code,
            'oldCode': code,
            'oldName': code,
            'hex': hex,
            'sets': sets,
          },
      ]);
      final scope = await _pump(
        tester,
        state: _state(sets: const {}),
        catalogue: catalog,
      );
      const individual = 'ohuhu_oahu:G1';
      const shared = 'ohuhu_oahu:R1';
      await scope.wishlist.add(individual);
      await _openSet(tester, 'classic_40');
      final add = _key('set-advisor-add');
      final revision = scope.wishlist.revision;
      await tester.tap(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(scope.wishlist.revision, revision + 1);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _openSet(tester, 'classic_80');
      await _tap(tester, add);
      expect(scope.wishlist.ids, {individual, shared, 'ohuhu_oahu:B1'});
      await _tap(tester, _key('set-advisor-remove'));
      expect(scope.wishlist.ids, {individual, shared});
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _openSet(tester, 'classic_40');
      await _tap(tester, _key('set-advisor-remove'));
      expect(scope.wishlist.ids, {individual});
    },
  );

  testWidgets('the menu of the dock is there only for a partial set, off '
      'while it writes', (tester) async {
    final store = _GatedStore();
    final wishlist = StoredWishlistRepository(store);
    final scope = await _pump(
      tester,
      wishlist: wishlist,
      home: const SetAdvisorSetPage(set: OhuhuSet.pastel48),
      size: const Size(412, 1600),
    );
    final Finder menu = find.byType(InkOverflowMenu);
    expect(menu, findsNothing);

    final advice = adviseSets(
      colors: await _catalogue(),
      brand: _ohuhu,
      ownedSetIds: const {'classic_120'},
    );
    final entry = advice.ranked.firstWhere((e) => e.set == OhuhuSet.pastel48);
    await scope.wishlist.add(entry.freshMarkers.first.colorId);
    await tester.pumpAndSettle();
    expect(tester.widget<InkOverflowMenu>(menu).items.single.enabled, isTrue);

    store.gate = Completer<void>();
    await tester.tap(_key('set-advisor-add'));
    await tester.pump();
    expect(tester.widget<InkOverflowMenu>(menu).items.single.enabled, isFalse);
    store.gate!.complete();
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
  });

  testWidgets('the dock stays in place for hundreds of fresh colours', (
    tester,
  ) async {
    final scope = await _pump(
      tester,
      state: _state(sets: const {}),
      home: const SetAdvisorSetPage(set: OhuhuSet.classic320),
      size: const Size(360, 740),
      locale: 'de',
      textScale: 1.5,
    );
    final add = _key('set-advisor-add');
    final remove = _key('set-advisor-remove');
    final dock = tester.getRect(add);
    await scope.wishlist.add('ohuhu_oahu:120');
    await tester.pumpAndSettle();
    _expectSameLine(tester.getRect(add), dock);
    await _tap(tester, add);
    expect(scope.wishlist.ids.length, greaterThan(250));
    _expectSameLine(tester.getRect(remove), dock);
    await _tap(tester, remove);
    expect(scope.wishlist.ids, {'ohuhu_oahu:120'});
    _expectSameLine(tester.getRect(add), dock);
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
