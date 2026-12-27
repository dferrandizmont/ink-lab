import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/ui/pages/custom/custom_delete.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/custom/custom_marker_page.dart';
import 'package:ink_lab/ui/pages/custom/custom_set_page.dart';
import 'package:ink_lab/ui/pages/swatches/own_color_page.dart';

import '../../support/l10n.dart';

import 'package:ink_lab/ui/pages/match/image_picker_service.dart';

import '../match/match_test_support.dart';
import 'custom_ui_support.dart';

// The marker editor, colour by hex or photo (method C), the lock on a used
// code, deleting with Undo, and ownership (spec §4.5, §4.9, §5.6).

CustomCatalog _catalog() => seedCatalog(
  <CustomMarkerSet>[
    seedSet('sbox00001', 'Box', <String>['K1', 'K2', 'A1']),
    seedSet('sother001', 'Other', <String>['K2']),
  ],
  <CustomMarker>[
    seedMarker('K1', hex: '224466', name: 'Used'),
    seedMarker('K2', hex: 'ccaa00', name: 'Free'),
    seedMarker('A1', name: 'Plain'),
  ],
);

Key _k(String id) => ValueKey<String>(id);

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 40)),
  );
  await tester.pumpAndSettle();
}

Future<CustomHarness> _open(
  WidgetTester tester, {
  String? code,
  String? setId = 'sbox00001',
  CustomCatalog? catalog,
  Size size = const Size(390, 1000),
}) async {
  final CustomHarness h = await CustomHarness.pump(
    tester,
    Launcher(
      onOpen: (BuildContext c) =>
          CustomMarkerPage.open(c, code: code, setId: setId),
    ),
    catalog: catalog ?? _catalog(),
    size: size,
  );
  await tester.tap(find.byKey(_k('launch')));
  await tester.pumpAndSettle();
  return h;
}

bool _saveEnabled(WidgetTester tester) {
  final Finder button = find.descendant(
    of: find.byKey(_k('custom-marker-save')),
    matching: find.byWidgetPredicate((Widget w) => w is ButtonStyleButton),
  );
  return (tester.widget(button.first) as ButtonStyleButton).onPressed != null;
}

void main() {
  tearDown(tearDownCustom);

  group('a new marker', () {
    testWidgets('a full second set rejects the whole editor save', (
      tester,
    ) async {
      final full = [
        for (var i = 0; i < customMaxMarkersPerSet; i++) seedMarker('Z$i'),
      ];
      final catalog = seedCatalog([
        seedSet('sbox00001', 'Box', []),
        seedSet('sother001', 'Other', full.map((m) => m.code).toList()),
      ], full);
      final h = await _open(tester, catalog: catalog);
      await tester.enterText(find.byKey(_k('custom-code-field')), '0');
      await tester.tap(find.byKey(_k('custom-sets-row')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-pick-set-sother001')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-marker-save')));
      await _settle(tester);
      expect(find.text(l10n.importLimit(customMaxMarkers)), findsOneWidget);
      expect(h.catalog.markers, catalog.markers);
      expect(h.catalog.setById('sbox00001')!.codes, isEmpty);
      expect(
        h.scope.settings.settings.extraMarkerIds,
        isNot(contains('custom:0')),
      );
    });

    testWidgets('a code and a name make a marker without colour that you own', (
      tester,
    ) async {
      final CustomHarness h = await _open(tester);
      expect(_saveEnabled(tester), isFalse);
      await tester.enterText(find.byKey(_k('custom-code-field')), 'b.o.c');
      await tester.enterText(find.byKey(_k('custom-name-field')), 'Titian');
      await tester.pump();
      expect(_saveEnabled(tester), isTrue);
      await tester.tap(find.byKey(_k('custom-marker-save')));
      await _settle(tester);
      final CustomMarker? made = h.catalog.markers['B.O.C'];
      expect(made, isNotNull);
      expect(made!.name, 'Titian');
      expect(made.hasColor, isFalse);
      // Ownership waits as an intent until the marker has a colour.
      expect(made.ownPending, isTrue);
      expect(h.catalog.setById('sbox00001')!.codes, contains('B.O.C'));
    });

    testWidgets('a code that breaks the rules says how, and cannot be saved', (
      tester,
    ) async {
      await _open(tester);
      await tester.enterText(find.byKey(_k('custom-code-field')), '.A');
      await tester.pump();
      expect(find.text(l10n.customCodeInvalid), findsOneWidget);
      expect(_saveEnabled(tester), isFalse);
    });

    testWidgets('an emptied code says so; a fresh form does not', (
      tester,
    ) async {
      await _open(tester);
      expect(find.text(l10n.customCodeInvalid), findsNothing);
      await tester.enterText(find.byKey(_k('custom-code-field')), 'A1');
      await tester.pump();
      await tester.enterText(find.byKey(_k('custom-code-field')), '');
      await tester.pump();
      expect(find.text(l10n.customCodeInvalid), findsOneWidget);
      expect(_saveEnabled(tester), isFalse);
    });

    testWidgets('a code that exists offers the marker that exists', (
      tester,
    ) async {
      final CustomHarness h = await _open(tester, setId: 'sother001');
      await tester.enterText(find.byKey(_k('custom-code-field')), 'k1');
      await tester.pump();
      expect(find.text(l10n.customCodeExists('K1', 'Box')), findsOneWidget);
      expect(_saveEnabled(tester), isFalse);
      await tester.tap(find.byKey(_k('custom-use-existing')));
      await _settle(tester);
      expect(h.catalog.setById('sother001')!.codes, contains('K1'));
      expect(h.catalog.markers.length, 3);
    });

    testWidgets('a code too close to another says so, with no button', (
      tester,
    ) async {
      await _open(tester);
      await tester.enterText(find.byKey(_k('custom-code-field')), 'a-1');
      await tester.pump();
      expect(find.text(l10n.customCodeTooClose('A1', 'Box')), findsOneWidget);
      expect(find.byKey(_k('custom-use-existing')), findsNothing);
      expect(_saveEnabled(tester), isFalse);
    });

    testWidgets('the code 0 starts as the colourless blender', (tester) async {
      final CustomHarness h = await _open(tester);
      await tester.enterText(find.byKey(_k('custom-code-field')), '0');
      await tester.pump();
      // The switch is on and the colour is white, without asking for one.
      expect(find.text('#FFFFFF'), findsOneWidget);
      await tester.tap(find.byKey(_k('custom-marker-save')));
      await _settle(tester);
      final CustomMarker made = h.catalog.markers['0']!;
      expect(made.blender, isTrue);
      expect(made.hex, 'ffffff');
      // A white blender is a coloured marker: you own it.
      expect(h.scope.settings.settings.extraMarkerIds, contains('custom:0'));
    });

    testWidgets('a code that was deleted before warns, then creates', (
      tester,
    ) async {
      final CustomHarness h = await _open(tester);
      // K1 is in a palette; delete the marker, keep the palette.
      await h.scope.savedPalettes.save(
        SavedPalette(
          id: 'p1',
          brandId: 'custom',
          name: 'Mine',
          baseCode: 'K1',
          baseName: 'Used',
          mode: PaletteMode.triad,
          paletteSize: 2,
          createdAtEpochMs: 1,
          colorCodes: const <String>['K1', 'K2'],
        ),
      );
      await h.scope.customService.deleteMarkers(<String>{'K1'});
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_k('custom-code-field')), 'k1');
      await tester.pump();
      await tester.tap(find.byKey(_k('custom-marker-save')));
      await _settle(tester);
      expect(find.text(l10n.customCodeReused('K1')), findsOneWidget);
      expect(h.catalog.markers.containsKey('K1'), isFalse);
      await tester.tap(find.byKey(_k('custom-create-anyway')));
      await _settle(tester);
      expect(h.catalog.markers.containsKey('K1'), isTrue);
    });

    testWidgets('a colour typed as hex is kept, and owned', (tester) async {
      final CustomHarness h = await _open(tester);
      await tester.enterText(find.byKey(_k('custom-code-field')), 'n9');
      await tester.tap(find.byKey(_k('custom-colour-row')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.customColourTitle('N9')), findsOneWidget);
      // No catalogue to compare with.
      expect(
        find.text(l10n.swatchesCatalogueLabel.toUpperCase()),
        findsNothing,
      );
      await tester.enterText(find.byKey(_k('own-color-hex')), 'E8A0A8');
      await tester.pump();
      await tester.tap(find.byKey(_k('own-color-save')));
      await tester.pumpAndSettle();
      expect(find.text('#E8A0A8'), findsOneWidget);
      await tester.tap(find.byKey(_k('custom-marker-save')));
      await _settle(tester);
      final CustomMarker made = h.catalog.markers['N9']!;
      expect(made.hex, 'e8a0a8');
      expect(made.source, CustomColorSource.typed);
      expect(h.scope.settings.settings.extraMarkerIds, contains('custom:N9'));
    });
  });

  group('the colour page of a custom marker', () {
    testWidgets('Back asks before discarding a colour chosen in the editor', (
      tester,
    ) async {
      final CustomHarness h = await _open(tester, code: 'K2');
      await tester.tap(find.byKey(_k('custom-colour-row')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_k('own-color-hex')), 'E8A0A8');
      await tester.pump();
      await tester.tap(find.byKey(_k('own-color-save')));
      await tester.pumpAndSettle();
      expect(find.text('#E8A0A8'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(l10n.diaryDiscardTitle), findsOneWidget);
      await tester.tap(find.text(l10n.diaryKeepEditing));
      await tester.pumpAndSettle();
      expect(find.text('#E8A0A8'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.diaryDiscardConfirm));
      await tester.pumpAndSettle();
      expect(find.byType(CustomMarkerPage), findsNothing);
      expect(h.catalog.markers['K2']!.hex, 'ccaa00');
    });

    testWidgets('a hex typed comes back as typed, a sample as photo', (
      tester,
    ) async {
      MarkerBrand.debugOfferCustom = true;
      tester.view.physicalSize = const Size(390, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      OwnColorResult? result;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          home: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () async {
                result = await OwnColorPage.openCustom(
                  context,
                  code: 'P1',
                  picker: FakeImagePickerService(PhotoPicked(tinyPng)),
                  decoder: fixedDecoder(
                    imageFromRgb(8, 8, <List<int>>[
                      for (int i = 0; i < 64; i++) const <int>[40, 120, 200],
                    ]),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      // Starts empty: nothing to save.
      expect(
        tester
            .widget<TextField>(find.byKey(_k('own-color-hex')))
            .controller!
            .text,
        isEmpty,
      );
      await tester.tap(find.byKey(_k('own-color-gallery')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('own-color-canvas')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('own-color-save')));
      await tester.pumpAndSettle();
      expect(result?.source, CustomColorSource.photo);
      expect(result?.hex, '2878c8');

      // Typing over a sample makes it typed again.
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_k('own-color-hex')), '102030');
      await tester.pump();
      await tester.tap(find.byKey(_k('own-color-save')));
      await tester.pumpAndSettle();
      expect(result?.source, CustomColorSource.typed);
      expect(result?.hex, '102030');
    });
  });

  group('an existing marker', () {
    testWidgets('renaming into a deleted historical code asks before saving', (
      tester,
    ) async {
      final h = await _open(tester, code: 'K2');
      await h.scope.savedPalettes.save(
        SavedPalette(
          id: 'p1',
          brandId: 'custom',
          name: 'Mine',
          baseCode: 'K1',
          baseName: 'Used',
          mode: PaletteMode.triad,
          paletteSize: 1,
          createdAtEpochMs: 1,
          colorCodes: const ['K1'],
        ),
      );
      await h.scope.customService.deleteMarkers({'K1'});
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_k('custom-code-field')), 'k1');
      await tester.pump();
      await tester.tap(find.byKey(_k('custom-marker-save')));
      await _settle(tester);
      expect(find.text(l10n.customCodeReused('K1')), findsOneWidget);
      expect(h.catalog.markers, contains('K2'));
      expect(h.catalog.markers, isNot(contains('K1')));
      await tester.tap(find.byKey(_k('custom-create-anyway')));
      await _settle(tester);
      expect(h.catalog.markers['K1']?.hex, 'ccaa00');
      expect(h.catalog.markers, isNot(contains('K2')));
    });

    testWidgets('an unused code can be renamed', (tester) async {
      final CustomHarness h = await _open(tester, code: 'K2');
      expect(find.byKey(_k('custom-code-locked')), findsNothing);
      await tester.enterText(find.byKey(_k('custom-code-field')), 'k22');
      await tester.pump();
      await tester.tap(find.byKey(_k('custom-marker-save')));
      await _settle(tester);
      expect(h.catalog.markers.containsKey('K22'), isTrue);
      expect(h.catalog.markers.containsKey('K2'), isFalse);
      // In both of its sets.
      expect(h.catalog.setById('sother001')!.codes, <String>['K22']);
    });

    testWidgets('a code used in a palette is locked, with the reason', (
      tester,
    ) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        Launcher(
          onOpen: (BuildContext c) =>
              CustomMarkerPage.open(c, code: 'K1', setId: 'sbox00001'),
        ),
        catalog: _catalog(),
      );
      await h.scope.savedPalettes.save(
        SavedPalette(
          id: 'p1',
          brandId: 'custom',
          name: 'Mine',
          baseCode: 'K1',
          baseName: 'Used',
          mode: PaletteMode.triad,
          paletteSize: 2,
          createdAtEpochMs: 1,
          colorCodes: const <String>['K1', 'K2'],
        ),
      );
      await tester.tap(find.byKey(_k('launch')));
      await _settle(tester);
      expect(find.text(l10n.customCodeLocked), findsOneWidget);
      final TextField field = tester.widget<TextField>(
        find.byKey(_k('custom-code-field')),
      );
      expect(field.readOnly, isTrue);
    });

    testWidgets('the name and the sets change on Save', (tester) async {
      final CustomHarness h = await _open(tester, code: 'K2');
      await tester.enterText(find.byKey(_k('custom-name-field')), 'Mustard');
      await tester.tap(find.byKey(_k('custom-sets-row')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-pick-set-sother001')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-marker-save')));
      await _settle(tester);
      expect(h.catalog.markers['K2']!.name, 'Mustard');
      expect(h.catalog.setById('sother001')!.codes, isEmpty);
      expect(h.catalog.setById('sbox00001')!.codes, contains('K2'));
    });

    testWidgets('a marker needs at least one set', (tester) async {
      await _open(tester, code: 'K1');
      await tester.tap(find.byKey(_k('custom-sets-row')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-pick-set-sbox00001')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text(l10n.customSetsNeedOne), findsOneWidget);
      expect(_saveEnabled(tester), isFalse);
    });

    testWidgets('"Remove colour" takes the colour away on Save', (
      tester,
    ) async {
      final CustomHarness h = await _open(tester, code: 'K2');
      await tester.tap(find.byKey(_k('custom-marker-overflow')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-clear-colour')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.customNoColour), findsOneWidget);
      await tester.tap(find.byKey(_k('custom-marker-save')));
      await _settle(tester);
      expect(h.catalog.markers['K2']!.hasColor, isFalse);
    });
  });

  group('deleting', () {
    testWidgets('a marker: the uses are told, Delete, then Undo', (
      tester,
    ) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        Launcher(
          onOpen: (BuildContext c) =>
              CustomMarkerPage.open(c, code: 'K1', setId: 'sbox00001'),
        ),
        catalog: _catalog(),
      );
      await h.scope.savedPalettes.save(
        SavedPalette(
          id: 'p1',
          brandId: 'custom',
          name: 'Mine',
          baseCode: 'K1',
          baseName: 'Used',
          mode: PaletteMode.triad,
          paletteSize: 2,
          createdAtEpochMs: 1,
          colorCodes: const <String>['K1', 'K2'],
        ),
      );
      await tester.tap(find.byKey(_k('launch')));
      await _settle(tester);
      await tester.tap(find.byKey(_k('custom-marker-overflow')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-delete-marker')));
      await _settle(tester);
      expect(find.text(l10n.customDeleteMarkerTitle('K1')), findsOneWidget);
      expect(
        find.text(l10n.customUsesSentence(l10n.customUsesPalettes(1))),
        findsOneWidget,
      );
      await tester.tap(find.byKey(_k('custom-delete-confirm')));
      await _settle(tester);
      expect(h.catalog.markers.containsKey('K1'), isFalse);
      // The editor closed with its marker; the notice is on screen.
      expect(find.byType(CustomMarkerPage), findsNothing);
      expect(find.text(l10n.customDeleted('K1')), findsOneWidget);
      await tester.tap(find.text(l10n.paletteUndoButton));
      await _settle(tester);
      expect(h.catalog.markers.containsKey('K1'), isTrue);
      expect(h.catalog.setById('sbox00001')!.codes, contains('K1'));
    });

    testWidgets('deleting from the editor leaves the set page open', (
      tester,
    ) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        Launcher(
          onOpen: (BuildContext c) => CustomSetPage.open(c, 'sbox00001'),
        ),
        catalog: _catalog(),
      );
      await tester.tap(find.byKey(_k('launch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-marker-A1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-marker-overflow')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-delete-marker')));
      await _settle(tester);
      await tester.tap(find.byKey(_k('custom-delete-confirm')));
      await _settle(tester);
      expect(h.catalog.markers.containsKey('A1'), isFalse);
      expect(find.byType(CustomMarkerPage), findsNothing);
      expect(find.byType(CustomSetPage), findsOneWidget);
    });

    testWidgets('a marker cannot be taken out of its last set', (tester) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        Launcher(
          onOpen: (BuildContext c) => removeCustomMarkerFromSet(
            c,
            AppScope.of(c),
            setId: 'sbox00001',
            code: 'A1',
          ),
        ),
        catalog: _catalog(),
      );
      await tester.tap(find.byKey(_k('launch')));
      await _settle(tester);
      expect(find.text(l10n.customErrorLastSet), findsOneWidget);
      expect(h.catalog.markers.containsKey('A1'), isTrue);
    });

    testWidgets('a set: its markers leave, shared ones stay, Undo brings it', (
      tester,
    ) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        Launcher(
          onOpen: (BuildContext c) => CustomSetPage.open(c, 'sbox00001'),
        ),
        catalog: _catalog(),
      );
      await tester.tap(find.byKey(_k('launch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-set-overflow')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-set-delete')));
      await _settle(tester);
      expect(find.text(l10n.customDeleteSetTitle('Box')), findsOneWidget);
      // K1 and A1 leave; K2 is also in "Other" and stays.
      expect(find.text(l10n.customDeleteSetBody(2)), findsOneWidget);
      expect(find.text(l10n.customDeleteShared(1)), findsOneWidget);
      await tester.tap(find.byKey(_k('custom-delete-confirm')));
      await _settle(tester);
      expect(h.catalog.setById('sbox00001'), isNull);
      expect(h.catalog.markers.keys, <String>['K2']);
      expect(find.byType(CustomSetPage), findsNothing);
      await tester.tap(find.text(l10n.paletteUndoButton));
      await _settle(tester);
      expect(h.catalog.setById('sbox00001')!.codes, <String>['K1', 'K2', 'A1']);
    });

    testWidgets('Cancel keeps everything', (tester) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        Launcher(
          onOpen: (BuildContext c) => CustomSetPage.open(c, 'sbox00001'),
        ),
        catalog: _catalog(),
      );
      await tester.tap(find.byKey(_k('launch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-set-overflow')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-set-delete')));
      await _settle(tester);
      await tester.tap(find.text(l10n.settingsCancel));
      await _settle(tester);
      expect(h.catalog.sets, hasLength(2));
    });
  });

  group('ownership', () {
    testWidgets('a colour given later makes the pending marker owned', (
      tester,
    ) async {
      final CustomHarness h = await CustomHarness.pump(
        tester,
        Launcher(
          onOpen: (BuildContext c) =>
              CustomMarkerPage.open(c, code: 'A1', setId: 'sbox00001'),
        ),
        catalog: seedCatalog(
          <CustomMarkerSet>[
            seedSet('sbox00001', 'Box', <String>['A1']),
          ],
          <CustomMarker>[seedMarker('A1', name: 'Plain', ownPending: true)],
        ),
      );
      await tester.tap(find.byKey(_k('launch')));
      await tester.pumpAndSettle();
      expect(
        h.scope.settings.settings.extraMarkerIds,
        isNot(contains('custom:A1')),
      );
      await tester.tap(find.byKey(_k('custom-colour-row')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_k('own-color-hex')), '334455');
      await tester.pump();
      await tester.tap(find.byKey(_k('own-color-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-marker-save')));
      await _settle(tester);
      expect(h.catalog.markers['A1']!.hex, '334455');
      expect(h.scope.settings.settings.extraMarkerIds, contains('custom:A1'));
      expect(h.catalog.markers['A1']!.ownPending, isFalse);
    });
  });
}
