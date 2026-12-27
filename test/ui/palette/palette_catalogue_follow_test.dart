import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/custom_marker_source.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/palette/palette_suggestion_row.dart';

import '../../support/custom_markers.dart';
import '../../support/l10n.dart';
import 'palette_test_support.dart';

// A palette that stays on screen (manual, locked) follows the catalogue: a
// marker that changed shows as it is now, one that is gone leaves it.

PaletteSuggestionRow? _row(WidgetTester tester, String code) {
  for (final PaletteSuggestionRow row
      in tester.widgetList<PaletteSuggestionRow>(
        find.byType(PaletteSuggestionRow),
      )) {
    if (row.suggestion.color.newCode == code) return row;
  }
  return null;
}

Future<void> _load(WidgetTester tester, SavedPalette palette) async {
  await openSavedPalettesSheet(tester);
  await tester.tap(
    find.byKey(ValueKey<String>('palette-load-strip-${palette.id}')),
  );
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => MarkerBrand.debugOfferCustom = null);

  testWidgets('a manual palette shows an own colour set elsewhere', (
    WidgetTester tester,
  ) async {
    final SavedPalette palette = SavedPalette(
      id: 'manual',
      name: 'Mine',
      baseCode: 'B08',
      baseName: 'Blue',
      mode: PaletteMode.customPalette,
      paletteSize: 3,
      createdAtEpochMs: 0,
      colorCodes: const <String>['B08', 'B09', 'BV19'],
    );
    final scope = await pumpPalette(
      tester,
      setup: (scope) => scope.savedPalettes.save(palette),
    );
    await _load(tester, palette);
    expect(_row(tester, 'B09'), isNotNull);
    expect(_row(tester, 'B09')!.suggestion.color.hex, isNot('123456'));

    await scope.ownColors.set('ohuhu_oahu:B09', '123456');
    await tester.pumpAndSettle();
    expect(_row(tester, 'B09')!.suggestion.color.hex, '123456');
    expect(
      tester
          .widgetList<PaletteSuggestionRow>(find.byType(PaletteSuggestionRow))
          .map((PaletteSuggestionRow r) => r.suggestion.color.newCode),
      <String>['B09', 'BV19'],
    );
  });

  testWidgets('a locked colour shows an own colour set elsewhere', (
    WidgetTester tester,
  ) async {
    final scope = await pumpPalette(tester);
    await chooseBase(tester, 'B08');
    final String locked = rowCodes(tester).last;
    await toggleRowLock(tester, locked);
    final String id = _row(tester, locked)!.suggestion.color.colorId;

    await scope.ownColors.set(id, '123456');
    await tester.pumpAndSettle();
    expect(_row(tester, locked)!.suggestion.color.hex, '123456');
  });

  testWidgets('a custom marker deleted leaves a manual palette', (
    WidgetTester tester,
  ) async {
    MarkerBrand.debugOfferCustom = true;
    final InMemoryCustomMarkerSource source = InMemoryCustomMarkerSource(
      customCatalogOf(1, <String, String?>{
        'A1': 'e8a0a8',
        'A2': '0a1b2c',
        'A3': '33aa55',
      }),
    );
    final SavedPalette palette = SavedPalette(
      id: 'custom',
      brandId: 'custom',
      name: 'Mine',
      baseCode: 'A1',
      baseName: 'Name A1',
      mode: PaletteMode.customPalette,
      paletteSize: 3,
      createdAtEpochMs: 0,
      colorCodes: const <String>['A1', 'A2', 'A3'],
    );
    await pumpPalette(
      tester,
      brand: MarkerBrand.custom,
      ownedMarkerCodes: <String>{'custom:A1', 'custom:A2', 'custom:A3'},
      setup: (scope) async {
        scope.markers.customMarkers = source;
        await scope.savedPalettes.save(palette);
      },
    );
    await _load(tester, palette);
    // The base, A1, heads the palette; its rows are the others.
    expect(rowCodes(tester), <String>['A2', 'A3']);

    // A2 recoloured, A3 deleted.
    source.publish(
      customCatalogOf(2, <String, String?>{'A1': 'e8a0a8', 'A2': 'ffcc00'}),
    );
    await tester.pumpAndSettle();
    expect(rowCodes(tester), <String>['A2']);
    expect(_row(tester, 'A2')!.suggestion.color.hex, 'ffcc00');

    source.publish(customCatalogOf(3, {'A1': 'e8a0a8'}));
    await tester.pumpAndSettle();
    expect(rowCodes(tester), ['A1']);

    source.publish(customCatalogOf(4, {}));
    await tester.pumpAndSettle();
    expect(find.text(l10n.modeRecommended), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('palette-generate')),
      findsOneWidget,
    );
  });
}
