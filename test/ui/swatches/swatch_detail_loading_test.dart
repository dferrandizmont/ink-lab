import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/colourless_blender.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/swatches/brand_equivalents_index.dart';
import 'package:ink_lab/ui/pages/swatches/swatch_detail_analysis.dart';
import 'package:ink_lab/ui/pages/swatches/swatch_detail_sheet.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_sheet.dart';

import '../../support/l10n.dart';

final Finder _detail = find.byType(SwatchDetailSheet);
final Finder _equivalents = find.byKey(
  const ValueKey<String>('swatch-equivalents-disclosure'),
);

Future<AppScope> _pump(
  WidgetTester tester, {
  required List<String> reads,
  MarkerBrand brand = MarkerBrand.ohuhuOahu,
  AppSettings? settings,
  Future<String>? cardLocations,
  String Function(String)? asset,
}) async {
  tester.view.physicalSize = const Size(390, 960);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: MarkerRepository(
      loadAsset: (path) {
        reads.add(path);
        if (path == MarkerRepository.cardLocationsAssetPath &&
            cardLocations != null) {
          return cardLocations;
        }
        return asset?.call(path) ?? File(path).readAsStringSync();
      },
    ),
    settingsState: AppScope.previewSettings().copyWith(
      brand: brand,
      settings: settings ?? AppSettings(),
    ),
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
  return scope;
}

Future<void> _open(WidgetTester tester, String code) async {
  await tester.tap(find.text(code).first);
  await tester.pumpAndSettle();
}

Future<void> _expandEquivalents(WidgetTester tester) async {
  final scroll = find
      .descendant(of: find.byType(InkSheet), matching: find.byType(Scrollable))
      .first;
  await tester.drag(scroll, const Offset(0, -600));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(_equivalents, 200, scrollable: scroll);
  await tester.pumpAndSettle();
  await tester.tap(_equivalents);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a Copic detail reads neither card locations nor other brands', (
    tester,
  ) async {
    final reads = <String>[];
    await _pump(tester, reads: reads, brand: MarkerBrand.copic);
    await _open(tester, 'B02');
    expect(_detail, findsOneWidget);
    expect(reads, [MarkerBrand.copic.assetPath]);
  });

  testWidgets('Ohuhu opens while the card catalogue is pending', (
    tester,
  ) async {
    final reads = <String>[];
    final cards = Completer<String>();
    await _pump(
      tester,
      reads: reads,
      settings: AppSettings(ownedSetIds: {'classic_160'}),
      cardLocations: cards.future,
    );
    await _open(tester, 'B08');
    expect(_detail, findsOneWidget);
    expect(tester.widget<SwatchDetailSheet>(_detail).cardLocation, isNull);
    expect(reads, [
      MarkerBrand.ohuhuOahu.assetPath,
      MarkerRepository.cardLocationsAssetPath,
    ]);
    cards.complete(
      File(MarkerRepository.cardLocationsAssetPath).readAsStringSync(),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<SwatchDetailSheet>(_detail).cardLocation, isNotNull);
  });

  testWidgets('following into Ohuhu shows the location of the current marker', (
    tester,
  ) async {
    final reads = <String>[];
    final cards = Completer<String>();
    final scope = await _pump(
      tester,
      reads: reads,
      brand: MarkerBrand.copic,
      settings: AppSettings(ownedSetIds: {'classic_160'}),
      cardLocations: cards.future,
    );
    await _open(tester, 'B02');
    final copic = tester.widget<SwatchDetailSheet>(_detail).color;
    final oahu = await scope.markers.loadColors(MarkerBrand.ohuhuOahu);
    final ohuhu = oahu.firstWhere((color) => color.newCode == 'B08');
    tester.widget<SwatchDetailSheet>(_detail).onSelectNeighbour!(ohuhu);
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwatchDetailSheet>(_detail).color.colorId,
      ohuhu.colorId,
    );
    expect(tester.widget<SwatchDetailSheet>(_detail).cardLocation, isNull);
    expect(reads, contains(MarkerRepository.cardLocationsAssetPath));

    tester.widget<SwatchDetailSheet>(_detail).onSelectNeighbour!(copic);
    await tester.pumpAndSettle();
    cards.complete(
      File(MarkerRepository.cardLocationsAssetPath).readAsStringSync(),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwatchDetailSheet>(_detail).color.colorId,
      copic.colorId,
    );
    expect(tester.widget<SwatchDetailSheet>(_detail).cardLocation, isNull);
    tester.widget<SwatchDetailSheet>(_detail).onSelectNeighbour!(ohuhu);
    await tester.pumpAndSettle();
    expect(tester.widget<SwatchDetailSheet>(_detail).cardLocation, isNotNull);
  });

  testWidgets('only owned brands load before expanding equivalents', (
    tester,
  ) async {
    final reads = <String>[];
    await _pump(
      tester,
      reads: reads,
      settings: AppSettings(extraMarkerIds: {'copic:B02'}),
    );
    await _open(tester, 'B08');
    expect(
      reads,
      unorderedEquals([
        MarkerBrand.ohuhuOahu.assetPath,
        MarkerBrand.copic.assetPath,
        MarkerRepository.cardLocationsAssetPath,
      ]),
    );
    await _expandEquivalents(tester);
    expect(
      reads,
      unorderedEquals([
        for (final brand in MarkerBrand.bundled) brand.assetPath,
        MarkerRepository.cardLocationsAssetPath,
      ]),
    );
  });

  testWidgets('a failed equivalents catalogue is retried on expansion', (
    tester,
  ) async {
    final reads = <String>[];
    final failingPath = MarkerBrand.copic.assetPath;
    await _pump(
      tester,
      reads: reads,
      asset: (path) {
        if (path == failingPath && reads.where((p) => p == path).length == 1) {
          throw StateError('unreadable catalogue');
        }
        return File(path).readAsStringSync();
      },
    );
    await _open(tester, 'B08');
    expect(reads, isNot(contains(failingPath)));
    await _expandEquivalents(tester);
    expect(find.text(l10n.swatchesOtherBrandsFailed), findsOneWidget);
    await tester.ensureVisible(_equivalents);
    await tester.tap(_equivalents);
    await tester.pumpAndSettle();
    await tester.tap(_equivalents);
    await tester.pumpAndSettle();
    expect(find.text(l10n.swatchesOtherBrandsFailed), findsNothing);
    expect(reads.where((path) => path == failingPath), hasLength(2));
  });

  testWidgets('a mixed collection keeps enum and natural code order', (
    tester,
  ) async {
    final reads = <String>[];
    final scope = await _pump(
      tester,
      reads: reads,
      brand: MarkerBrand.copic,
      settings: AppSettings(
        ownedSetIds: {'classic_160'},
        extraMarkerIds: {'copic:B14', 'copic:B02', 'copic:B12'},
      ),
    );
    await scope.dried.add('copic:B12');
    await scope.ownColors.set('copic:B14', '123456');
    await tester.pumpAndSettle();
    await _open(tester, 'B02');
    final owned = await tester.widget<SwatchDetailSheet>(_detail).ownedMarkers!;
    expect(owned.map((color) => color.colorId), [
      for (final color in ownedColors(
        colors: await scope.markers.loadColors(MarkerBrand.ohuhuOahu),
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: {'classic_160'},
      ))
        if (color.newCode != '0') color.colorId,
      'copic:B02',
      'copic:B14',
    ]);
    expect(owned.last.hex, '123456');
    expect(reads, [
      MarkerBrand.copic.assetPath,
      MarkerBrand.ohuhuOahu.assetPath,
    ]);
  });

  testWidgets('reopening reuses the owned results and closest alternatives', (
    tester,
  ) async {
    final scope = await _pump(tester, reads: <String>[]);
    await _open(tester, 'B08');
    final first = tester.widget<SwatchDetailSheet>(_detail);
    await scope.settings.toggleFavorite(first.color.colorId);
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwatchDetailSheet>(_detail).alternatives,
      same(first.alternatives),
    );
    Navigator.of(tester.element(_detail)).pop();
    await tester.pumpAndSettle();
    await _open(tester, 'B08');
    final reopened = tester.widget<SwatchDetailSheet>(_detail);
    expect(reopened.ownedMarkers, same(first.ownedMarkers));
    expect(reopened.alternatives, same(first.alternatives));
  });

  testWidgets('desktop benchmark', (tester) async {
    final reads = <String>[];
    var conversions = 0;
    var indexBuilds = 0;
    SwatchDetailAnalysis.debugOnPrepareNode = () => conversions++;
    BrandEquivalentsIndex.debugOnLoad = () => indexBuilds++;
    addTearDown(() {
      SwatchDetailAnalysis.debugOnPrepareNode = null;
      BrandEquivalentsIndex.debugOnLoad = null;
    });
    final repo = MarkerRepository(
      loadAsset: (path) => File(path).readAsStringSync(),
    );
    final ohuhu = await repo.loadColors(MarkerBrand.ohuhuOahu);
    final copic = await repo.loadColors(MarkerBrand.copic);
    final scope = await _pump(
      tester,
      reads: reads,
      settings: AppSettings(
        extraMarkerIds: {
          for (final color in [...ohuhu, ...copic]) color.colorId,
        },
      ),
    );
    final watch = Stopwatch()..start();
    await _open(tester, 'B08');
    final owned = tester.widget<SwatchDetailSheet>(_detail).ownedMarkers!;
    expect(await owned, hasLength(859));
    final selected = [
      ...ohuhu.where((color) => !isColourlessBlender(color)).take(10),
      ...copic.where((color) => !isColourlessBlender(color)).take(10),
    ];
    for (final marker in selected) {
      tester.widget<SwatchDetailSheet>(_detail).onSelectNeighbour!(marker);
      await tester.pumpAndSettle();
      await scope.settings.toggleFavorite(marker.colorId);
      await tester.pumpAndSettle();
      expect(
        tester.widget<SwatchDetailSheet>(_detail).ownedMarkers,
        same(owned),
      );
    }
    final assetsBeforeExpansion = reads.length;
    expect(indexBuilds, 0);
    await _expandEquivalents(tester);
    watch.stop();
    debugPrint(
      'P08: ${watch.elapsedMilliseconds} ms, '
      '$assetsBeforeExpansion asset reads before expansion, '
      '${reads.length} total, $conversions OKLab conversions, '
      '$indexBuilds equivalents index build',
    );
    expect(assetsBeforeExpansion, 3);
    expect(conversions, 859);
    expect(indexBuilds, 1);
    expect(reads, hasLength(MarkerBrand.bundled.length + 1));

    Navigator.of(tester.element(_detail)).pop();
    await tester.pumpAndSettle();
    await _open(tester, 'B08');
    await _expandEquivalents(tester);
    expect(indexBuilds, 1);
    expect(conversions, 859);
  }, skip: !const bool.fromEnvironment('P08_BENCHMARK'));
}
