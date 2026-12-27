import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/custom_marker_source.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/diary/artwork_entry_page.dart';
import 'package:ink_lab/ui/pages/diary/diary_pickers.dart';
import 'package:ink_lab/ui/pages/diary/diary_stats_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/l10n.dart';
import '../../support/truncation.dart';
import 'diary_test_support.dart';

// With fifteen brands the diary only shows the ones that have data: the
// brands the user owns markers of (numbers) and the brands that have a saved
// palette (palette picker). A brand with nothing adds no section, no row and
// no catalogue read.

/// The catalogue files read since the repository was created.
class _Loads {
  final List<String> paths = <String>[];

  MarkerRepository repository() => MarkerRepository(
    loadAsset: (String path) {
      paths.add(path);
      return File(path).readAsStringSync();
    },
  );
}

AppScope _statsScope(_Loads loads, {double textScale = 1.0}) =>
    AppScope.inMemory(
      markers: loads.repository(),
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        theme: AppTheme.light(),
        builder: (BuildContext context, Widget? child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const DiaryStatsPage(),
      ),
    );

void main() {
  testWidgets('the manual picker falls back to the active catalogue', (
    tester,
  ) async {
    final scope = await pumpDiaryPage(
      tester,
      const ArtworkEntryPage(),
      setup: (scope) async {
        await scope.settings.setCollection(AppSettings());
        await scope.settings.setScope(BrandScope.mixedBrands);
        scope.markers.customMarkers = InMemoryCustomMarkerSource(
          CustomCatalog(
            revision: 1,
            sets: [
              CustomMarkerSet(
                id: 's00000001',
                name: 'Test set',
                codes: const ['R1', 'R2'],
                createdAtEpochMs: 1,
              ),
            ],
            markers: {
              'R1': CustomMarker(
                uid: '0000000000001',
                code: 'R1',
                hex: 'e04040',
                source: CustomColorSource.typed,
                updatedAtEpochMs: 1,
              ),
              'R2': CustomMarker(
                uid: '0000000000002',
                code: 'R2',
                updatedAtEpochMs: 1,
              ),
            },
          ),
        );
      },
    );
    Future<DiaryMarkerPickerSheet> openPicker() async {
      await tester.ensureVisible(key('diary-markers-choose'));
      await tester.tap(key('diary-markers-choose'));
      await tester.pumpAndSettle();
      return tester.widget<DiaryMarkerPickerSheet>(
        find.byType(DiaryMarkerPickerSheet),
      );
    }

    final ohuhu = await openPicker();
    expect(ohuhu.showBrand, isFalse);
    expect(ohuhu.markers.map((marker) => marker.brandId).toSet(), {
      'ohuhu_oahu',
    });
    expect(ohuhu.markers.length, greaterThan(1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await scope.settings.setBrand(MarkerBrand.custom);
    await tester.pumpAndSettle();
    final custom = await openPicker();
    expect(custom.showBrand, isFalse);
    expect(custom.markers.map((marker) => marker.colorId), ['custom:R1']);
  });

  testWidgets(
    'mixed marker picker keeps physical tools and scoped selections',
    (tester) async {
      const ohuhu = 'ohuhu_oahu:120';
      const deco = 'decotime:120';
      const dried = 'ohuhu_oahu:B08';
      const blender = 'ohuhu_oahu:0';
      const deleted = 'custom:DELETED';
      final scope = await pumpDiaryPage(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => ArtworkEntryPage.open(
              context,
              title: 'Mixed artwork',
              initialMarkerIds: const [deleted],
            ),
            child: const Text('Open artwork'),
          ),
        ),
        setup: (scope) async {
          await scope.settings.setCollection(
            AppSettings(extraMarkerIds: const {ohuhu, deco, dried, blender}),
          );
          await scope.settings.setScope(BrandScope.mixedBrands);
          await scope.dried.add(dried);
        },
      );
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Open artwork'));
      await tap(key('diary-markers-choose'));
      final picker = tester.widget<DiaryMarkerPickerSheet>(
        find.byType(DiaryMarkerPickerSheet),
      );
      expect(picker.showBrand, isTrue);
      expect(picker.markers.map((marker) => marker.colorId), [
        blender,
        ohuhu,
        dried,
        deco,
      ]);
      for (final id in [ohuhu, deco, dried, blender]) {
        await tap(key('diary-marker-$id'));
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      for (final id in [ohuhu, deco, dried, blender, deleted]) {
        expect(key('diary-marker-chip-$id'), findsOneWidget);
      }
      expect(
        find.descendant(
          of: key('diary-marker-chip-$ohuhu'),
          matching: find.textContaining(MarkerBrand.ohuhuOahu.shortLabel),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: key('diary-marker-chip-$deco'),
          matching: find.textContaining(MarkerBrand.decoTime.shortLabel),
        ),
        findsOneWidget,
      );

      await tap(key('diary-marker-chip-$ohuhu'));
      expect(key('diary-marker-chip-$deco'), findsOneWidget);
      await scope.settings.setScope(BrandScope.singleBrand);
      await tester.pumpAndSettle();
      await tap(key('diary-markers-choose'));
      expect(
        tester
            .widget<DiaryMarkerPickerSheet>(find.byType(DiaryMarkerPickerSheet))
            .selected,
        containsAll([deco, deleted]),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(key('diary-marker-chip-$deco'));
      expect(key('diary-marker-chip-$dried'), findsOneWidget);
      await tap(key('diary-save'));
      expect(scope.artworkDiary.entries.single.markerIds, [
        deleted,
        dried,
        blender,
      ]);
    },
  );

  group('the diary numbers', () {
    for (final double width in <double>[360, 412]) {
      testWidgets(
        'count the markers of every brand that has some, at $width dp x1.3',
        (WidgetTester tester) async {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);
          final _Loads loads = _Loads();
          final AppScope scope = _statsScope(loads, textScale: 1.3);
          // No Ohuhu set; markers of three of the new brands.
          await scope.settings.setCollection(
            AppSettings(
              ownedSetIds: const <String>{},
              extraMarkerIds: const <String>{
                'copic:100',
                'copic:110',
                'kurecolor:100',
                'blick_brush:069',
              },
            ),
          );
          await scope.artworkDiary.save(
            entry(
              id: 'a',
              title: 'Forest',
              markerIds: const <String>['copic:100'],
            ),
          );
          await tester.pumpWidget(scope);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expectNoTruncation(tester, 'stats at $width dp');
          // 4 owned markers, 1 of them in an entry.
          await tester.ensureVisible(key('diary-stats-unused'));
          await tester.pumpAndSettle();
          expect(find.text(l10n.diaryStatsUnusedCount(3)), findsOneWidget);

          // Only the brands with markers were read.
          expect(loads.paths.toSet(), <String>{
            MarkerBrand.copic.assetPath,
            MarkerBrand.kurecolor.assetPath,
            MarkerBrand.blickBrush.assetPath,
          }, reason: 'a catalogue is read only for a brand the user owns');
        },
      );
    }

    testWidgets('read no catalogue when the collection is empty', (
      WidgetTester tester,
    ) async {
      final _Loads loads = _Loads();
      final AppScope scope = _statsScope(loads);
      await scope.settings.setCollection(AppSettings());
      await scope.artworkDiary.save(entry(id: 'a', title: 'Forest'));
      await tester.pumpWidget(scope);
      await tester.pumpAndSettle();
      expect(loads.paths, isEmpty);
      expect(tester.takeException(), isNull);
      expect(find.text(l10n.diaryStatsUnusedNoCollection), findsOneWidget);
    });

    testWidgets('still count the Ohuhu sets next to other brands', (
      WidgetTester tester,
    ) async {
      final _Loads loads = _Loads();
      final AppScope scope = _statsScope(loads);
      await scope.settings.setCollection(
        AppSettings(
          ownedSetIds: const <String>{'classic_160'},
          extraMarkerIds: const <String>{'promarker_brush:100'},
        ),
      );
      await scope.artworkDiary.save(entry(id: 'a', title: 'Forest'));
      await tester.pumpWidget(scope);
      await tester.pumpAndSettle();

      int owned = 0;
      for (final MarkerBrand brand in <MarkerBrand>[
        MarkerBrand.ohuhuOahu,
        MarkerBrand.promarkerBrush,
      ]) {
        owned += ownedColors(
          colors: await scope.markers.loadColors(brand),
          brand: brand,
          ownedSetIds: scope.settings.settings.effectiveSetIds(),
          ownedMarkerCodes: scope.settings.settings.ownedMarkerCodes,
        ).length;
      }
      expect(owned, greaterThan(160));
      await tester.ensureVisible(key('diary-stats-unused'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.diaryStatsUnusedCount(owned)), findsOneWidget);
    });
  });

  group('the palette picker of an entry', () {
    testWidgets('lists the palettes of the brands that have one, no more', (
      WidgetTester tester,
    ) async {
      await pumpDiaryPage(
        tester,
        const ArtworkEntryPage(),
        size: const Size(360, 900),
        setup: (AppScope scope) async {
          await scope.savedPalettes.save(
            savedPalette(
              id: 'pc',
              name: 'Copic dusk',
              brandId: 'copic',
              codes: const <String>['100', '110'],
            ),
          );
          await scope.savedPalettes.save(
            savedPalette(
              id: 'pp',
              name: 'Prisma sea',
              brandId: 'prismacolor',
              codes: const <String>['PC901', 'PC902', 'PC903'],
            ),
          );
        },
      );
      await tester.ensureVisible(key('diary-details'));
      await tester.pumpAndSettle();
      await tester.tap(key('diary-details'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('diary-palette'));
      await tester.pumpAndSettle();
      await tester.tap(key('diary-palette'));
      await tester.pumpAndSettle();

      expect(key('diary-palette-picker'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expectNoTruncation(tester, 'palette picker');
      // "No palette" and the two saved palettes: no row for the thirteen
      // brands without one, and no "empty" note.
      expect(key('diary-palette-none'), findsOneWidget);
      expect(key('diary-palette-pc'), findsOneWidget);
      expect(key('diary-palette-pp'), findsOneWidget);
      expect(find.text(l10n.diaryPaletteEmpty), findsNothing);
      expect(
        find.text('${MarkerBrand.copic.label} · ${l10n.commonColorCount(2)}'),
        findsOneWidget,
      );
      expect(
        find.text(
          '${MarkerBrand.prismacolor.label} · ${l10n.commonColorCount(3)}',
        ),
        findsOneWidget,
      );
      // Choosing one links it.
      await tester.tap(key('diary-palette-pp'));
      await tester.pumpAndSettle();
      expect(find.text('Prisma sea'), findsOneWidget);
    });

    testWidgets('says so when no brand has a saved palette', (
      WidgetTester tester,
    ) async {
      await pumpDiaryPage(
        tester,
        const ArtworkEntryPage(),
        size: const Size(360, 900),
      );
      await tester.ensureVisible(key('diary-details'));
      await tester.pumpAndSettle();
      await tester.tap(key('diary-details'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('diary-palette'));
      await tester.pumpAndSettle();
      await tester.tap(key('diary-palette'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.diaryPaletteEmpty), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
