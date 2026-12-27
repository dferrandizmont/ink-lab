import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/recipe_codes.dart';
import 'package:ink_lab/ui/pages/tools/collection_transfer_page.dart';
import 'package:ink_lab/ui/pages/tools/recipe_translate_page.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';
import 'tools_test_support.dart';

Future<void> typeCodes(WidgetTester tester, String text) async {
  await tester.enterText(key('recipe-codes'), text);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  group('RecipeTranslatePage', () {
    testWidgets('starts on Copic with an empty result and disabled buttons', (
      WidgetTester tester,
    ) async {
      await pumpTools(tester, const RecipeTranslatePage());
      expect(
        find.descendant(of: key('recipe-brand'), matching: find.text('Copic')),
        findsOneWidget,
      );
      expect(key('recipe-empty'), findsOneWidget);
      expect(tester.widget<InkButton>(key('recipe-copy')).onPressed, isNull);
      expect(tester.widget<InkButton>(key('recipe-share')).onPressed, isNull);
    });

    testWidgets('a Copic recipe turns into the closest markers you own', (
      WidgetTester tester,
    ) async {
      await pumpTools(tester, const RecipeTranslatePage());
      await typeCodes(tester, 'E00, E21, R20');
      expect(key('recipe-empty'), findsNothing);
      for (final String code in <String>['E00', 'E21', 'R20']) {
        final Finder card = key('recipe-line-$code');
        expect(card, findsOneWidget, reason: code);
        // The source marker is a real Copic one (it has a name), and the
        // collection offers a match with a quality.
        expect(
          find.descendant(
            of: card,
            matching: find.text(l10n.toolsTranslateUnknown('Copic')),
          ),
          findsNothing,
          reason: code,
        );
        expect(
          find.descendant(
            of: card,
            matching: find.text(l10n.toolsTranslateMine.toUpperCase()),
          ),
          findsOneWidget,
        );
      }
      // The user owns E00, E21 and R20 of Copic themselves: nearly exact.
      final Finder e00 = key('recipe-line-E00');
      expect(
        find.descendant(
          of: e00,
          matching: find.byKey(const ValueKey<String>('recipe-mine')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: e00,
          matching: find.textContaining(l10n.matchQualityExcellent),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: e00, matching: find.textContaining('ΔE 0')),
        findsOneWidget,
      );
    });

    testWidgets('the colourless blender is named, never translated', (
      WidgetTester tester,
    ) async {
      await pumpTools(tester, const RecipeTranslatePage());
      await typeCodes(tester, '0');
      final Finder card = key('recipe-line-0');
      expect(
        find.descendant(of: card, matching: find.text(l10n.customBlenderLabel)),
        findsOneWidget,
      );
      for (final String k in <String>[
        'recipe-mine',
        'recipe-range',
        'recipe-missing',
      ]) {
        expect(
          find.descendant(of: card, matching: find.byKey(ValueKey<String>(k))),
          findsNothing,
          reason: k,
        );
      }
      expect(
        recipeTranslationText(l10n, MarkerBrand.copic, <RecipeLine>[
          RecipeLine(
            code: '0',
            source: MarkerColor(
              brandId: 'copic',
              newCode: '0',
              newName: 'Colorless Blender',
              oldCode: '0',
              oldName: 'Colorless Blender',
              hex: 'ffffff',
              sets: const <String>[],
            ),
          ),
        ]),
        '0 → ${l10n.customBlenderLabel}',
      );
    });

    testWidgets('commas, spaces, lines and bullets all work in the field', (
      WidgetTester tester,
    ) async {
      await pumpTools(tester, const RecipeTranslatePage());
      await typeCodes(tester, '• E00\n• E21 R20; B00');
      expect(key('recipe-line-E00'), findsOneWidget);
      expect(key('recipe-line-E21'), findsOneWidget);
      expect(key('recipe-line-R20'), findsOneWidget);
      expect(key('recipe-line-B00'), findsOneWidget);
    });

    testWidgets('a code the brand does not have is reported, not guessed', (
      WidgetTester tester,
    ) async {
      await pumpTools(tester, const RecipeTranslatePage());
      await typeCodes(tester, 'E00, ZZ99');
      final Finder unknown = key('recipe-line-ZZ99');
      expect(unknown, findsOneWidget);
      expect(
        find.descendant(
          of: unknown,
          matching: find.text(l10n.toolsTranslateUnknown('Copic')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: unknown,
          matching: find.byKey(const ValueKey<String>('recipe-mine')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: unknown,
          matching: find.byKey(const ValueKey<String>('recipe-missing')),
        ),
        findsNothing,
      );
    });

    testWidgets('a colour nothing you own comes close to says so', (
      WidgetTester tester,
    ) async {
      // Only a few light Copic markers: a deep colour has no stand-in.
      await pumpTools(
        tester,
        const RecipeTranslatePage(),
        settingsState: copicOnlySettings(),
      );
      await tester.tap(key('recipe-brand'));
      await tester.pumpAndSettle();
      await tester.tap(key('tools-brand-ohuhu_oahu'));
      await tester.pumpAndSettle();
      // B115 is a deep Ohuhu blue; the pale Copic collection has no stand-in.
      await typeCodes(tester, 'B115');
      final Finder card = key('recipe-line-B115');
      expect(
        find.descendant(
          of: card,
          matching: find.byKey(const ValueKey<String>('recipe-missing')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card,
          matching: find.text(l10n.toolsTranslateMissing),
        ),
        findsOneWidget,
      );
      // ...but the brand's own range has one: shown, marked "not owned".
      expect(
        find.descendant(
          of: card,
          matching: find.byKey(const ValueKey<String>('recipe-range')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card,
          matching: find.text(l10n.toolsTranslateNotOwned.toUpperCase()),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the brand is chosen in a sheet and the codes follow it', (
      WidgetTester tester,
    ) async {
      await pumpTools(tester, const RecipeTranslatePage());
      await typeCodes(tester, 'B115');
      expect(
        find.descendant(
          of: key('recipe-line-B115'),
          matching: find.text(l10n.toolsTranslateUnknown('Copic')),
        ),
        findsOneWidget,
        reason: 'B115 is not a Copic code',
      );
      await tester.tap(key('recipe-brand'));
      await tester.pumpAndSettle();
      expect(key('tools-brand-list'), findsOneWidget);
      await tester.tap(key('tools-brand-ohuhu_oahu'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: key('recipe-brand'), matching: find.text('Ohuhu')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: key('recipe-line-B115'),
          matching: find.text(l10n.toolsTranslateUnknown('Ohuhu')),
        ),
        findsNothing,
      );
    });

    testWidgets('the brand sheet lists every brand and ticks the current one', (
      WidgetTester tester,
    ) async {
      await pumpTools(tester, const RecipeTranslatePage());
      await tester.tap(key('recipe-brand'));
      await tester.pumpAndSettle();
      expect(key('tools-brand-copic'), findsOneWidget);
      final Finder list = find.descendant(
        of: key('tools-brand-list'),
        matching: find.byType(Scrollable),
      );
      // The list is long: scroll to its last brand, which is there too.
      await tester.scrollUntilVisible(
        key('tools-brand-${MarkerBrand.pickable.last.id}'),
        100,
        scrollable: list,
      );
      expect(
        key('tools-brand-${MarkerBrand.pickable.last.id}'),
        findsOneWidget,
      );
      // Custom markers are on (1.8.0): the brand sheet ends with them.
      expect(MarkerBrand.pickable.last, MarkerBrand.custom);
      expect(key('tools-brand-${MarkerBrand.custom.id}'), findsOneWidget);
    });

    testWidgets('the brand sheet leaves out custom markers when switched off', (
      WidgetTester tester,
    ) async {
      MarkerBrand.debugOfferCustom = false;
      addTearDown(() => MarkerBrand.debugOfferCustom = null);
      await pumpTools(tester, const RecipeTranslatePage());
      await tester.tap(key('recipe-brand'));
      await tester.pumpAndSettle();
      final Finder list = find.descendant(
        of: key('tools-brand-list'),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        key('tools-brand-${MarkerBrand.bundled.last.id}'),
        100,
        scrollable: list,
      );
      expect(key('tools-brand-${MarkerBrand.custom.id}'), findsNothing);
    });

    testWidgets('Copy puts the translated list on the clipboard', (
      WidgetTester tester,
    ) async {
      final List<String> copied = captureClipboard(tester);
      await pumpTools(tester, const RecipeTranslatePage());
      await typeCodes(tester, 'E00, ZZ99');
      await tester.tap(key('recipe-copy'));
      await tester.pumpAndSettle();
      expect(copied, hasLength(1));
      final List<String> lines = copied.single.split('\n');
      expect(lines, hasLength(2));
      expect(lines[0], startsWith('E00 → '));
      expect(lines[0], contains('ΔE 0'));
      expect(lines[0], contains(l10n.matchQualityExcellent));
      expect(lines[1], 'ZZ99 → ${l10n.toolsTranslateUnknown('Copic')}');
      expect(find.text(l10n.toolsListCopied), findsOneWidget);
    });

    testWidgets('Share hands the list to the share sheet as a text file', (
      WidgetTester tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      await pumpTools(tester, RecipeTranslatePage(shareSink: sink));
      await typeCodes(tester, 'E00, E21');
      await tester.tap(key('recipe-share'));
      await tester.pumpAndSettle();
      expect(sink.sharedTexts, hasLength(1));
      expect(sink.sharedTexts.single.name, 'ink-lab-recipe.txt');
      expect(sink.sharedTexts.single.text.split('\n'), hasLength(2));
    });

    testWidgets('a share that fails says so', (WidgetTester tester) async {
      await pumpTools(
        tester,
        RecipeTranslatePage(shareSink: FakeShareSink(fail: true)),
      );
      await typeCodes(tester, 'E00');
      await tester.tap(key('recipe-share'));
      await tester.pumpAndSettle();
      expect(key('recipe-share-failed'), findsOneWidget);
      expect(find.text(l10n.toolsShareFailed), findsOneWidget);
    });

    testWidgets('typing never moves the controls above the result', (
      WidgetTester tester,
    ) async {
      await pumpTools(tester, const RecipeTranslatePage());
      final Rect brand = tester.getRect(key('recipe-brand'));
      final Rect field = tester.getRect(key('recipe-codes'));
      final Rect copy = tester.getRect(key('recipe-copy'));
      await typeCodes(tester, 'E00\nE21\nR20\nB00\nB01\nC-3');
      expect(tester.getRect(key('recipe-brand')), brand);
      expect(tester.getRect(key('recipe-codes')), field);
      expect(tester.getRect(key('recipe-copy')), copy);
    });

    testWidgets(
      'the whole range is offered from the brand chosen in Settings',
      (WidgetTester tester) async {
        // Working with Copic: a Ohuhu recipe is suggested Copic markers.
        final AppScope scope = await pumpTools(
          tester,
          const RecipeTranslatePage(),
          settingsState: copicOnlySettings(),
        );
        expect(scope.settings.brand, MarkerBrand.copic);
        expect(
          find.descendant(
            of: key('recipe-brand'),
            matching: find.text('Ohuhu'),
          ),
          findsOneWidget,
          reason: 'the default is not the brand the user works with',
        );
      },
    );
  });

  group('recipeTranslationText', () {
    testWidgets('one line per code, with the not-owned marker flagged', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpTools(
        tester,
        const RecipeTranslatePage(),
        settingsState: copicOnlySettings(),
      );
      await tester.tap(key('recipe-brand'));
      await tester.pumpAndSettle();
      await tester.tap(key('tools-brand-ohuhu_oahu'));
      await tester.pumpAndSettle();
      final List<String> copied = captureClipboard(tester);
      await typeCodes(tester, 'B115, QQ1');
      await tester.tap(key('recipe-copy'));
      await tester.pumpAndSettle();
      expect(scope.settings.brand, MarkerBrand.copic);
      final List<String> lines = copied.single.split('\n');
      expect(lines[0], startsWith('B115 → ${l10n.toolsTranslateMissing}'));
      expect(lines[0], contains(l10n.toolsTranslateNotOwned));
      expect(lines[1], startsWith('QQ1 → '));
    });
  });

  testWidgets('the code import never offers custom markers', (
    WidgetTester tester,
  ) async {
    MarkerBrand.debugOfferCustom = true;
    addTearDown(() => MarkerBrand.debugOfferCustom = null);
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope.inMemory(
        markers: diskMarkers(),
        child: const MaterialApp(
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          home: CollectionTransferPage(
            initialSection: CollectionTransferSection.import,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Finder row = find.byKey(const ValueKey<String>('transfer-brand'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    final Finder list = find.descendant(
      of: find.byKey(const ValueKey<String>('tools-brand-list')),
      matching: find.byType(Scrollable),
    );
    final Finder last = find.byKey(
      ValueKey<String>('tools-brand-${MarkerBrand.bundled.last.id}'),
    );
    await tester.scrollUntilVisible(last, 100, scrollable: list);
    await tester.drag(list, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey<String>('tools-brand-${MarkerBrand.custom.id}')),
      findsNothing,
    );
  });
}
