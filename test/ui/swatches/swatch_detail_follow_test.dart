import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/custom_marker_source.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/swatches/swatch_detail_sheet.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/custom_markers.dart';
import '../../support/l10n.dart';

// An open detail follows the catalogue: a marker that changed shows as it is
// now, one that is gone closes the detail.

Future<AppScope> _pump(
  WidgetTester tester, {
  CustomMarkerSource? custom,
  MarkerBrand brand = MarkerBrand.ohuhuOahu,
}) async {
  tester.view.physicalSize = const Size(390, 960);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    ),
    customMarkers: custom,
    settingsState: AppScope.previewSettings().copyWith(brand: brand),
    child: const SwatchesPage(),
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      home: Scaffold(body: scope),
    ),
  );
  await tester.pumpAndSettle();
  final Finder all = find.text(l10n.swatchesAllFilter);
  if (all.evaluate().isNotEmpty) {
    await tester.tap(all.first);
    await tester.pumpAndSettle();
  }
  return scope;
}

SwatchDetailSheet _sheet(WidgetTester tester) =>
    tester.widget<SwatchDetailSheet>(find.byType(SwatchDetailSheet));

void main() {
  tearDown(() => MarkerBrand.debugOfferCustom = null);

  testWidgets('an own colour set elsewhere shows in the open detail', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await _pump(tester);
    await tester.tap(find.text('B08').first);
    await tester.pumpAndSettle();
    expect(_sheet(tester).color.newCode, 'B08');
    expect(_sheet(tester).color.hex, isNot('123456'));

    await scope.ownColors.set('ohuhu_oahu:B08', '123456');
    await tester.pumpAndSettle();
    expect(_sheet(tester).color.hex, '123456');
  });

  testWidgets('a handover to the pane keeps the selected marker and its pool', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await _pump(tester);
    await tester.tap(find.text('B08').first);
    await tester.pumpAndSettle();
    final SwatchDetailSheet shown = _sheet(tester);
    tester.view.physicalSize = const Size(1200, 900);
    await tester.pumpAndSettle();
    expect(_sheet(tester).color.colorId, shown.color.colorId);
    expect(_sheet(tester).ownedMarkers, same(shown.ownedMarkers));

    await scope.ownColors.set(shown.color.colorId, '123456');
    await tester.pumpAndSettle();
    expect(_sheet(tester).color.hex, '123456');
    expect(_sheet(tester).ownedMarkers, isNot(same(shown.ownedMarkers)));

    tester.view.physicalSize = const Size(390, 960);
    await tester.pumpAndSettle();
    expect(_sheet(tester).color.hex, '123456');
  });

  testWidgets('a custom marker recoloured shows, deleted closes', (
    WidgetTester tester,
  ) async {
    MarkerBrand.debugOfferCustom = true;
    final InMemoryCustomMarkerSource source = InMemoryCustomMarkerSource(
      customCatalogOf(1, <String, String?>{'A1': 'e8a0a8', 'A2': '0a1b2c'}),
    );
    await _pump(tester, custom: source, brand: MarkerBrand.custom);
    await tester.tap(find.text('A1').first);
    await tester.pumpAndSettle();
    expect(_sheet(tester).color.hex, 'e8a0a8');

    source.publish(
      customCatalogOf(2, <String, String?>{'A1': 'ffcc00', 'A2': '0a1b2c'}),
    );
    await tester.pumpAndSettle();
    expect(_sheet(tester).color.hex, 'ffcc00');

    source.publish(customCatalogOf(3, <String, String?>{'A2': '0a1b2c'}));
    await tester.pumpAndSettle();
    expect(find.byType(SwatchDetailSheet), findsNothing);
  });

  testWidgets('an alternative is resolved again before it opens', (
    WidgetTester tester,
  ) async {
    MarkerBrand.debugOfferCustom = true;
    final InMemoryCustomMarkerSource source = InMemoryCustomMarkerSource(
      customCatalogOf(1, <String, String?>{'A1': 'e8a0a8', 'A2': 'e8a0a9'}),
    );
    await _pump(tester, custom: source, brand: MarkerBrand.custom);
    await tester.tap(find.text('A1').first);
    await tester.pumpAndSettle();
    final MarkerColor alternative = _sheet(tester).alternatives.single.color;
    final ValueChanged<MarkerColor> select = _sheet(tester)
        .onSelectAlternative!;

    source.publish(
      customCatalogOf(2, <String, String?>{'A1': 'e8a0a8', 'A2': 'e8a0aa'}),
    );
    await tester.pumpAndSettle();
    select(alternative);
    await tester.pumpAndSettle();
    expect(_sheet(tester).color.hex, 'e8a0aa');

    _sheet(tester)
        .onSelectAlternative!(_sheet(tester).alternatives.single.color);
    await tester.pumpAndSettle();
    source.publish(customCatalogOf(3, <String, String?>{'A1': 'e8a0a8'}));
    await tester.pumpAndSettle();
    select(alternative);
    await tester.pumpAndSettle();
    expect(find.byType(SwatchDetailSheet), findsNothing);
  });

  testWidgets('an owned custom pigment keeps editing and Palette actions', (
    WidgetTester tester,
  ) async {
    MarkerBrand.debugOfferCustom = true;
    final InMemoryCustomMarkerSource source = InMemoryCustomMarkerSource(
      customCatalogOf(1, <String, String?>{'0': 'ee1122'}),
    );
    final AppScope scope = await _pump(
      tester,
      custom: source,
      brand: MarkerBrand.custom,
    );
    await tester.tap(find.text('0').first);
    await tester.pumpAndSettle();
    expect(find.text(l10n.wishlistAdd), findsOneWidget);
    await scope.settings.addExtraMarkerIds(<String>{'custom:0'});
    await tester.pumpAndSettle();
    expect(find.text(l10n.swatchesAddToPalette), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.commonMoreActions));
    await tester.pumpAndSettle();
    expect(find.text(l10n.customEditMarker), findsOneWidget);
    expect(find.text(l10n.swatchesOwnMarker), findsNothing);
    expect(find.text(l10n.swatchesRemoveOwnedMarker), findsNothing);
  });
}
