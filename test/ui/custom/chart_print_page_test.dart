import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/chart_reading/chart_manifest.dart';
import 'package:ink_lab/ui/pages/custom/chart_read/chart_print_page.dart';
import 'package:ink_lab/ui/pages/custom/custom_set_page.dart';
import 'package:ink_lab/ui/pages/settings/dialogs.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';
import 'package:ink_lab/ui/widgets/ink_overflow_menu.dart';

import '../../core/chart_reading/chart_fixtures.dart';
import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';
import 'chart_read_support.dart';
import 'custom_ui_support.dart';

// "Print and read a chart", step 1 (spec §4.7): which markers, how many
// pages, and the share that freezes a print manifest.

Future<CustomHarness> _open(
  WidgetTester tester, {
  FakeShareSink? sink,
  Set<int> coloured = const <int>{},
  DateTime? now,
  bool Function()? tabVisible,
}) async {
  final CustomHarness h = await CustomHarness.pump(
    tester,
    Launcher(
      onOpen: (BuildContext c) {
        final ChartPrintPage page = ChartPrintPage(
          setId: fixtureSetId,
          shareSink: sink ?? FakeShareSink(),
          clock: () => now ?? DateTime.utc(2026, 12, 12),
        );
        AppScope.push(
          c,
          tabVisible == null
              ? page
              : NoticeTab(isVisible: tabVisible, child: page),
        );
      },
    ),
    catalog: fixtureCatalog(colored: coloured),
  );
  await tester.tap(byKey('launch'));
  await tester.pumpAndSettle();
  return h;
}

void main() {
  tearDown(tearDownCustom);

  testWidgets('shows the count and the pages, and previews page 1', (
    tester,
  ) async {
    await _open(tester);
    // 40 markers without colour: 2 pages, nothing coloured so "All".
    expect(
      find.text(
        '${l10n.collectionMarkers(40)} · ${l10n.collectionChartPages(2)}',
      ),
      findsOneWidget,
    );
    expect(byKey('chart-print-preview'), findsOneWidget);
    expect(find.text(l10n.chartReadStepPrint), findsOneWidget);
    expect(find.text(l10n.chartReadStepPaint), findsOneWidget);
    expect(find.text(l10n.chartReadStepPhoto), findsOneWidget);
    expect(find.text(l10n.chartReadWithout(40)), findsOneWidget);
    expect(find.text(l10n.chartReadAll(40)), findsOneWidget);
  });

  testWidgets('starts on "Without colour" when some markers have one', (
    tester,
  ) async {
    await _open(tester, coloured: <int>{0, 1, 2, 3, 4});
    expect(
      find.text(
        '${l10n.collectionMarkers(35)} · ${l10n.collectionChartPages(1)}',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text(l10n.chartReadAll(40)));
    await tester.pumpAndSettle();
    expect(
      find.text(
        '${l10n.collectionMarkers(40)} · ${l10n.collectionChartPages(2)}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Share chart freezes a manifest, then hands the pages over', (
    tester,
  ) async {
    final FakeShareSink sink = FakeShareSink();
    final CustomHarness h = await _open(
      tester,
      sink: sink,
      coloured: <int>{0, 1, 2, 3, 4},
      now: DateTime.utc(2026, 12, 12, 10),
    );
    await tester.tap(byKey('chart-print-share'));
    await tester.pump();
    await settle(tester, () => sink.shared.isNotEmpty);
    await tester.pumpAndSettle();
    expect(sink.shared.single, hasLength(1));
    final ChartManifest m = h.scope.chartPrints!.manifests.single;
    expect(m.setId, fixtureSetId);
    expect(m.mode, ChartPrintMode.withoutColour);
    expect(m.pages.single.map((b) => b.code).take(3), <String>[
      'C6',
      'C7',
      'C8',
    ]);
    expect(m.pages.single.first.uid, fixtureUid(5));
    expect(
      m.createdAtEpochMs,
      DateTime.utc(2026, 12, 12, 10).millisecondsSinceEpoch,
    );
    expect(isChartManifestId(m.id), isTrue);

    // Sharing again freezes another print: the first one is still there.
    await tester.tap(byKey('chart-print-share'));
    await tester.pump();
    await settle(tester, () => sink.shared.length == 2);
    await tester.pumpAndSettle();
    expect(h.scope.chartPrints!.manifests, hasLength(2));
  });

  testWidgets('a share that fails says so and the print stays', (tester) async {
    final CustomHarness h = await _open(
      tester,
      sink: FakeShareSink(fail: true),
    );
    // Let the two-page export yield to the real event queue between pages.
    await tester.runAsync(() => tester.tap(byKey('chart-print-share')));
    await tester.pump();
    await settle(
      tester,
      () => byKey('chart-print-failed').evaluate().isNotEmpty,
    );
    expect(find.text(l10n.shareFailed), findsOneWidget);
    expect(h.scope.chartPrints!.manifests, hasLength(1));
  });

  for (final bool changeTab in <bool>[false, true]) {
    testWidgets(
      'hiding the print page preserves its manifest and cancels sharing '
      '(tab: $changeTab)',
      (tester) async {
        final FakeShareSink sink = FakeShareSink();
        bool visible = true;
        final CustomHarness h = await _open(
          tester,
          sink: sink,
          tabVisible: () => visible,
        );
        final Finder share = find.byKey(
          const ValueKey<String>('chart-print-share'),
          skipOffstage: false,
        );
        // Tap twice before the loading state has reached the button.
        await tester.tap(share);
        await tester.tap(share);
        if (changeTab) {
          visible = false;
        } else {
          unawaited(
            Navigator.of(tester.element(share)).push<void>(
              MaterialPageRoute<void>(builder: (_) => const Scaffold()),
            ),
          );
        }
        await tester.pump();
        await settle(
          tester,
          () =>
              h.scope.chartPrints!.manifests.isNotEmpty &&
              !tester.widget<InkButton>(share).loading,
        );
        expect(h.scope.chartPrints!.manifests, hasLength(1));
        expect(sink.shared, isEmpty);
        expect(byKey('chart-print-failed'), findsNothing);
      },
    );
  }

  testWidgets('every marker coloured: "Without colour" has nothing to print', (
    tester,
  ) async {
    await _open(tester, coloured: <int>{for (int i = 0; i < 40; i++) i});
    await tester.tap(find.text(l10n.chartReadWithout(0)));
    await tester.pumpAndSettle();
    expect(find.text(l10n.customSetAllColoured), findsOneWidget);
    expect(
      tester.widget<InkButton>(byKey('chart-print-share')).onPressed,
      isNull,
    );
  });

  testWidgets('the set page menu offers Print chart and Read chart', (
    tester,
  ) async {
    await CustomHarness.pump(
      tester,
      Launcher(onOpen: (BuildContext c) => CustomSetPage.open(c, fixtureSetId)),
      catalog: fixtureCatalog(),
    );
    await tester.tap(byKey('launch'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InkOverflowMenu));
    await tester.pumpAndSettle();
    expect(find.text(l10n.customSetPrintChart), findsOneWidget);
    expect(find.text(l10n.customSetReadChart), findsOneWidget);
    await tester.tap(find.text(l10n.customSetPrintChart));
    await tester.pumpAndSettle();
    expect(find.byType(ChartPrintPage), findsOneWidget);
  });
}
