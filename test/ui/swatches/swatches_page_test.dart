import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/hex_search.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/icons/ink_icons.dart';
import 'package:ink_lab/ui/pages/swatches/swatch_detail_sheet.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/shell/app_shortcuts.dart' show swatchesSearchFocus;
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/theme/app_typography.dart';
import 'package:ink_lab/ui/widgets/color_swatch_tile.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';
import 'package:ink_lab/ui/widgets/ink_chip.dart';
import 'package:ink_lab/ui/widgets/ink_header_page.dart';
import 'package:ink_lab/ui/widgets/ink_overflow_menu.dart';
import 'package:ink_lab/ui/widgets/ink_sheet.dart';
import 'package:ink_lab/ui/widgets/page_header.dart' show InkPageHeader;
import 'package:ink_lab/ui/widgets/swatch_list_tile.dart';

import '../../support/l10n.dart';

/// A marker repository that reads the real datasets from disk.
///
/// The read is synchronous on purpose: a widget test runs in a fake-async
/// zone where real file I/O never completes.
MarkerRepository diskMarkers() =>
    MarkerRepository(loadAsset: (String path) => File(path).readAsStringSync());

/// Pumps the swatch page over an in-memory scope and returns the scope, so
/// the test can drive the repositories directly.
Future<AppScope> pumpSwatches(
  WidgetTester tester, {
  ThemeData? theme,
  // Tall enough for the grid to keep its rows on screen under the card of
  // "Try on a page" (104 dp).
  Size size = const Size(390, 960),
  Locale locale = const Locale('en'),
  bool showAll = true,
  AppSettingsState? settingsState,
  ValueChanged<MarkerColor>? onAddToPalette,
  ValueChanged<MarkerColor>? onBlendingChain,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final AppScope scope = AppScope.inMemory(
    markers: diskMarkers(),
    settingsState: settingsState,
    child: SwatchesPage(
      onAddToPalette: onAddToPalette,
      onBlendingChain: onBlendingChain,
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: theme ?? AppTheme.light(),
      // The shell hosts the page inside its own Scaffold.
      home: Scaffold(body: scope),
    ),
  );
  await tester.pumpAndSettle();
  // The preview collection opens the page on "Mine"; most tests browse the
  // whole range.
  if (showAll) {
    await tester.tap(
      find.text(lookupAppLocalizations(locale).swatchesAllFilter),
    );
    await tester.pumpAndSettle();
  }
  return scope;
}

/// Opens the filters sheet (the chip reads `Filters` or `Filters · n`, or
/// only its icon when the row is narrow).
Future<void> openFilters(WidgetTester tester) async {
  final Finder chip = find.byKey(const ValueKey<String>('swatches-filters'));
  await tester.ensureVisible(chip);
  await tester.pumpAndSettle();
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

/// Opens the collapsible pack section of the filters sheet.
Future<void> openPackSection(WidgetTester tester, AppLocalizations t) async {
  // Closed, the header shows the current choice ("All packs").
  final Finder header = find.text(t.swatchesAllPacks);
  expect(header, findsOneWidget, reason: 'the pack list starts closed');
  await tester.ensureVisible(header);
  await tester.pumpAndSettle();
  await tester.tap(header);
  await tester.pumpAndSettle();
}

/// Opens the detail sheet of a swatch.
Future<void> openDetail(WidgetTester tester, [String code = 'B08']) async {
  await tester.tap(find.text(code));
  await tester.pumpAndSettle();
}

/// The scrollable of the detail sheet.
Finder sheetScroll(WidgetTester tester) => find
    .descendant(of: find.byType(InkSheet), matching: find.byType(Scrollable))
    .first;

/// Something inside the detail sheet (the page behind it may show it too).
Finder inSheet(Finder finder) =>
    find.descendant(of: find.byType(InkSheet), matching: finder);

/// Scrolls the sheet back to its top.
Future<void> scrollSheetToTop(WidgetTester tester) async {
  tester.state<ScrollableState>(sheetScroll(tester)).position.jumpTo(0);
  await tester.pumpAndSettle();
}

/// Scrolls the sheet until [finder] is on screen.
Future<void> scrollSheetTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200, scrollable: sheetScroll(tester));
  await tester.pumpAndSettle();
}

/// Opens one of the disclosures of the sheet, by its key.
Future<void> openSheetDisclosure(WidgetTester tester, String key) async {
  final Finder header = find.byKey(ValueKey<String>(key));
  await scrollSheetTo(tester, header);
  await tester.tap(header);
  await tester.pumpAndSettle();
}

/// Opens the "⋯" menu of the sheet.
Future<void> openSheetMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip(l10n.commonMoreActions));
  await tester.pumpAndSettle();
}

Future<void> settleWishlist(WidgetTester tester, AppScope scope) async {
  final Future<void> idle = scope.wishlistSync!.idle;
  await tester.pumpAndSettle();
  await idle;
}

/// Brings the sheet to the full height, its content at the top.
Future<void> expandSheet(WidgetTester tester) async {
  if (tester.getTopLeft(find.byType(InkSheet)).dy <= 2) return;
  await tester.drag(sheetScroll(tester), const Offset(0, -600));
  await tester.pumpAndSettle();
}

/// The result rows of a group of the "In other brands" section.
Finder brandRows(Finder group) => find.descendant(
  of: group,
  matching: find.byWidgetPredicate(
    (Widget w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('swatch-equivalent-'),
  ),
);

/// The owned checks of the grid cells.
Finder _ownedChecks() => find.byWidgetPredicate(
  (Widget w) => w is InkIcon && w.icon == InkIcons.check,
);

/// Opens the detail sheet of [marker] on its own, in the real frame of the
/// sheet (the "⋯" menu and the ✕), at [size] and with the text at [scale].
///
/// The marker is not read from the catalogue, so the test can use a long
/// German name.
Future<void> openDetailSheetFor(
  WidgetTester tester,
  MarkerColor marker, {
  Size size = const Size(360, 740),
  double scale = 1.3,
  Locale locale = const Locale('de'),
}) async {
  tester.view.physicalSize = size;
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
        body: Builder(
          builder: (BuildContext context) => TextButton(
            onPressed: () => showInkDraggableSheet<void>(
              context: context,
              actions: <Widget>[
                InkOverflowMenu(
                  key: const ValueKey<String>('swatch-overflow'),
                  items: <InkMenuItem>[
                    InkMenuItem(
                      label: l10nDe.swatchesCopyHex,
                      onSelected: () {},
                    ),
                  ],
                ),
              ],
              builder: (BuildContext context, ScrollController scroll) =>
                  SwatchDetailSheet(
                    color: marker,
                    favorite: false,
                    onToggleFavorite: () {},
                    onCopyHex: () {},
                    scrollController: scroll,
                  ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  group('Job D search', () {
    for (final String query in <String>['B08', 'B289', 'cotton', '#82dcfa']) {
      testWidgets('keeps $query when finding a colour outside Mine', (
        WidgetTester tester,
      ) async {
        await pumpSwatches(
          tester,
          showAll: false,
          settingsState: AppScope.previewSettings().copyWith(
            settings: AppSettings(extraMarkerIds: <String>{'ohuhu_oahu:0'}),
          ),
        );
        final Finder search = find.byType(TextField);
        await tester.enterText(search, query);
        await tester.pumpAndSettle();
        expect(find.text(l10n.swatchesEmptySearchTitle), findsOneWidget);
        expect(find.text(l10n.swatchesEmptySearchBody), findsNothing);
        await tester.tap(find.text(l10n.swatchesEmptyNoFavoritesAction));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(search).controller!.text, query);
        expect(find.widgetWithText(ColorSwatchTile, 'B08'), findsOneWidget);
      });
    }

    testWidgets('only broadens Mine when the query matches the other filters', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      await scope.settings.setCollection(
        AppSettings(extraMarkerIds: <String>{'ohuhu_oahu:B010'}),
      );
      await scope.settings.setFavorites(<String>{
        'ohuhu_oahu:B08',
        'ohuhu_oahu:B010',
      });
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.swatchesOwnedOnly));
      await tester.tap(find.text(l10n.swatchesFavoritesOnly));
      await tester.pumpAndSettle();
      await openFilters(tester);
      await tester.tap(find.widgetWithText(InkChip, 'Honolulu'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.commonClose));
      await tester.pumpAndSettle();

      final Finder search = find.byType(TextField);
      await tester.enterText(search, 'B010');
      await tester.pumpAndSettle();
      expect(find.text(l10n.swatchesClearSearchAndFilters), findsOneWidget);
      expect(find.text(l10n.swatchesEmptyFavoritesNotMineAction), findsNothing);

      await tester.enterText(search, 'cotton');
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.swatchesEmptyFavoritesNotMineAction));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller!.text, 'cotton');
      expect(find.text('B08'), findsOneWidget);
      expect(find.text('Filters · 1'), findsOneWidget);
      await tester.enterText(search, '');
      await tester.pumpAndSettle();
      expect(find.byType(ColorSwatchTile), findsOneWidget);
    });

    testWidgets('white hex never reaches a blender through text matching', (
      WidgetTester tester,
    ) async {
      await pumpSwatches(tester);
      final Finder search = find.byType(TextField);
      for (final String query in <String>['#fff', 'ffffff', '#ffff']) {
        await tester.enterText(search, query);
        await tester.pumpAndSettle();
        expect(find.text('0'), findsNothing);
      }
      await tester.enterText(search, 'blender');
      await tester.pumpAndSettle();
      expect(find.text('0'), findsOneWidget);
    });
  });

  group('Job D ownership and Palette', () {
    for (final Size size in <Size>[
      const Size(390, 960),
      const Size(1100, 960),
    ]) {
      testWidgets(
        'acquires and removes a dried loose marker at width ${size.width}',
        (WidgetTester tester) async {
          final AppScope scope = await pumpSwatches(
            tester,
            size: size,
            settingsState: AppScope.previewSettings().copyWith(
              settings: AppSettings(),
            ),
          );
          const String id = 'ohuhu_oahu:B08';
          await scope.markerExtras.setLevel(id, InkLevel.dried);
          await scope.markerExtras.setNote(id, 'Check nib');
          await scope.wishlist.add(id);
          await settleWishlist(tester, scope);
          await tester.enterText(find.byType(TextField), 'B08');
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(ColorSwatchTile, 'B08'));
          await tester.pumpAndSettle();
          await openSheetMenu(tester);
          expect(find.text(l10n.swatchesOwnMarker), findsOneWidget);
          await tester.tap(find.text(l10n.swatchesOwnMarker));
          await settleWishlist(tester, scope);

          final Finder detail = find.byType(SwatchDetailSheet);
          expect(tester.widget<SwatchDetailSheet>(detail).owned, isTrue);
          expect(scope.settings.settings.extraMarkerIds, <String>{id});
          expect(scope.wishlist.contains(id), isFalse);
          expect(find.text(l10n.swatchesAddToPalette), findsNothing);
          expect(scope.markerExtras.levelOf(id), InkLevel.dried);

          await scope.wishlist.add(id);
          await settleWishlist(tester, scope);
          expect(find.text(l10n.wishlistRemove), findsOneWidget);
          await openSheetMenu(tester);
          await tester.tap(find.text(l10n.swatchesRemoveOwnedMarker));
          await settleWishlist(tester, scope);

          expect(tester.widget<SwatchDetailSheet>(detail).owned, isFalse);
          expect(scope.settings.settings.extraMarkerIds, isEmpty);
          expect(scope.wishlist.contains(id), isTrue);
          expect(scope.markerExtras.levelOf(id), InkLevel.dried);
          expect(scope.markerExtras.noteOf(id), 'Check nib');
        },
      );
    }

    testWidgets('retail set ownership protects a redundant loose marker', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      final MarkerColor marker = (await scope.markers.loadColors(
        MarkerBrand.ohuhuOahu,
      )).firstWhere((MarkerColor marker) => marker.newCode == 'B08');
      final Set<String> sets = marker.sets
          .where(OahuSet.byId.containsKey)
          .take(2)
          .toSet();
      expect(sets, hasLength(2));
      await scope.settings.setCollection(
        AppSettings(
          ownedSetIds: sets,
          extraMarkerIds: <String>{marker.colorId},
        ),
      );
      await tester.pumpAndSettle();
      await openDetail(tester);
      await openSheetMenu(tester);
      final Finder item = find.widgetWithText(
        PopupMenuItem<int>,
        l10n.collectionInYourSets,
      );
      expect(item, findsOneWidget);
      expect(tester.widget<PopupMenuItem<int>>(item).enabled, isFalse);
      expect(find.text(l10n.swatchesRemoveOwnedMarker), findsNothing);
      expect(scope.settings.settings.ownedSetIds, sets);
      expect(scope.settings.settings.extraMarkerIds, <String>{marker.colorId});
    });

    testWidgets('removing the last Mine marker keeps its detail open', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(
        tester,
        showAll: false,
        settingsState: AppScope.previewSettings().copyWith(
          settings: AppSettings(extraMarkerIds: <String>{'ohuhu_oahu:B08'}),
        ),
      );
      await openDetail(tester);
      await openSheetMenu(tester);
      expect(find.text(l10n.swatchesRemoveOwnedMarker), findsOneWidget);
      await tester.tap(find.text(l10n.swatchesRemoveOwnedMarker));
      await settleWishlist(tester, scope);
      expect(find.byType(SwatchDetailSheet), findsOneWidget);
      expect(find.text(l10n.wishlistAdd), findsOneWidget);
      expect(scope.wishlist.contains('ohuhu_oahu:B08'), isFalse);

      await tester.tap(find.byTooltip(l10n.commonClose));
      await tester.pumpAndSettle();
      expect(find.text(l10n.swatchesEmptyNoOwnedTitle), findsOneWidget);
    });

    testWidgets(
      'a bundled blender keeps ownership but has no pigment actions',
      (WidgetTester tester) async {
        await pumpSwatches(
          tester,
          onBlendingChain: (_) {},
          settingsState: AppScope.previewSettings().copyWith(
            settings: AppSettings(),
          ),
        );
        await tester.enterText(find.byType(TextField), 'blender');
        await tester.pumpAndSettle();
        await openDetail(tester, '0');
        expect(find.text(l10n.wishlistAdd), findsOneWidget);
        expect(find.text(l10n.swatchesAddToPalette), findsNothing);
        await openSheetMenu(tester);
        expect(find.text(l10n.swatchesBlendingChain), findsNothing);
        expect(find.text(l10n.swatchesOwnMarker), findsOneWidget);
        await tester.tap(find.text(l10n.swatchesOwnMarker));
        await tester.pumpAndSettle();
        await expandSheet(tester);
        final SwatchDetailSheet detail = tester.widget(
          find.byType(SwatchDetailSheet),
        );
        expect(detail.owned, isTrue);
        expect(detail.alternatives, isEmpty);
        expect(detail.brandEquivalents, isNull);
        expect(find.text(l10n.swatchesClosestAlternatives), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('swatch-ink-full')),
          findsOneWidget,
        );
      },
    );

    test(
      'closest alternatives leave out a blender as source and neighbour',
      () {
        final MarkerColor blender = MarkerColor(
          brandId: 'ohuhu_oahu',
          newCode: '0',
          oldCode: '0',
          newName: 'Colorless Blender',
          oldName: 'Colorless Blender',
          hex: 'ffffff',
          sets: const <String>[],
        );
        final MarkerColor pigment = MarkerColor(
          brandId: 'custom',
          newCode: '0',
          oldCode: '0',
          newName: 'White',
          oldName: 'White',
          hex: 'ffffff',
          blender: false,
          sets: const <String>[],
        );
        expect(closestAlternatives(blender, <MarkerColor>[pigment]), isEmpty);
        expect(closestAlternatives(pigment, <MarkerColor>[blender]), isEmpty);
      },
    );
  });

  testWidgets('the page shows the collection of the active brand', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    expect(find.byKey(SwatchesPage.pageKey), findsOneWidget);
    expect(find.text(l10n.swatchesTitle), findsOneWidget);
    // B08 belongs to the classic 160 pack, the default selection.
    expect(find.text('B08'), findsOneWidget);
    expect(find.byType(ColorSwatchTile), findsWidgets);
    // The brand is Ohuhu (Oahu is a series). The subtitle says no number:
    // the count of the range is on the title line.
    expect(find.text('Ohuhu · Oahu'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(InkPageHeader),
        matching: find.textContaining('markers'),
      ),
      findsNothing,
    );
  });

  testWidgets('the grid leaves the hex out and the list keeps it', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    // B08 is #82DCFA: the grid shows the code and the name, not the hex.
    expect(find.text('#82DCFA'), findsNothing);

    await openFilters(tester);
    await tester.tap(find.text(l10n.swatchesLayoutList));
    await tester.pumpAndSettle();

    // The list row keeps the hex.
    expect(find.text('#82DCFA'), findsOneWidget);
  });

  testWidgets('the owned check of the grid only shows with "All"', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    // The whole range: the owned markers carry the check.
    expect(_ownedChecks(), findsWidgets);

    await tester.tap(find.byKey(const ValueKey<String>('swatches-mine')));
    await tester.pumpAndSettle();
    // Every cell would carry it, so it says nothing: it is gone.
    expect(_ownedChecks(), findsNothing);

    await tester.tap(find.text(l10n.swatchesAllFilter));
    await tester.pumpAndSettle();
    expect(_ownedChecks(), findsWidgets);
  });

  testWidgets('the search filters the collection by code', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    await tester.enterText(find.byType(TextField), 'B08');
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(ColorSwatchTile),
        matching: find.text('B08'),
      ),
      findsOneWidget,
    );
    expect(find.byType(ColorSwatchTile), findsOneWidget);
  });

  testWidgets('the search filters the collection by name', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    await tester.enterText(find.byType(TextField), 'cotton');
    await tester.pumpAndSettle();

    expect(find.text('B08'), findsOneWidget);
    expect(find.text('B010'), findsNothing);
  });

  testWidgets('a basic colour word searches marker hex even in Spanish', (
    WidgetTester tester,
  ) async {
    const Locale spanish = Locale('es');
    final AppLocalizations strings = lookupAppLocalizations(spanish);
    final AppScope scope = await pumpSwatches(
      tester,
      locale: spanish,
      settingsState: AppScope.previewSettings().copyWith(
        brand: MarkerBrand.copic,
      ),
    );
    await scope.settings.setFavorites(<String>{
      'copic:RV06',
      'copic:RV14',
      'copic:G07',
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text(strings.swatchesFavoritesOnly));
    await tester.pumpAndSettle();

    final Finder search = find.byType(TextField);
    await tester.enterText(search, 'RÓSA');
    await tester.pumpAndSettle();
    expect(find.text('RV14'), findsOneWidget);
    expect(find.text('G07'), findsNothing);

    await tester.enterText(search, 'pink');
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<ColorSwatchTile>(find.byType(ColorSwatchTile))
          .map((ColorSwatchTile tile) => tile.code),
      <String>['RV14', 'RV06'],
    );

    await tester.enterText(search, 'ros');
    await tester.pumpAndSettle();
    expect(find.text('RV14'), findsNothing);
  });

  testWidgets('the search also finds a colour by its old code', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    await tester.enterText(find.byType(TextField), 'B289');
    await tester.pumpAndSettle();

    expect(find.text('B08'), findsOneWidget);
    expect(find.byType(ColorSwatchTile), findsOneWidget);
  });

  testWidgets('a hex search shows the closest markers first, B08 on top', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    await tester.enterText(find.byType(TextField), '#82dcfa');
    await tester.pumpAndSettle();

    // "Closest to #82DCFA" over the markers, the exact colour first.
    expect(
      find.byKey(const ValueKey<String>('swatches-closest-to')),
      findsOneWidget,
    );
    expect(find.text(l10n.swatchesClosestTo('#82DCFA')), findsOneWidget);
    final List<ColorSwatchTile> tiles = tester
        .widgetList<ColorSwatchTile>(find.byType(ColorSwatchTile))
        .toList();
    expect(tiles.first.code, 'B08');
    expect(tiles.first.hex.toLowerCase(), '82dcfa');
    expect(tiles.length, greaterThan(1));
    expect(tiles.length, lessThanOrEqualTo(hexSearchLimit));
  });

  testWidgets('a hex search sorts by perceptual distance', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpSwatches(tester);
    final List<MarkerColor> catalog = await scope.markers.loadColors(
      scope.settings.brand,
    );

    await tester.enterText(find.byType(TextField), '2D6E9C');
    await tester.pumpAndSettle();

    final List<String> shown = <String>[
      for (final ColorSwatchTile tile in tester.widgetList<ColorSwatchTile>(
        find.byType(ColorSwatchTile),
      ))
        tile.code,
    ];
    final List<String> expected = <String>[
      for (final MarkerColor c in nearestMarkers(0xFF2D6E9C, catalog))
        c.newCode,
    ];
    expect(shown, expected.take(shown.length).toList());
    expect(shown, isNotEmpty);
    expect(find.text(l10n.swatchesClosestTo('#2D6E9C')), findsOneWidget);
    // Every one of them is blue-ish: the closest of the whole range is not
    // far from the colour asked for.
    final double first = deltaEOklab(
      rgbToOklab(colorIntToRgb(0xFF2D6E9C)),
      hexToOklab(
        tester
            .widgetList<ColorSwatchTile>(find.byType(ColorSwatchTile))
            .first
            .hex,
      ),
    );
    expect(first, lessThan(0.1));
  });

  testWidgets('a 3-digit hex works, with or without the #', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    for (final String text in <String>['#8df', '8df']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
      expect(
        find.text(l10n.swatchesClosestTo('#88DDFF')),
        findsOneWidget,
        reason: text,
      );
      expect(find.byType(ColorSwatchTile), findsWidgets, reason: text);
    }
  });

  testWidgets('a code that looks like a hex stays a code search', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    // B08 and B28 are codes, and valid 3-digit hex; B11 is a prefix of codes
    // (B112...) and B1 has two digits. None shows the "closest to" line.
    for (final String text in <String>['B08', 'b08', 'B1', 'B28', 'B11']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('swatches-closest-to')),
        findsNothing,
        reason: text,
      );
    }
    await tester.enterText(find.byType(TextField), 'B08');
    await tester.pumpAndSettle();
    expect(find.byType(ColorSwatchTile), findsOneWidget);
    expect(
      tester.widget<ColorSwatchTile>(find.byType(ColorSwatchTile)).code,
      'B08',
    );
    // B1 still finds the codes that contain it.
    await tester.enterText(find.byType(TextField), 'B1');
    await tester.pumpAndSettle();
    expect(find.byType(ColorSwatchTile), findsWidgets);
    expect(find.text('B112'), findsOneWidget);
  });

  testWidgets('clearing a hex search brings the whole list back', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);
    final int all = tester.widgetList(find.byType(ColorSwatchTile)).length;

    await tester.enterText(find.byType(TextField), '#82dcfa');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('swatches-closest-to')),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('swatches-closest-to')),
      findsNothing,
    );
    expect(tester.widgetList(find.byType(ColorSwatchTile)).length, all);
  });

  testWidgets('the hex search keeps the favourites filter', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpSwatches(tester);
    await scope.settings.setFavorites(<String>{'ohuhu_oahu:R012'});
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.swatchesFavoritesOnly));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '#82dcfa');
    await tester.pumpAndSettle();

    // Only the favourite is left, whatever its distance.
    expect(find.byType(ColorSwatchTile), findsOneWidget);
    expect(find.text('R012'), findsOneWidget);
  });

  testWidgets('a search without results shows the empty state', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pumpAndSettle();

    expect(find.text(l10n.swatchesEmptySearchTitle), findsOneWidget);
  });

  testWidgets('clear search in the empty state restores the grid', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pumpAndSettle();
    // Only a search is on: the button says so, and clears the search.
    expect(find.text(l10n.swatchesClearFilters), findsNothing);
    await tester.tap(find.text(l10n.swatchesClearSearch));
    await tester.pumpAndSettle();

    expect(find.text(l10n.swatchesEmptySearchTitle), findsNothing);
    expect(find.byType(ColorSwatchTile), findsWidgets);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('the empty state clears what its button says: search and '
      'filters', (WidgetTester tester) async {
    final AppScope scope = await pumpSwatches(tester);
    await scope.settings.setFavorites(<String>{'ohuhu_oahu:B08'});
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.swatchesFavoritesOnly));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pumpAndSettle();

    expect(find.text(l10n.swatchesClearSearchAndFilters), findsOneWidget);
    await tester.tap(find.text(l10n.swatchesClearSearchAndFilters));
    await tester.pumpAndSettle();

    // Both are gone: the search text and the favourites switch.
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.text('B010'), findsOneWidget);
    final InkChip favourites = tester.widget<InkChip>(
      find.widgetWithText(InkChip, l10n.swatchesFavoritesOnly),
    );
    expect(favourites.selected, isFalse);
  });

  testWidgets('filters alone, no search: the button reads "clear filters" and '
      'clears them', (WidgetTester tester) async {
    final AppScope scope = await pumpSwatches(tester);
    // B010 is not sold in Honolulu.
    await scope.settings.setFavorites(<String>{'ohuhu_oahu:B010'});
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.swatchesFavoritesOnly));
    await tester.pumpAndSettle();
    await openFilters(tester);
    await tester.tap(find.widgetWithText(InkChip, 'Honolulu'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.commonClose));
    await tester.pumpAndSettle();

    expect(find.byType(ColorSwatchTile), findsNothing);
    expect(find.text(l10n.swatchesClearSearch), findsNothing);
    await tester.tap(find.text(l10n.swatchesClearFilters));
    await tester.pumpAndSettle();

    expect(find.byType(ColorSwatchTile), findsWidgets);
    // The series filter went too.
    expect(find.text(l10n.swatchesFilters), findsOneWidget);
  });

  testWidgets('the list layout does not count as a filter', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);
    expect(find.text(l10n.swatchesFilters), findsOneWidget);

    await openFilters(tester);
    await tester.tap(find.text(l10n.swatchesLayoutList));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.commonClose));
    await tester.pumpAndSettle();

    expect(find.byType(SwatchListTile), findsWidgets);
    expect(find.text(l10n.swatchesFilters), findsOneWidget);
    expect(find.text(l10n.swatchesFiltersCount(1)), findsNothing);
    final InkChip chip = tester.widget<InkChip>(
      find.byKey(const ValueKey<String>('swatches-filters')),
    );
    expect(chip.selected, isFalse);
  });

  for (final Locale locale in testSupportedLocales) {
    testWidgets('the Filters chip with a count is never cut at 320 dp '
        '(${locale.languageCode})', (WidgetTester tester) async {
      final AppLocalizations t = lookupAppLocalizations(locale);
      await pumpSwatches(tester, size: const Size(320, 700), locale: locale);

      final Finder chip = find.byKey(
        const ValueKey<String>('swatches-filters'),
      );
      await tester.tap(chip);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(InkChip, 'Honolulu').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(t.commonClose));
      await tester.pumpAndSettle();

      // The count is on the chip: as its word when the row has room for it,
      // as its own label when the chip keeps only its icon.
      final InkChip filters = tester.widget<InkChip>(chip);
      expect(filters.semanticLabel ?? filters.label, t.swatchesFiltersCount(1));
      expect(filters.icon, InkIcons.filterLines);
      final Rect rect = tester.getRect(chip);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(320));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Favourites with no favourites says so, not "sets and filters"', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);
    await tester.tap(find.text(l10n.swatchesFavoritesOnly));
    await tester.pumpAndSettle();

    expect(find.text(l10n.swatchesEmptyNoFavoritesTitle), findsOneWidget);
    expect(find.text(l10n.swatchesEmptyNoFavoritesBody), findsOneWidget);
    expect(find.text(l10n.swatchesEmptyFiltersBody), findsNothing);
    expect(find.text(l10n.swatchesEmptyFiltersTitle), findsNothing);

    await tester.tap(find.text(l10n.swatchesEmptyNoFavoritesAction));
    await tester.pumpAndSettle();
    expect(find.byType(ColorSwatchTile), findsWidgets);
  });

  testWidgets('"Mine" and Favourites together: favourites that are not owned '
      'get their own text', (WidgetTester tester) async {
    final AppScope scope = await pumpSwatches(tester);
    await scope.settings.setCollection(
      AppSettings(extraMarkerIds: <String>{'B010'}),
    );
    await scope.settings.setFavorites(<String>{'ohuhu_oahu:B08'});
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.swatchesOwnedOnly));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.swatchesFavoritesOnly));
    await tester.pumpAndSettle();

    expect(find.text(l10n.swatchesEmptyFavoritesNotMineTitle), findsOneWidget);
    expect(find.text(l10n.swatchesEmptyNoFavoritesTitle), findsNothing);
    await tester.tap(find.text(l10n.swatchesEmptyFavoritesNotMineAction));
    await tester.pumpAndSettle();
    expect(find.text('B08'), findsOneWidget);
  });

  testWidgets('opening a detail after a search drops the focus of the field, '
      'so the keyboard does not come back', (WidgetTester tester) async {
    await pumpSwatches(tester);
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'B08');
    await tester.pumpAndSettle();
    expect(swatchesSearchFocus.hasFocus, isTrue);

    await tester.tap(find.byType(ColorSwatchTile).first);
    await tester.pumpAndSettle();
    expect(find.byType(SwatchDetailSheet), findsOneWidget);

    Navigator.of(tester.element(find.byType(SwatchDetailSheet))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(SwatchDetailSheet), findsNothing);
    expect(swatchesSearchFocus.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  test('the series filter, the details and the collection use one word', () {
    for (final AppLocalizations t in <AppLocalizations>[
      l10n,
      l10nEs,
      l10nDe,
      l10nFr,
      l10nPt,
      l10nIt,
    ]) {
      final String lang = t.localeName;
      final String series = t.swatchesLabelLine.toLowerCase();
      final String stem = series.substring(0, 4);
      // "Series you own" and "Which series do you have?" name the same thing
      // as the filter heading, its "all" chip, the details line and Settings.
      expect(
        t.collectionSeriesTitle.toLowerCase(),
        contains(series),
        reason: lang,
      );
      expect(
        t.onboardingSeriesTitle.toLowerCase(),
        contains(stem),
        reason: lang,
      );
      expect(t.swatchesAllLines.toLowerCase(), contains(stem), reason: lang);
      expect(t.swatchesLines.toLowerCase(), contains(stem), reason: lang);
      expect(t.settingsLinesTitle.toLowerCase(), contains(stem), reason: lang);
    }
    expect(l10n.swatchesLabelLine, 'Series');
    expect(l10n.swatchesAllLines, 'All series');
    expect(l10nEs.swatchesLabelLine, 'Serie');
  });

  testWidgets('a colour with nothing close says "No close alternatives" in '
      'the room of the section', (WidgetTester tester) async {
    await pumpSwatches(tester);
    // The darkest marker: the nearest one is far away.
    await tester.tap(find.text('120').first);
    await tester.pumpAndSettle();

    final Finder none = find.byKey(
      const ValueKey<String>('swatch-alternatives-none'),
    );
    await scrollSheetTo(tester, none);
    expect(none, findsOneWidget);
    expect(find.text(l10n.swatchesNoCloseAlternatives), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('swatch-alternatives')),
      findsNothing,
    );
    // As high as the closed header of the section (a 44 dp row or more).
    expect(tester.getSize(none).height, greaterThanOrEqualTo(44));
  });

  test(
    'closestAlternatives never offers a colour farther than the cut-off',
    () async {
      final MarkerRepository repo = diskMarkers();
      final List<MarkerColor> all = await repo.loadColors(
        MarkerBrand.ohuhuOahu,
      );
      final MarkerColor black = all.firstWhere(
        (MarkerColor c) => c.hex.toLowerCase() == '000000',
      );
      final List<SwatchAlternative> found = closestAlternatives(black, all);
      for (final SwatchAlternative a in found) {
        expect(a.deltaE, lessThanOrEqualTo(20));
      }
      // With the cut-off lifted the nearest one is far, which is why it was
      // wrongly offered before.
      final List<SwatchAlternative> any = closestAlternatives(
        black,
        all,
        maxDeltaE: double.infinity,
      );
      expect(any, isNotEmpty);
      expect(any.first.deltaE, greaterThan(20));
      expect(found, isEmpty);
    },
  );

  testWidgets('the filters sheet holds view filters only', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    await openFilters(tester);
    // Name display lives in Settings only.
    expect(find.text(l10n.swatchesOldLabels), findsNothing);
    expect(find.text(l10n.swatchesLayoutList), findsOneWidget);
  });

  testWidgets('a swatch opens a detail sheet with its values', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    await openDetail(tester);

    expect(find.text(l10n.swatchesAddToPalette), findsOneWidget);
    expect(find.text(l10n.commonOldCode('B289')), findsOneWidget);
    // 82dcfa is the hex of B08.
    expect(inSheet(find.text('#82DCFA')), findsOneWidget);
    expect(find.text(l10n.swatchesClosestAlternatives), findsOneWidget);
    expect(find.textContaining('ΔE '), findsWidgets);
    // The RGB line is gone: the hex says it all.
    expect(find.text(l10n.commonRgb(130, 220, 250)), findsNothing);
  });

  testWidgets('the detail sheet offers a blending chain when the shell can '
      'open one', (WidgetTester tester) async {
    // Standalone, without the shell, there is nowhere to send it.
    await pumpSwatches(tester);
    await openDetail(tester);
    await openSheetMenu(tester);
    expect(find.text(l10n.swatchesBlendingChain), findsNothing);
  });

  testWidgets('the blending chain action closes the sheet and hands the '
      'marker over', (WidgetTester tester) async {
    final List<MarkerColor> asked = <MarkerColor>[];
    await pumpSwatches(tester, onBlendingChain: asked.add);

    await openDetail(tester);
    await openSheetMenu(tester);
    expect(find.text(l10n.swatchesBlendingChain), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('swatch-blending-chain')),
    );
    await tester.pumpAndSettle();

    expect(asked.map((MarkerColor c) => c.newCode), <String>['B08']);
    expect(find.text(l10n.swatchesCopyHex), findsNothing);
  });

  testWidgets('a closest alternative opens its own detail', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    await openDetail(tester);
    // The alternatives are closed: only the best one is on screen.
    expect(find.bySemanticsLabel(RegExp(r', delta E \d+\.\d$')), findsNothing);
    await openSheetDisclosure(tester, 'swatch-alternatives');
    final Finder alternative = find.bySemanticsLabel(
      RegExp(r', delta E \d+\.\d$'),
    );
    expect(alternative, findsNWidgets(3));
    await tester.tap(alternative.first);
    await tester.pumpAndSettle();

    final SwatchDetailSheet detail = tester.widget(
      find.byType(SwatchDetailSheet),
    );
    expect(detail.color.colorId, isNot('ohuhu_oahu:B08'));
  });

  testWidgets('the favorite button stores the swatch as a favorite', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpSwatches(tester);

    await tester.tap(find.text('B08'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.swatchesAddFavorite));
    await tester.pumpAndSettle();

    expect(scope.settings.favorites, contains('ohuhu_oahu:B08'));
    expect(scope.settings.isFavorite('ohuhu_oahu:B08'), isTrue);
  });

  testWidgets('the favorites filter only shows the favorite swatches', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpSwatches(tester);
    await scope.settings.setFavorites(<String>{'ohuhu_oahu:B08'});
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.swatchesFavoritesOnly));
    await tester.pumpAndSettle();

    expect(find.text('B08'), findsOneWidget);
    expect(find.text('B010'), findsNothing);
  });

  testWidgets('"Mine" shows the owned sets plus the extra markers', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpSwatches(tester);
    await scope.settings.setCollection(
      AppSettings(extraMarkerIds: <String>{'B08'}),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.swatchesOwnedOnly));
    await tester.pumpAndSettle();
    expect(find.byType(ColorSwatchTile), findsOneWidget);
    expect(find.text('B08'), findsOneWidget);
    expect(find.text('1 of 503'), findsOneWidget);

    await tester.tap(find.text(l10n.swatchesAllFilter));
    await tester.pumpAndSettle();
    expect(find.byType(ColorSwatchTile), findsWidgets);
    expect(find.text('B010'), findsOneWidget);
  });

  testWidgets('a pack chip in the filters sheet narrows the collection', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    expect(find.text('B08'), findsOneWidget);

    await openFilters(tester);
    // The packs of every line live in a collapsed section.
    expect(find.text('120 New'), findsNothing);
    await openPackSection(tester, l10n);
    await tester.ensureVisible(find.text('120 New'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('120 New'));
    await tester.pumpAndSettle();
    expect(find.text('Filters · 1'), findsOneWidget);

    // B03 only belongs to the new 120 pack, B08 only to the classic packs.
    expect(find.text('B03'), findsOneWidget);
    expect(find.text('B08'), findsNothing);
  });

  testWidgets('the line filter narrows the swatches to one product line', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);
    // B010 is in the classic 160 pack and sold in Oahu and Kaala only.
    expect(find.text('B010'), findsOneWidget);
    expect(find.text('B08'), findsOneWidget);

    await openFilters(tester);
    await tester.tap(find.widgetWithText(InkChip, 'Honolulu'));
    await tester.pumpAndSettle();
    expect(find.text('Filters · 1'), findsOneWidget);
    expect(find.text('B08'), findsOneWidget);
    expect(find.text('B010'), findsNothing);

    // Lines are a multi-select: adding Kaala brings B010 back.
    await tester.tap(find.widgetWithText(InkChip, 'Kaala'));
    await tester.pumpAndSettle();
    expect(find.text('B010'), findsOneWidget);

    await tester.tap(find.text(l10n.swatchesAllLines));
    await tester.pumpAndSettle();
    expect(find.text('Filters · 1'), findsNothing);
  });

  testWidgets('the line filter limits the packs offered in its section', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    await openFilters(tester);
    await tester.tap(find.widgetWithText(InkChip, 'Kaala'));
    await tester.pumpAndSettle();
    await openPackSection(tester, l10n);

    // Under its line caption a pack needs no line prefix.
    expect(find.text('60 Illustration'), findsOneWidget);
    expect(find.text(AppTypography.caps('Honolulu')), findsNothing);
    expect(find.text('Classic 160'), findsNothing);
  });

  testWidgets('the legacy packs sit under their own caption', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    await openFilters(tester);
    await openPackSection(tester, l10n);

    expect(find.text(l10n.swatchesLegacyPacks), findsWidgets);
    await tester.ensureVisible(find.text('White Case 24 (V1)'));
    expect(find.text('White Case 24 (V1)'), findsOneWidget);
  });

  for (final Locale locale in const <Locale>[Locale('en'), Locale('es')]) {
    testWidgets('the filters sheet fits 360 dp (${locale.languageCode})', (
      WidgetTester tester,
    ) async {
      final AppLocalizations t = lookupAppLocalizations(locale);
      await pumpSwatches(tester, size: const Size(360, 740), locale: locale);

      final Finder chip = find.byKey(
        const ValueKey<String>('swatches-filters'),
      );
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(find.text(t.swatchesAllLines), findsOneWidget);
      expect(find.widgetWithText(InkChip, 'Honolulu'), findsOneWidget);

      await openPackSection(tester, t);
      // Every chip stays inside the 360 dp sheet.
      for (final Element chipElement in find.byType(InkChip).evaluate()) {
        final RenderBox box = chipElement.renderObject! as RenderBox;
        final Rect rect = box.localToGlobal(Offset.zero) & box.size;
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(360));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the detail sheet lists the lines of the colour', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    await openDetail(tester);
    await openSheetDisclosure(tester, 'swatch-details');

    expect(find.text(AppTypography.caps(l10n.swatchesLines)), findsOneWidget);
    expect(find.text('Oahu, Honolulu, Kaala'), findsOneWidget);
    // A colour in two dozen packs names a few and counts the rest.
    expect(find.textContaining('more'), findsOneWidget);
  });

  for (final brand in [
    MarkerBrand.decoTime,
    MarkerBrand.copic,
    MarkerBrand.finecolour,
  ]) {
    testWidgets(
      '${brand.label} without owned markers: All browses, Mine explains',
      (WidgetTester tester) async {
        final AppScope scope = await pumpSwatches(tester);

        await scope.settings.setBrand(brand);
        await tester.pumpAndSettle();
        // The whole range is browsable before owning anything.
        expect(find.byType(ColorSwatchTile), findsWidgets);

        await tester.tap(find.byKey(const ValueKey<String>('swatches-mine')));
        await tester.pumpAndSettle();
        expect(find.text(l10n.swatchesEmptyNoOwnedTitle), findsOneWidget);
        expect(find.text(l10n.swatchesEmptyNoOwnedBody), findsOneWidget);
        expect(find.byType(ColorSwatchTile), findsNothing);
      },
    );

    testWidgets('the owned ${brand.label} markers show up as swatches', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);

      await scope.settings.setBrand(brand);
      await scope.settings.setOwnedMarkerCodes(<String>{
        brand == MarkerBrand.finecolour
            ? 'finecolour:BV321'
            : brand == MarkerBrand.copic
            ? 'copic:BV04'
            : 'decotime:GG9',
      });
      await tester.pumpAndSettle();

      // A brand with owned markers opens on "Mine".
      expect(
        find.text(
          brand == MarkerBrand.finecolour
              ? 'BV321'
              : brand == MarkerBrand.copic
              ? 'BV04'
              : 'GG9',
        ),
        findsOneWidget,
      );
      expect(find.byType(ColorSwatchTile), findsOneWidget);
    });
  }

  testWidgets('the list layout shows one row per color', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpSwatches(tester);
    await scope.settings.setNameDisplayMode(NameDisplayMode.both);
    await tester.pumpAndSettle();

    await openFilters(tester);
    await tester.tap(find.text(l10n.swatchesLayoutList));
    await tester.pumpAndSettle();

    expect(find.byType(ColorSwatchTile), findsNothing);
    expect(find.byType(SwatchListTile), findsWidgets);
    expect(find.text('B08 / B289'), findsOneWidget);
  });

  testWidgets('the grid shows only the current name, never "new / old"', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpSwatches(tester);
    await scope.settings.setNameDisplayMode(NameDisplayMode.both);
    await tester.pumpAndSettle();

    expect(find.byType(ColorSwatchTile), findsWidgets);
    expect(find.textContaining(' / '), findsNothing);
  });

  testWidgets('with no collection a slim notice offers to set it up', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpSwatches(tester);
    final Finder notice = find.text(l10n.swatchesWholeRangeNotice('DecoTime'));
    expect(notice, findsNothing);

    await scope.settings.setBrand(MarkerBrand.decoTime);
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);
    expect(find.text(l10n.swatchesWholeRangeAction), findsOneWidget);

    await scope.settings.setOwnedMarkerCodes(<String>{'decotime:GG9'});
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
  });

  testWidgets('the page and its sheet render in the dark theme', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester, theme: AppTheme.dark());

    expect(find.byKey(SwatchesPage.pageKey), findsOneWidget);
    expect(find.byType(ColorSwatchTile), findsWidgets);
    await openDetail(tester);
    expect(find.text(l10n.swatchesAddToPalette), findsOneWidget);
    expect(find.byType(QualityBadge), findsNothing);
  });

  testWidgets('the detail sheet shows the swatch card of the active pack', (
    WidgetTester tester,
  ) async {
    await pumpSwatches(tester);

    await openDetail(tester);
    await openSheetDisclosure(tester, 'swatch-details');

    expect(find.text(l10n.swatchesLocation.toUpperCase()), findsOneWidget);
    expect(find.textContaining('Swatch card '), findsOneWidget);
  });

  testWidgets('the card locations are declared as an asset', (
    WidgetTester tester,
  ) async {
    final String pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('assets/data/oahu_card_locations.json'));
    final Map<String, Map<String, int>> catalog = await diskMarkers()
        .loadCardLocations();
    expect(catalog['classic_160'], isNotEmpty);
  });

  group('the detail sheet', () {
    testWidgets('opens at half the height and can be dragged to the full '
        'screen', (WidgetTester tester) async {
      await pumpSwatches(tester);

      await openDetail(tester);

      // Half of the 960 dp of the test phone.
      expect(
        tester.getTopLeft(find.byType(InkSheet)).dy,
        moreOrLessEquals(480, epsilon: 2),
      );

      await expandSheet(tester);
      expect(
        tester.getTopLeft(find.byType(InkSheet)).dy,
        moreOrLessEquals(0, epsilon: 2),
      );
    });

    testWidgets('the favourite sits on the line of the name', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);

      await openDetail(tester);

      final Rect name = tester.getRect(inSheet(find.text('Cotton Candy Blue')));
      final Rect star = tester.getRect(
        find.byTooltip(l10n.swatchesAddFavorite),
      );
      expect((star.center.dy - name.center.dy).abs(), lessThanOrEqualTo(8));

      await tester.tap(find.byTooltip(l10n.swatchesAddFavorite));
      await tester.pumpAndSettle();
      expect(scope.settings.isFavorite('ohuhu_oahu:B08'), isTrue);
      expect(find.byTooltip(l10n.swatchesRemoveFavorite), findsOneWidget);
    });

    testWidgets('the star never sits under the "⋯" or the ✕ of the frame', (
      WidgetTester tester,
    ) async {
      // The worst case: the smallest phone, big text and a long name.
      await openDetailSheetFor(
        tester,
        MarkerColor(
          newCode: 'B08',
          newName: 'Kobaltblau Metallic Nachfuellfarbe',
          oldCode: 'B08',
          oldName: 'Kobaltblau Metallic Nachfuellfarbe',
          hex: '#EE315E',
          sets: const <String>[],
        ),
      );

      final Rect star = tester.getRect(
        find.byTooltip(l10nDe.swatchesAddFavorite),
      );
      final Rect overflow = tester.getRect(
        find.byKey(const ValueKey<String>('swatch-overflow')),
      );
      final Rect close = tester.getRect(find.byTooltip(l10nDe.commonClose));

      expect(
        star.overlaps(overflow),
        isFalse,
        reason: 'the star is under the "⋯" of the frame',
      );
      expect(
        star.overlaps(close),
        isFalse,
        reason: 'the star is under the ✕ of the frame',
      );
    });

    for (final (double width, double scale) in <(double, double)>[
      (412, 1.0),
      (412, 1.3),
      (360, 1.0),
      (360, 1.3),
    ]) {
      testWidgets('the name is never ellipsised and the star clears the frame '
          '(${width.toInt()}dp x$scale)', (WidgetTester tester) async {
        // The real Ohuhu B08 (Ohuhu) that was cut on the phone.
        final MarkerColor marker = MarkerColor(
          newCode: 'B08',
          newName: 'Cotton Candy Blue',
          oldCode: 'B08',
          oldName: 'Cotton Candy Blue',
          hex: '#82DCFA',
          sets: <String>[],
        );
        await openDetailSheetFor(
          tester,
          marker,
          size: Size(width, 740),
          scale: scale,
          locale: const Locale('en'),
        );

        // Three lines are allowed so a long name is never cut when two
        // would do; this one does not even need them.
        final RenderParagraph name = tester.renderObject(
          find
              .descendant(
                of: find.byKey(const ValueKey<String>('swatch-header')),
                matching: find.text('Cotton Candy Blue'),
              )
              .first,
        );
        expect(name.didExceedMaxLines, isFalse, reason: 'the name is cut');

        final Rect star = tester.getRect(
          find.byTooltip(l10n.swatchesAddFavorite),
        );
        final Rect overflow = tester.getRect(
          find.byKey(const ValueKey<String>('swatch-overflow')),
        );
        final Rect close = tester.getRect(find.byTooltip(l10n.commonClose));
        expect(
          star.overlaps(overflow),
          isFalse,
          reason: 'the star is under the "⋯" of the frame',
        );
        expect(
          star.overlaps(close),
          isFalse,
          reason: 'the star is under the ✕ of the frame',
        );
      });
    }

    testWidgets('the "⋯" menu holds the actions of this marker', (
      WidgetTester tester,
    ) async {
      await pumpSwatches(tester, onBlendingChain: (_) {});
      await openDetail(tester);
      await openSheetMenu(tester);

      // The active brand: copy the hex, the blending chain, the wishlist and
      // the dried-out mark (the marker is in the default collection).
      expect(find.text(l10n.swatchesCopyHex), findsOneWidget);
      expect(find.text(l10n.swatchesBlendingChain), findsOneWidget);
      expect(find.text(l10n.wishlistAdd), findsOneWidget);
      expect(find.text(l10n.driedMark), findsOneWidget);
      // It has no colour of its own.
      expect(find.text(l10n.swatchesMyColourReset), findsNothing);
    });

    testWidgets('an owned marker offers the dried-out mark', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      await scope.settings.setOwnedMarkerCodes(<String>{'ohuhu_oahu:B08'});
      await tester.pumpAndSettle();

      await openDetail(tester);
      // The status line says it.
      expect(find.text(l10n.commonOwned), findsOneWidget);

      await openSheetMenu(tester);
      expect(find.text(l10n.driedMark), findsOneWidget);
    });

    testWidgets('a marker of another brand offers the wishlist, not the '
        'palette', (WidgetTester tester) async {
      await pumpSwatches(tester);
      await openDetail(tester);
      await expandSheet(tester);
      // The list of all brands, and the row of another brand.
      await openSheetDisclosure(tester, 'swatch-equivalents-disclosure');
      await openSheetDisclosure(tester, 'swatch-equivalents-all');
      final Finder row = find.byKey(
        const ValueKey<String>('swatch-equivalents-row-copic'),
      );
      await scrollSheetTo(tester, row);
      await tester.tap(row);
      await tester.pumpAndSettle();

      // This marker is unowned, so the wishlist takes over.
      expect(find.text(l10n.swatchesAddToPalette), findsNothing);
      expect(find.text(l10n.wishlistAdd), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('swatch-other-brand-note')),
        findsNothing,
      );

      // The wishlist is the primary action, so it is not in the menu.
      await openSheetMenu(tester);
      expect(
        find.byKey(const ValueKey<String>('swatch-menu-wishlist')),
        findsNothing,
      );
      expect(find.text(l10n.swatchesCopyHex), findsOneWidget);
      // The marker of the other brand is not owned: no dried-out mark.
      expect(find.text(l10n.driedMark), findsNothing);
    });

    testWidgets('tapping the hex copies it', (WidgetTester tester) async {
      // The clipboard is a platform channel: without a mock the copy never
      // finishes inside the test.
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            copied =
                (call.arguments as Map<Object?, Object?>)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await pumpSwatches(tester);

      await openDetail(tester);
      await tester.tap(inSheet(find.text('#82DCFA')));
      await tester.pumpAndSettle();

      expect(copied, '#82DCFA');
      expect(find.text(l10n.swatchesHexCopied), findsOneWidget);
      // The sheet covers the page: the notice is in the sheet's own messenger,
      // above the scrim, not in the page's (under it).
      final ScaffoldMessengerState sheetMessenger = ScaffoldMessenger.of(
        tester.element(find.byType(SwatchDetailSheet)),
      );
      expect(
        sheetMessenger,
        isNot(ScaffoldMessenger.of(tester.element(find.byType(SwatchesPage)))),
      );
      expect(
        find.descendant(
          of: find.byWidget(sheetMessenger.widget),
          matching: find.text(l10n.swatchesHexCopied),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the sheet has one primary action and no quality badge', (
      WidgetTester tester,
    ) async {
      await pumpSwatches(tester);

      await openDetail(tester);

      // The page under the sheet has its own buttons (the "Try on a page"
      // card); the sheet has one.
      expect(
        find.descendant(
          of: find.byType(InkSheet),
          matching: find.byType(InkButton),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('swatch-primary')),
        findsOneWidget,
      );
      expect(find.byType(QualityBadge), findsNothing);
    });

    testWidgets('the list of all brands starts closed', (
      WidgetTester tester,
    ) async {
      await pumpSwatches(tester);
      await openDetail(tester);
      await expandSheet(tester);

      final Finder all = find.byKey(
        const ValueKey<String>('swatch-equivalents-all'),
      );
      expect(all, findsNothing);
      await openSheetDisclosure(tester, 'swatch-equivalents-disclosure');
      await scrollSheetTo(tester, all);
      // Only the summary is on screen...
      expect(all, findsOneWidget);
      expect(
        find.text(l10n.swatchesAllBrands(MarkerBrand.bundled.length - 1)),
        findsOneWidget,
      );
      // ...the rows of the brands are not.
      final Finder row = find.byKey(
        const ValueKey<String>('swatch-equivalents-row-copic'),
      );
      expect(row, findsNothing);

      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
    });

    testWidgets('choosing an alternative takes the sheet back to the top', (
      WidgetTester tester,
    ) async {
      await pumpSwatches(tester);
      await openDetail(tester);
      await openSheetDisclosure(tester, 'swatch-alternatives');

      final ScrollableState state = tester.state(sheetScroll(tester));
      state.position.jumpTo(80);
      await tester.pumpAndSettle();
      expect(state.position.pixels, greaterThan(0));

      final Finder alternative = find.bySemanticsLabel(
        RegExp(r', delta E \d+\.\d$'),
      );
      await tester.tap(alternative.first);
      await tester.pumpAndSettle();

      expect(state.position.pixels, 0);
    });
  });

  group('my colour', () {
    Finder tileWithOwnColor() => find.byWidgetPredicate(
      (Widget w) => w is ColorSwatchTile && w.ownColor,
    );

    Future<void> openDetail(WidgetTester tester) async {
      await tester.tap(find.text('B08'));
      await tester.pumpAndSettle();
    }

    Future<void> saveOwnColor(WidgetTester tester, String hex) async {
      await tester.tap(
        find.byKey(const ValueKey<String>('swatch-my-colour-row')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('own-color-hex')),
        hex,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('own-color-save')));
      await tester.pumpAndSettle();
    }

    SwatchDetailSheet sheetOf(WidgetTester tester) =>
        tester.widget<SwatchDetailSheet>(find.byType(SwatchDetailSheet));

    testWidgets('the detail sets, shows both colours and resets', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      await openDetail(tester);

      expect(find.text(l10n.swatchesMyColourTitle), findsOneWidget);
      // The row says the marker still has the colour of the catalogue.
      expect(find.text(l10n.swatchesMyColourSame), findsOneWidget);
      // The help of the editor lives in the editor now.
      expect(find.text(l10n.swatchesMyColourHelp), findsNothing);

      await saveOwnColor(tester, '0a0b0c');

      expect(scope.ownColors.colors, <String, String>{
        'ohuhu_oahu:B08': '0a0b0c',
      });
      expect(find.byType(SwatchDetailSheet), findsOneWidget);
      expect(find.text(l10n.swatchesMyColourSaved), findsOneWidget);
      // The row shows the colour the user stored.
      expect(find.text(l10n.swatchesMyColourValue('#0A0B0C')), findsOneWidget);
      expect(find.text('#0A0B0C'), findsWidgets);
      expect(sheetOf(tester).color.hex, '0a0b0c');
      expect(sheetOf(tester).color.hasOwnColor, isTrue);

      // The way back to the catalogue colour is in the menu now.
      await openSheetMenu(tester);
      await tester.tap(find.byKey(const ValueKey<String>('swatch-own-reset')));
      await tester.pumpAndSettle();
      expect(scope.ownColors.colors, isEmpty);
      expect(find.text(l10n.swatchesMyColourWasReset), findsOneWidget);
      expect(find.text(l10n.swatchesMyColourSame), findsOneWidget);
      expect(sheetOf(tester).color.hasOwnColor, isFalse);
    });

    testWidgets('leaving the editor without saving changes nothing', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      await openDetail(tester);
      await tester.tap(
        find.byKey(const ValueKey<String>('swatch-my-colour-row')),
      );
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(scope.ownColors.colors, isEmpty);
      expect(find.byType(SwatchDetailSheet), findsOneWidget);
    });

    testWidgets('the grid and the list mark the user own colours', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      expect(tileWithOwnColor(), findsNothing);

      await scope.ownColors.set('B08', '0a0b0c');
      await tester.pumpAndSettle();
      expect(tileWithOwnColor(), findsOneWidget);
      expect(tester.widget<ColorSwatchTile>(tileWithOwnColor()).hex, '0a0b0c');
      expect(find.byType(OwnColorMark), findsOneWidget);

      // Switched off, the catalogue colour is shown and nothing is marked.
      await scope.settings.setUseOwnColors(false);
      await tester.pumpAndSettle();
      expect(tileWithOwnColor(), findsNothing);
      expect(find.byType(OwnColorMark), findsNothing);
      await scope.settings.setUseOwnColors(true);
      await tester.pumpAndSettle();

      // The list marks it too.
      await openFilters(tester);
      await tester.tap(find.text(l10n.swatchesLayoutList));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate((Widget w) => w is SwatchListTile && w.ownColor),
        findsOneWidget,
      );
    });

    testWidgets('saving the catalogue colour goes back to the catalogue', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      final String catalogue = scope.markers
          .peekColors(MarkerBrand.ohuhuOahu)!
          .firstWhere((MarkerColor c) => c.newCode == 'B08')
          .hex;
      await scope.ownColors.set('B08', '0a0b0c');
      await tester.pumpAndSettle();
      await openDetail(tester);

      await saveOwnColor(tester, catalogue.toUpperCase());

      expect(scope.ownColors.colors, isEmpty);
      expect(find.text(l10n.swatchesMyColourSame), findsOneWidget);
    });

    testWidgets('saving one switches "Use my colours" on', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      await scope.settings.setUseOwnColors(false);
      await tester.pumpAndSettle();
      await openDetail(tester);

      await saveOwnColor(tester, '0a0b0c');

      expect(scope.settings.state.useOwnColors, isTrue);
      expect(sheetOf(tester).color.hex, '0a0b0c');
    });

    testWidgets('the alternatives are measured with the own colours', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      await openDetail(tester);
      final MarkerColor first = sheetOf(tester).alternatives.first.color;
      expect(first.hasOwnColor, isFalse);
      // The sheet may reach the top of the screen: close it, do not tap outside.
      Navigator.of(tester.element(find.byType(SwatchDetailSheet))).pop();
      await tester.pumpAndSettle();

      // The user's colour for that neighbour is far from B08: it drops out.
      await scope.ownColors.set(first.newCode, '001122');
      await tester.pumpAndSettle();
      await openDetail(tester);
      expect(
        sheetOf(tester).alternatives
            .map((SwatchAlternative a) => a.color.newCode),
        isNot(contains(first.newCode)),
      );
    });
  });

  for (final Locale locale in const <Locale>[Locale('en'), Locale('es')]) {
    testWidgets('the header total counts the brand range, not every '
        'dataset (${locale.languageCode})', (WidgetTester tester) async {
      final AppLocalizations t = lookupAppLocalizations(locale);
      final MarkerRepository repo = diskMarkers();
      final List<MarkerColor> all = (await tester.runAsync(
        () => repo.loadColors(MarkerBrand.ohuhuOahu),
      ))!;
      final int range = swatchCandidateColors(
        colors: all,
        brand: MarkerBrand.ohuhuOahu,
      ).length;

      final AppScope scope = await pumpSwatches(tester, locale: locale);

      // "All" is the whole Ohuhu range.
      expect(find.text(t.swatchesCountOf(range, range)), findsOneWidget);

      // The search narrows the visible count; the total stays put.
      await tester.enterText(find.byType(TextField), 'B08');
      await tester.pumpAndSettle();
      expect(find.text(t.swatchesCountOf(1, range)), findsOneWidget);

      // DecoTime: the whole DecoTime range, even with a single owned marker.
      await tester.enterText(find.byType(TextField), '');
      await scope.settings.setBrand(MarkerBrand.decoTime);
      await scope.settings.setOwnedMarkerCodes(<String>{'decotime:GG9'});
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.swatchesAllFilter));
      await tester.pumpAndSettle();
      final List<MarkerColor> deco = (await tester.runAsync(
        () => repo.loadColors(MarkerBrand.decoTime),
      ))!;
      final int decoTotal = deco
          .where((MarkerColor c) => c.brandId == MarkerBrand.decoTime.id)
          .length;
      expect(
        find.text(t.swatchesCountOf(decoTotal, decoTotal)),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey<String>('swatches-mine')));
      await tester.pumpAndSettle();
      expect(find.text(t.swatchesCountOf(1, decoTotal)), findsOneWidget);
    });
  }

  testWidgets('unrelated settings changes do not rebuild SwatchesPage', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpSwatches(tester);
    final Finder page = find.byKey(SwatchesPage.pageKey);
    final InkHeaderPage before = tester.widget<InkHeaderPage>(page);

    await scope.settings.setRailExpanded(true);
    await scope.settings.setMatchSuggestUnowned(false);
    await scope.settings.setScope(BrandScope.mixedBrands);
    await scope.settings.setThemeMode(AppThemeMode.dark);
    await scope.settings.setLanguage(AppLanguage.spanish);
    await tester.pumpAndSettle();

    expect(tester.widget<InkHeaderPage>(page), same(before));
  });
}
