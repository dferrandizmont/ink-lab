import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/custom/custom_paste_page.dart';
import 'package:ink_lab/ui/pages/custom/custom_set_page.dart';
import 'package:ink_lab/ui/pages/custom/custom_sets_sheet.dart';
import 'package:ink_lab/ui/pages/custom/custom_widgets.dart';

import '../../support/l10n.dart';
import 'custom_ui_support.dart';

// The sets sheet, a set's page, "Paste a list" and its preview, with custom
// markers offered through `debugOfferCustom` (spec §4.2–§4.4, §4.12).

CustomCatalog _twoSets() => seedCatalog(
  <CustomMarkerSet>[
    seedSet('sbox00001', 'Ohuhu Amazon 80', <String>['3572', '193', '0']),
    seedSet('sstudio01', 'Studio 48', <String>['193', 'S1']),
  ],
  <CustomMarker>[
    seedMarker('3572', hex: 'e8a0a8', name: 'Incarnadine Pink'),
    seedMarker('193', hex: 'cc2222', name: 'Red'),
    seedMarker('0', hex: 'ffffff', name: 'Colorless Blender', blender: true),
    seedMarker('S1', name: 'Slate'),
  ],
);

Future<CustomHarness> _openSets(
  WidgetTester tester, {
  CustomCatalog? catalog,
}) async {
  final CustomHarness h = await CustomHarness.pump(
    tester,
    Launcher(onOpen: (BuildContext c) => showCustomSetsSheet(c)),
    catalog: catalog,
  );
  await tester.tap(find.byKey(const ValueKey<String>('launch')));
  await tester.pumpAndSettle();
  return h;
}

void main() {
  tearDown(tearDownCustom);

  group('the sets sheet', () {
    testWidgets('empty: says so and offers New set and Import a set', (
      tester,
    ) async {
      await _openSets(tester);
      expect(find.text(l10n.customSetsEmptyTitle), findsOneWidget);
      expect(find.text(l10n.customSetsEmptyBody), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('custom-set-new')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('custom-set-import')),
        findsOneWidget,
      );
    });

    testWidgets('with sets: one row each, with its counts', (tester) async {
      await _openSets(tester, catalog: _twoSets());
      expect(find.text('Ohuhu Amazon 80'), findsOneWidget);
      expect(find.text('Studio 48'), findsOneWidget);
      expect(find.text(l10n.customSetMeta(3, 2)), findsOneWidget);
      expect(find.text(l10n.customSetMeta(2, 1)), findsOneWidget);
      // Both footer buttons are there with sets, too.
      expect(
        find.byKey(const ValueKey<String>('custom-set-new')),
        findsOneWidget,
      );
    });

    testWidgets('the preview shows a pigment coded 0 and skips the blender', (
      tester,
    ) async {
      await _openSets(
        tester,
        catalog: seedCatalog(
          <CustomMarkerSet>[
            seedSet('smixed001', 'Mixed', <String>['OH0', 'S1', '0']),
            seedSet('stools001', 'Tools', <String>['OH0']),
          ],
          <CustomMarker>[
            seedMarker('OH0', hex: 'ffffff', blender: true),
            seedMarker('S1'),
            seedMarker('0', hex: 'cc2222'),
          ],
        ),
      );
      final Finder strips = find.byType(CustomSetStrip);
      expect(strips, findsNWidgets(2));
      final Finder segments = find.descendant(
        of: strips.first,
        matching: find.byType(ColoredBox),
      );
      expect(segments, findsOneWidget);
      expect(
        tester.widget<ColoredBox>(segments).color,
        const Color(0xffcc2222),
      );
      final Finder emptyStrip = find.descendant(
        of: strips.last,
        matching: find.byType(CustomSwatch),
      );
      expect(tester.widget<CustomSwatch>(emptyStrip).hex, isNull);
    });

    testWidgets('retry after a brand write fails opens the original set', (
      tester,
    ) async {
      final store = _BrandWriteStore();
      final settings = StoredAppSettingsRepository(store);
      final h = await CustomHarness.pump(
        tester,
        Builder(
          builder: (context) {
            final scope = AppScope.of(context);
            return AppScope(
              settings: settings,
              savedPalettes: scope.savedPalettes,
              matchHistory: scope.matchHistory,
              ownColors: scope.ownColors,
              wishlist: scope.wishlist,
              dried: scope.dried,
              markerExtras: scope.markerExtras,
              artworkDiary: scope.artworkDiary,
              blendRecipes: scope.blendRecipes,
              aiSettings: scope.aiSettings,
              ideaFavorites: scope.ideaFavorites,
              secrets: scope.secrets,
              markers: scope.markers,
              aiService: scope.aiService,
              customMarkerRepository: scope.customMarkerRepository,
              customMarkerService: scope.customMarkerService,
              child: const Launcher(onOpen: openNewCustomSet),
            );
          },
        ),
      );
      await tester.tap(find.byKey(const ValueKey<String>('launch')));
      await tester.pumpAndSettle();
      final name = find.byKey(const ValueKey<String>('custom-set-name'));
      final save = find.byKey(const ValueKey<String>('custom-set-name-save'));
      await tester.enterText(name, 'Caliart 36');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text(l10n.customOperationFailed), findsOneWidget);
      final id = h.catalog.sets.single.id;

      store.fail = false;
      await tester.enterText(name, 'Caliart 48');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.byType(CustomSetPage), findsOneWidget);
      expect(h.catalog.sets.single.id, id);
      expect(h.catalog.sets.single.name, 'Caliart 48');
      expect(settings.state.brand, MarkerBrand.custom);
    });

    testWidgets('New set creates it, picks the brand and opens its page', (
      tester,
    ) async {
      final CustomHarness h = await _openSets(tester, catalog: _twoSets());
      await tester.tap(find.byKey(const ValueKey<String>('custom-set-new')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('custom-set-name')),
        'Caliart 36',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('custom-set-name-save')),
      );
      await tester.pumpAndSettle();
      expect(
        h.catalog.sets.map((CustomMarkerSet s) => s.name),
        contains('Caliart 36'),
      );
      expect(h.scope.settings.brand, MarkerBrand.custom);
      expect(find.byType(CustomSetPage), findsOneWidget);
      expect(find.text(l10n.customSetEmptyTitle), findsOneWidget);
    });

    testWidgets('the name sheet rises above the keyboard', (tester) async {
      await _openSets(tester, catalog: _twoSets());
      tester.view.viewInsets = const FakeViewPadding(bottom: 500);
      addTearDown(tester.view.resetViewInsets);
      await tester.tap(find.byKey(const ValueKey<String>('custom-set-new')));
      await tester.pumpAndSettle();
      final Finder create = find.byKey(
        const ValueKey<String>('custom-set-name-save'),
      );
      expect(tester.getBottomLeft(create).dy, lessThanOrEqualTo(844 - 500));
    });

    testWidgets('a name already used is allowed, with a note', (tester) async {
      final CustomHarness h = await _openSets(tester, catalog: _twoSets());
      await tester.tap(find.byKey(const ValueKey<String>('custom-set-new')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('custom-set-name')),
        'Studio 48',
      );
      await tester.pump();
      expect(find.text(l10n.customSetNameTaken), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('custom-set-name-save')),
      );
      await tester.pumpAndSettle();
      expect(
        h.catalog.sets.where((CustomMarkerSet s) => s.name == 'Studio 48'),
        hasLength(2),
      );
    });

    testWidgets('the Create button waits for a name', (tester) async {
      await _openSets(tester);
      await tester.tap(find.byKey(const ValueKey<String>('custom-set-new')));
      await tester.pumpAndSettle();
      expect(pressable(tester, 'custom-set-name-save'), isFalse);
      await tester.enterText(
        find.byKey(const ValueKey<String>('custom-set-name')),
        'X',
      );
      await tester.pump();
      expect(pressable(tester, 'custom-set-name-save'), isTrue);
    });
  });

  testWidgets('storage that could not be read says so once', (tester) async {
    final InMemoryKeyValueStore store = InMemoryKeyValueStore();
    await store.setString(StoredCustomMarkerRepository.key, '{not json');
    final CustomHarness h = await CustomHarness.pump(
      tester,
      Launcher(onOpen: (BuildContext c) => showCustomSetsSheet(c)),
      store: store,
    );
    expect(h.repository.damagedNotice, isTrue);
    await tester.tap(find.byKey(const ValueKey<String>('launch')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.customSetsDamaged), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(h.repository.damagedNotice, isFalse);
    await tester.tap(find.byKey(const ValueKey<String>('launch')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.customSetsDamaged), findsNothing);
  });

  group('a set page', () {
    Future<CustomHarness> openPage(
      WidgetTester tester,
      CustomCatalog catalog,
      String id,
    ) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        Launcher(onOpen: (BuildContext c) => CustomSetPage.open(c, id)),
        catalog: catalog,
      );
      await tester.tap(find.byKey(const ValueKey<String>('launch')));
      await tester.pumpAndSettle();
      return h;
    }

    for (final (label, codes, pigments, pending) in [
      ('empty', <String>[], 0, 0),
      ('pigment only', ['0'], 1, 0),
      ('blender only', ['OH0'], 0, 0),
      ('awaiting colour only', ['S1'], 0, 1),
      ('mixed', ['OH0', '0', 'S1'], 1, 1),
    ]) {
      testWidgets('$label set counts markers and colours independently', (
        tester,
      ) async {
        await openPage(
          tester,
          seedCatalog(
            [seedSet('sbox00001', 'Maker', codes)],
            [
              if (codes.contains('OH0'))
                seedMarker('OH0', hex: 'ffffff', blender: true),
              if (codes.contains('0')) seedMarker('0', hex: 'cc2222'),
              if (codes.contains('S1')) seedMarker('S1'),
            ],
          ),
          'sbox00001',
        );
        expect(
          find.text(l10n.customSetMeta(codes.length, pigments)),
          findsOneWidget,
        );
        if (codes.isEmpty) {
          expect(find.text(l10n.customSetEmptyTitle), findsOneWidget);
          expect(find.byKey(const Key('custom-set-filter')), findsNothing);
          return;
        }
        expect(
          find.text(l10n.customSetFilterAll(codes.length)),
          findsOneWidget,
        );
        if (codes.contains('OH0')) {
          expect(find.text(l10n.customBlenderLabel), findsOneWidget);
          expect(find.text('#FFFFFF'), findsNothing);
        }
        await tester.tap(find.text(l10n.customSetFilterNoColour(pending)));
        await tester.pumpAndSettle();
        expect(find.text('OH0'), findsNothing);
        expect(find.text('0'), findsNothing);
        expect(find.text('S1'), findsNWidgets(pending));
        expect(
          find.text(l10n.customSetAllColoured),
          findsNWidgets(1 - pending),
        );
      });
    }

    testWidgets('lists its markers; the filter keeps the ones without colour', (
      tester,
    ) async {
      await openPage(tester, _twoSets(), 'sstudio01');
      expect(find.text('193'), findsOneWidget);
      expect(find.text('S1'), findsOneWidget);
      expect(find.text(l10n.customNoColour), findsOneWidget);
      await tester.tap(find.text(l10n.customSetFilterNoColour(1)));
      await tester.pumpAndSettle();
      expect(find.text('193'), findsNothing);
      expect(find.text('S1'), findsOneWidget);
    });

    testWidgets('the same two buttons before and after markers exist', (
      tester,
    ) async {
      final CustomHarness h = await openPage(
        tester,
        seedCatalog(<CustomMarkerSet>[
          seedSet('sempty001', 'Empty', <String>[]),
        ], <CustomMarker>[]),
        'sempty001',
      );
      final Finder get = find.byKey(
        const ValueKey<String>('custom-get-colours'),
      );
      final Finder add = find.byKey(
        const ValueKey<String>('custom-add-markers'),
      );
      final Size getEmpty = tester.getSize(get);
      final Size addEmpty = tester.getSize(add);
      expect(find.text(l10n.customSetEmptyTitle), findsOneWidget);
      await h.scope.customService.addMarker(
        'sempty001',
        code: 'A1',
        name: 'One',
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.customSetEmptyTitle), findsNothing);
      expect(tester.getSize(get), getEmpty);
      expect(tester.getSize(add), addEmpty);
    });

    testWidgets('the filter does not move when its counts grow', (
      tester,
    ) async {
      final CustomHarness h = await openPage(
        tester,
        seedCatalog(
          <CustomMarkerSet>[
            seedSet('snine0001', 'Nine', <String>[
              for (int i = 1; i <= 9; i++) 'C$i',
            ]),
          ],
          <CustomMarker>[
            for (int i = 1; i <= 9; i++) seedMarker('C$i', hex: 'aabbcc'),
          ],
        ),
        'snine0001',
      );
      final Finder second = find.byKey(
        const ValueKey<String>('custom-set-filter'),
      );
      final Offset none = tester.getCenter(
        find.text(l10n.customSetFilterNoColour(0)),
      );
      final Size size = tester.getSize(second);
      await h.scope.customService.addMarker('snine0001', code: 'C10');
      await tester.pumpAndSettle();
      // "All (10)" and "No colour (1)": one more digit, nothing moves.
      expect(find.text(l10n.customSetFilterAll(10)), findsOneWidget);
      expect(tester.getSize(second), size);
      expect(
        tester.getCenter(find.text(l10n.customSetFilterNoColour(1))).dx,
        closeTo(none.dx, 0.5),
      );
    });

    testWidgets('a deleted set closes its page', (tester) async {
      final CustomHarness h = await openPage(tester, _twoSets(), 'sstudio01');
      await h.scope.customService.deleteSet('sstudio01');
      await tester.pumpAndSettle();
      expect(find.byType(CustomSetPage), findsNothing);
    });
  });

  group('paste a list', () {
    Future<CustomHarness> openPaste(
      WidgetTester tester,
      CustomCatalog catalog, {
      String? setId,
    }) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        Launcher(
          onOpen: (BuildContext c) => CustomPastePage.open(c, setId: setId),
        ),
        catalog: catalog,
      );
      await tester.tap(find.byKey(const ValueKey<String>('launch')));
      await tester.pumpAndSettle();
      return h;
    }

    Future<void> check(WidgetTester tester, String text) async {
      await tester.enterText(
        find.byKey(const ValueKey<String>('custom-paste-field')),
        text,
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('custom-paste-check')),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Check waits for text', (tester) async {
      await openPaste(tester, _twoSets(), setId: 'sbox00001');
      expect(pressable(tester, 'custom-paste-check'), isFalse);
      await tester.enterText(
        find.byKey(const ValueKey<String>('custom-paste-field')),
        '1 One',
      );
      await tester.pump();
      expect(pressable(tester, 'custom-paste-check'), isTrue);
    });

    testWidgets('applying a historical code asks before changing the set', (
      tester,
    ) async {
      final h = await openPaste(tester, _twoSets(), setId: 'sbox00001');
      await h.scope.savedPalettes.save(
        SavedPalette(
          id: 'old',
          brandId: 'custom',
          name: 'Old',
          baseCode: 'A1',
          baseName: 'Red',
          mode: PaletteMode.triad,
          paletteSize: 1,
          createdAtEpochMs: 1,
          colorCodes: const ['A1'],
        ),
      );
      await check(tester, 'A1 Blue');
      await tester.tap(find.byKey(const ValueKey<String>('import-apply')));
      await tester.pumpAndSettle();
      expect(h.catalog.markers, isNot(contains('A1')));
      expect(find.text(l10n.importPrefix), findsOneWidget);
      await tester.tap(find.text(l10n.settingsCancel));
      await tester.pumpAndSettle();
      expect(h.catalog.markers, isNot(contains('A1')));
      await tester.tap(find.byKey(const ValueKey<String>('import-apply')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.importPrefix));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('import-prefix-field')),
        'NEW',
      );
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('import-apply')),
      );
      await tester.tap(find.byKey(const ValueKey<String>('import-apply')));
      await tester.pumpAndSettle();
      expect(h.catalog.markers, contains('NEWA1'));
      expect(h.catalog.markers, isNot(contains('A1')));
    });

    testWidgets('a list into a set: preview, add, Undo', (tester) async {
      final CustomHarness h = await openPaste(
        tester,
        _twoSets(),
        setId: 'sbox00001',
      );
      await check(tester, '006 Black\nB.O.C Titian\n3572 Incarnadine Pink');
      expect(find.text(l10n.importAddingTo('Ohuhu Amazon 80')), findsOneWidget);
      expect(find.text(l10n.importSummary(2, 1, 0)), findsOneWidget);
      expect(find.text(l10n.importAdd(2)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('import-apply')));
      await tester.pumpAndSettle();
      final CustomMarkerSet set = h.catalog.setById('sbox00001')!;
      expect(set.codes, containsAll(<String>['006', 'B.O.C']));
      // Back where the paste began, with the notice and its Undo.
      expect(find.byType(CustomPastePage), findsNothing);
      expect(find.text(l10n.importAdded(2)), findsOneWidget);
      await tester.tap(find.text(l10n.paletteUndoButton));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(h.catalog.setById('sbox00001')!.codes, <String>[
        '3572',
        '193',
        '0',
      ]);
      expect(h.catalog.markers.containsKey('006'), isFalse);
    });

    testWidgets('only unread lines count as not read', (tester) async {
      await openPaste(tester, _twoSets(), setId: 'sbox00001');
      await check(
        tester,
        '006 Black\n006 Black\n3572 Incarnadine Pink\nBAD/CODE',
      );
      expect(find.text(l10n.importSummary(1, 1, 1)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('import-see-all')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.importStatusRepeated), findsOneWidget);
    });

    testWidgets('an identical paste cannot be applied', (tester) async {
      await openPaste(tester, _twoSets(), setId: 'sbox00001');
      await check(tester, '3572 Incarnadine Pink\n193 Red');
      expect(pressable(tester, 'import-apply'), isFalse);
    });

    testWidgets('the notice counts new and updated markers separately', (
      tester,
    ) async {
      final CustomHarness h = await openPaste(
        tester,
        _twoSets(),
        setId: 'sbox00001',
      );
      await check(tester, '006 Black #1a1b1c\n3572 Pinker\n193 Red #112233');
      await tester.tap(find.byKey(const ValueKey<String>('import-use-shared')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('import-apply')));
      await tester.pumpAndSettle();
      expect(h.catalog.markers['006']?.hex, '1a1b1c');
      expect(h.catalog.markers['3572']?.name, 'Pinker');
      expect(h.catalog.markers['193']?.hex, '112233');
      expect(
        find.text('${l10n.importAdded(1)}\n2 markers updated'),
        findsOneWidget,
      );
      await tester.tap(find.text(l10n.paletteUndoButton));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(h.catalog.setById('sbox00001')!.codes, <String>[
        '3572',
        '193',
        '0',
      ]);
      expect(h.catalog.markers.containsKey('006'), isFalse);
      expect(h.catalog.markers['3572']?.name, 'Incarnadine Pink');
      expect(h.catalog.markers['193']?.hex, 'cc2222');
      expect(
        h.scope.settings.settings.extraMarkerIds,
        isNot(contains('custom:006')),
      );
    });

    testWidgets('a pasted list into a new set opens its page', (tester) async {
      final CustomHarness h = await openPaste(tester, _twoSets());
      await check(tester, 'Caliart 24\n1 White\n2 Black #101010');
      // The first line is a title, not a marker: it reads as code "Caliart"? It
      // does not (a space): the list has a name only when it comes with one.
      await tester.enterText(
        find.byKey(const ValueKey<String>('import-set-name')),
        'Caliart 24',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('import-apply')));
      await tester.pumpAndSettle();
      final CustomMarkerSet set = h.catalog.sets.last;
      expect(set.name, 'Caliart 24');
      expect(find.byType(CustomSetPage), findsOneWidget);
      expect(h.scope.settings.brand, MarkerBrand.custom);
      // The colour in the list came with the marker.
      expect(h.catalog.markers['2']?.hex, '101010');
    });

    testWidgets('codes in another set: notice, prefix, Not read lines', (
      tester,
    ) async {
      final CustomHarness h = await openPaste(
        tester,
        _twoSets(),
        setId: 'sstudio01',
      );
      await check(tester, '3572 Pink\n193 Red\nBAD/CODE x');
      expect(
        find.text(l10n.importSharedNotice(2, 'Ohuhu Amazon 80')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('import-prefix-button')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('import-prefix-field')),
        'st',
      );
      await tester.pump();
      // With the prefix they are new markers: no shared notice any more.
      expect(find.textContaining('already exist'), findsNothing);
      await tester.tap(find.byKey(const ValueKey<String>('import-see-all')));
      await tester.pumpAndSettle();
      expect(find.text('ST3572'), findsOneWidget);
      expect(find.text(l10n.importStatusNew), findsWidgets);
      expect(find.text(l10n.importReasonCode), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('import-apply')));
      await tester.pumpAndSettle();
      expect(h.catalog.markers.containsKey('ST3572'), isTrue);
      expect(h.catalog.markers.containsKey('BAD/CODE'), isFalse);
      // The other set's markers are untouched.
      expect(h.catalog.setById('sbox00001')!.codes, contains('3572'));
    });

    testWidgets('a different colour keeps yours unless asked', (tester) async {
      final CustomHarness h = await openPaste(
        tester,
        _twoSets(),
        setId: 'sbox00001',
      );
      await check(tester, '3572 Incarnadine Pink #112233');
      expect(
        find.byKey(const ValueKey<String>('import-use-shared')),
        findsOneWidget,
      );
      expect(pressable(tester, 'import-apply'), isFalse);
      expect(h.catalog.markers['3572']?.hex, 'e8a0a8');

      // Taking the shared colour makes the update actionable.
      await tester.tap(find.byKey(const ValueKey<String>('import-use-shared')));
      await tester.pump();
      expect(pressable(tester, 'import-apply'), isTrue);
      await tester.tap(find.byKey(const ValueKey<String>('import-apply')));
      await tester.pumpAndSettle();
      expect(h.catalog.markers['3572']?.hex, '112233');
      expect(find.text('1 marker updated'), findsOneWidget);
    });

    testWidgets('"I own these markers" is ticked; unticked, nothing is owned', (
      tester,
    ) async {
      final CustomHarness h = await openPaste(
        tester,
        _twoSets(),
        setId: 'sbox00001',
      );
      await check(tester, 'N1 New one #aabbcc\nN2 New two #bbccdd');
      await tester.tap(find.byKey(const ValueKey<String>('import-own')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('import-apply')));
      await tester.pumpAndSettle();
      expect(
        h.scope.settings.settings.extraMarkerIds,
        isNot(contains('custom:N1')),
      );
    });

    testWidgets('going back writes nothing', (tester) async {
      final CustomHarness h = await openPaste(
        tester,
        _twoSets(),
        setId: 'sbox00001',
      );
      await check(tester, 'N1 New one');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(h.catalog.markers.containsKey('N1'), isFalse);
    });

    testWidgets('text from a newer Ink Lab says to update', (tester) async {
      await openPaste(tester, _twoSets(), setId: 'sbox00001');
      await tester.enterText(
        find.byKey(const ValueKey<String>('custom-paste-field')),
        'Ink Lab set v9: Future\n\n1 One #112233',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('custom-paste-check')),
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.importNewer), findsOneWidget);
    });
  });
}

/// Whether the `InkButton` with [key] can be pressed.
bool pressable(WidgetTester tester, String key) {
  final Finder button = find.descendant(
    of: find.byKey(ValueKey<String>(key)),
    matching: find.byWidgetPredicate((Widget w) => w is ButtonStyleButton),
  );
  return (tester.widget(button.first) as ButtonStyleButton).onPressed != null;
}

class _BrandWriteStore implements KeyValueStore {
  bool fail = true;

  @override
  Future<void> setString(String key, String value) async {
    if (fail && key == StoredAppSettingsRepository.keyBrand) {
      throw const DataStoreException('brand write failed');
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
