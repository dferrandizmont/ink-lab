import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/purchase_advisor.dart';
import 'package:ink_lab/core/set_advisor.dart';
import 'package:ink_lab/core/shopping_list.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/icons/ink_icons.dart';
import 'package:ink_lab/ui/pages/collection/collection_page.dart';
import 'package:ink_lab/ui/pages/collection/dried_card.dart';
import 'package:ink_lab/ui/pages/collection/marker_status_row.dart';
import 'package:ink_lab/ui/pages/collection/wishlist_card.dart';
import 'package:ink_lab/ui/pages/ideas/ideas_page.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/pages/match/match_result_tile.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/color_swatch_tile.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';
import 'package:ink_lab/ui/widgets/ink_disclosure.dart';

import '../../support/l10n.dart';
import '../match/match_test_support.dart';
import '../palette/palette_test_support.dart';
import '../swatches/swatches_page_test.dart'
    show expandSheet, pumpSwatches, scrollSheetTo;

MarkerRepository _markers() =>
    MarkerRepository(loadAsset: (String path) => File(path).readAsStringSync());

List<MarkerColor> _catalogue() => parseColors(
  File(MarkerBrand.ohuhuOahu.assetPath).readAsStringSync(),
  brand: MarkerBrand.ohuhuOahu,
);

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Future<AppScope> _pumpCollection(WidgetTester tester) async {
  tester.view.physicalSize = const Size(412, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: _markers(),
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      home: const CollectionPage(),
    ),
  );
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _waitForPurchases(WidgetTester tester) async {
  final pending = _key('buy-next-pending');
  await tester.pumpAndSettle();
  // The card keeps the previous suggestions while a ranking runs, so wait
  // for the ranking itself and not only for the pending slot.
  var running = 0;
  for (final FutureBuilder<List<VerifiedPurchaseSuggestion>> builder
      in tester.widgetList<FutureBuilder<List<VerifiedPurchaseSuggestion>>>(
        find.byType(
          FutureBuilder<List<VerifiedPurchaseSuggestion>>,
          skipOffstage: false,
        ),
      )) {
    final future = builder.future;
    if (future == null) continue;
    running++;
    unawaited(future.whenComplete(() => running--));
  }
  await tester.pump();
  bool busy() => running > 0 || pending.evaluate().isNotEmpty;
  for (var i = 0; i < 500 && busy(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pumpAndSettle();
  }
  expect(pending, findsNothing);
}

/// Opens the detail sheet of [code] in Swatches.
Future<void> _openDetail(WidgetTester tester, String code) async {
  await tester.enterText(find.byType(TextField), code);
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(
      of: find.byType(ColorSwatchTile),
      matching: find.text(code),
    ),
  );
  await tester.pumpAndSettle();
}

bool _isDriedMark(Widget w) => w is InkIcon && w.icon == InkIcons.dropletOff;

/// Brings the ink level block of the detail sheet on screen: it sits below
/// the closest alternatives, so the sheet is taken to full height first.
Future<void> _showInkLevel(WidgetTester tester) async {
  await expandSheet(tester);
  await scrollSheetTo(tester, _key('swatch-ink-level'));
}

/// Opens the "⋯" menu of the detail sheet.
Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip(l10n.commonMoreActions));
  await tester.pumpAndSettle();
}

/// Opens the "⋯" menu of the detail sheet and taps one of its entries.
Future<void> _tapMenu(WidgetTester tester, String key) async {
  await _openMenu(tester);
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

MarkerColor _marker(String code, String hex) => MarkerColor(
  brandId: MarkerBrand.ohuhuOahu.id,
  newCode: code,
  newName: 'Name $code',
  oldCode: code,
  oldName: 'Name $code',
  hex: hex,
  sets: const <String>[],
);

class _CountingCatalogue extends ListBase<MarkerColor> {
  _CountingCatalogue(this._colors);

  final List<MarkerColor> _colors;
  int reads = 0;

  @override
  int get length => _colors.length;

  @override
  set length(int value) => throw UnsupportedError('read-only catalogue');

  @override
  MarkerColor operator [](int index) {
    reads++;
    return _colors[index];
  }

  @override
  void operator []=(int index, MarkerColor value) =>
      throw UnsupportedError('read-only catalogue');
}

void main() {
  testWidgets(
    'collapsed WishlistCard does not build its body, rows or copy list',
    (WidgetTester tester) async {
      final List<MarkerColor> catalog = <MarkerColor>[
        _marker('B2', '2060c0'),
        _marker('B10', '2161c1'),
        _marker('R5', 'cc2222'),
        _marker('G3', '22aa44'),
      ];
      final AppScope scope = AppScope.inMemory(
        markers: _markers(),
        settingsState: AppSettingsState(
          onboardingCompleted: true,
          settings: AppSettings(
            extraMarkerIds: const <String>{'ohuhu_oahu:B2', 'ohuhu_oahu:R5'},
          ),
        ),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          theme: AppTheme.light(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: WishlistCard(
                brand: MarkerBrand.ohuhuOahu,
                catalog: catalog,
                nameDisplayMode: NameDisplayMode.newOnly,
              ),
            ),
          ),
        ),
      );
      await scope.wishlist.add('ohuhu_oahu:B10');
      await scope.wishlist.add('ohuhu_oahu:G3');
      await scope.markerExtras.setLevel('ohuhu_oahu:R5', InkLevel.runningOut);

      await tester.pumpWidget(scope);
      await tester.pumpAndSettle();

      expect(find.text(l10n.wishlistCount(2)), findsOneWidget);
      expect(find.text(l10n.wishlistRunningOutCount(1)), findsOneWidget);

      final InkDisclosure disclosure = tester.widget<InkDisclosure>(
        find.byKey(const ValueKey<String>('wishlist-disclosure')),
      );
      expect(disclosure.expanded, isFalse);
      // Collapsed: must pass an empty placeholder rather than eagerly building
      // the full body, duplicate notes and copy list.
      expect(disclosure.child, isA<SizedBox>());
    },
  );

  testWidgets('collapsed DriedCard does not build its body or rows', (
    WidgetTester tester,
  ) async {
    final List<MarkerColor> catalog = <MarkerColor>[
      _marker('B2', '2060c0'),
      _marker('B10', '2161c1'),
    ];
    final AppScope scope = AppScope.inMemory(
      markers: _markers(),
      settingsState: AppSettingsState(onboardingCompleted: true),
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        theme: AppTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: DriedCard(
              brand: MarkerBrand.ohuhuOahu,
              catalog: catalog,
              nameDisplayMode: NameDisplayMode.newOnly,
            ),
          ),
        ),
      ),
    );
    await scope.dried.add('ohuhu_oahu:B10');
    await scope.dried.add('ohuhu_oahu:B2');

    await tester.pumpWidget(scope);
    await tester.pumpAndSettle();

    expect(find.text(l10n.driedCount(2)), findsOneWidget);
    expect(find.text(l10n.driedHint), findsOneWidget);

    final InkDisclosure disclosure = tester.widget<InkDisclosure>(
      find.byKey(const ValueKey<String>('dried-disclosure')),
    );
    expect(disclosure.expanded, isFalse);
    expect(disclosure.child, isA<SizedBox>());
  });

  testWidgets(
    'expanded WishlistCard renders sorted rows, duplicate notes, running out and copies shopping list',
    (WidgetTester tester) async {
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText =
                (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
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

      final _CountingCatalogue catalog = _CountingCatalogue(<MarkerColor>[
        _marker('B2', '2060c0'),
        _marker('B10', '2161c1'), // near-duplicate of owned B2
        _marker('B3', 'cc2222'), // far from owned B2
        _marker('R5', '884422'), // owned, running out
      ]);
      final AppScope scope = AppScope.inMemory(
        markers: _markers(),
        settingsState: AppSettingsState(
          onboardingCompleted: true,
          settings: AppSettings(
            extraMarkerIds: const <String>{'ohuhu_oahu:B2', 'ohuhu_oahu:R5'},
          ),
        ),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          theme: AppTheme.light(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: WishlistCard(
                brand: MarkerBrand.ohuhuOahu,
                catalog: catalog,
                nameDisplayMode: NameDisplayMode.newOnly,
              ),
            ),
          ),
        ),
      );
      await scope.wishlist.add('ohuhu_oahu:B10');
      await scope.wishlist.add('ohuhu_oahu:B3');
      await scope.markerExtras.setLevel('ohuhu_oahu:R5', InkLevel.runningOut);

      await tester.pumpWidget(scope);
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('wishlist-disclosure')),
      );
      await tester.pumpAndSettle();

      // Natural sort order: B3 before B10.
      final double b3Top = tester
          .getTopLeft(
            find.byKey(const ValueKey<String>('wishlist-row-ohuhu_oahu:B3')),
          )
          .dy;
      final double b10Top = tester
          .getTopLeft(
            find.byKey(const ValueKey<String>('wishlist-row-ohuhu_oahu:B10')),
          )
          .dy;
      expect(b3Top, lessThan(b10Top));

      // Near-duplicate note on B10, none on B3.
      expect(
        tester
            .widget<MarkerStatusRow>(
              find.byKey(const ValueKey<String>('wishlist-row-ohuhu_oahu:B10')),
            )
            .notes,
        <String>[l10n.wishlistDuplicateNote('B2')],
      );
      expect(
        tester
            .widget<MarkerStatusRow>(
              find.byKey(const ValueKey<String>('wishlist-row-ohuhu_oahu:B3')),
            )
            .notes,
        isEmpty,
      );

      // Running-out group lists R5.
      expect(
        find.byKey(const ValueKey<String>('running-out-row-ohuhu_oahu:R5')),
        findsOneWidget,
      );

      // Copy produces the exact shopping list text.
      await tester.tap(find.byKey(const ValueKey<String>('wishlist-copy')));
      await tester.pumpAndSettle();
      expect(
        copiedText,
        shoppingListText(<MarkerColor>[
          catalog[2],
          catalog[1],
        ], mode: NameDisplayMode.newOnly),
      );

      // Removing B3 leaves B10 with its duplicate note intact and reuses the
      // catalogue and owned markers already prepared for the expanded list.
      final int reads = catalog.reads;
      await tester.tap(
        find.byKey(const ValueKey<String>('wishlist-remove-ohuhu_oahu:B3')),
      );
      await tester.pumpAndSettle();
      expect(catalog.reads, reads);
      expect(
        find.byKey(const ValueKey<String>('wishlist-row-ohuhu_oahu:B3')),
        findsNothing,
      );
      expect(
        tester
            .widget<MarkerStatusRow>(
              find.byKey(const ValueKey<String>('wishlist-row-ohuhu_oahu:B10')),
            )
            .notes,
        <String>[l10n.wishlistDuplicateNote('B2')],
      );
    },
  );

  testWidgets('expanded DriedCard renders sorted rows and unmarks markers', (
    WidgetTester tester,
  ) async {
    final List<MarkerColor> catalog = <MarkerColor>[
      _marker('B2', '2060c0'),
      _marker('B10', '2161c1'),
    ];
    final AppScope scope = AppScope.inMemory(
      markers: _markers(),
      settingsState: AppSettingsState(onboardingCompleted: true),
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        theme: AppTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: DriedCard(
              brand: MarkerBrand.ohuhuOahu,
              catalog: catalog,
              nameDisplayMode: NameDisplayMode.newOnly,
            ),
          ),
        ),
      ),
    );
    await scope.dried.add('ohuhu_oahu:B10');
    await scope.dried.add('ohuhu_oahu:B2');

    await tester.pumpWidget(scope);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('dried-disclosure')));
    await tester.pumpAndSettle();

    final double b2Top = tester
        .getTopLeft(
          find.byKey(const ValueKey<String>('dried-row-ohuhu_oahu:B2')),
        )
        .dy;
    final double b10Top = tester
        .getTopLeft(
          find.byKey(const ValueKey<String>('dried-row-ohuhu_oahu:B10')),
        )
        .dy;
    expect(b2Top, lessThan(b10Top));

    await tester.tap(
      find.byKey(const ValueKey<String>('dried-unmark-ohuhu_oahu:B2')),
    );
    await tester.pumpAndSettle();
    expect(scope.dried.contains('ohuhu_oahu:B2'), isFalse);
    expect(
      find.byKey(const ValueKey<String>('dried-row-ohuhu_oahu:B2')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('dried-row-ohuhu_oahu:B10')),
      findsOneWidget,
    );
  });

  setUpAll(loadAppFonts);

  group('wishlist in the swatch detail', () {
    testWidgets('any marker can be added to the wishlist and taken off', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      // BV04 is not in the default collection (Classic 160).
      await _openDetail(tester, 'BV04');

      // A marker the user does not have offers the wishlist first.
      final Finder primary = _key('swatch-primary');
      Finder label(String text) =>
          find.descendant(of: primary, matching: find.text(text));
      expect(label(l10n.wishlistAdd), findsOneWidget);
      await _openMenu(tester);
      expect(_key('swatch-menu-wishlist'), findsNothing);
      // Not owned, so it cannot be marked as dried out.
      expect(_key('swatch-menu-dried'), findsNothing);

      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      await tester.tap(primary);
      await tester.pumpAndSettle();
      expect(scope.wishlist.contains('BV04'), isTrue);
      // The status line of the header says it.
      expect(find.text(l10n.swatchesStatusWished), findsOneWidget);

      expect(label(l10n.wishlistRemove), findsOneWidget);
      expect(
        tester.widget<InkButton>(primary).variant,
        InkButtonVariant.secondary,
      );
      await tester.tap(primary);
      await tester.pumpAndSettle();
      expect(scope.wishlist.contains('BV04'), isFalse);
      expect(find.text(l10n.swatchesStatusWished), findsNothing);
    });

    testWidgets('an owned blender shows the palette action off and keeps the '
        'wishlist in the menu', (WidgetTester tester) async {
      final AppScope scope = await pumpSwatches(tester);
      await scope.settings.addExtraMarkerIds(<String>{'ohuhu_oahu:0'});
      await tester.pumpAndSettle();
      await _openDetail(tester, '0');

      final InkButton primary = tester.widget<InkButton>(
        _key('swatch-primary'),
      );
      expect(primary.label, l10n.swatchesAddToPalette);
      expect(primary.icon, InkIcons.columns);
      expect(primary.onPressed, isNull);
      // Its own brand: nothing about brands to explain.
      expect(_key('swatch-other-brand-note'), findsNothing);
      await _openMenu(tester);
      expect(_key('swatch-menu-wishlist'), findsOneWidget);
    });

    testWidgets('the wishlist is per brand', (WidgetTester tester) async {
      final AppScope scope = await pumpSwatches(tester);
      await _openDetail(tester, 'B08');
      await _tapMenu(tester, 'swatch-menu-wishlist');
      expect(scope.wishlist.ids, <String>{'ohuhu_oahu:B08'});
      expect(scope.wishlist.countOf(MarkerBrand.decoTime), 0);
    });
  });

  group('dried out in the swatch detail', () {
    testWidgets(
      'an owned marker can be marked, is flagged and offers the list',
      (WidgetTester tester) async {
        final AppScope scope = await pumpSwatches(tester);
        await _openDetail(tester, 'B08');

        await _openMenu(tester);
        expect(find.text(l10n.driedMark), findsOneWidget);
        expect(_key('swatch-dried-note'), findsNothing);
        await tester.tap(_key('swatch-menu-dried'));
        await tester.pumpAndSettle();

        expect(scope.dried.contains('B08'), isTrue);
        // Marking it dried offers to buy a refill.
        expect(find.text(l10n.wishlistOfferTitle), findsOneWidget);
        expect(find.text(l10n.wishlistOfferBody('B08')), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(l10n.wishlistAdd),
          ),
        );
        await tester.pumpAndSettle();
        expect(scope.wishlist.contains('B08'), isTrue);
        expect(scope.dried.contains('B08'), isTrue);
        // The note under the ink level says what it means.
        await _showInkLevel(tester);
        expect(_key('swatch-dried-note'), findsOneWidget);
        expect(find.text(l10n.driedNote), findsOneWidget);
        // The menu offers the way back.
        await _openMenu(tester);
        expect(find.text(l10n.driedUnmark), findsOneWidget);
      },
    );

    testWidgets('the offer can be declined and nothing is added', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      await _openDetail(tester, 'B08');
      await _tapMenu(tester, 'swatch-menu-dried');
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(l10n.settingsCancel),
        ),
      );
      await tester.pumpAndSettle();
      expect(scope.dried.contains('B08'), isTrue);
      expect(scope.wishlist.contains('B08'), isFalse);
    });

    testWidgets('no offer when it is already on the wishlist', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      await scope.wishlist.add('B08');
      await _openDetail(tester, 'B08');
      await _tapMenu(tester, 'swatch-menu-dried');
      expect(find.byType(AlertDialog), findsNothing);
      expect(scope.dried.contains('B08'), isTrue);
    });

    testWidgets('marking it usable again clears the flag, no offer', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      await scope.dried.add('B08');
      await _openDetail(tester, 'B08');
      await _showInkLevel(tester);
      expect(_key('swatch-dried-note'), findsOneWidget);
      await _tapMenu(tester, 'swatch-menu-dried');
      expect(find.byType(AlertDialog), findsNothing);
      expect(scope.dried.contains('B08'), isFalse);
      expect(_key('swatch-dried-note'), findsNothing);
    });

    testWidgets('a dried marker shows the mark in the grid and the list', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpSwatches(tester);
      await tester.enterText(find.byType(TextField), 'B08');
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate(_isDriedMark), findsNothing);
      await scope.dried.add('B08');
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate(_isDriedMark), findsOneWidget);
      await scope.dried.remove('B08');
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate(_isDriedMark), findsNothing);
    });
  });

  group('My collection', () {
    testWidgets(
      'confirmed set removal updates the wishlist and keeps refills',
      (tester) async {
        final scope = await _pumpCollection(tester);
        const refill = 'ohuhu_oahu:B08';
        const otherBrand = 'decotime:01';
        final settings = AppSettings(
          ownedSetIds: const {'classic_120'},
          extraMarkerIds: const {refill},
        );
        await scope.settings.setCollection(settings);
        await scope.dried.add(refill);
        final advice = adviseSets(
          colors: _catalogue(),
          brand: MarkerBrand.ohuhuOahu,
          ownedSetIds: settings.ownedSetIds,
          ownedMarkerCodes: settings.ownedMarkerCodes,
          driedColorIds: scope.dried.ids,
        );
        final set = advice.ranked.firstWhere(
          (entry) => entry.set == OhuhuSet.pastel48,
        );
        await scope.wishlist.update(
          add: [
            for (final marker in set.freshMarkers) marker.colorId,
            refill,
            otherBrand,
          ],
        );
        await tester.pumpAndSettle();
        await _tapVisible(tester, _key('collection-set-advisor'));
        await _tapVisible(tester, _key('set-advisor-row-pastel_48'));
        await _tapVisible(tester, _key('set-advisor-remove'));
        await _tapVisible(tester, find.text(l10n.collectionRemoveConfirm));
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();

        expect(scope.wishlist.ids, {refill, otherBrand});
        expect(find.text(l10n.wishlistCount(1)), findsOneWidget);
        await _tapVisible(tester, _key('wishlist-disclosure'));
        expect(_key('wishlist-row-$refill'), findsOneWidget);
        expect(_key('wishlist-row-$otherBrand'), findsNothing);
      },
    );

    testWidgets('the wishlist lists the markers and removes them', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pumpCollection(tester);
      expect(find.text(l10n.wishlistCount(0)), findsOneWidget);
      // The list lives inside a folded group; the empty explanation too.
      await _tapVisible(tester, _key('wishlist-disclosure'));
      expect(find.text(l10n.wishlistEmpty), findsOneWidget);
      expect(_key('wishlist-copy'), findsNothing);

      await scope.wishlist.add('R16');
      await scope.wishlist.add('B08');
      await scope.wishlist.add('decotime:01');
      await tester.pumpAndSettle();

      // Only the active brand (Ohuhu), in code order.
      expect(find.text(l10n.wishlistCount(2)), findsOneWidget);
      expect(_key('wishlist-row-ohuhu_oahu:B08'), findsOneWidget);
      expect(_key('wishlist-row-ohuhu_oahu:R16'), findsOneWidget);
      expect(_key('wishlist-row-decotime:01'), findsNothing);
      expect(
        tester.getTopLeft(_key('wishlist-row-ohuhu_oahu:B08')).dy,
        lessThan(tester.getTopLeft(_key('wishlist-row-ohuhu_oahu:R16')).dy),
      );
      expect(find.text('Cotton Candy Blue'), findsWidgets);

      await _tapVisible(tester, _key('wishlist-remove-ohuhu_oahu:B08'));
      expect(scope.wishlist.contains('B08'), isFalse);
      expect(find.text(l10n.wishlistCount(1)), findsOneWidget);
      // The other brand's wish is untouched.
      expect(scope.wishlist.contains('decotime:01'), isTrue);
    });

    testWidgets('"Copy list" copies brand, code and name per line', (
      WidgetTester tester,
    ) async {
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
      final AppScope scope = await _pumpCollection(tester);
      await scope.wishlist.add('R16');
      await scope.wishlist.add('B08');
      await tester.pumpAndSettle();

      await _tapVisible(tester, _key('wishlist-disclosure'));
      await _tapVisible(tester, _key('wishlist-copy'));

      final List<MarkerColor> all = _catalogue();
      MarkerColor byCode(String code) =>
          all.firstWhere((MarkerColor c) => c.newCode == code);
      expect(
        copied,
        shoppingListText(<MarkerColor>[
          byCode('B08'),
          byCode('R16'),
        ], mode: scope.settings.nameDisplayMode),
      );
      expect(copied!.split('\n'), hasLength(2));
      expect(copied!.split('\n').first, startsWith('Ohuhu - B08'));
      expect(copied, contains('Cotton Candy Blue'));
      expect(find.text(l10n.wishlistCopied), findsOneWidget);
    });

    testWidgets('the dried card counts the markers and lets you see them', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pumpCollection(tester);
      expect(find.text(l10n.driedCount(0)), findsOneWidget);
      expect(find.text(l10n.driedEmpty), findsOneWidget);
      expect(_key('dried-disclosure'), findsOneWidget);

      await scope.dried.add('B08');
      await scope.dried.add('R16');
      await tester.pumpAndSettle();
      expect(find.text(l10n.driedCount(2)), findsOneWidget);
      expect(find.text(l10n.driedHint), findsOneWidget);
      // Closed until opened.
      expect(_key('dried-row-ohuhu_oahu:B08'), findsNothing);

      await _tapVisible(tester, _key('dried-disclosure'));
      expect(_key('dried-row-ohuhu_oahu:B08'), findsOneWidget);
      expect(_key('dried-row-ohuhu_oahu:R16'), findsOneWidget);

      await _tapVisible(tester, _key('dried-unmark-ohuhu_oahu:B08'));
      expect(scope.dried.contains('B08'), isFalse);
      expect(find.text(l10n.driedCount(1)), findsOneWidget);
      expect(_key('dried-row-ohuhu_oahu:B08'), findsNothing);
    });

    testWidgets('"What to buy next" shows ten markers you do not own', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pumpCollection(tester);
      Finder rows(String prefix) => find.byWidgetPredicate(
        (Widget w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith(prefix),
      );
      await _waitForPurchases(tester);
      // Three suggestions inline...
      expect(rows('buy-next-ohuhu'), findsNWidgets(3));
      expect(
        find.text('Used in at least 1 default scene palette, Blonde Hair'),
        findsOneWidget,
      );
      expect(_key('buy-next-empty'), findsNothing);

      // ...and "See all" opens the full ranking.
      await _tapVisible(tester, _key('collection-buy-next-see-all'));
      final Finder allRows = rows('buy-all-ohuhu');
      expect(allRows, findsNWidgets(10));
      expect(
        find.descendant(
          of: _key('buy-all-ohuhu_oahu:Y03'),
          matching: find.text(
            'Used in at least 1 default scene palette, Blonde Hair',
          ),
        ),
        findsOneWidget,
      );

      final List<MarkerColor> catalogue = _catalogue();
      final Set<String> owned = <String>{
        for (final MarkerColor c in catalogue)
          if (c.sets.contains('classic_160')) c.colorId,
      };
      for (final Element e in allRows.evaluate()) {
        final String id = (e.widget.key! as ValueKey<String>).value.substring(
          'buy-all-'.length,
        );
        expect(owned, isNot(contains(id)));
      }

      // The button puts the marker on the wishlist and takes it off again.
      final String firstId =
          (allRows.evaluate().first.widget.key! as ValueKey<String>).value
              .substring('buy-all-'.length);
      await _tapVisible(tester, _key('buy-all-wish-$firstId'));
      expect(scope.wishlist.contains(firstId), isTrue);
      await _tapVisible(tester, _key('buy-all-wish-$firstId'));
      expect(scope.wishlist.contains(firstId), isFalse);
    });

    testWidgets('a newer collection replaces a pending purchase ranking', (
      tester,
    ) async {
      final scope = await _pumpCollection(tester);
      await _waitForPurchases(tester);
      await scope.settings.setCollection(
        AppSettings(ownedSetIds: {'classic_40'}),
      );
      await tester.pumpAndSettle();
      // The previous suggestions stay while the new ranking runs.
      expect(_key('buy-next-pending'), findsNothing);
      expect(find.textContaining('default scene palette'), findsWidgets);

      await scope.settings.setCollection(
        AppSettings(ownedSetIds: {'classic_120'}),
      );
      await _waitForPurchases(tester);
      expect(
        find.text(
          'Used in at least 9 default scene palettes, including Starry Night, Golden Fur',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('14 default scene palettes'), findsNothing);
    });

    testWidgets('an own-colour revision refreshes the purchase ranking', (
      tester,
    ) async {
      final scope = await _pumpCollection(tester);
      final original = await _allSuggestedIds(tester);
      expect(original.first, 'ohuhu_oahu:Y03');

      await scope.ownColors.set('ohuhu_oahu:Y03', '000000');
      await _waitForPurchases(tester);
      expect(
        find.text('Used in at least 1 default scene palette, Blonde Hair'),
        findsNothing,
      );
      final revised = await _allSuggestedIds(tester);
      expect(revised, isNot(contains('ohuhu_oahu:Y03')));
    });

    testWidgets('"What to buy next" asks for a collection first', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pumpCollection(tester);
      await scope.settings.setCollection(AppSettings());
      await tester.pumpAndSettle();
      expect(_key('buy-next-empty'), findsOneWidget);
      expect(find.text(l10n.buyNextNoCollection), findsOneWidget);
    });

    testWidgets('a dried marker no longer counts, so it can be suggested', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pumpCollection(tester);
      // Dry the whole of one hue family: the suggestions change.
      final List<MarkerColor> all = _catalogue();
      final List<MarkerColor> owned = all
          .where((MarkerColor c) => c.sets.contains('classic_160'))
          .toList();
      final String before = (await _allSuggestedIds(tester)).join(',');
      for (final MarkerColor c in owned.where(
        (MarkerColor c) => hexToHsv(c.hex)[0] > 40 && hexToHsv(c.hex)[0] < 90,
      )) {
        await scope.dried.add(c.colorId);
      }
      await _waitForPurchases(tester);
      expect((await _allSuggestedIds(tester)).join(','), isNot(before));
    });

    testWidgets('a marker leaves the wishlist when you get it', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pumpCollection(tester);
      // BV04 is outside Classic 160.
      await scope.wishlist.add('BV04');
      await tester.pumpAndSettle();
      await _tapVisible(tester, _key('wishlist-disclosure'));
      expect(_key('wishlist-row-ohuhu_oahu:BV04'), findsOneWidget);

      await scope.settings.setExtraMarkerIds(<String>{'ohuhu_oahu:BV04'});
      await tester.pumpAndSettle();
      expect(scope.wishlist.contains('BV04'), isFalse);
      expect(_key('wishlist-row-ohuhu_oahu:BV04'), findsNothing);
    });
  });

  group('dried markers are not suggested', () {
    // Markers with a lettered code, so a code on screen is never a number
    // that a ΔE or a count could also show.
    final List<MarkerColor> classic = _catalogue()
        .where(
          (MarkerColor c) =>
              c.sets.contains('classic_160') &&
              RegExp(r'^[A-Z]{1,3}\d{2,3}$').hasMatch(c.newCode),
        )
        .take(8)
        .toList();
    final Set<String> ids = <String>{
      for (final MarkerColor c in classic) c.colorId,
    };

    testWidgets('Match leaves them out of the pool and the best match', (
      WidgetTester tester,
    ) async {
      final RgbColor rgb = hexToRgb(classic.first.hex);
      final AppScope scope = await pumpMatch(
        tester,
        picker: FakeImagePickerService(PhotoPicked(tinyPng)),
        image: sampledImage(64, 64, <int>[rgb.r, rgb.g, rgb.b]),
      );
      await scope.settings.setCollection(AppSettings(extraMarkerIds: ids));
      await tester.pumpAndSettle();
      await tester.tap(_key('match-camera'));
      await tester.pumpAndSettle();
      await tester.tap(_key('match-canvas'));
      await tester.pumpAndSettle();

      expect(find.textContaining(l10n.matchSubtitle(8)), findsOneWidget);
      Finder bestHas(String code) => find.descendant(
        of: find.byType(BestMatchTile),
        matching: find.text(code),
      );
      expect(bestHas(classic.first.newCode), findsOneWidget);

      await scope.dried.add(classic.first.colorId);
      await tester.pumpAndSettle();
      expect(find.textContaining(l10n.matchSubtitle(7)), findsOneWidget);
      expect(bestHas(classic.first.newCode), findsNothing);

      await scope.dried.remove(classic.first.colorId);
      await tester.pumpAndSettle();
      expect(find.textContaining(l10n.matchSubtitle(8)), findsOneWidget);
      expect(bestHas(classic.first.newCode), findsOneWidget);
    });

    testWidgets('Palette does not take them as a base or offer them', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpPalette(
        tester,
        setup: (AppScope s) =>
            s.settings.setCollection(AppSettings(extraMarkerIds: ids)),
      );
      final MarkerColor dry = classic.first;
      await scope.dried.add(dry.colorId);
      await tester.pumpAndSettle();

      // Swatches may hand a dried-out marker over, even if the list of the
      // page never offers it.
      await handBaseOver(tester, scope, dry.newCode);
      // The marker is owned but ran dry: it has its own message, not the one
      // for a marker that is not in the collection.
      expect(find.text(l10n.paletteBaseDried(dry.newCode)), findsOneWidget);
      expect(find.textContaining('is not in your collection'), findsNothing);

      await tester.tap(_key('palette-base-field'));
      await tester.pumpAndSettle();
      expect(_key('palette-picker-${dry.newCode}'), findsNothing);
      expect(_key('palette-picker-${classic[1].newCode}'), findsOneWidget);
    });

    testWidgets('Ideas works from the markers that are still usable', (
      WidgetTester tester,
    ) async {
      final AppScope scope = AppScope.inMemory(
        markers: _markers(),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          theme: AppTheme.light(),
          home: Scaffold(body: IdeasPage(today: DateTime(2026, 10, 29))),
        ),
      );
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await scope.settings.setCollection(
        AppSettings(extraMarkerIds: <String>{ids.first, ids.last}),
      );
      await tester.pumpWidget(scope);
      await tester.pumpAndSettle();
      expect(find.text(l10n.ideasHeaderSubtitle), findsOneWidget);

      await scope.dried.add(ids.first);
      await scope.dried.add(ids.last);
      await tester.pumpAndSettle();
      expect(find.text(l10n.ideasNoMarkers), findsOneWidget);

      await scope.dried.remove(ids.first);
      await tester.pumpAndSettle();
      expect(find.text(l10n.ideasHeaderSubtitle), findsOneWidget);
    });
  });
}

/// The full "What to buy next" ranking, read from its "See all" selector.
Future<List<String>> _allSuggestedIds(WidgetTester tester) async {
  await _waitForPurchases(tester);
  await _tapVisible(tester, _key('collection-buy-next-see-all'));
  final List<String> ids = <String>[
    for (final Element e
        in find
            .byWidgetPredicate(
              (Widget w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith(
                    'buy-all-ohuhu',
                  ),
            )
            .evaluate())
      (e.widget.key! as ValueKey<String>).value.substring('buy-all-'.length),
  ];
  expect(ids, hasLength(10));
  await tester.tap(find.byTooltip(l10n.commonClose));
  await tester.pumpAndSettle();
  return ids;
}
