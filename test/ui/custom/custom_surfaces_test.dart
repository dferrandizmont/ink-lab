import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/collection/brand_picker.dart';
import 'package:ink_lab/ui/pages/collection/collection_page.dart';
import 'package:ink_lab/ui/pages/collection/owned_brands.dart';
import 'package:ink_lab/ui/pages/custom/custom_marker_page.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_colors.dart';
import 'package:ink_lab/ui/pages/custom/custom_set_page.dart';
import 'package:ink_lab/ui/pages/swatches/swatch_detail_sheet.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/widgets/brand_list.dart';

import '../../support/l10n.dart';
import 'custom_ui_support.dart';

// Where the custom markers meet the rest of the app: the brand picker, My
// collection, Swatches (empty state, set filter, detail) and the brand list
// counts (spec §4.1, §4.13).

CustomCatalog _catalog({bool coloured = true}) => seedCatalog(
  <CustomMarkerSet>[
    seedSet('sbox00001', 'Ohuhu Amazon 80', <String>['3572', '193', 'S1']),
    seedSet('sstudio01', 'Studio 48', <String>['193', 'T9']),
  ],
  <CustomMarker>[
    seedMarker('3572', hex: coloured ? 'e8a0a8' : null, name: 'Incarnadine'),
    seedMarker('193', hex: coloured ? 'cc2222' : null, name: 'Red'),
    seedMarker('S1', name: 'Slate'),
    seedMarker('T9', hex: coloured ? '112233' : null, name: 'Night'),
  ],
);

Key _k(String id) => ValueKey<String>(id);

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 40)),
  );
  await tester.pumpAndSettle();
}

void main() {
  tearDown(tearDownCustom);

  group('the brand list', () {
    Future<void> pumpList(WidgetTester tester, {CustomCatalog? catalog}) async {
      await CustomHarness.pump(
        tester,
        Material(
          child: BrandList(
            selected: MarkerBrand.ohuhuOahu,
            onSelected: (_) {},
            rowKey: (MarkerBrand b) => _k('brand-${b.id}'),
          ),
        ),
        catalog: catalog,
        brand: MarkerBrand.ohuhuOahu,
        size: const Size(390, 1800),
      );
    }

    testWidgets('"Not in the list?" has one row: Custom markers', (
      tester,
    ) async {
      await pumpList(tester);
      expect(
        find.text(l10n.customBrandNotListed.toUpperCase()),
        findsOneWidget,
      );
      expect(find.byKey(_k('brand-custom')), findsOneWidget);
      expect(find.text(l10n.brandCustom), findsOneWidget);
      expect(find.text(l10n.customBrandCreateHint), findsOneWidget);
      // Last, under the brands that come from a catalogue.
      expect(
        tester.getTopLeft(find.byKey(brandGroupCustomKey)).dy,
        greaterThan(tester.getTopLeft(find.byKey(brandGroupMoreKey)).dy),
      );
      // It is not one of the "More brands".
      expect(moreBrands, isNot(contains(MarkerBrand.custom)));
    });

    testWidgets('says how many sets and markers you have', (tester) async {
      await pumpList(tester, catalog: _catalog());
      expect(
        find.text(
          l10n.customBrandSummary(
            l10n.customSetsCount(2),
            l10n.collectionMarkers(4),
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('with markers of its own it is only in "Your brands"', (
      tester,
    ) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        const SizedBox(),
        catalog: _catalog(),
        brand: MarkerBrand.ohuhuOahu,
      );
      await h.scope.settings.addExtraMarkerIds(<String>{'custom:3572'});
      final Map<MarkerBrand, OwnedBrandCount> owned = (await tester.runAsync(
        () => loadOwnedBrands(h.scope),
      ))!;
      tester.view.physicalSize = const Size(390, 2400);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          home: h.scope.wrap(
            Material(
              child: BrandList(
                selected: MarkerBrand.ohuhuOahu,
                owned: owned,
                onSelected: (_) {},
                rowKey: (MarkerBrand b) => _k('brand-${b.id}'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(brandGroupCustomKey), findsNothing);
      expect(find.byKey(brandGroupOwnedKey), findsOneWidget);
      expect(find.byKey(_k('brand-custom')), findsOneWidget);
    });

    testWidgets('a search with no result still shows it', (tester) async {
      await pumpList(tester);
      await tester.enterText(find.byKey(brandSearchFieldKey), 'Caliart');
      await tester.pump();
      expect(find.byKey(brandSearchEmptyKey), findsOneWidget);
      expect(find.byKey(_k('brand-custom')), findsOneWidget);
      expect(find.byKey(_k('brand-copic')), findsNothing);
    });

    testWidgets('while custom markers are off, the group is not there', (
      tester,
    ) async {
      await pumpList(tester);
      MarkerBrand.debugOfferCustom = false;
      await tester.pumpAndSettle();
      // Rebuild with the switch off.
      await tester.enterText(find.byKey(brandSearchFieldKey), 'c');
      await tester.pump();
      expect(find.byKey(brandGroupCustomKey), findsNothing);
      expect(find.byKey(_k('brand-custom')), findsNothing);
    });

    testWidgets('the picker selects the custom brand', (tester) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        Launcher(
          onOpen: (BuildContext c) => showBrandPicker(c, scope: AppScope.of(c)),
        ),
        brand: MarkerBrand.ohuhuOahu,
      );
      await tester.tap(find.byKey(_k('launch')));
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(
        find.byKey(_k('brand-custom')),
        find.byKey(_k('brand-list')),
        const Offset(0, -200),
      );
      await tester.tap(find.byKey(_k('brand-custom')));
      await _settle(tester);
      expect(h.scope.settings.brand, MarkerBrand.custom);
    });
  });

  test('Try on a page groups custom markers by the sets', () {
    MarkerBrand.debugOfferCustom = true;
    final CustomCatalog catalog = _catalog();
    final List<PageTryGroup> groups = pageTryGroups(
      MarkerBrand.custom,
      catalog.toMarkerColors(),
      customCatalog: catalog,
    );
    expect(groups.map((PageTryGroup g) => g.lineLabel), <String?>[
      'Ohuhu Amazon 80',
      'Studio 48',
    ]);
    // The coloured markers of each set: S1 has none.
    expect(groups.map((PageTryGroup g) => g.count), <int>[2, 2]);
    // The filter keeps the markers of the set.
    expect(
      pageTryFilterColors(
        catalog.toMarkerColors(),
        const PageTryFilter(brand: MarkerBrand.custom, group: 'sstudio01'),
      ).map((MarkerColor c) => c.newCode),
      <String>['193', 'T9'],
    );
  });

  group('the count of a brand you own', () {
    testWidgets('N of M owned, with how many have no colour', (tester) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        const SizedBox(),
        catalog: _catalog(),
      );
      await h.scope.settings.addExtraMarkerIds(<String>{'custom:3572'});
      final Map<MarkerBrand, OwnedBrandCount> owned = await tester.runAsync(
        () => loadOwnedBrands(h.scope),
      ) as Map<MarkerBrand, OwnedBrandCount>;
      final OwnedBrandCount count = owned[MarkerBrand.custom]!;
      expect(count.markerCount, 1);
      // Three of the four markers have a colour, one has none.
      expect(count.rangeCount, 3);
      expect(count.noColourCount, 1);
      expect(count.line(l10n), l10n.customBrandOwnedWithout(1, 3, 1));
    });
  });

  group('My collection with the custom brand', () {
    Future<CustomHarness> openCollection(
      WidgetTester tester, {
      CustomCatalog? catalog,
    }) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        const CollectionPage(),
        catalog: catalog,
        size: const Size(390, 1600),
      );
      await _settle(tester);
      return h;
    }

    testWidgets('the card says your sets and markers; nothing of a catalogue', (
      tester,
    ) async {
      await openCollection(tester, catalog: _catalog());
      expect(find.text(l10n.brandCustom), findsWidgets);
      expect(
        find.text(
          l10n
              .customBrandSummary(
                l10n.customSetsCount(2),
                l10n.collectionMarkers(4),
              )
              .replaceAll(' · ', ' · '),
        ),
        findsWidgets,
      );
      expect(find.byKey(_k('collection-custom-sets')), findsOneWidget);
      expect(find.byKey(_k('collection-series')), findsNothing);
      expect(find.byKey(_k('collection-sets')), findsNothing);
      expect(find.byKey(_k('collection-import-codes')), findsNothing);
      expect(find.byKey(_k('collection-buy-next')), findsNothing);
      expect(find.byKey(_k('collection-reset')), findsNothing);
    });

    testWidgets('custom markers alone do not offer "Mix my brands"', (
      tester,
    ) async {
      // Only custom markers are owned: nothing to mix.
      await openCollection(tester, catalog: _catalog());
      expect(find.byKey(_k('collection-mix-brands')), findsNothing);
    });

    testWidgets('"Mix my brands" names them in the language of the app', (
      tester,
    ) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        const CollectionPage(),
        catalog: _catalog(),
        // Wide enough for the names instead of "2 brands".
        size: const Size(700, 1600),
        locale: const Locale('es'),
      );
      await h.scope.settings.setBrand(MarkerBrand.ohuhuOahu);
      final Set<String> codes = <String>{
        for (final String code in h.catalog.markers.keys) 'custom:$code',
        'ohuhu_oahu:R46',
      };
      await h.scope.settings.setOwnedMarkerCodes(codes);
      await _settle(tester);
      final Finder row = find.byKey(_k('collection-mix-brands'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(
          of: row,
          matching: find.textContaining('Rotuladores propios'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Custom markers'), findsNothing);
    });

    testWidgets('empty: the summary says there are no sets yet', (
      tester,
    ) async {
      await openCollection(tester);
      expect(find.text(l10n.customSetsEmptyTitle), findsWidgets);
    });

    testWidgets('"My sets" opens the sheet, a set opens its page', (
      tester,
    ) async {
      await openCollection(tester, catalog: _catalog());
      await tester.ensureVisible(find.byKey(_k('collection-custom-sets')));
      await tester.tap(find.byKey(_k('collection-custom-sets')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Studio 48'));
      await tester.pumpAndSettle();
      expect(find.byType(CustomSetPage), findsOneWidget);
    });

    testWidgets('a set created elsewhere shows at once', (tester) async {
      final CustomHarness h = await openCollection(tester);
      await h.scope.customService.createSet('Fresh');
      await _settle(tester);
      expect(find.text(l10n.customSetsCount(1)), findsWidgets);
    });
  });

  group('Swatches with the custom brand', () {
    Future<CustomHarness> openSwatches(
      WidgetTester tester, {
      CustomCatalog? catalog,
      Size size = const Size(390, 900),
    }) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        const SwatchesPage(),
        catalog: catalog,
        size: size,
      );
      await _settle(tester);
      return h;
    }

    testWidgets('no coloured marker: says so, with no whole-range notice', (
      tester,
    ) async {
      await openSwatches(tester, catalog: _catalog(coloured: false));
      expect(find.text(l10n.swatchesNoColoursTitle), findsOneWidget);
      expect(find.text(l10n.swatchesNoColoursBody), findsOneWidget);
      expect(find.text(l10n.swatchesOpenSets), findsOneWidget);
      expect(find.byKey(_k('swatches-whole-range')), findsNothing);
      // The button opens the sets.
      await tester.tap(find.text(l10n.swatchesOpenSets));
      await tester.pumpAndSettle();
      expect(find.text(l10n.customSetsTitle), findsOneWidget);
    });

    testWidgets('no set at all: the button says "New set"', (tester) async {
      await openSwatches(tester);
      expect(find.text(l10n.swatchesNoColoursTitle), findsOneWidget);
      expect(find.text(l10n.customSetNew), findsOneWidget);
    });

    testWidgets('only coloured markers show; a set filter narrows them', (
      tester,
    ) async {
      await openSwatches(tester, catalog: _catalog());
      await tester.tap(find.text(l10n.swatchesAllFilter));
      await tester.pumpAndSettle();
      // S1 has no colour: it is not here.
      expect(find.text('S1'), findsNothing);
      expect(find.text('3572'), findsOneWidget);
      expect(find.text('T9'), findsOneWidget);
      await tester.tap(find.byKey(_k('swatches-filters')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('swatches-filter-sets')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('swatches-filter-set-sstudio01')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('T9'), findsOneWidget);
      expect(find.text('193'), findsOneWidget);
      expect(find.text('3572'), findsNothing);
      // The Filters chip counts it.
      expect(find.text(l10n.swatchesFiltersCount(1)), findsOneWidget);
    });

    testWidgets('a selected set that is deleted drops out of the filter', (
      tester,
    ) async {
      final CustomHarness h = await openSwatches(tester, catalog: _catalog());
      await tester.tap(find.text(l10n.swatchesAllFilter));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('swatches-filters')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('swatches-filter-sets')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('swatches-filter-set-sstudio01')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('3572'), findsNothing);
      await h.scope.customService.deleteSet('sstudio01');
      await _settle(tester);
      // The set is gone: so is the filter, and every set shows.
      expect(find.text('3572'), findsOneWidget);
    });

    testWidgets('the detail of a custom marker edits and deletes it', (
      tester,
    ) async {
      final CustomHarness h = await openSwatches(tester, catalog: _catalog());
      await tester.tap(find.text(l10n.swatchesAllFilter));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3572').first);
      await tester.pumpAndSettle();
      expect(find.byType(SwatchDetailSheet), findsOneWidget);
      // "Colour", not "My colour"; "Sets", not "Series".
      expect(find.text(l10n.customColourLabel), findsOneWidget);
      expect(find.text(l10n.swatchesMyColourTitle), findsNothing);
      // Edit opens the editor.
      await tester.tap(find.byTooltip(l10n.commonMoreActions).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('swatch-custom-edit')));
      await tester.pumpAndSettle();
      expect(find.byType(CustomMarkerPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(h.catalog.markers.containsKey('3572'), isTrue);
    });

    testWidgets('deleting it from its detail closes the sheet', (tester) async {
      final CustomHarness h = await openSwatches(tester, catalog: _catalog());
      await tester.tap(find.text(l10n.swatchesAllFilter));
      await tester.pumpAndSettle();
      await tester.tap(find.text('T9').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.commonMoreActions).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('swatch-custom-delete')));
      await _settle(tester);
      await tester.tap(find.byKey(_k('custom-delete-confirm')));
      await _settle(tester);
      expect(h.catalog.markers.containsKey('T9'), isFalse);
      expect(find.byType(SwatchDetailSheet), findsNothing);
    });

    testWidgets('on a tablet the pane closes when the marker is deleted', (
      tester,
    ) async {
      final CustomHarness h = await openSwatches(
        tester,
        catalog: _catalog(),
        size: const Size(1280, 800),
      );
      await tester.tap(find.text(l10n.swatchesAllFilter));
      await tester.pumpAndSettle();
      await tester.tap(find.text('T9').first);
      await tester.pumpAndSettle();
      expect(find.byType(SwatchDetailSheet), findsOneWidget);
      await h.scope.customService.deleteMarkers(<String>{'T9'});
      await _settle(tester);
      expect(find.byType(SwatchDetailSheet), findsNothing);
    });
  });
}
