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
}
