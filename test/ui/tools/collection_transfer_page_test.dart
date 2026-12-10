import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/tools/collection_snapshot.dart';
import 'package:ink_lab/ui/pages/tools/collection_transfer_page.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';
import 'tools_test_support.dart';

Future<void> typeCodes(WidgetTester tester, String text) async {
  await tester.enterText(key('transfer-codes'), text);
  await tester.pumpAndSettle();
}

Finder countIn(String group, String n) =>
    find.descendant(of: key(group), matching: find.text(n));

Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  group('export', () {
    testWidgets('says how many markers and brands are in the collection', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpTools(
        tester,
        const CollectionTransferPage(),
      );
      final CollectionSnapshot s = (await tester.runAsync(
        () => CollectionSnapshot.load(scope),
      ))!;
      expect(
        tester.widget<Text>(key('transfer-summary')).data,
        '${l10n.collectionMarkers(s.owned.length)} · ${l10n.toolsTransferBrands(3)}',
      );
    });

    testWidgets('with several brands it says how the total splits between '
        'them', (WidgetTester tester) async {
      final AppScope scope = await pumpTools(
        tester,
        const CollectionTransferPage(),
      );
      final CollectionSnapshot s = (await tester.runAsync(
        () => CollectionSnapshot.load(scope),
      ))!;
      final Map<MarkerBrand, int> counts = s.ownedCounts;
      expect(counts.keys.toList(), s.ownedBrands);
      expect(
        counts.values.fold<int>(0, (int a, int b) => a + b),
        s.owned.length,
      );
      expect(
        tester.widget<Text>(key('transfer-brands')).data,
        l10n.toolsTransferExportBrands(
          <String>[
            for (final MapEntry<MarkerBrand, int> e in counts.entries)
              '${e.key.label} ${e.value}',
          ].join(' · '),
        ),
      );
      expect(find.textContaining('Copic 7'), findsOneWidget);
    });

    testWidgets('with one brand there is nothing to split', (
      WidgetTester tester,
    ) async {
      await pumpTools(
        tester,
        const CollectionTransferPage(),
        settingsState: copicOnlySettings(),
      );
      expect(key('transfer-summary'), findsOneWidget);
      expect(key('transfer-brands'), findsNothing);
    });

    testWidgets('CSV: one row per owned marker, brand order, dried marked', (
      WidgetTester tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      await pumpTools(
        tester,
        CollectionTransferPage(shareSink: sink),
        settingsState: copicOnlySettings(),
        setup: (AppScope s) => s.dried.add('copic:E00'),
      );
      await tester.tap(key('transfer-csv'));
      await tester.pumpAndSettle();
      expect(sink.sharedTexts, hasLength(1));
      expect(sink.sharedTexts.single.name, 'ink-lab-markers.csv');
      final List<String> lines = sink.sharedTexts.single.text.trimRight().split(
        '\n',
      );
      expect(lines.first, 'brand,code,name,hex,ink');
      expect(lines.length, 4);
      expect(lines[1], startsWith('Copic,B00,'));
      expect(lines[1], endsWith(',ok'));
      expect(lines[2], startsWith('Copic,E00,'));
      expect(lines[2], endsWith(',dried'));
      expect(lines[3], startsWith('Copic,R20,'));
    });

    testWidgets('list: one line per brand, shared as a text file', (
      WidgetTester tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      await pumpTools(tester, CollectionTransferPage(shareSink: sink));
      await tester.tap(key('transfer-text'));
      await tester.pumpAndSettle();
      expect(sink.sharedTexts.single.name, 'ink-lab-markers.txt');
      final List<String> lines = sink.sharedTexts.single.text.split('\n');
      expect(lines, hasLength(3));
      expect(lines[0], startsWith('Ohuhu ('));
      expect(lines[1], startsWith('DecoTime (2): '));
      expect(lines[2], startsWith('Copic (7): '));
      expect(lines[2], contains('B00'));
    });

    testWidgets('copy puts the same list on the clipboard', (
      WidgetTester tester,
    ) async {
      final List<String> copied = captureClipboard(tester);
      await pumpTools(
        tester,
        const CollectionTransferPage(),
        settingsState: copicOnlySettings(),
      );
      await tester.tap(key('transfer-copy'));
      await tester.pumpAndSettle();
      expect(copied.single, 'Copic (3): B00, E00, R20');
      expect(find.text(l10n.toolsListCopied), findsOneWidget);
    });

    testWidgets('a share that fails says so', (WidgetTester tester) async {
      await pumpTools(
        tester,
        CollectionTransferPage(shareSink: FakeShareSink(fail: true)),
      );
      await tester.tap(key('transfer-csv'));
      await tester.pumpAndSettle();
      expect(key('transfer-share-failed'), findsOneWidget);
    });

    testWidgets(
      'with nothing owned the export buttons are off and the page says why',
      (WidgetTester tester) async {
        await pumpTools(
          tester,
          const CollectionTransferPage(),
          settingsState: emptySettings(),
        );
        for (final String id in <String>[
          'transfer-csv',
          'transfer-text',
          'transfer-copy',
        ]) {
          expect(
            tester.widget<InkButton>(key(id)).onPressed,
            isNull,
            reason: id,
          );
        }
        expect(find.text(l10n.collectionChartEmpty), findsOneWidget);
      },
    );
  });

  group('import', () {
    testWidgets(
      'previews new, already owned and unknown codes before anything changes',
      (WidgetTester tester) async {
        final AppScope scope = await pumpTools(
          tester,
          const CollectionTransferPage(),
        );
        final Set<String> before = scope.settings.settings.extraMarkerIds;
        expect(tester.widget<InkButton>(key('transfer-add')).onPressed, isNull);
        expect(find.text(l10n.toolsTransferAdd(0)), findsOneWidget);

        await scrollTo(tester, key('transfer-codes'));
        // B114 is in the Oahu 160 set the user owns; BV35 is not.
        await typeCodes(tester, 'B114, BV35, ZZ9');
        expect(countIn('transfer-new', '1'), findsOneWidget);
        expect(countIn('transfer-owned', '1'), findsOneWidget);
        expect(countIn('transfer-unknown', '1'), findsOneWidget);
        expect(find.text(l10n.toolsTransferAdd(1)), findsOneWidget);
        expect(
          scope.settings.settings.extraMarkerIds,
          before,
          reason: 'the preview changes nothing',
        );

        // The codes are inside their groups.
        await scrollTo(tester, key('transfer-new'));
        await tester.tap(key('transfer-new'));
        await tester.pumpAndSettle();
        expect(find.text('BV35'), findsOneWidget);
        await tester.tap(key('transfer-unknown'));
        await tester.pumpAndSettle();
        expect(find.text('ZZ9'), findsOneWidget);
      },
    );

    testWidgets(
      'confirming adds only the new markers, then the preview is clean',
      (WidgetTester tester) async {
        final AppScope scope = await pumpTools(
          tester,
          const CollectionTransferPage(),
        );
        await scrollTo(tester, key('transfer-codes'));
        await typeCodes(tester, 'B114\nBV35\nbv37');
        await scrollTo(tester, key('transfer-add'));
        await tester.tap(key('transfer-add'));
        await tester.pumpAndSettle();
        final Set<String> extras = scope.settings.settings.extraMarkerIds;
        expect(
          extras,
          containsAll(<String>['ohuhu_oahu:BV35', 'ohuhu_oahu:BV37']),
        );
        expect(
          extras,
          isNot(contains('ohuhu_oahu:B114')),
          reason: 'already owned through the set, not duplicated',
        );
        expect(find.text(l10n.toolsTransferAdded(2)), findsOneWidget);
        // The field is empty again and the button off.
        expect(
          tester.widget<TextField>(key('transfer-codes')).controller!.text,
          '',
        );
        expect(tester.widget<InkButton>(key('transfer-add')).onPressed, isNull);

        // Pasting the same list again finds everything already owned.
        await typeCodes(tester, 'BV35 BV37');
        expect(countIn('transfer-owned', '2'), findsOneWidget);
        expect(countIn('transfer-new', '0'), findsOneWidget);
      },
    );

    testWidgets('the brand is picked in a sheet and the codes are read in it', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpTools(
        tester,
        const CollectionTransferPage(),
      );
      await scrollTo(tester, key('transfer-brand'));
      await tester.tap(key('transfer-brand'));
      await tester.pumpAndSettle();
      await tester.tap(key('tools-brand-copic'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: key('transfer-brand'),
          matching: find.text('Copic'),
        ),
        findsOneWidget,
      );
      await scrollTo(tester, key('transfer-codes'));
      // E00 is a Copic marker the user owns, B02 is not owned, ZZ9 is unknown.
      await typeCodes(tester, 'E00, B02, ZZ9');
      expect(countIn('transfer-owned', '1'), findsOneWidget);
      expect(countIn('transfer-new', '1'), findsOneWidget);
      expect(countIn('transfer-unknown', '1'), findsOneWidget);
      await scrollTo(tester, key('transfer-add'));
      await tester.tap(key('transfer-add'));
      await tester.pumpAndSettle();
      expect(scope.settings.settings.extraMarkerIds, contains('copic:B02'));
      expect(
        scope.settings.brand,
        MarkerBrand.ohuhuOahu,
        reason: 'importing does not switch the brand of Settings',
      );
    });

    testWidgets('a hyphenated Copic code and a bulleted list are understood', (
      WidgetTester tester,
    ) async {
      await pumpTools(
        tester,
        const CollectionTransferPage(),
        settingsState: copicOnlySettings(),
      );
      await scrollTo(tester, key('transfer-codes'));
      await typeCodes(tester, '• C-3\n• C-5\n• 100');
      expect(countIn('transfer-new', '3'), findsOneWidget);
      expect(countIn('transfer-unknown', '0'), findsOneWidget);
    });

    testWidgets('junk tokens are counted as not recognised', (
      WidgetTester tester,
    ) async {
      await pumpTools(tester, const CollectionTransferPage());
      await scrollTo(tester, key('transfer-codes'));
      await typeCodes(
        tester,
        "${'Z' * 1000}\n<script>alert(1)</script>\n' OR '1'='1",
      );
      expect(countIn('transfer-unknown', '3'), findsOneWidget);
      expect(countIn('transfer-new', '0'), findsOneWidget);
      expect(tester.widget<InkButton>(key('transfer-add')).onPressed, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an empty or noisy field adds nothing', (
      WidgetTester tester,
    ) async {
      await pumpTools(tester, const CollectionTransferPage());
      await scrollTo(tester, key('transfer-codes'));
      await typeCodes(tester, ' ,, \n then ');
      expect(countIn('transfer-new', '0'), findsOneWidget);
      expect(tester.widget<InkButton>(key('transfer-add')).onPressed, isNull);
    });

    testWidgets('typing codes never moves the page above the field', (
      WidgetTester tester,
    ) async {
      await pumpTools(tester, const CollectionTransferPage());
      await scrollTo(tester, key('transfer-codes'));
      final Rect brand = tester.getRect(key('transfer-brand'));
      final Rect field = tester.getRect(key('transfer-codes'));
      final Rect added = tester.getRect(key('transfer-new'));
      await typeCodes(tester, 'B114\nBV35\nBV37\nBV38\nBV48\nBV59\nBV09');
      expect(tester.getRect(key('transfer-brand')), brand);
      expect(tester.getRect(key('transfer-codes')), field);
      expect(tester.getRect(key('transfer-new')), added);
    });
  });
}
