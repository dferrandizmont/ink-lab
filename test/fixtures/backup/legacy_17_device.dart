// The device state behind `backup_1_7_5.json`: written with the 1.7.5 build
// (tag v1.7.5) by running this population there and saving
// `BackupService.exportJson()`. Kept to APIs that exist in 1.7.5 and now, so
// the frozen document can be compared with what this build writes.
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';

import '../../data/fixtures.dart';

Future<Harness> legacyDevice() async {
  final Harness h = await harness();
  await h.appSettings.setBrand(MarkerBrand.decoTime);
  await h.appSettings.setScope(BrandScope.mixedBrands);
  await h.appSettings.setOwnedSetIds({'classic_80', 'skin_36'});
  await h.appSettings.setExtraMarkerIds({'R1', 'decotime:02'});
  await h.appSettings.setFavorites({'decotime:01', 'ohuhu_oahu:R3'});
  await h.appSettings.setMatchSuggestUnowned(false);
  await h.appSettings.setOnboardingCompleted(true);
  await h.appSettings.setThemeMode(AppThemeMode.dark);
  await h.savedPalettes.save(palette(id: 'o1', name: 'Ohuhu one'));
  await h.savedPalettes.save(
    palette(
      id: 'd1',
      brandId: 'decotime',
      name: 'Deco one',
      baseCode: '01',
      colorCodes: const ['01', '02'],
    ),
  );
  await h.savedPalettes.save(
    palette(
      id: 'm1',
      name: 'Mixed',
      createdAtEpochMs: 2000,
      colorCodes: const ['ohuhu_oahu:R1', 'decotime:01'],
    ),
  );
  await h.history.record(pick(id: 'h1'));
  await h.history.record(
    pick(id: 'h2', matchedCode: 'G1', createdAtEpochMs: 2000),
  );
  await h.ownColors.set('R1', 'aabbcc');
  await h.wishlist.add('R5');
  await h.wishlist.add('decotime:07');
  await h.dried.add('R1');
  await h.markerExtras.setNote('ohuhu_oahu:R3', 'refill soon');
  await h.artworkDiary.save(
    ArtworkEntry(
      id: 'e1',
      title: 'Lighthouse',
      date: DateTime(2026, 11, 2),
      markerIds: const ['ohuhu_oahu:R1', 'decotime:01'],
      notes: 'first try',
      createdAtEpochMs: 1793190000000,
    ),
  );
  await h.blendRecipes.save(
    BlendRecipe(
      id: 'r1',
      title: 'Sunset',
      markerIds: const ['ohuhu_oahu:R1', 'ohuhu_oahu:R3'],
      createdAtEpochMs: 1793190000000,
    ),
  );
  return h;
}
