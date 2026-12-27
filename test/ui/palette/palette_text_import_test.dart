import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/color_vision.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/palette_text.dart';
import 'package:ink_lab/core/review_policy.dart';
import 'package:ink_lab/core/value_view.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/diary/artwork_entry_page.dart';
import 'package:ink_lab/ui/pages/palette/palette_easel_page.dart';
import 'package:ink_lab/ui/pages/palette/saved_palettes_sheet.dart';
import 'package:ink_lab/ui/widgets/ink_chip.dart';
import 'package:ink_lab/ui/widgets/ink_sheet.dart';
import 'package:ink_lab/ui/widgets/palette_strip.dart';

import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';
import 'palette_easel_test.dart' show FakeScreenAwake;
import 'palette_test_support.dart';

Finder _key(String key) => find.byKey(ValueKey<String>(key));

/// The codes under the strip of the result.
///
/// A strip that mixes brands shows the brand of each code on a line of its
/// own above it: here the two read together ("DecoTime 91").
List<String> _stripCodes(WidgetTester tester) {
  final PaletteStrip strip = tester.widget<PaletteStrip>(
    find.byType(PaletteStrip).first,
  );
  final List<String> codes = strip.labels!;
  final List<String>? brands = strip.brandLabels;
  return <String>[
    for (int i = 0; i < codes.length; i++)
      brands == null ? codes[i] : '${brands[i]} ${codes[i]}',
  ];
}

List<String> _stripColors(WidgetTester tester) =>
    tester.widget<PaletteStrip>(find.byType(PaletteStrip).first).colors;

/// Opens "Import from text" from the saved palettes sheet.
Future<void> _openImport(WidgetTester tester) async {
  await openSavedPalettesSheet(tester);
  await tester.tap(_key('palette-import-open'));
  await tester.pumpAndSettle();
  expect(_key('palette-import-field'), findsOneWidget);
  // The import sheet took the place of the saved palettes sheet.
  expect(find.byType(SavedPalettesSheet), findsNothing);
}

Future<void> _importText(WidgetTester tester, String text) async {
  await tester.enterText(_key('palette-import-field'), text);
  await tester.pumpAndSettle();
  await tester.tap(_key('palette-import-load'));
  await tester.pumpAndSettle();
}

/// A store that always has a review dialog and counts how often it is asked.
class _FakeStore implements StoreReviewer {
  int requests = 0;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<void> requestReview() async => requests++;

  @override
  Future<void> openStoreListing() async {}
}

void main() {
  for (final String text in ['120', '120, 120', '120, UNKNOWN999', '120, 0']) {
    testWidgets(
      'a single recognised code is rejected without replacing the palette: $text',
      (tester) async {
        await pumpPalette(tester);
        await chooseBase(tester, 'B08');
        final before = _stripCodes(tester);
        await _openImport(tester);
        await _importText(tester, text);
        expect(find.text(l10n.paletteImportTooFew), findsOneWidget);
        expect(_key('palette-import-field'), findsOneWidget);
        expect(find.text(l10n.paletteImportDone(1)), findsNothing);
        await closeSheet(tester);
        expect(_stripCodes(tester), before);
        expect(_key('palette-changed'), findsNothing);
      },
    );
  }

  testWidgets(
    'tapping a saved strip loads exactly the same palette as its name',
    (tester) async {
      await pumpPalette(
        tester,
        setup: (scope) => scope.savedPalettes.save(
          SavedPalette(
            id: 'strip',
            name: 'Strip tap',
            baseCode: 'B08',
            baseName: 'Blue',
            mode: PaletteMode.customPalette,
            paletteSize: 3,
            createdAtEpochMs: 0,
            colorCodes: ['B08', 'B09', 'BV19'],
          ),
        ),
      );
      await openSavedPalettesSheet(tester);
      final Finder strip = find.descendant(
        of: _key('palette-load-strip-strip'),
        matching: find.byType(PaletteStrip),
      );
      // Tap the colour bar itself, above the code labels.
      await tester.tapAt(tester.getTopLeft(strip) + const Offset(24, 16));
      await tester.pumpAndSettle();
      expect(find.byType(SavedPalettesSheet), findsNothing);
      expect(_stripCodes(tester), ['B08', 'B09', 'BV19']);
      expect(find.text(l10n.paletteLoadedNotice('Strip tap')), findsOneWidget);
      await openSavedPalettesSheet(tester);
      await tester.tap(_key('palette-load-strip'));
      await tester.pumpAndSettle();
      expect(_stripCodes(tester), ['B08', 'B09', 'BV19']);
    },
  );

  testWidgets('a legacy blender base is replaced only in the working palette', (
    tester,
  ) async {
    final scope = await pumpPalette(
      tester,
      setup: (scope) async {
        await scope.savedPalettes.save(
          SavedPalette(
            id: 'legacy',
            name: 'Legacy',
            baseCode: '0',
            baseName: 'Blender',
            mode: PaletteMode.customPalette,
            paletteSize: 3,
            createdAtEpochMs: 0,
            colorCodes: ['B08', 'R16'],
          ),
        );
        await scope.savedPalettes.save(
          SavedPalette(
            id: 'insufficient',
            name: 'Insufficient',
            baseCode: '0',
            baseName: 'Blender',
            mode: PaletteMode.customPalette,
            paletteSize: 3,
            createdAtEpochMs: 0,
            colorCodes: ['B08'],
          ),
        );
        await scope.dried.add('ohuhu_oahu:R16');
      },
    );
    await openSavedPalettesSheet(tester);
    await tester.tap(_key('palette-load-legacy'));
    await tester.pumpAndSettle();
    expect(_stripCodes(tester), ['B08', 'R16']);
    expect(
      scope.savedPalettes.all.firstWhere((p) => p.id == 'legacy').baseCode,
      '0',
    );
    await openSavedPalettesSheet(tester);
    await tester.tap(_key('palette-load-insufficient'));
    await tester.pumpAndSettle();
    expect(_stripCodes(tester), ['B08', 'R16']);
    expect(find.text(l10n.errNoAvailableColors), findsOneWidget);
  });

  testWidgets(
    'v2 imports shared codes from different brands without losing a colour',
    (tester) async {
      await pumpPalette(
        tester,
        setup: (scope) async {
          await scope.settings.setOwnedMarkerCodes({'decotime:120'});
          await scope.settings.setScope(BrandScope.mixedBrands);
        },
      );
      await _openImport(tester);
      await _importText(
        tester,
        'inklab:palette:v2:ohuhu_oahu:120,decotime:120,ohuhu_oahu:B08',
      );
      expect(_stripCodes(tester), ['Ohuhu 120', 'DecoTime 120', 'Ohuhu B08']);
      await tapResultItem(tester, 'palette-diary');
      expect(
        tester
            .widget<ArtworkEntryPage>(find.byType(ArtworkEntryPage))
            .initialMarkerIds,
        ['ohuhu_oahu:120', 'decotime:120', 'ohuhu_oahu:B08'],
      );
    },
  );
  testWidgets(
    'a mixed palette shares the v2 line with every brand and reads back',
    (tester) async {
      final FakeShareSink sink = FakeShareSink();
      await pumpPalette(
        tester,
        shareSink: sink,
        setup: (scope) async {
          await scope.settings.setOwnedMarkerCodes({
            'decotime:91',
            'decotime:92',
          });
          await scope.settings.setScope(BrandScope.mixedBrands);
        },
      );
      await chooseBase(tester, '91', brand: MarkerBrand.decoTime);
      final List<String> codes = _stripCodes(tester);
      expect(codes.first, 'DecoTime 91');
      expect(codes.any((c) => c.startsWith('Ohuhu ')), isTrue);

      await tapResultItem(tester, 'palette-share-text');
      final String text = sink.sharedPlainTexts.single;
      final List<String> lines = text.split('\n');
      expect(
        lines.first,
        l10n.paletteTextHeader(
          'DecoTime + Ohuhu',
          l10n.modeLabel(PaletteMode.recommended),
        ),
      );
      expect(lines.sublist(1, 1 + codes.length), <Matcher>[
        for (final String code in codes) startsWith('$code · '),
      ]);
      expect(lines.last, startsWith('inklab:palette:v2:decotime:91,'));
      expect(lines.last, contains(',ohuhu_oahu:'));

      await _openImport(tester);
      await _importText(tester, text);
      expect(_stripCodes(tester), codes);
    },
  );
  testWidgets(
    'a v1 palette of custom markers reads as an unknown brand while they '
    'are off',
    (tester) async {
      MarkerBrand.debugOfferCustom = false;
      addTearDown(() => MarkerBrand.debugOfferCustom = null);
      await pumpPalette(tester);
      await _openImport(tester);
      await _importText(tester, 'inklab:palette:v1:custom:3572,193');
      expect(find.text(l10n.paletteImportOtherBrand('custom')), findsOneWidget);
      expect(find.textContaining('Custom markers'), findsNothing);
    },
  );
  testWidgets(
    'with Mix my brands a v1 palette of another brand the user owns loads',
    (tester) async {
      await pumpPalette(
        tester,
        setup: (scope) async {
          await scope.settings.setOwnedMarkerCodes({
            'decotime:91',
            'decotime:92',
          });
          await scope.settings.setScope(BrandScope.mixedBrands);
        },
      );
      await _openImport(tester);
      // A brand the user owns nothing of is still another brand.
      await _importText(tester, 'inklab:palette:v1:copic:E08,E09');
      expect(find.text(l10n.paletteImportOtherBrand('Copic')), findsOneWidget);
      await _importText(tester, 'inklab:palette:v1:decotime:91,92');
      expect(_stripCodes(tester), ['DecoTime 91', 'DecoTime 92']);
    },
  );
  testWidgets(
    'a saved mixed palette keeps its brands after returning to single scope',
    (tester) async {
      await pumpPalette(
        tester,
        setup: (scope) => scope.savedPalettes.save(
          SavedPalette(
            id: 'mixed',
            name: 'Mixed',
            baseCode: 'ohuhu_oahu:120',
            baseName: 'Black',
            mode: PaletteMode.customPalette,
            paletteSize: 3,
            createdAtEpochMs: 0,
            colorCodes: ['ohuhu_oahu:120', 'decotime:120', 'ohuhu_oahu:B08'],
          ),
        ),
      );
      await openSavedPalettesSheet(tester);
      // In the list, each code under its brand.
      final PaletteStrip row = tester.widget<PaletteStrip>(
        find.descendant(
          of: _key('palette-saved-list'),
          matching: find.byType(PaletteStrip),
        ),
      );
      expect(row.labels, ['120', '120', 'B08']);
      expect(row.brandLabels, ['Ohuhu', 'DecoTime', 'Ohuhu']);
      await tester.tap(_key('palette-load-mixed'));
      await tester.pumpAndSettle();
      expect(_stripCodes(tester), ['Ohuhu 120', 'DecoTime 120', 'Ohuhu B08']);
    },
  );
  testWidgets(
    'a v2 text never brings in markers of a brand that is not in use',
    (tester) async {
      // One brand in use, and the user even owns the other brand's marker:
      // without "Mix my brands" it is still not a brand in use.
      final scope = await pumpPalette(
        tester,
        ownedMarkerCodes: {'decotime:120'},
      );
      await _openImport(tester);
      // Every marker is of another brand: refused, like a v1 line of it.
      await _importText(tester, 'inklab:palette:v2:decotime:120,copic:E08');
      expect(
        find.text(l10n.paletteImportOtherBrand('DecoTime + Copic')),
        findsOneWidget,
      );
      expect(find.byType(PaletteStrip), findsNothing);
      // Mixed with markers of the brand in use: those load, the others are
      // named as not loaded, with their brand.
      await _importText(
        tester,
        'inklab:palette:v2:ohuhu_oahu:120,decotime:120,ohuhu_oahu:B08',
      );
      expect(_key('palette-import-field'), findsNothing);
      expect(_stripCodes(tester), ['120', 'B08']);
      expect(
        find.text(
          '${l10n.paletteImportDone(2)} '
          '${l10n.paletteImportUnknown('DecoTime 120')}',
        ),
        findsOneWidget,
      );
      // The brands in use did not widen: Copic is still left out, and with
      // "Mix my brands" DecoTime is now a brand in use.
      await scope.settings.setScope(BrandScope.mixedBrands);
      await tester.pumpAndSettle();
      await _openImport(tester);
      await _importText(
        tester,
        'inklab:palette:v2:ohuhu_oahu:120,decotime:120,copic:E08',
      );
      expect(_stripCodes(tester), ['Ohuhu 120', 'DecoTime 120']);
      expect(
        find.text(
          '${l10n.paletteImportDone(2)} '
          '${l10n.paletteImportUnknown('Copic E08')}',
        ),
        findsOneWidget,
      );
    },
  );
  testWidgets('a code that was not loaded is named cut to a few characters', (
    tester,
  ) async {
    await pumpPalette(tester);
    await _openImport(tester);
    final String long = 'Z${'9' * 40}';
    await _importText(tester, 'inklab:palette:v1:ohuhu_oahu:B08,B09,$long');
    expect(find.textContaining(long), findsNothing);
    expect(
      find.text(
        '${l10n.paletteImportDone(2)} '
        '${l10n.paletteImportUnknown('Z${'9' * 15}…')}',
      ),
      findsOneWidget,
    );
  });
  testWidgets(
    'keeping the palette on screen keeps the import sheet and its text',
    (tester) async {
      await pumpPalette(tester);
      await chooseBase(tester, 'B08');
      await toggleRowLock(tester, rowCodes(tester).first);
      final List<String> before = _stripCodes(tester);
      await _openImport(tester);
      await _importText(tester, 'inklab:palette:v1:ohuhu_oahu:120,BV19');
      // The lock would be lost: the question opens over the sheet.
      expect(find.text(l10n.paletteReplaceTitle), findsOneWidget);
      await tester.tap(find.text(l10n.settingsCancel));
      await tester.pumpAndSettle();
      // Nothing changed, and the sheet is still there with the text.
      expect(_key('palette-import-field'), findsOneWidget);
      expect(
        tester.widget<TextField>(_key('palette-import-field')).controller!.text,
        'inklab:palette:v1:ohuhu_oahu:120,BV19',
      );
      expect(_key('palette-import-error'), findsNothing);
      // Agreeing loads it and closes the sheet.
      await tester.tap(_key('palette-import-load'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.paletteReplaceButton));
      await tester.pumpAndSettle();
      expect(_key('palette-import-field'), findsNothing);
      expect(_stripCodes(tester), ['120', 'BV19']);
      expect(_stripCodes(tester), isNot(before));
    },
  );
  setUpAll(loadAppFonts);

  group('Palette: Share as text', () {
    testWidgets('shares the readable list and the compact line', (
      WidgetTester tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      await pumpPalette(tester, shareSink: sink);
      await chooseBase(tester, 'B08');
      final List<String> codes = _stripCodes(tester);

      await tapResultItem(tester, 'palette-share-text');

      expect(sink.sharedPlainTexts, hasLength(1));
      expect(sink.shared, isEmpty, reason: 'no image is shared');
      final List<String> lines = sink.sharedPlainTexts.single.split('\n');
      final String header = l10n.paletteTextHeader(
        'Ohuhu',
        l10n.modeLabel(PaletteMode.recommended),
      );
      expect(lines.first, header);
      expect(sink.subjects.single, header);
      // One line per marker: code · name · role. The base comes first.
      expect(lines.sublist(1, 1 + codes.length), <Matcher>[
        for (final String code in codes) startsWith('$code · '),
      ]);
      expect(lines[1], endsWith(' · ${l10n.roleLabel('Base')}'));
      // A blank line, then the compact line last.
      expect(lines[1 + codes.length], '');
      expect(
        lines.last,
        'inklab:palette:v1:ohuhu_oahu:${codes.map(Uri.encodeComponent).join(',')}',
      );
      expect(lines, hasLength(codes.length + 3));
    });

    testWidgets('the text reads back as the palette that was shared', (
      WidgetTester tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      await pumpPalette(tester, shareSink: sink);
      await chooseBase(tester, 'B08');
      final List<String> codes = _stripCodes(tester);
      final List<String> colors = _stripColors(tester);
      await tapResultItem(tester, 'palette-share-text');

      // Start again on an empty page and import the shared message.
      await tapResultItem(tester, 'palette-clear');
      expect(_key('palette-overflow'), findsNothing);
      await _openImport(tester);
      await _importText(tester, sink.sharedPlainTexts.single);

      expect(_key('palette-import-field'), findsNothing);
      expect(_stripCodes(tester), codes);
      expect(_stripColors(tester), colors);
      expect(find.text(l10n.paletteImportDone(codes.length)), findsOneWidget);
    });

    testWidgets('a failing share sheet shows the share error', (
      WidgetTester tester,
    ) async {
      final FakeShareSink sink = FakeShareSink(fail: true);
      await pumpPalette(tester, shareSink: sink);
      await chooseBase(tester, 'B08');

      await tapResultItem(tester, 'palette-share-text');

      expect(_key('palette-share-failed'), findsOneWidget);
    });

    testWidgets('shares true colours codes even with a preview on', (
      WidgetTester tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      await pumpPalette(tester, shareSink: sink);
      await chooseBase(tester, 'B08');
      final List<String> codes = _stripCodes(tester);

      await tapResultItem(tester, 'palette-vision-open');
      await tester.tap(
        find.descendant(
          of: _key('palette-vision'),
          matching: find.text(l10n.matchValuesButton),
        ),
      );
      await tester.pumpAndSettle();
      await closeSheet(tester);
      await tapResultItem(tester, 'palette-share-text');

      expect(PaletteText.parse(sink.sharedPlainTexts.single).codes, codes);
    });
  });

  group('Palette: Import from text', () {
    testWidgets('is offered in the saved palettes sheet', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await openSavedPalettesSheet(tester);
      expect(_key('palette-import-open'), findsOneWidget);
    });

    testWidgets('loads the compact line as a custom palette', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await _openImport(tester);
      await _importText(
        tester,
        'Check my palette!\ninklab:palette:v1:ohuhu_oahu:B08,R16,Y02\n',
      );

      expect(_key('palette-import-field'), findsNothing);
      expect(_stripCodes(tester), <String>['B08', 'R16', 'Y02']);
      expect(find.text(l10n.paletteImportDone(3)), findsOneWidget);
      // The subtitle counts the base too: the same 3 as the notice says.
      expect(find.text(l10n.paletteSubtitleCustom(3)), findsOneWidget);
      expect(find.text(l10n.paletteResultTitle(3)), findsOneWidget);
      // It is a custom palette: the page says so and can save it.
      expect(
        find.text(l10n.modeLabel(PaletteMode.customPalette)),
        findsOneWidget,
      );
      expect(_key('palette-save'), findsOneWidget);
    });

    testWidgets('a blender is skipped before choosing the imported base', (
      tester,
    ) async {
      await pumpPalette(tester);
      await _openImport(tester);
      await _importText(tester, 'inklab:palette:v1:ohuhu_oahu:0,R16,B08');
      expect(_stripCodes(tester), ['R16', 'B08']);
      expect(find.textContaining(l10n.paletteImportDone(2)), findsOneWidget);
      expect(
        find.textContaining(l10n.paletteImportUnknown('0')),
        findsOneWidget,
      );
    });

    testWidgets('Clear leaves Custom and Undo restores its full result', (
      tester,
    ) async {
      await pumpPalette(tester);
      await _openImport(tester);
      await _importText(tester, 'B08,R16,Y02');
      final before = _stripCodes(tester);
      await tapResultItem(tester, 'palette-clear');
      expect(find.text(l10n.modeRecommended), findsOneWidget);
      expect(_key('palette-base-field'), findsOneWidget);
      expect(_key('palette-generate'), findsOneWidget);
      expect(find.byType(PaletteStrip), findsNothing);
      await tester.tap(find.text(l10n.paletteUndoButton));
      await tester.pumpAndSettle();
      expect(
        find.text(l10n.modeLabel(PaletteMode.customPalette)),
        findsOneWidget,
      );
      expect(_stripCodes(tester), before);
    });

    testWidgets('refusing Scenes keeps the Custom result and its lock', (
      tester,
    ) async {
      await pumpPalette(tester);
      await _openImport(tester);
      await _importText(tester, 'B08,R16,Y02');
      final before = _stripCodes(tester);
      await toggleRowLock(tester, 'R16');
      await choosePaletteType(tester, 'palette-scenario-toggle');
      expect(find.text(l10n.paletteReplaceTitle), findsOneWidget);
      await closeSheet(tester);
      expect(_stripCodes(tester), before);
      expect(find.byTooltip(l10n.paletteUnlockButton), findsOneWidget);
      expect(_key('palette-scene-field'), findsNothing);
    });

    testWidgets('Scenes replaces Custom and its type sheet has no check', (
      tester,
    ) async {
      await pumpPalette(tester);
      await _openImport(tester);
      await _importText(tester, 'B08,R16,Y02');
      final before = _stripCodes(tester);
      await openPaletteTypeSheet(tester);
      expect(_key('palette-mode-customPalette'), findsNothing);
      final selected = tester.widgetList<Semantics>(
        find.descendant(
          of: _key('palette-type-sheet'),
          matching: find.byType(Semantics),
        ),
      );
      expect(
        selected.any((semantics) => semantics.properties.selected == true),
        isFalse,
      );
      await closeSheet(tester);
      await choosePaletteType(tester, 'palette-scenario-toggle');
      expect(_key('palette-scene-field'), findsOneWidget);
      expect(_stripCodes(tester), isNot(before));
      await openPaletteTypeSheet(tester);
      await tester.tap(_key('palette-mode-recommended'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.modeRecommended), findsOneWidget);
    });

    testWidgets('loads a plain list of codes for the current brand', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await _openImport(tester);
      await _importText(tester, 'b08, r16\n Y02');

      expect(_stripCodes(tester), <String>['B08', 'R16', 'Y02']);
    });

    testWidgets('loads the readable lines of a shared palette', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await _openImport(tester);
      await _importText(
        tester,
        'Ink Lab palette · Ohuhu · Recommended\n'
        'B08 · Anything · Base\n'
        'R16 · Whatever · Accent\n',
      );

      expect(_stripCodes(tester), <String>['B08', 'R16']);
    });

    testWidgets('reports the codes it does not know and loads the rest', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await _openImport(tester);
      await _importText(tester, 'B08, ZZ99, R16, Q777');

      expect(_stripCodes(tester), <String>['B08', 'R16']);
      expect(
        find.text(
          '${l10n.paletteImportDone(2)} '
          '${l10n.paletteImportUnknown('ZZ99, Q777')}',
        ),
        findsOneWidget,
      );
    });

    testWidgets('says that a repeated code was counted once', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await _openImport(tester);
      await _importText(tester, 'B08, R16, b08, ZZ99');

      expect(_stripCodes(tester), <String>['B08', 'R16']);
      expect(
        find.text(
          '${l10n.paletteImportDone(2)} '
          '${l10n.paletteImportUnknown('ZZ99')} '
          '${l10n.paletteImportRepeated}',
        ),
        findsOneWidget,
      );
      expect(find.text(l10n.paletteSubtitleCustom(2)), findsOneWidget);
    });

    testWidgets('says so when the text has no codes, and keeps the sheet', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await _openImport(tester);
      await _importText(tester, 'just some words');

      expect(find.text(l10n.paletteImportNothing), findsOneWidget);
      expect(_key('palette-import-field'), findsOneWidget);
      // Typing again clears the error.
      await tester.enterText(_key('palette-import-field'), 'B08');
      await tester.pumpAndSettle();
      expect(find.text(l10n.paletteImportNothing), findsNothing);
    });

    testWidgets('says so when none of the codes is a marker of the brand', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await _openImport(tester);
      await _importText(tester, 'ZZ99, Q777');

      expect(
        find.text(l10n.paletteImportNoneKnown('Ohuhu', 'ZZ99, Q777')),
        findsOneWidget,
      );
      expect(_key('palette-import-field'), findsOneWidget);
    });

    testWidgets(
      'with the mix on, unknown codes are not blamed on the active brand',
      (WidgetTester tester) async {
        await pumpPalette(
          tester,
          setup: (AppScope scope) async {
            await scope.settings.setOwnedMarkerCodes(<String>{
              'decotime:91',
              'decotime:92',
            });
            await scope.settings.setScope(BrandScope.mixedBrands);
          },
        );
        await _openImport(tester);
        // A plain list is read as a marker of any of the user's brands.
        await _importText(tester, 'ZZ99, Q777');
        expect(
          find.text(l10n.paletteImportNoneKnownMixed('ZZ99, Q777')),
          findsOneWidget,
        );
        // A version 2 line that names both brands.
        await _importText(
          tester,
          'inklab:palette:v2:ohuhu_oahu:ZZ99,decotime:Q777',
        );
        expect(
          find.text(
            l10n.paletteImportNoneKnownMixed('Ohuhu ZZ99, DecoTime Q777'),
          ),
          findsOneWidget,
        );
        // One brand only, and not the active one: that brand is named.
        await _importText(tester, 'inklab:palette:v2:decotime:ZZ99');
        expect(
          find.text(l10n.paletteImportNoneKnown('DecoTime', 'DecoTime ZZ99')),
          findsOneWidget,
        );
        await _importText(tester, 'inklab:palette:v1:decotime:ZZ99');
        expect(
          find.text(l10n.paletteImportNoneKnown('DecoTime', 'ZZ99')),
          findsOneWidget,
        );
        expect(_key('palette-import-field'), findsOneWidget);
      },
    );

    testWidgets('opens in place of the saved palettes sheet', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await openSavedPalettesSheet(tester);
      expect(find.byType(SavedPalettesSheet), findsOneWidget);
      await tester.tap(_key('palette-import-open'));
      await tester.pumpAndSettle();
      // One sheet, the import one: the list it was opened from is closed,
      // not left open underneath.
      expect(find.byType(SavedPalettesSheet), findsNothing);
      expect(find.byType(InkSheet), findsOneWidget);
      expect(_key('palette-import-field'), findsOneWidget);
      // Loading closes it and nothing is left over the page.
      await _importText(tester, 'B08, B09');
      expect(find.byType(InkSheet), findsNothing);
      expect(_stripCodes(tester), <String>['B08', 'B09']);
    });

    testWidgets('refuses a palette of another brand', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await _openImport(tester);
      await _importText(tester, 'inklab:palette:v1:copic:E08,E09');

      expect(find.text(l10n.paletteImportOtherBrand('Copic')), findsOneWidget);
      expect(_key('palette-import-field'), findsOneWidget);
    });

    testWidgets('imports a palette of the brand that is in use', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester, brand: MarkerBrand.copic);
      await _openImport(tester);
      await _importText(tester, 'inklab:palette:v1:copic:E08,E09,0');

      expect(_stripCodes(tester), <String>['E08', 'E09']);
      expect(
        find.textContaining(l10n.paletteImportUnknown('0')),
        findsOneWidget,
      );
    });

    testWidgets('the Load button waits for some text', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await _openImport(tester);
      FilledButton load() => tester.widget<FilledButton>(
        find.descendant(
          of: _key('palette-import-load'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(load().onPressed, isNull);
      await tester.enterText(_key('palette-import-field'), 'B08');
      await tester.pumpAndSettle();
      expect(load().onPressed, isNotNull);
    });

    testWidgets('Paste reads the clipboard, only on a tap', (
      WidgetTester tester,
    ) async {
      int reads = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.getData') {
            reads++;
            return <String, Object?>{'text': 'B08 R16'};
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pumpPalette(tester);
      await _openImport(tester);
      expect(reads, 0);

      await tester.tap(_key('palette-import-paste'));
      await tester.pumpAndSettle();

      expect(reads, 1);
      expect(
        tester.widget<TextField>(_key('palette-import-field')).controller!.text,
        'B08 R16',
      );
      await tester.tap(_key('palette-import-load'));
      await tester.pumpAndSettle();
      expect(_stripCodes(tester), <String>['B08', 'R16']);
    });

    testWidgets('the field and Paste keep only what the parser reads', (
      WidgetTester tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async => call.method == 'Clipboard.getData'
            ? <String, Object?>{'text': 'B08 ${'x' * 6000}'}
            : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pumpPalette(tester);
      await _openImport(tester);
      String field() => tester
          .widget<TextField>(_key('palette-import-field'))
          .controller!
          .text;

      // One character more than the parser reads, so it can tell a text
      // that was cut and leave out the code the cut fell in.
      await tester.enterText(_key('palette-import-field'), 'y' * 5000);
      await tester.pumpAndSettle();
      expect(field().length, PaletteText.maxLength + 1);

      await tester.tap(_key('palette-import-paste'));
      await tester.pumpAndSettle();
      expect(field().length, PaletteText.maxLength + 1);
      expect(field(), startsWith('B08 '));
      // No character counter is drawn under the field.
      expect(
        find.text('${PaletteText.maxLength}/${PaletteText.maxLength}'),
        findsNothing,
      );
    });

    testWidgets('an empty clipboard leaves the field alone', (
      WidgetTester tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pumpPalette(tester);
      await _openImport(tester);
      await tester.enterText(_key('palette-import-field'), 'B08');
      await tester.tap(_key('palette-import-paste'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(_key('palette-import-field')).controller!.text,
        'B08',
      );
    });
  });

  group('Palette: Easel mode and Values from the menu', () {
    testWidgets('opens the palette on screen and keeps the screen awake', (
      WidgetTester tester,
    ) async {
      final FakeScreenAwake awake = FakeScreenAwake();
      await pumpPalette(tester, screenAwake: awake);
      await chooseBase(tester, 'B08');
      final List<String> codes = _stripCodes(tester);

      await tapResultItem(tester, 'palette-easel-open');

      expect(find.byKey(PaletteEaselPage.pageKey), findsOneWidget);
      expect(awake.calls, <String>['enable']);
      for (int i = 0; i < codes.length; i++) {
        expect(
          tester.widget<Text>(_key('palette-easel-code-$i')).data,
          codes[i],
        );
      }
      expect(find.text(l10n.roleLabel('Base').toUpperCase()), findsOneWidget);

      await tester.tap(_key('palette-easel-exit'));
      await tester.pumpAndSettle();
      expect(find.byKey(PaletteEaselPage.pageKey), findsNothing);
      expect(awake.calls, <String>['enable', 'disable']);
      // The palette is where it was.
      expect(_stripCodes(tester), codes);
    });

    testWidgets('keeps the Values preview chosen on the page', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester, screenAwake: FakeScreenAwake());
      await chooseBase(tester, 'B08');
      final List<String> normal = _stripColors(tester);

      await tapResultItem(tester, 'palette-vision-open');
      await tester.tap(
        find.descendant(
          of: _key('palette-vision'),
          matching: find.text(l10n.matchValuesButton),
        ),
      );
      await tester.pumpAndSettle();
      // The strip is drawn in values.
      expect(_stripColors(tester), <String>[
        for (final String hex in normal) ValueView.greyHex(hex),
      ]);
      await closeSheet(tester);

      await tapResultItem(tester, 'palette-easel-open');
      expect(find.text(l10n.matchValuesButton), findsOneWidget);
      final Color fill =
          (tester.widget<DecoratedBox>(_key('palette-easel-tile-0')).decoration
                  as BoxDecoration)
              .color!;
      expect(fill.r, fill.g);
      expect(fill.g, fill.b);
    });

    testWidgets('Values is offered right after Normal in the sheet', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await chooseBase(tester, 'B08');
      await tapResultItem(tester, 'palette-vision-open');

      // Reading order: top to bottom, then left to right.
      (double, double) at(String key) {
        final Offset o = tester.getTopLeft(_key(key));
        return (o.dy, o.dx);
      }

      int compare((double, double) a, (double, double) b) =>
          a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2);
      expect(
        compare(at('palette-vision-normal'), at('palette-vision-values')),
        lessThan(0),
      );
      expect(
        compare(at('palette-vision-values'), at('palette-vision-protanopia')),
        lessThan(0),
      );
    });

    testWidgets('Values and a deficiency exclude each other', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await chooseBase(tester, 'B08');
      final List<String> normal = _stripColors(tester);
      await tapResultItem(tester, 'palette-vision-open');

      // The Values chip is wrapped (its key is on the wrapper); the others
      // carry the key themselves.
      InkChip chip(String key) {
        final Widget w = tester.widget(_key(key));
        return w is InkChip
            ? w
            : tester.widget<InkChip>(
                find.descendant(of: _key(key), matching: find.byType(InkChip)),
              );
      }

      await tester.tap(_key('palette-vision-values'));
      await tester.pumpAndSettle();
      expect(chip('palette-vision-values').selected, isTrue);
      expect(chip('palette-vision-normal').selected, isFalse);
      expect(_stripColors(tester), <String>[
        for (final String hex in normal) ValueView.greyHex(hex),
      ]);
      expect(_key('palette-vision-note'), findsOneWidget);

      // A deficiency takes the preview over from Values.
      await tester.tap(_key('palette-vision-protanopia'));
      await tester.pumpAndSettle();
      expect(chip('palette-vision-values').selected, isFalse);
      expect(chip('palette-vision-protanopia').selected, isTrue);
      expect(_stripColors(tester), <String>[
        for (final String hex in normal)
          ColorVision.simulate(hex, ColorVisionType.protanopia),
      ]);

      // Values again, then off with its own chip: back to normal.
      await tester.tap(_key('palette-vision-values'));
      await tester.pumpAndSettle();
      await tester.tap(_key('palette-vision-values'));
      await tester.pumpAndSettle();
      expect(chip('palette-vision-normal').selected, isTrue);
      expect(_stripColors(tester), normal);
      expect(_key('palette-vision-note'), findsNothing);
    });

    testWidgets('Values greys the paint-order rows too', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester);
      await chooseBase(tester, 'B08');
      await tapResultItem(tester, 'palette-vision-open');
      await tester.tap(_key('palette-vision-values'));
      await tester.pumpAndSettle();
      await closeSheet(tester);

      // The paint order starts folded: open it, then look at its dots.
      await tester.ensureVisible(_key('palette-paint-order'));
      await tester.tap(_key('palette-paint-order'));
      await tester.pumpAndSettle();
      final List<Color> dots = <Color>[
        for (final Container c in tester.widgetList<Container>(
          find.descendant(
            of: _key('palette-paint-order'),
            matching: find.byWidgetPredicate(
              (Widget w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration! as BoxDecoration).shape == BoxShape.circle,
            ),
          ),
        ))
          (c.decoration! as BoxDecoration).color!,
      ];
      expect(dots, isNotEmpty);
      for (final Color dot in dots) {
        expect(dot.r, dot.g);
        expect(dot.g, dot.b);
      }
    });
  });

  group('Palette: review prompt policy', () {
    final today = DateTime(2026, 11, 13);
    Future<void> seedReview(AppScope scope) => scope.settings.setReviewState(
      ReviewState(firstLaunch: DateTime(2026, 11, 3), openDays: 5),
    );

    Future<void> saveAs(WidgetTester tester, String name) async {
      await tester.ensureVisible(_key('palette-save'));
      await tester.pumpAndSettle();
      await tester.tap(_key('palette-save'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('palette-name-field'), name);
      await tester.tap(_key('palette-save-confirm'));
      await tester.pumpAndSettle();
    }

    testWidgets('an eligible save asks once for the version', (tester) async {
      final store = _FakeStore();
      final scope = await pumpPalette(
        tester,
        storeReviewer: store,
        reviewClock: () => today,
        setup: seedReview,
      );
      await chooseBase(tester, 'B08');
      await saveAs(tester, 'One');
      expect(store.requests, 1);
      expect(scope.settings.reviewState.requestCount, 1);
      await choosePaletteType(tester, 'palette-mode-complementary');
      await saveAs(tester, 'Two');
      expect(store.requests, 1);
    });

    testWidgets('a palette in any brand is own work', (tester) async {
      final store = _FakeStore();
      final scope = await pumpPalette(
        tester,
        storeReviewer: store,
        reviewClock: () => today,
        setup: (scope) async {
          await seedReview(scope);
          await scope.savedPalettes.save(
            SavedPalette(
              id: 'c1',
              brandId: 'copic',
              name: 'Copic one',
              baseCode: 'E08',
              baseName: 'Base',
              mode: PaletteMode.triad,
              paletteSize: 3,
              createdAtEpochMs: 1,
              colorCodes: const ['E08', 'E09'],
            ),
          );
        },
      );
      await scope.reviewPrompt!.onSuccess();
      expect(store.requests, 1);
    });

    testWidgets('a scope without a store just saves', (tester) async {
      final scope = await pumpPalette(tester);
      await chooseBase(tester, 'B08');
      await saveAs(tester, 'One');
      expect(
        scope.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu),
        hasLength(1),
      );
      expect(scope.settings.reviewState.requestCount, 0);
    });

    testWidgets('a fresh installation does not ask after a save', (
      tester,
    ) async {
      final store = _FakeStore();
      final scope = await pumpPalette(
        tester,
        storeReviewer: store,
        reviewClock: () => today,
      );
      await chooseBase(tester, 'B08');
      await saveAs(tester, 'One');
      expect(
        scope.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu),
        hasLength(1),
      );
      expect(store.requests, 0);
      expect(scope.settings.reviewState.requestCount, 0);
    });
  });
}
