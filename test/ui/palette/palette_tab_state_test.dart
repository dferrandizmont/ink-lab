import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/palette/palette_toast.dart';
import 'package:ink_lab/app.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/ideas/ideas_page.dart';
import 'package:ink_lab/ui/pages/match/match_page.dart';
import 'package:ink_lab/ui/pages/settings/settings_page.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/pages/palette/palette_notes.dart';
import 'package:ink_lab/ui/pages/palette/palette_page.dart';
import 'package:ink_lab/ui/pages/palette/palette_draft.dart';
import 'package:ink_lab/ui/pages/palette/palette_suggestion_row.dart';
import 'package:ink_lab/ui/shell/app_shell.dart';
import 'package:ink_lab/ui/widgets/ink_segmented.dart';
import 'package:ink_lab/ui/widgets/ink_sheet.dart';
import 'package:ink_lab/ui/widgets/palette_strip.dart';

import '../../support/l10n.dart';
import 'palette_test_support.dart'
    show openSavedPalettesSheet, chooseBase, tapResultItem, choosePaletteType;
import 'palette_mixed_undo_test.dart' show snapshot, strip, baseField;

// The shell keeps every visited tab alive, so the Palette tab keeps its
// state when the user comes back: the size, the colours and what it was told.
// A one-off note about what just happened goes when the tab is left.

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Finder _nav(String label) => find.descendant(
  of: find.byType(InkNavigationBar),
  matching: find.text(label),
);

Future<void> _pumpShell(
  WidgetTester tester, {
  Future<void> Function(AppScope)? setup,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  useEnglishDevice(tester);
  final scope = AppScope.inMemory(
    markers: MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    ),
    child: const InkLabApp(),
  );
  if (setup != null) await setup(scope);
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  await tester.tap(_nav('Palette'));
  await tester.pumpAndSettle();
}

Future<void> _leaveAndComeBack(WidgetTester tester) async {
  await tester.tap(_nav('Match'));
  await tester.pumpAndSettle();
  await tester.tap(_nav('Palette'));
  await tester.pumpAndSettle();
}

Future<void> _changeBrandInCollection(WidgetTester tester) async {
  await tester.tap(_nav('Settings'));
  await tester.pumpAndSettle();
  await tester.tap(_key('settings-collection-row'));
  await tester.pumpAndSettle();
  await tester.tap(_key('collection-brand'));
  await tester.pumpAndSettle();
  await tester.tap(_key('brand-decotime'));
  await tester.pumpAndSettle();
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  for (final mixed in [false, true]) {
    for (final scene in [false, true]) {
      testWidgets(
        'shell brand picker keeps palette and base (mix=$mixed, scene=$scene)',
        (tester) async {
          await _pumpShell(
            tester,
            setup: (scope) async {
              await scope.settings.setOwnedMarkerCodes({
                'decotime:91',
                'decotime:92',
              });
              if (mixed) await scope.settings.setScope(BrandScope.mixedBrands);
            },
          );
          if (scene) {
            await choosePaletteType(tester, 'palette-scenario-toggle');
          } else {
            await chooseBase(tester, 'B111', brand: MarkerBrand.ohuhuOahu);
          }
          final before = strip(tester).colors;
          final codes = strip(tester).labels;
          final baseId =
              baseField(tester).resolvedBase?.colorId ??
              '${strip(tester).brandLabels?.first == 'DecoTime' ? 'decotime' : 'ohuhu_oahu'}:${codes!.first}';
          final state = tester.state(find.byType(PalettePage));
          await _changeBrandInCollection(tester);
          await tester.tap(_nav('Palette'));
          await tester.pumpAndSettle();
          expect(tester.state(find.byType(PalettePage)), same(state));
          expect(strip(tester).colors, before);
          expect(strip(tester).labels, codes);
          if (!scene || !mixed) {
            expect(baseField(tester).resolvedBase!.colorId, baseId);
          }
          expect(snapshot(tester)['scenes'], scene);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'Ideas keeps its State and recomputes under the new brand in the shell',
    (tester) async {
      await _pumpShell(
        tester,
        setup: (scope) =>
            scope.settings.setOwnedMarkerCodes({'decotime:91', 'decotime:92'}),
      );
      await tester.tap(_nav('Ideas'));
      await tester.pumpAndSettle();
      final state = tester.state(find.byType(IdeasPage));
      List<String> colors() => tester
          .widgetList<PaletteStrip>(
            find.descendant(
              of: find.byType(IdeasPage),
              matching: find.byType(PaletteStrip),
            ),
          )
          .expand((s) => s.colors)
          .toList();
      expect(colors(), isNotEmpty);
      final before = colors();
      final scope = AppScope.of(tester.element(find.byType(IdeasPage)));
      await _changeBrandInCollection(tester);
      await tester.tap(_nav('Ideas'));
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(IdeasPage)), same(state));
      expect(colors(), isNotEmpty);
      expect(colors(), isNot(before));
      final usable = (await scope.markers.loadColors(MarkerBrand.decoTime))
          .where((c) => ['91', '92'].contains(c.newCode))
          .map((c) => c.hex)
          .toSet();
      expect(colors(), everyElement(isIn(usable)));
    },
  );

  testWidgets(
    'mixed v2 failure explains that no codes matched in all six locales',
    (tester) async {
      await _pumpShell(
        tester,
        setup: (scope) async {
          await scope.settings.setOwnedMarkerCodes({
            'decotime:91',
            'decotime:92',
          });
          await scope.settings.setScope(BrandScope.mixedBrands);
        },
      );
      await chooseBase(tester, 'B111', brand: MarkerBrand.ohuhuOahu);
      final before = strip(tester).colors;
      final scope = AppScope.of(tester.element(find.byType(PalettePage)));
      await openSavedPalettesSheet(tester);
      await tester.tap(_key('palette-import-open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        _key('palette-import-field'),
        'inklab:palette:v2:ohuhu_oahu:ZZ99,decotime:Q777',
      );
      for (final language in [
        AppLanguage.english,
        AppLanguage.spanish,
        AppLanguage.german,
        AppLanguage.french,
        AppLanguage.italian,
        AppLanguage.portuguese,
      ]) {
        await scope.settings.setLanguage(language);
        await tester.pumpAndSettle();
        await tester.tap(_key('palette-import-load'));
        await tester.pumpAndSettle();
        final t = lookupAppLocalizations(Locale(language.languageCode!));
        expect(
          find.text(t.paletteImportNoneKnownMixed('Ohuhu ZZ99, DecoTime Q777')),
          findsOneWidget,
        );
        expect(_key('palette-import-field'), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(strip(tester).colors, before);
      expect(_key('palette-changed'), findsNothing);
    },
  );

  for (final handoff in [false, true]) {
    testWidgets('visible undo follows all locales (base hand-off=$handoff)', (
      tester,
    ) async {
      await _pumpShell(tester);
      await chooseBase(tester, 'B111', brand: MarkerBrand.ohuhuOahu);
      final scope = AppScope.of(tester.element(find.byType(PalettePage)));
      if (handoff) {
        final color = (await scope.markers.loadColors(MarkerBrand.ohuhuOahu))
            .firstWhere((c) => c.newCode == 'B115');
        paletteBaseDraft.value = color;
        await tester.pumpAndSettle();
      } else {
        await tapResultItem(tester, 'palette-clear');
      }
      for (final language in [
        AppLanguage.spanish,
        AppLanguage.german,
        AppLanguage.french,
        AppLanguage.italian,
        AppLanguage.portuguese,
        AppLanguage.english,
      ]) {
        await scope.settings.setLanguage(language);
        await tester.pumpAndSettle();
        final t = lookupAppLocalizations(Locale(language.languageCode!));
        expect(
          find.text(handoff ? t.paletteBaseReplaced('B115') : t.paletteChanged),
          findsOneWidget,
        );
        expect(find.text(t.paletteUndoButton), findsOneWidget);
      }
      await tester.tap(find.text(l10n.paletteUndoButton));
      await tester.pumpAndSettle();
      expect(strip(tester).labels!.first, 'B111');
    });
  }

  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(1280, 800),
  ]) {
    testWidgets('shell Undo clears navigation and Save ($size)', (
      tester,
    ) async {
      await _pumpShell(tester);
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      await chooseBase(tester, 'B111', brand: MarkerBrand.ohuhuOahu);
      final scroll = find
          .descendant(
            of: find.byType(PalettePage),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        _key('palette-regenerate'),
        200,
        scrollable: scroll,
      );
      // The jump to the button settles before it is tapped.
      await tester.pumpAndSettle();
      await tester.tap(_key('palette-regenerate'));
      await tester.pumpAndSettle();
      final position = tester.state<ScrollableState>(scroll).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      final snack = find
          .descendant(
            of: find.byType(PaletteToastBar),
            matching: find.byType(Material),
          )
          .first;
      void check() {
        final rect = tester.getRect(snack);
        expect(rect.overlaps(tester.getRect(_key('palette-save'))), isFalse);
        if (size.width >= AppShell.wideLayoutBreakpoint) {
          final rail = size.width >= AppShell.extendedRailBreakpoint
              ? find.byKey(railBoxKey)
              : find.byType(NavigationRail);
          expect(rect.left, greaterThanOrEqualTo(tester.getRect(rail).right));
        } else {
          expect(
            rect.bottom,
            lessThanOrEqualTo(
              tester.getRect(find.byType(InkNavigationBar)).top,
            ),
          );
        }
      }

      check();
      if (size.width >= AppShell.extendedRailBreakpoint) {
        await tester.tap(find.byKey(railToggleKey));
        await tester.pumpAndSettle();
        check();
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'rotation preserves the palette, base, size and locks with an open sheet',
    (tester) async {
      await _pumpShell(tester);
      await chooseBase(tester, 'B111', brand: MarkerBrand.ohuhuOahu);
      final Finder rows = find.byType(PaletteSuggestionRow);
      expect(rows, findsWidgets);
      final Finder firstRow = find.byKey(
        tester.widget<PaletteSuggestionRow>(rows.first).key!,
      );
      tester.widget<PaletteSuggestionRow>(rows.first).onToggleLock!();
      await tester.pumpAndSettle();
      final before = snapshot(tester);
      final State state = tester.state(find.byType(PalettePage));

      for (final Size size in [const Size(844, 390), const Size(390, 844)]) {
        await openSavedPalettesSheet(tester);
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.byType(InkSheet), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(PalettePage)), same(state));
        // Rows below the viewport may not be built in a short landscape.
        final visible = snapshot(tester)..remove('rows');
        expect(visible, Map<String, Object?>.of(before)..remove('rows'));
        final Finder scrollable = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(firstRow, 150, scrollable: scrollable);
        expect([
          for (final row in tester.widgetList<PaletteSuggestionRow>(rows))
            {'suggestion': row.suggestion.toJson(), 'locked': row.locked},
        ], before['rows']);
        tester.state<ScrollableState>(scrollable).position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'every visited tab and Swatches search and scroll survive the rail switch',
    (tester) async {
      await _pumpShell(tester);
      final Map<Type, State> states = <Type, State>{};
      final Map<Type, ScrollPosition> scrolls = <Type, ScrollPosition>{};
      Finder verticalScroll(Type page, {bool skipOffstage = true}) => find
          .descendant(
            of: find.byType(page, skipOffstage: skipOffstage),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
              skipOffstage: skipOffstage,
            ),
            skipOffstage: skipOffstage,
          )
          .first;
      for (final (String, Type) tab in <(String, Type)>[
        ('Swatches', SwatchesPage),
        ('Match', MatchPage),
        ('Palette', PalettePage),
        ('Ideas', IdeasPage),
        ('Settings', SettingsPage),
      ]) {
        await tester.tap(_nav(tab.$1));
        await tester.pumpAndSettle();
        states[tab.$2] = tester.state(find.byType(tab.$2));
        final Finder list = verticalScroll(tab.$2);
        if (list.evaluate().isNotEmpty) {
          final position = tester.state<ScrollableState>(list).position;
          if (position.maxScrollExtent >= 100) {
            position.jumpTo(100);
            scrolls[tab.$2] = position;
          }
        }
      }
      await tester.tap(_nav('Swatches'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'B');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final Finder scrollable = find
          .descendant(
            of: find.byType(SwatchesPage),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
            ),
          )
          .first;
      final ScrollPosition scroll = tester
          .state<ScrollableState>(scrollable)
          .position;
      scroll.jumpTo(100);
      scrolls[SwatchesPage] = scroll;
      await tester.pumpAndSettle();

      for (final Size size in [const Size(844, 390), const Size(390, 844)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        for (final entry in states.entries) {
          expect(
            tester.state(find.byType(entry.key, skipOffstage: false)),
            same(entry.value),
          );
        }
        expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text,
          'B',
        );
        expect(scroll.pixels, 100);
        for (final entry in scrolls.entries) {
          final current = tester
              .state<ScrollableState>(
                verticalScroll(entry.key, skipOffstage: false),
              )
              .position;
          // Flutter may replace ScrollPosition when physics/layout changes;
          // the user's offset must survive that replacement.
          expect(current.pixels, entry.value.pixels);
        }
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('a loaded notice follows language changes and undo', (
    tester,
  ) async {
    await _pumpShell(tester);
    final AppScope scope = AppScope.of(
      tester.element(find.byType(PalettePage)),
    );
    await scope.savedPalettes.save(
      SavedPalette(
        id: 'locale',
        name: 'My palette',
        baseCode: 'B08',
        baseName: 'Blue',
        mode: PaletteMode.customPalette,
        paletteSize: 3,
        createdAtEpochMs: 0,
        colorCodes: ['B08', 'B09', 'BV19'],
      ),
    );
    await openSavedPalettesSheet(tester);
    await tester.tap(_key('palette-load-strip-locale'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.paletteLoadedNotice('My palette')), findsOneWidget);
    final State state = tester.state(find.byType(PalettePage));
    for (final AppLanguage language in [
      AppLanguage.spanish,
      AppLanguage.german,
    ]) {
      await scope.settings.setLanguage(language);
      await tester.pumpAndSettle();
      final t = lookupAppLocalizations(Locale(language.languageCode!));
      expect(find.text(t.paletteLoadedNotice('My palette')), findsOneWidget);
      expect(tester.state(find.byType(PalettePage)), same(state));
      expect(find.byType(PaletteStrip), findsOneWidget);
    }
    await tapResultItem(tester, 'palette-clear');
    await tester.tap(
      find.text(lookupAppLocalizations(const Locale('de')).paletteUndoButton),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        lookupAppLocalizations(const Locale('de'))
            .paletteLoadedNotice('My palette'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the palette size is kept when the tab is left and re-entered', (
    WidgetTester tester,
  ) async {
    await _pumpShell(tester);
    Finder size(String value) => find.descendant(
      of: find.byType(InkSegmented<int>),
      matching: find.text(value),
    );
    await tester.tap(size('3'));
    await tester.pumpAndSettle();
    await _leaveAndComeBack(tester);

    final InkSegmented<int> segmented = tester.widget(
      find.byType(InkSegmented<int>),
    );
    expect(segmented.selected, 3);
  });

  testWidgets('the import note goes when the tab is left', (
    WidgetTester tester,
  ) async {
    await _pumpShell(tester);
    await openSavedPalettesSheet(tester);
    await tester.tap(_key('palette-import-open'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('palette-import-field'), 'B08, B09, B08');
    await tester.pumpAndSettle();
    await tester.tap(_key('palette-import-load'));
    await tester.pumpAndSettle();
    // Nothing is left over the page: the saved palettes sheet the import
    // was opened from closed when the import sheet opened.
    expect(find.byType(InkSheet), findsNothing);
    expect(find.byType(PaletteNoticeCard), findsOneWidget);
    expect(find.textContaining(l10n.paletteImportDone(2)), findsOneWidget);

    await _leaveAndComeBack(tester);

    expect(find.byType(PaletteNoticeCard), findsNothing);
    // The palette itself is still there.
    expect(find.byKey(PalettePage.pageKey), findsOneWidget);
  });
}
