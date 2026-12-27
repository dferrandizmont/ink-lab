import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/scene_catalog.dart';
import 'package:ink_lab/ui/pages/collection/purchase_card.dart';

import '../../support/l10n.dart';
import '../tools/tools_test_support.dart';

void main() {
  const String blender = 'ohuhu_oahu:0';
  const String pigment = 'ohuhu_oahu:R1';
  final List<MarkerColor> range = [
    MarkerColor(
      newCode: '0',
      newName: 'Colourless blender',
      oldCode: '0',
      oldName: 'Colourless blender',
      hex: 'ffffff',
      sets: const [],
    ),
    MarkerColor(
      newCode: 'R1',
      newName: 'Red',
      oldCode: 'R1',
      oldName: 'Red',
      hex: 'cc2222',
      sets: const [],
    ),
  ];

  testWidgets('a blender alone does not start purchase recommendations', (
    tester,
  ) async {
    await pumpTools(
      tester,
      PurchaseCard(
        brand: MarkerBrand.ohuhuOahu,
        catalog: range,
        settings: AppSettings(extraMarkerIds: const {blender}),
        nameDisplayMode: NameDisplayMode.newOnly,
      ),
    );
    expect(key('buy-next-empty'), findsOneWidget);
    expect(key('buy-next-$pigment'), findsNothing);
  });

  testWidgets('an owned dried pigment can still be suggested as a refill', (
    tester,
  ) async {
    await pumpTools(
      tester,
      PurchaseCard(
        brand: MarkerBrand.ohuhuOahu,
        catalog: range,
        settings: AppSettings(extraMarkerIds: const {blender, pigment}),
        nameDisplayMode: NameDisplayMode.newOnly,
      ),
      setup: (AppScope scope) => scope.dried.add(pigment),
    );
    // The ranking runs in a background isolate.
    final Finder pending = key('buy-next-pending');
    for (var i = 0; i < 100 && pending.evaluate().isNotEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    }
    expect(pending, findsNothing);
    expect(key('buy-next-$pigment'), findsOneWidget);
    expect(find.text(l10n.buyNextRefill), findsOneWidget);
    expect(key('buy-next-$blender'), findsNothing);
  });

  testWidgets('a new ranking keeps the previous suggestions on screen, but '
      'not those of another brand', (tester) async {
    PurchaseCard card(MarkerBrand brand) => PurchaseCard(
      brand: brand,
      catalog: range,
      settings: AppSettings(extraMarkerIds: const {blender, pigment}),
      nameDisplayMode: NameDisplayMode.newOnly,
    );
    final AppScope scope = await pumpTools(
      tester,
      card(MarkerBrand.ohuhuOahu),
      setup: (AppScope scope) => scope.dried.add(pigment),
    );
    final Finder pending = key('buy-next-pending');
    for (var i = 0; i < 100 && pending.evaluate().isNotEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    }
    expect(key('buy-next-$pigment'), findsOneWidget);

    // The ranking runs in an isolate, so it is not back after one frame.
    await scope.dried.remove(pigment);
    await tester.pump();
    expect(pending, findsNothing);
    expect(key('buy-next-$pigment'), findsOneWidget);

    await pumpTools(tester, card(MarkerBrand.copic));
    expect(key('buy-next-$pigment'), findsNothing);
  });

  testWidgets('a load that fails says so and can be tried again', (
    tester,
  ) async {
    var broken = true;
    await pumpTools(
      tester,
      PurchaseCard(
        brand: MarkerBrand.ohuhuOahu,
        catalog: range,
        settings: AppSettings(extraMarkerIds: const {blender}),
        nameDisplayMode: NameDisplayMode.newOnly,
      ),
      markers: MarkerRepository(
        loadAsset: (path) {
          if (broken && path == SceneCatalog.assetPath) {
            throw const FileSystemException('broken');
          }
          return File(path).readAsStringSync();
        },
      ),
    );
    expect(key('buy-next-failed'), findsOneWidget);
    expect(key('buy-next-complete'), findsNothing);

    broken = false;
    await tester.tap(key('buy-next-retry'));
    await tester.pumpAndSettle();
    expect(key('buy-next-failed'), findsNothing);
    expect(key('buy-next-empty'), findsOneWidget);
  });

  testWidgets('the first suggestions do not push what is below', (
    tester,
  ) async {
    final List<MarkerColor> all = parseColors(
      File(MarkerBrand.ohuhuOahu.assetPath).readAsStringSync(),
      brand: MarkerBrand.ohuhuOahu,
    );
    await pumpTools(
      tester,
      SingleChildScrollView(
        child: Column(
          children: <Widget>[
            PurchaseCard(
              brand: MarkerBrand.ohuhuOahu,
              catalog: all,
              settings: AppSettings(ownedSetIds: const {'classic_40'}),
              nameDisplayMode: NameDisplayMode.newOnly,
            ),
            const SizedBox(key: ValueKey<String>('below'), height: 10),
          ],
        ),
      ),
      env: const ToolsEnv(Locale('en'), 800, 1.0),
    );
    final Finder pending = key('buy-next-pending');
    expect(pending, findsOneWidget);
    final double before = tester.getTopLeft(key('below')).dy;
    for (var i = 0; i < 500 && pending.evaluate().isNotEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    }
    expect(pending, findsNothing);
    expect(key('collection-buy-next-see-all'), findsOneWidget);
    expect(tester.getTopLeft(key('below')).dy, before);
  });
}
