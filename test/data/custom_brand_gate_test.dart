import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';

import 'fixtures.dart';

// While custom markers are switched off, no stored or received data reaches
// the hidden brand: `custom` reads as it did before it existed (an unknown
// brand id, so Ohuhu). Spec docs/ideas/custom-markers.md §12 (flag gating).

void main() {
  // These tests are about the build without custom markers: the switch is
  // forced off (the real one is on since 1.8.0).
  setUp(() => MarkerBrand.debugOfferCustom = false);
  tearDown(() => MarkerBrand.debugOfferCustom = null);

  test('the switch is off', () {
    expect(MarkerBrand.offersCustom, isFalse);
    expect(MarkerBrand.availableById, isNot(contains('custom')));
    expect(MarkerBrand.fromAvailableId('custom'), MarkerBrand.ohuhuOahu);
    expect(MarkerBrand.fromAvailableId('copic'), MarkerBrand.copic);
    // The general API still knows the brand.
    expect(MarkerBrand.fromId('custom'), MarkerBrand.custom);
  });

  test('scoped ids with a custom prefix read as Ohuhu, as before', () {
    expect(scopedColorId('custom:BV04'), 'ohuhu_oahu:BV04');
    expect(
      scopedCodesForBrand(<String>{'custom:BV04'}, MarkerBrand.ohuhuOahu.id),
      <String>{'BV04'},
    );
    expect(
      scopedCodesForBrand(<String>{'custom:BV04'}, MarkerBrand.custom.id),
      isEmpty,
    );
  });

  test('a test can offer custom markers through the general rules', () {
    MarkerBrand.debugOfferCustom = true;
    expect(scopedColorId('custom:bv04'), 'custom:BV04');
    expect(MarkerBrand.fromAvailableId('custom'), MarkerBrand.custom);
    expect(MarkerBrand.pickable, MarkerBrand.values);
    expect(
      scopedCodesForBrand(<String>{'custom:BV04'}, MarkerBrand.custom.id),
      <String>{'BV04'},
    );
  });

  test('settings JSON naming the custom brand open on Ohuhu', () {
    expect(
      AppSettingsState.fromJson(const <String, dynamic>{
        'brand': 'custom',
      }).brand,
      MarkerBrand.ohuhuOahu,
    );
  });

  test('a stored custom brand opens on Ohuhu', () async {
    final h = await harness(<String, Object>{
      StoredAppSettingsRepository.keyBrand: 'custom',
    });
    expect(h.appSettings.brand, MarkerBrand.ohuhuOahu);
  });

  test('a backup naming the custom brand restores Ohuhu, '
      'and leaves out its palettes', () async {
    final source = await harness();
    final Map<String, dynamic> document =
        jsonDecode(source.backup().exportJson()) as Map<String, dynamic>;
    (document['appSettings'] as Map<String, dynamic>)['brand'] = 'custom';
    document['savedPalettes'] = <String, Object>{
      'custom': <Object>[
        SavedPalette(
          id: 'p1',
          name: 'Mine',
          brandId: 'custom',
          baseCode: '3572',
          baseName: 'Pink',
          mode: PaletteMode.customPalette,
          paletteSize: 1,
          createdAtEpochMs: 0,
          colorCodes: const <String>['3572'],
        ).toJson(),
      ],
    };
    final target = await harness();
    await target.backup().importJson(jsonEncode(document));
    expect(target.appSettings.brand, MarkerBrand.ohuhuOahu);
    expect(target.savedPalettes.palettesOf(MarkerBrand.custom), isEmpty);
    expect(
      await target.store.getString(
        StoredSavedPaletteRepository.keyFor(MarkerBrand.custom),
      ),
      isNull,
    );
  });
}
