import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/model/custom_marker.dart'
    show customMarkersEnabled;
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/icons/ink_icons.dart';
import 'package:ink_lab/ui/pages/collection/brand_picker.dart';
import 'package:ink_lab/ui/pages/collection/collection_summary.dart';
import 'package:ink_lab/ui/pages/collection/owned_brands.dart';
import 'package:ink_lab/ui/pages/custom/custom_sets_sheet.dart'
    show newCustomSetRequest;
import 'package:ink_lab/ui/pages/onboarding/onboarding_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/theme/tokens.dart';
import 'package:ink_lab/ui/widgets/brand_list.dart';
import 'package:ink_lab/ui/widgets/ink_sheet.dart';

import '../support/l10n.dart';
import '../support/layout_stability.dart';
import '../support/truncation.dart';

// The brand list (first-run setup and the brand picker of My collection):
// the search, the groups, the selection, the restored draft and, above all,
// that nothing moves while the search filters, in six languages, at 360, 412
// and 768 dp, at text scale 1.0 and 1.3, in the light and the dark theme.

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Finder _row(MarkerBrand brand) => _key('row-${brand.id}');

Finder _searchInput() => find.descendant(
  of: find.byKey(brandSearchFieldKey),
  matching: find.byType(TextField),
);

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_searchInput(), text);
  await tester.pumpAndSettle();
}

Finder _tick(Finder within) => find.descendant(
  of: within,
  matching: find.byWidgetPredicate(
    (Widget w) => w is InkIcon && w.icon == InkIcons.check,
  ),
);

/// The brands whose row is on screen, in the order they are drawn, not
/// counting the custom markers: their row is a group of its own, always
/// there (also while searching), and the group 'the custom markers group'
/// checks it.
List<MarkerBrand> _shown(WidgetTester tester) {
  final List<MarkerBrand> shown =
      <MarkerBrand>[
        for (final MarkerBrand b in MarkerBrand.bundled)
          if (_row(b).evaluate().isNotEmpty) b,
      ]..sort(
        (MarkerBrand a, MarkerBrand b) => tester
            .getTopLeft(_row(a))
            .dy
            .compareTo(tester.getTopLeft(_row(b)).dy),
      );
  return shown;
}

/// A [BrandList] on its own, tall enough to show every row.
Future<ValueNotifier<MarkerBrand>> _pumpList(
  WidgetTester tester, {
  MarkerBrand selected = MarkerBrand.ohuhuOahu,
  List<MarkerBrand>? tapped,
  Map<MarkerBrand, OwnedBrandCount> owned =
      const <MarkerBrand, OwnedBrandCount>{},
  VoidCallback? onBrandMissing,
}) async {
  tester.view.physicalSize = const Size(412, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  useEnglishDevice(tester);
  final ValueNotifier<MarkerBrand> current = ValueNotifier<MarkerBrand>(
    selected,
  );
  addTearDown(current.dispose);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      home: Scaffold(
        body: ValueListenableBuilder<MarkerBrand>(
          valueListenable: current,
          builder: (BuildContext context, MarkerBrand brand, Widget? _) =>
              ListView(
                padding: const EdgeInsets.all(InkSpacing.gutter),
                children: <Widget>[
                  BrandList(
                    selected: brand,
                    owned: owned,
                    onBrandMissing: onBrandMissing,
                    rowKey: (MarkerBrand b) => ValueKey<String>('row-${b.id}'),
                    onSelected: (MarkerBrand b) {
                      tapped?.add(b);
                      current.value = b;
                    },
                  ),
                ],
              ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return current;
}

/// Oahu 160 (sets), seven Copic markers and one DecoTime marker.
Future<AppSettingsState> _collectionState(MarkerRepository markers) async {
  final List<MarkerColor> copic = await markers.loadColors(MarkerBrand.copic);
  final List<MarkerColor> deco = await markers.loadColors(MarkerBrand.decoTime);
  return AppSettingsState(
    onboardingCompleted: true,
    settings: AppSettings(
      ownedSetIds: const <String>{'classic_160'},
      extraMarkerIds: <String>{
        for (final MarkerColor c in copic.take(7)) c.colorId,
        deco.first.colorId,
        // A marker that is not in the catalogue is not owned.
        'arrtx:NOT-A-CODE',
      },
    ),
  );
}

void main() {
  setUpAll(loadAppFonts);

  group('the search key', () {
    test('ignores case, accents and punctuation', () {
      expect(brandSearchKey("Graph'it"), 'graphit');
      expect(brandSearchKey('Touch Twin'), 'touchtwin');
      expect(brandSearchKey('touch-twin'), 'touchtwin');
      expect(brandSearchKey('Prísmacolor Prémier'), 'prismacolorpremier');
      expect(brandSearchKey('PROMARKER'), 'promarker');
      expect(brandSearchKey('  Ñandú  '), 'nandu');
      expect(brandSearchKey('Straße'), 'strasse');
      expect(brandSearchKey(''), '');
      expect(brandSearchKey("' -"), '');
    });

    test('finds a brand by a partial word, in any case', () {
      bool matches(MarkerBrand b, String q) => brandMatchesQuery(b, q);
      expect(matches(MarkerBrand.touchTwin, 'touch'), isTrue);
      expect(matches(MarkerBrand.touchTwin, 'TWIN'), isTrue);
      expect(matches(MarkerBrand.touchTwin, 'touch twin'), isTrue);
      expect(matches(MarkerBrand.touchTwin, 'touchtwin'), isTrue);
      expect(matches(MarkerBrand.promarker, 'promar'), isTrue);
      expect(matches(MarkerBrand.promarkerBrush, 'promar'), isTrue);
      expect(matches(MarkerBrand.kurecolor, 'zig'), isTrue);
      expect(matches(MarkerBrand.graphit, 'graphit'), isTrue);
      expect(matches(MarkerBrand.graphit, "graph'"), isTrue);
      expect(matches(MarkerBrand.prismacolor, 'PRÍSMA'), isTrue);
      expect(matches(MarkerBrand.marvyLePlume, 'le plume'), isTrue);
      expect(matches(MarkerBrand.artistsLoft, 'artist'), isTrue);
      expect(matches(MarkerBrand.copic, 'ohuhu'), isFalse);
      expect(matches(MarkerBrand.copic, 'xyz'), isFalse);
      // Nothing typed (or only a space): every brand.
      for (final MarkerBrand brand in MarkerBrand.values) {
        expect(matches(brand, ''), isTrue);
        expect(matches(brand, '  '), isTrue);
      }
    });
  });

  group('the groups', () {
    test('Popular is the six most-owned brands, in that order', () {
      expect(popularBrands, <MarkerBrand>[
        MarkerBrand.ohuhuOahu,
        MarkerBrand.copic,
        MarkerBrand.arrtx,
        MarkerBrand.touchTwin,
        MarkerBrand.promarker,
        MarkerBrand.prismacolor,
      ]);
    });

    test('More brands is every other brand, alphabetical', () {
      expect(moreBrands.map((MarkerBrand b) => b.label), <String>[
        "Artist's Loft",
        'Blick Studio Brush',
        'DecoTime',
        'Finecolour',
        "Graph'it",
        'Marvy Le Plume',
        'Promarker Brush',
        'Spectrum Noir',
        'ZIG Kurecolor',
      ]);
    });

    test('every brand is in exactly one group', () {
      final List<MarkerBrand> all = <MarkerBrand>[
        ...popularBrands,
        ...moreBrands,
      ];
      // The custom markers have a group of their own, after these two.
      expect(all.toSet(), MarkerBrand.bundled.toSet());
      expect(all, hasLength(MarkerBrand.bundled.length));
      expect(MarkerBrand.pickable, <MarkerBrand>[
        ...MarkerBrand.bundled,
        MarkerBrand.custom,
      ]);
    });

    test('custom markers are in neither group, and off when switched off', () {
      expect(customMarkersEnabled, isTrue);
      expect(popularBrands, isNot(contains(MarkerBrand.custom)));
      expect(moreBrands, isNot(contains(MarkerBrand.custom)));
      MarkerBrand.debugOfferCustom = false;
      addTearDown(() => MarkerBrand.debugOfferCustom = null);
      expect(MarkerBrand.pickable, MarkerBrand.bundled);
    });

    testWidgets('are drawn under their heads, popular first', (tester) async {
      await _pumpList(tester);
      expect(find.text(l10n.brandGroupPopular.toUpperCase()), findsOneWidget);
      expect(find.text(l10n.brandGroupMore.toUpperCase()), findsOneWidget);
      expect(_shown(tester), <MarkerBrand>[...popularBrands, ...moreBrands]);
      final double popularHead = tester
          .getTopLeft(find.byKey(brandGroupPopularKey))
          .dy;
      final double moreHead = tester
          .getTopLeft(find.byKey(brandGroupMoreKey))
          .dy;
      expect(
        popularHead,
        lessThan(tester.getTopLeft(_row(popularBrands.first)).dy),
      );
      expect(
        moreHead,
        greaterThan(tester.getTopLeft(_row(popularBrands.last)).dy),
      );
      expect(moreHead, lessThan(tester.getTopLeft(_row(moreBrands.first)).dy));
    });

    testWidgets('each row has the name and the brand line under it', (
      tester,
    ) async {
      await _pumpList(tester);
      for (final MarkerBrand brand in MarkerBrand.bundled) {
        expect(
          find.descendant(of: _row(brand), matching: find.text(brand.label)),
          findsOneWidget,
          reason: brand.label,
        );
        expect(
          find.descendant(
            of: _row(brand),
            matching: find.text(l10n.onboardingBrandLine(brand)),
          ),
          findsOneWidget,
          reason: brand.label,
        );
        expect(
          tester.getSize(_row(brand)).height,
          greaterThanOrEqualTo(InkGeometry.target),
          reason: brand.label,
        );
      }
    });
  });

  group('the custom markers group', () {
    testWidgets('is the last group, with its own head and the create hint', (
      tester,
    ) async {
      await _pumpList(tester);
      expect(find.byKey(brandGroupCustomKey), findsOneWidget);
      expect(
        find.text(l10n.customBrandNotListed.toUpperCase()),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.byKey(brandGroupCustomKey)).dy,
        greaterThan(tester.getTopLeft(_row(moreBrands.last)).dy),
      );
      expect(
        find.descendant(
          of: _row(MarkerBrand.custom),
          matching: find.text(l10n.brandCustom),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _row(MarkerBrand.custom),
          matching: find.text(l10n.customBrandCreateHint),
        ),
        findsOneWidget,
      );
    });

    testWidgets('stays while searching, and is the only row when nothing '
        'matches', (tester) async {
      await _pumpList(tester);
      await _type(tester, 'copic');
      expect(_shown(tester), <MarkerBrand>[MarkerBrand.copic]);
      expect(_row(MarkerBrand.custom), findsOneWidget);
      await _type(tester, 'xyz');
      expect(_shown(tester), isEmpty);
      expect(find.byKey(brandSearchEmptyKey), findsOneWidget);
      expect(_row(MarkerBrand.custom), findsOneWidget);
    });

    testWidgets('is a choice like any brand in the brand picker', (
      tester,
    ) async {
      final List<MarkerBrand> tapped = <MarkerBrand>[];
      await _pumpList(tester, tapped: tapped);
      await tester.tap(_row(MarkerBrand.custom));
      await tester.pumpAndSettle();
      expect(tapped, <MarkerBrand>[MarkerBrand.custom]);
      expect(_tick(_row(MarkerBrand.custom)), findsOneWidget);
    });

    testWidgets('is left out when custom markers are switched off', (
      tester,
    ) async {
      MarkerBrand.debugOfferCustom = false;
      addTearDown(() => MarkerBrand.debugOfferCustom = null);
      await _pumpList(tester);
      expect(find.byKey(brandGroupCustomKey), findsNothing);
      expect(_row(MarkerBrand.custom), findsNothing);
      await _type(tester, 'xyz');
      expect(_row(MarkerBrand.custom), findsNothing);
    });

    testWidgets('in the first-run setup the row is the action "My brand '
        'isn\'t here": no tick, a chevron, also when the search finds '
        'nothing', (tester) async {
      int missing = 0;
      final List<MarkerBrand> tapped = <MarkerBrand>[];
      await _pumpList(
        tester,
        tapped: tapped,
        selected: MarkerBrand.custom,
        onBrandMissing: () => missing++,
      );
      final Finder row = _row(MarkerBrand.custom);
      expect(
        find.descendant(
          of: row,
          matching: find.text(l10n.onboardingBrandMissing),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row,
          matching: find.text(l10n.onboardingBrandMissingHint),
        ),
        findsOneWidget,
      );
      expect(_tick(row), findsNothing);
      expect(
        find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (Widget w) => w is InkIcon && w.icon == InkIcons.chevronRight,
          ),
        ),
        findsOneWidget,
      );
      await _type(tester, 'xyz');
      expect(_shown(tester), isEmpty);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(missing, 1);
      expect(tapped, isEmpty);
    });
  });

  group('your brands', () {
    // Ohuhu by sets, Copic (popular) and DecoTime and Promarker Brush (the
    // rest) marker by marker.
    final Map<MarkerBrand, OwnedBrandCount> owned =
        <MarkerBrand, OwnedBrandCount>{
          MarkerBrand.ohuhuOahu: const OwnedBrandCount(
            brand: MarkerBrand.ohuhuOahu,
            markerCount: 161,
            rangeCount: 358,
            setCount: 1,
          ),
          MarkerBrand.copic: const OwnedBrandCount(
            brand: MarkerBrand.copic,
            markerCount: 284,
            rangeCount: 313,
          ),
          MarkerBrand.promarkerBrush: const OwnedBrandCount(
            brand: MarkerBrand.promarkerBrush,
            markerCount: 5,
            rangeCount: 48,
          ),
          MarkerBrand.decoTime: const OwnedBrandCount(
            brand: MarkerBrand.decoTime,
            markerCount: 1,
            rangeCount: 313,
          ),
        };

    test(
      'the line says the sets for Ohuhu and "x of y owned" for the rest',
      () {
        expect(owned[MarkerBrand.ohuhuOahu]!.line(l10n), '1 set · 161 markers');
        expect(owned[MarkerBrand.copic]!.line(l10n), '284 of 313 owned');
        expect(
          const OwnedBrandCount(
            brand: MarkerBrand.ohuhuOahu,
            markerCount: 40,
            rangeCount: 358,
            setCount: 2,
          ).line(l10n),
          '2 sets · 40 markers',
        );
        // Ohuhu with loose markers only: no set to count.
        expect(
          const OwnedBrandCount(
            brand: MarkerBrand.ohuhuOahu,
            markerCount: 3,
            rangeCount: 358,
          ).line(l10n),
          '3 markers',
        );
      },
    );

    test('the line is plural-aware in every language', () {
      for (final AppLocalizations t in <AppLocalizations>[
        l10n,
        ...l10nTranslated,
      ]) {
        final String one = t.brandOwnedLine(1, 313);
        final String many = t.brandOwnedLine(284, 313);
        expect(one, startsWith('1 '), reason: t.localeName);
        expect(many, startsWith('284 '), reason: t.localeName);
        expect(one, contains('313'), reason: t.localeName);
        expect(many, contains('313'), reason: t.localeName);
      }
      expect(l10nEs.brandOwnedLine(1, 313), '1 de 313 tuyo');
      expect(l10nEs.brandOwnedLine(284, 313), '284 de 313 tuyos');
      expect(l10nFr.brandOwnedLine(1, 313), '1 sur 313 possédé');
      expect(l10nFr.brandOwnedLine(284, 313), '284 sur 313 possédés');
      expect(l10nIt.brandOwnedLine(1, 313), '1 di 313 posseduto');
      expect(l10nIt.brandOwnedLine(284, 313), '284 di 313 posseduti');
      expect(l10nPt.brandOwnedLine(1, 313), '1 de 313 teu');
      expect(l10nPt.brandOwnedLine(284, 313), '284 de 313 teus');
      expect(l10nDe.brandOwnedLine(284, 313), '284 von 313 im Besitz');
    });

    testWidgets('is the first group, in the app order, with no duplicates', (
      tester,
    ) async {
      await _pumpList(tester, owned: owned);
      expect(find.text(l10n.brandGroupOwned.toUpperCase()), findsOneWidget);
      // Owned: the popular ranking first, then alphabetical. The rest keeps
      // its own order without them.
      expect(_shown(tester), <MarkerBrand>[
        MarkerBrand.ohuhuOahu,
        MarkerBrand.copic,
        MarkerBrand.decoTime,
        MarkerBrand.promarkerBrush,
        MarkerBrand.arrtx,
        MarkerBrand.touchTwin,
        MarkerBrand.promarker,
        MarkerBrand.prismacolor,
        for (final MarkerBrand b in moreBrands)
          if (!owned.containsKey(b)) b,
      ]);
      for (final MarkerBrand brand in MarkerBrand.pickable) {
        expect(_row(brand), findsOneWidget, reason: brand.label);
      }
      // Nothing is owned of custom markers: their own group, as always.
      expect(_row(MarkerBrand.custom), findsOneWidget);
      final double ownedHead = tester
          .getTopLeft(find.byKey(brandGroupOwnedKey))
          .dy;
      final double popularHead = tester
          .getTopLeft(find.byKey(brandGroupPopularKey))
          .dy;
      final double moreHead = tester
          .getTopLeft(find.byKey(brandGroupMoreKey))
          .dy;
      expect(
        ownedHead,
        lessThan(tester.getTopLeft(_row(MarkerBrand.ohuhuOahu)).dy),
      );
      expect(
        tester.getTopLeft(_row(MarkerBrand.promarkerBrush)).dy,
        lessThan(popularHead),
      );
      expect(popularHead, lessThan(moreHead));
    });

    testWidgets('says what is owned on the second line', (tester) async {
      await _pumpList(tester, owned: owned);
      Finder line(MarkerBrand b, String text) =>
          find.descendant(of: _row(b), matching: find.text(text));
      expect(
        line(MarkerBrand.ohuhuOahu, '1 set · 161 markers'),
        findsOneWidget,
      );
      expect(line(MarkerBrand.copic, '284 of 313 owned'), findsOneWidget);
      expect(line(MarkerBrand.decoTime, '1 of 313 owned'), findsOneWidget);
      expect(line(MarkerBrand.promarkerBrush, '5 of 48 owned'), findsOneWidget);
      // A brand with nothing owned keeps its generic line.
      expect(
        line(MarkerBrand.arrtx, l10n.onboardingBrandLine(MarkerBrand.arrtx)),
        findsOneWidget,
      );
      expect(
        line(MarkerBrand.copic, l10n.onboardingBrandLine(MarkerBrand.copic)),
        findsNothing,
      );
      final SemanticsHandle semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(_row(MarkerBrand.copic)).label,
        '${MarkerBrand.copic.label}, 284 of 313 owned',
      );
      semantics.dispose();
    });

    testWidgets('keeps the tick of the chosen brand wherever it is', (
      tester,
    ) async {
      await _pumpList(tester, owned: owned, selected: MarkerBrand.copic);
      for (final MarkerBrand brand in MarkerBrand.pickable) {
        expect(
          _tick(_row(brand)),
          brand == MarkerBrand.copic ? findsOneWidget : findsNothing,
          reason: brand.label,
        );
      }
    });

    testWidgets('a brand that is not owned keeps its tick in its own group', (
      tester,
    ) async {
      await _pumpList(tester, owned: owned, selected: MarkerBrand.kurecolor);
      expect(_tick(_row(MarkerBrand.kurecolor)), findsOneWidget);
      expect(_tick(_row(MarkerBrand.copic)), findsNothing);
    });

    testWidgets('is found by the search like the other groups', (tester) async {
      await _pumpList(tester, owned: owned);
      // Promarker (popular) and Promarker Brush (owned).
      await _type(tester, 'promar');
      expect(_shown(tester), <MarkerBrand>[
        MarkerBrand.promarkerBrush,
        MarkerBrand.promarker,
      ]);
      expect(find.byKey(brandGroupOwnedKey), findsOneWidget);
      expect(find.byKey(brandGroupPopularKey), findsOneWidget);
      expect(find.byKey(brandGroupMoreKey), findsNothing);

      // Only owned brands match: the other heads leave with their rows.
      await _type(tester, 'deco');
      expect(_shown(tester), <MarkerBrand>[MarkerBrand.decoTime]);
      expect(find.byKey(brandGroupOwnedKey), findsOneWidget);
      expect(find.byKey(brandGroupPopularKey), findsNothing);
      expect(find.byKey(brandGroupMoreKey), findsNothing);

      // No owned brand matches: the group drops out whole.
      await _type(tester, 'zig');
      expect(_shown(tester), <MarkerBrand>[MarkerBrand.kurecolor]);
      expect(find.byKey(brandGroupOwnedKey), findsNothing);
      expect(find.byKey(brandGroupMoreKey), findsOneWidget);

      await _type(tester, 'xyz');
      expect(find.byKey(brandSearchEmptyKey), findsOneWidget);
      expect(find.byKey(brandGroupOwnedKey), findsNothing);

      await _type(tester, '');
      expect(find.byKey(brandGroupOwnedKey), findsOneWidget);
    });

    testWidgets('the keyboard search key picks an owned brand left alone', (
      tester,
    ) async {
      final List<MarkerBrand> tapped = <MarkerBrand>[];
      await _pumpList(tester, owned: owned, tapped: tapped);
      await _type(tester, 'deco');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(tapped, <MarkerBrand>[MarkerBrand.decoTime]);
    });

    testWidgets('is not there when nothing is owned', (tester) async {
      await _pumpList(tester);
      expect(find.byKey(brandGroupOwnedKey), findsNothing);
      expect(find.text(l10n.brandGroupOwned.toUpperCase()), findsNothing);
    });
  });

  group('the search', () {
    testWidgets('filters by a partial name and keeps the groups', (
      tester,
    ) async {
      await _pumpList(tester);
      await _type(tester, 'promar');
      // Promarker is popular, Promarker Brush is in the rest.
      expect(_shown(tester), <MarkerBrand>[
        MarkerBrand.promarker,
        MarkerBrand.promarkerBrush,
      ]);
      expect(find.byKey(brandGroupPopularKey), findsOneWidget);
      expect(find.byKey(brandGroupMoreKey), findsOneWidget);

      // Only the rest has it: the Popular head leaves with its rows.
      await _type(tester, 'zig');
      expect(_shown(tester), <MarkerBrand>[MarkerBrand.kurecolor]);
      expect(find.byKey(brandGroupPopularKey), findsNothing);
      expect(find.byKey(brandGroupMoreKey), findsOneWidget);

      await _type(tester, 'touch');
      expect(_shown(tester), <MarkerBrand>[MarkerBrand.touchTwin]);
      expect(find.byKey(brandGroupPopularKey), findsOneWidget);
      expect(find.byKey(brandGroupMoreKey), findsNothing);
    });

    testWidgets('ignores case and accents, in the query and the name', (
      tester,
    ) async {
      await _pumpList(tester);
      await _type(tester, 'PRÍSMA');
      expect(_shown(tester), <MarkerBrand>[MarkerBrand.prismacolor]);
      await _type(tester, 'sPeCtRúM');
      expect(_shown(tester), <MarkerBrand>[MarkerBrand.spectrumNoir]);
      await _type(tester, "graph'");
      expect(_shown(tester), <MarkerBrand>[MarkerBrand.graphit]);
      await _type(tester, 'le plume');
      expect(_shown(tester), <MarkerBrand>[MarkerBrand.marvyLePlume]);
    });

    testWidgets('says so in one line when nothing matches, and recovers', (
      tester,
    ) async {
      await _pumpList(tester);
      await _type(tester, 'xyz');
      expect(_shown(tester), isEmpty);
      expect(find.byKey(brandGroupPopularKey), findsNothing);
      expect(find.byKey(brandGroupMoreKey), findsNothing);
      expect(find.byKey(brandSearchEmptyKey), findsOneWidget);
      expect(find.text(l10n.brandSearchEmpty), findsOneWidget);

      // The clear button of the field brings every brand back.
      await tester.tap(find.byTooltip(l10n.commonClearSearch));
      await tester.pumpAndSettle();
      expect(find.byKey(brandSearchEmptyKey), findsNothing);
      expect(_shown(tester), <MarkerBrand>[...popularBrands, ...moreBrands]);
    });

    testWidgets('picks the only brand left with the keyboard search key', (
      tester,
    ) async {
      final List<MarkerBrand> tapped = <MarkerBrand>[];
      await _pumpList(tester, tapped: tapped);
      await _type(tester, 'promar');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      // Two brands match: nothing is chosen for the user.
      expect(tapped, isEmpty);

      await _type(tester, 'blick');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(tapped, <MarkerBrand>[MarkerBrand.blickBrush]);
    });
  });

  group('the selection', () {
    testWidgets('marks the chosen brand with a fill and a tick', (
      tester,
    ) async {
      final List<MarkerBrand> tapped = <MarkerBrand>[];
      await _pumpList(tester, selected: MarkerBrand.kurecolor, tapped: tapped);
      for (final MarkerBrand brand in MarkerBrand.pickable) {
        expect(
          _tick(_row(brand)),
          brand == MarkerBrand.kurecolor ? findsOneWidget : findsNothing,
          reason: brand.label,
        );
      }
      final SemanticsHandle semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(_row(MarkerBrand.kurecolor)).label,
        '${MarkerBrand.kurecolor.label}, '
        '${l10n.onboardingBrandLine(MarkerBrand.kurecolor)}',
      );
      semantics.dispose();

      // Tapping another brand reports it and moves the mark.
      await tester.tap(_row(MarkerBrand.blickBrush));
      await tester.pumpAndSettle();
      expect(tapped, <MarkerBrand>[MarkerBrand.blickBrush]);
      expect(_tick(_row(MarkerBrand.blickBrush)), findsOneWidget);
      expect(_tick(_row(MarkerBrand.kurecolor)), findsNothing);
    });

    testWidgets('a filtered-out brand stays chosen', (tester) async {
      await _pumpList(tester, selected: MarkerBrand.kurecolor);
      await _type(tester, 'copic');
      expect(_row(MarkerBrand.kurecolor), findsNothing);
      await _type(tester, '');
      expect(_tick(_row(MarkerBrand.kurecolor)), findsOneWidget);
    });
  });

  group('the first-run setup', () {
    Future<AppScope> pumpOnboarding(
      WidgetTester tester, {
      OnboardingDraft? draft,
    }) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      useEnglishDevice(tester);
      final AppScope scope = AppScope.inMemory(
        markers: MarkerRepository(
          loadAsset: (String path) => File(path).readAsStringSync(),
        ),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          theme: AppTheme.light(),
          home: const OnboardingPage(),
        ),
        // First run: a draft is only restored while the setup is not done.
        settingsState: AppScope.previewSettings().copyWith(
          onboardingCompleted: false,
        ),
      );
      if (draft != null) await scope.settings.setOnboardingDraft(draft);
      await tester.pumpWidget(scope);
      await tester.pumpAndSettle();
      return scope;
    }

    Future<void> show(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('searches, picks a new brand and saves the draft', (
      tester,
    ) async {
      final AppScope scope = await pumpOnboarding(tester);
      await _type(tester, 'artist');
      final Finder row = _key(onboardingBrandCardKey(MarkerBrand.artistsLoft));
      expect(row, findsOneWidget);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(_tick(row), findsOneWidget);
      expect(scope.settings.onboardingDraft!.brandId, 'artists_loft');
      expect(scope.settings.onboardingDraft!.step, 'brand');
      // Nothing reached the settings yet.
      expect(scope.settings.brand, MarkerBrand.ohuhuOahu);

      // On to the markers step, and the summary names the brand.
      await tester.tap(_key('onboarding-next'));
      await tester.pumpAndSettle();
      expect(
        find.text(l10n.onboardingMarkersTitle(MarkerBrand.artistsLoft.label)),
        findsOneWidget,
      );
      expect(scope.settings.onboardingDraft!.step, 'markers');
      await tester.tap(_key('onboarding-next'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.onboardingStep(3, 3)), findsOneWidget);
      expect(_key('onboarding-summary'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('onboarding-summary'),
          matching: find.text(MarkerBrand.artistsLoft.label),
        ),
        findsOneWidget,
      );
      await tester.tap(_key('onboarding-next'));
      await tester.pumpAndSettle();
      // The preview scope already owns Oahu 160: the setup asks before it
      // replaces that collection.
      await tester.tap(
        find.widgetWithText(FilledButton, l10n.collectionReplaceConfirm),
      );
      await tester.pumpAndSettle();
      expect(scope.settings.brand, MarkerBrand.artistsLoft);
    });

    testWidgets('"My brand isn\'t here" ends the setup on the custom brand and '
        'asks for "New set", keeping the collection', (tester) async {
      addTearDown(() => newCustomSetRequest.value = false);
      final AppScope scope = await pumpOnboarding(tester);
      final Set<String> owned = <String>{
        ...scope.settings.settings.ownedSetIds,
      };
      expect(owned, isNotEmpty);
      await _type(tester, 'xyz');
      // Also with nothing found: the row is the way out.
      final Finder row = _key(onboardingBrandCardKey(MarkerBrand.custom));
      expect(row, findsOneWidget);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(scope.settings.onboardingCompleted, isTrue);
      expect(scope.settings.brand, MarkerBrand.custom);
      expect(scope.settings.onboardingDraft, isNull);
      expect(scope.settings.settings.ownedSetIds, owned);
      expect(newCustomSetRequest.value, isTrue);
    });

    testWidgets('run again from Settings, "My brand isn\'t here" switches the '
        'brand, closes the page and keeps the collection', (tester) async {
      addTearDown(() => newCustomSetRequest.value = false);
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      useEnglishDevice(tester);
      final AppScope scope = AppScope.inMemory(
        markers: MarkerRepository(
          loadAsset: (String path) => File(path).readAsStringSync(),
        ),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          theme: AppTheme.light(),
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: TextButton(
                key: const ValueKey<String>('open-setup'),
                onPressed: () => OnboardingPage.open(context),
                child: const Text('setup'),
              ),
            ),
          ),
        ),
        settingsState: AppScope.previewSettings(),
      );
      await tester.pumpWidget(scope);
      final Set<String> owned = <String>{
        ...scope.settings.settings.ownedSetIds,
      };
      expect(owned, isNotEmpty);
      await tester.tap(_key('open-setup'));
      await tester.pumpAndSettle();
      expect(find.byKey(OnboardingPage.pageKey), findsOneWidget);
      final Finder missing = _key(onboardingBrandCardKey(MarkerBrand.custom));
      await tester.ensureVisible(missing);
      await tester.pumpAndSettle();
      await tester.tap(missing);
      await tester.pumpAndSettle();
      // No "replace the collection?" question: nothing is replaced.
      expect(find.text(l10n.collectionReplaceTitle), findsNothing);
      expect(find.byKey(OnboardingPage.pageKey), findsNothing);
      expect(scope.settings.brand, MarkerBrand.custom);
      expect(scope.settings.settings.ownedSetIds, owned);
      expect(newCustomSetRequest.value, isTrue);
    });

    testWidgets('a repeat setup opens on a bundled brand when custom is the '
        'active one', (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      useEnglishDevice(tester);
      final AppScope scope = AppScope.inMemory(
        markers: MarkerRepository(
          loadAsset: (String path) => File(path).readAsStringSync(),
        ),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          theme: AppTheme.light(),
          home: const OnboardingPage(),
        ),
        settingsState: AppScope.previewSettings().copyWith(
          brand: MarkerBrand.custom,
        ),
      );
      await tester.pumpWidget(scope);
      await tester.pumpAndSettle();
      final Finder ohuhu = _key(onboardingBrandCardKey(MarkerBrand.ohuhuOahu));
      await tester.ensureVisible(ohuhu);
      expect(_tick(ohuhu), findsOneWidget);
      expect(
        _tick(_key(onboardingBrandCardKey(MarkerBrand.custom))),
        findsNothing,
      );
    });

    testWidgets('restores a draft that chose a new brand, marked in the list', (
      tester,
    ) async {
      await pumpOnboarding(
        tester,
        draft: OnboardingDraft(step: 'brand', brandId: 'marvy_le_plume'),
      );
      final Finder row = _key(onboardingBrandCardKey(MarkerBrand.marvyLePlume));
      await show(tester, row);
      expect(_tick(row), findsOneWidget);
      expect(
        _tick(_key(onboardingBrandCardKey(MarkerBrand.ohuhuOahu))),
        findsNothing,
      );
      // The search is empty and the groups are whole; nothing is owned yet,
      // so there is no "Your brands" group.
      expect(find.byKey(brandGroupOwnedKey), findsNothing);
      expect(find.byKey(brandGroupPopularKey), findsOneWidget);
      expect(find.byKey(brandGroupMoreKey), findsOneWidget);
    });

    testWidgets('restores a draft that is already on the markers step', (
      tester,
    ) async {
      final AppScope scope = await pumpOnboarding(
        tester,
        draft: OnboardingDraft(step: 'markers', brandId: 'blick_brush'),
      );
      expect(find.text(l10n.onboardingStep(2, 3)), findsOneWidget);
      expect(
        find.text(l10n.onboardingMarkersTitle(MarkerBrand.blickBrush.label)),
        findsOneWidget,
      );
      // Back to the list: the restored brand is the marked one.
      await tester.tap(_key('onboarding-back'));
      await tester.pumpAndSettle();
      final Finder row = _key(onboardingBrandCardKey(MarkerBrand.blickBrush));
      await show(tester, row);
      expect(_tick(row), findsOneWidget);
      expect(scope.settings.brand, MarkerBrand.ohuhuOahu);
    });
  });

  group('the brand picker with a collection', () {
    // A fresh repository per test: its loads belong to the test's own zone.
    late MarkerRepository markers;
    setUp(() {
      markers = MarkerRepository(
        loadAsset: (String path) => File(path).readAsStringSync(),
      );
    });

    Future<AppSettingsState> collection() => _collectionState(markers);

    test('counts what is owned, brand by brand', () async {
      final AppScope scope = AppScope.inMemory(
        markers: markers,
        settingsState: await collection(),
        child: const SizedBox.shrink(),
      );
      final List<MarkerColor> ohuhu = await markers.loadColors(
        MarkerBrand.ohuhuOahu,
      );
      final List<MarkerColor> copic = await markers.loadColors(
        MarkerBrand.copic,
      );
      final List<MarkerColor> deco = await markers.loadColors(
        MarkerBrand.decoTime,
      );
      // A dried-out marker is still owned.
      await scope.dried.add(copic.first.colorId);

      final Map<MarkerBrand, OwnedBrandCount> owned = await loadOwnedBrands(
        scope,
      );
      expect(owned.keys.toSet(), <MarkerBrand>{
        MarkerBrand.ohuhuOahu,
        MarkerBrand.copic,
        MarkerBrand.decoTime,
      });
      expect(
        owned[MarkerBrand.ohuhuOahu]!.markerCount,
        ohuhu.where((MarkerColor c) => c.sets.contains('classic_160')).length,
      );
      expect(owned[MarkerBrand.ohuhuOahu]!.setCount, 1);
      expect(owned[MarkerBrand.copic]!.markerCount, 7);
      expect(owned[MarkerBrand.copic]!.rangeCount, copic.length);
      expect(owned[MarkerBrand.decoTime]!.markerCount, 1);
      expect(owned[MarkerBrand.decoTime]!.rangeCount, deco.length);
    });

    test('a fresh install owns nothing', () async {
      final AppScope scope = AppScope.inMemory(
        markers: markers,
        settingsState: AppSettingsState(),
        child: const SizedBox.shrink(),
      );
      expect(await loadOwnedBrands(scope), isEmpty);
    });

    testWidgets('the sheet opens with Your brands already in place', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      useEnglishDevice(tester);
      final AppSettingsState state = await collection();
      final List<MarkerColor> ohuhu = await markers.loadColors(
        MarkerBrand.ohuhuOahu,
      );
      final int ohuhuCount = ohuhu
          .where((MarkerColor c) => c.sets.contains('classic_160'))
          .length;
      final List<MarkerColor> copic = await markers.loadColors(
        MarkerBrand.copic,
      );
      final AppScope scope = AppScope.inMemory(
        markers: markers,
        settingsState: state,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => TextButton(
                key: const ValueKey<String>('open-picker'),
                onPressed: () =>
                    showBrandPicker(context, scope: AppScope.of(context)),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(scope);
      await tester.tap(_key('open-picker'));
      await tester.pumpAndSettle();

      expect(find.byKey(brandGroupOwnedKey), findsOneWidget);
      expect(find.text(l10n.brandGroupOwned.toUpperCase()), findsOneWidget);
      expect(
        find.descendant(
          of: _key('brand-ohuhu_oahu'),
          matching: find.text('1 set · $ohuhuCount markers'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('brand-copic'),
          matching: find.text('7 of ${copic.length} owned'),
        ),
        findsOneWidget,
      );
      // Ohuhu is the active brand, in the first group: ticked there only.
      expect(_tick(_key('brand-ohuhu_oahu')), findsOneWidget);
      expect(_tick(_key('brand-copic')), findsNothing);
      // A brand with only a stray id stays in Popular with its own line.
      expect(
        find.descendant(
          of: _key('brand-arrtx'),
          matching: find.text(l10n.onboardingBrandLine(MarkerBrand.arrtx)),
        ),
        findsOneWidget,
      );

      // Picking an owned brand applies it at once.
      await tester.tap(_key('brand-copic'));
      await tester.pumpAndSettle();
      expect(scope.settings.brand, MarkerBrand.copic);
      expect(_key('brand-list'), findsNothing);
    });
  });

  group('the brand picker', () {
    testWidgets('searches in the sheet and applies the brand at once', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(412, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      useEnglishDevice(tester);
      final AppScope scope = AppScope.inMemory(
        markers: MarkerRepository(
          loadAsset: (String path) => File(path).readAsStringSync(),
        ),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => TextButton(
                key: const ValueKey<String>('open-picker'),
                onPressed: () =>
                    showBrandPicker(context, scope: AppScope.of(context)),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(scope);
      await tester.tap(_key('open-picker'));
      await tester.pumpAndSettle();
      expect(_key('brand-list'), findsOneWidget);
      expect(find.byKey(brandSearchFieldKey), findsOneWidget);

      await _type(tester, 'zig');
      expect(_key('brand-kurecolor'), findsOneWidget);
      expect(_key('brand-copic'), findsNothing);
      await tester.tap(_key('brand-kurecolor'));
      await tester.pumpAndSettle();
      expect(scope.settings.brand, MarkerBrand.kurecolor);
      expect(_key('brand-list'), findsNothing);
    });
  });

  group('nothing moves while the search filters', () {
    final List<(String, String)> typed = <(String, String)>[
      ('all', ''),
      ('both groups', 'promar'),
      ('only the rest', 'zig'),
      ('no match', 'xyz'),
      ('only popular', 'touch'),
      ('all again', ''),
    ];

    for (final Locale locale in AppLocalizations.supportedLocales) {
      for (final double width in const <double>[360, 412, 768]) {
        for (final double scale in const <double>[1.0, 1.3]) {
          for (final bool dark in const <bool>[false, true]) {
            final String tag =
                '${locale.languageCode} ${width.toInt()}dp x$scale '
                '${dark ? 'dark' : 'light'}';
            final StabilityEnv env = StabilityEnv(locale, width, scale);

            Future<AppScope> pump(
              WidgetTester tester,
              Widget home, {
              AppSettingsState? state,
            }) async {
              tester.view.physicalSize = Size(width, width >= 768 ? 1024 : 800);
              tester.view.devicePixelRatio = 1.0;
              addTearDown(tester.view.reset);
              final AppScope scope = AppScope.inMemory(
                markers: MarkerRepository(
                  loadAsset: (String path) => File(path).readAsStringSync(),
                ),
                settingsState: state,
                child: MaterialApp(
                  locale: locale,
                  localizationsDelegates: testLocalizationsDelegates,
                  supportedLocales: testSupportedLocales,
                  theme: dark ? AppTheme.dark() : AppTheme.light(),
                  builder: (BuildContext context, Widget? child) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!,
                  ),
                  home: home,
                ),
              );
              await tester.pumpWidget(scope);
              await tester.pumpAndSettle();
              return scope;
            }

            /// Types each query in turn; the controls and the first block
            /// stay where they are and nothing is cut or overflows.
            Future<void> walk(
              WidgetTester tester,
              Map<String, Finder> anchors,
              String where,
            ) async {
              await expectStableAcrossSegments(
                tester,
                env: env,
                where: where,
                anchors: anchors,
                topOnly: const <String>{'first block'},
                segments: <StabilitySegment>[
                  for (final (String, String) step in typed)
                    (
                      name: step.$1,
                      activate: () async {
                        await tester.enterText(_searchInput(), step.$2);
                        await tester.pumpAndSettle();
                        expectNoTruncation(tester, '$tag [$where] ${step.$1}');
                      },
                    ),
                ],
              );
            }

            Finder firstBlock() => find.byWidgetPredicate(
              (Widget w) =>
                  w.key == brandGroupOwnedKey ||
                  w.key == brandGroupPopularKey ||
                  w.key == brandGroupMoreKey ||
                  w.key == brandSearchEmptyKey,
            );

            testWidgets('first-run setup, $tag', (tester) async {
              await pump(tester, const OnboardingPage());
              expectNoTruncation(tester, '$tag setup');
              await walk(tester, <String, Finder>{
                'search': find.byKey(brandSearchFieldKey),
                'first block': firstBlock(),
                'next': _key('onboarding-next'),
                'skip': _key('onboarding-skip'),
              }, 'setup');
            });

            testWidgets('brand picker sheet, $tag', (tester) async {
              await pump(
                tester,
                Scaffold(
                  body: Builder(
                    builder: (BuildContext context) => TextButton(
                      key: const ValueKey<String>('open-picker'),
                      onPressed: () =>
                          showBrandPicker(context, scope: AppScope.of(context)),
                      child: const Text('open'),
                    ),
                  ),
                ),
              );
              await tester.tap(_key('open-picker'));
              await tester.pumpAndSettle();
              expectNoTruncation(tester, '$tag sheet');
              await walk(tester, <String, Finder>{
                'sheet': find.byType(InkSheet),
                'search': find.byKey(brandSearchFieldKey),
                'list': _key('brand-list'),
                'first block': firstBlock(),
              }, 'sheet');
              // The rows scroll inside the fixed list, down to the last one.
              await tester.enterText(_searchInput(), '');
              await tester.pumpAndSettle();
              final Finder scrollable = find.descendant(
                of: _key('brand-list'),
                matching: find.byType(Scrollable),
              );
              final Finder last = _key('brand-${moreBrands.last.id}');
              await tester.scrollUntilVisible(last, 80, scrollable: scrollable);
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
              final Rect list = tester.getRect(_key('brand-list'));
              final Rect row = tester.getRect(last);
              expect(
                row.bottom,
                lessThanOrEqualTo(list.bottom + 0.5),
                reason: tag,
              );
              expect(
                row.top,
                greaterThanOrEqualTo(list.top - 0.5),
                reason: tag,
              );
              final Size screen = tester.view.physicalSize;
              expect(
                tester.getRect(find.byType(InkSheet)).bottom,
                lessThanOrEqualTo(screen.height + 0.5),
                reason: tag,
              );
            });

            if (!dark) {
              // The owned lines ("284 of 313 owned" and its translations)
              // are as long as the longest line of any brand: nothing is cut,
              // and the rows are the same from the first frame to the last.
              testWidgets('brand picker sheet with a collection, $tag', (
                tester,
              ) async {
                final AppSettingsState state = await _collectionState(
                  MarkerRepository(
                    loadAsset: (String path) => File(path).readAsStringSync(),
                  ),
                );
                await pump(
                  tester,
                  Scaffold(
                    body: Builder(
                      builder: (BuildContext context) => TextButton(
                        key: const ValueKey<String>('open-picker'),
                        onPressed: () => showBrandPicker(
                          context,
                          scope: AppScope.of(context),
                        ),
                        child: const Text('open'),
                      ),
                    ),
                  ),
                  state: state,
                );
                await tester.tap(_key('open-picker'));
                await tester.pumpAndSettle();
                // Ready on the first frame after the sheet is up.
                expect(find.byKey(brandGroupOwnedKey), findsOneWidget);
                expectNoTruncation(tester, '$tag sheet with a collection');
                final double copicTop = tester
                    .getTopLeft(_key('brand-copic'))
                    .dy;
                await walk(tester, <String, Finder>{
                  'sheet': find.byType(InkSheet),
                  'search': find.byKey(brandSearchFieldKey),
                  'list': _key('brand-list'),
                  'first block': firstBlock(),
                }, 'sheet with a collection');
                // Back to everything: the owned rows are where they were.
                expect(
                  tester.getTopLeft(_key('brand-copic')).dy,
                  moreOrLessEquals(copicTop, epsilon: 0.01),
                  reason: tag,
                );
              });
            }
          }
        }
      }
    }
  });
}
