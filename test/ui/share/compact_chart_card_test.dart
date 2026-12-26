import 'dart:ui' as ui;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/collection/collection_page.dart';
import 'package:ink_lab/ui/share/share_sink.dart';
import 'package:ink_lab/ui/share/swatch_chart_renderer.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';
import '../../support/truncation.dart';

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Future<AppScope> _pump(
  WidgetTester tester,
  ShareSink sink, {
  Locale locale = const Locale('en'),
  double width = 412,
  double scale = 1,
}) async {
  tester.view.physicalSize = Size(width, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    ),
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: CollectionPage(shareSink: sink),
    ),
  );
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Lets the real rendering finish (the image encoder runs off the test's fake
/// clock) until [done], then settles the widgets.
Future<void> _until(WidgetTester tester, bool Function() done) async {
  await tester.runAsync(() async {
    for (int i = 0; i < 600 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await tester.pump();
  });
  await tester.pumpAndSettle();
}

typedef _File = ({String name, String mimeType, Uint8List bytes});

Future<_File> _share(WidgetTester tester, FakeShareSink sink) async {
  final int before = sink.sharedFiles.length;
  await tester.ensureVisible(_key('collection-chart-share'));
  await tester.pumpAndSettle();
  await tester.tap(_key('collection-chart-share'));
  await tester.pump();
  await _until(tester, () => sink.sharedFiles.length > before);
  return sink.sharedFiles.last;
}

bool _enabled(WidgetTester tester) =>
    tester.widget<InkButton>(_key('collection-chart-share')).onPressed != null;

/// The segment [label] of the control [key].
Finder _segment(String key, String label) =>
    find.descendant(of: _key(key), matching: find.text(label));

bool _isChecked(WidgetTester tester, String key, String label) => find
    .descendant(
      of: _key(key),
      matching: find.byWidgetPredicate(
        (Widget w) =>
            w is Semantics &&
            w.properties.checked == true &&
            w.properties.label == label,
      ),
    )
    .evaluate()
    .isNotEmpty;

/// The count in the folded summary for [markers] on [pages] pages.
Finder _summary(int markers, int pages) => find.text(
  '${l10n.collectionMarkers(markers)} · '
  '${l10n.collectionChartPages(pages)}',
);

/// The markers of the default collection of the app: Oahu 160 and one more.
const int _defaultCount = 161;

Future<void> _openSheet(WidgetTester tester) async {
  await _tap(tester, _key('collection-chart'));
  await _tap(
    tester,
    _segment('collection-chart-format', l10n.collectionChartOneSheet),
  );
}

void main() {
  setUpAll(() async {
    await loadAppFonts();
    swatchChartEncoderForTesting = (ui.Image image) async {
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    };
  });
  tearDownAll(() => swatchChartEncoderForTesting = null);

  testWidgets('starts detailed, on A4, with nothing about other brands', (
    WidgetTester tester,
  ) async {
    await _pump(tester, FakeShareSink());
    await _tap(tester, _key('collection-chart'));

    expect(
      _isChecked(
        tester,
        'collection-chart-format',
        l10n.collectionChartDetailed,
      ),
      isTrue,
    );
    expect(_isChecked(tester, 'collection-chart-paper', 'A4'), isTrue);
    expect(_key('collection-chart-brands'), findsNothing);
    expect(find.text(l10n.collectionChartDetailedHint), findsOneWidget);
    // The paper does not apply to the detailed chart.
    await _tap(tester, _segment('collection-chart-paper', 'A3'));
    expect(_isChecked(tester, 'collection-chart-paper', 'A4'), isTrue);
    expect(_summary(_defaultCount, 5), findsOneWidget);
  });

  testWidgets('one sheet: one landscape PDF page on A4 or A3', (
    WidgetTester tester,
  ) async {
    final FakeShareSink sink = FakeShareSink();
    await _pump(tester, sink);
    await _openSheet(tester);

    expect(find.textContaining(l10n.collectionChartPages(1)), findsOneWidget);
    // The default set holds the colourless blender: the hint says it too.
    expect(
      find.textContaining(l10n.collectionChartSheetHint('A4')),
      findsOneWidget,
    );
    _File file = await _share(tester, sink);
    expect(file.name, 'ink-lab-ohuhu-sheet-a4.pdf');
    expect(pdfPages(file.bytes), <Object>[(width: 297, height: 210)]);

    await _tap(tester, _segment('collection-chart-paper', 'A3'));
    expect(
      find.textContaining(l10n.collectionChartSheetHint('A3')),
      findsOneWidget,
    );
    file = await _share(tester, sink);
    expect(file.name, 'ink-lab-ohuhu-sheet-a3.pdf');
    expect(pdfPages(file.bytes), <Object>[(width: 420, height: 297)]);

    // Back to the detailed chart: the same pages as ever.
    await _tap(
      tester,
      _segment('collection-chart-format', l10n.collectionChartDetailed),
    );
    await tester.ensureVisible(_key('collection-chart-share'));
    await tester.pumpAndSettle();
    await tester.tap(_key('collection-chart-share'));
    await tester.pump();
    await _until(tester, () => sink.shared.isNotEmpty);
    expect(sink.shared.single, hasLength(5));
  });

  testWidgets('changing options while rendering shares what was asked', (
    WidgetTester tester,
  ) async {
    final FakeShareSink sink = FakeShareSink();
    await _pump(tester, sink);
    await _openSheet(tester);
    await tester.ensureVisible(_key('collection-chart-share'));
    await tester.pumpAndSettle();
    await tester.tap(_key('collection-chart-share'));
    await tester.pump();
    await tester.tap(
      _segment('collection-chart-format', l10n.collectionChartDetailed),
    );
    await tester.pump();
    await _until(tester, () => sink.sharedFiles.isNotEmpty);

    expect(sink.sharedFiles.single.name, 'ink-lab-ohuhu-sheet-a4.pdf');
    expect(find.text(l10n.collectionChartCreate), findsOneWidget);
  });

  for (final bool sheet in <bool>[false, true]) {
    testWidgets('leaving while it renders opens no share sheet: '
        '${sheet ? 'one sheet' : 'detailed'}', (WidgetTester tester) async {
      final FakeShareSink sink = FakeShareSink();
      await _pump(tester, sink);
      if (sheet) {
        await _openSheet(tester);
      } else {
        await _tap(tester, _key('collection-chart'));
      }
      await tester.ensureVisible(_key('collection-chart-share'));
      await tester.pumpAndSettle();
      await tester.tap(_key('collection-chart-share'));
      await tester.pump();
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('elsewhere')),
            ),
          );
      await tester.pump();
      // The button under the new page stops loading when the job is over.
      final Finder button = find.byKey(
        const ValueKey<String>('collection-chart-share'),
        skipOffstage: false,
      );
      expect(tester.widget<InkButton>(button).loading, isTrue);
      await _until(tester, () => !tester.widget<InkButton>(button).loading);
      expect(tester.widget<InkButton>(button).loading, isFalse);
      expect(find.text('elsewhere'), findsOneWidget);
      expect(sink.shared, isEmpty);
      expect(sink.sharedFiles, isEmpty);
    });
  }

  testWidgets('all my brands is on, and off leaves the active one', (
    WidgetTester tester,
  ) async {
    final FakeShareSink sink = FakeShareSink();
    final AppScope scope = await _pump(tester, sink);
    await _openSheet(tester);
    final int alone = _sheetCount(tester);

    await scope.settings.setOwnedMarkerCodes(<String>{
      ...scope.settings.settings.extraMarkerIds,
      'decotime:01',
      'decotime:02',
    });
    await tester.pumpAndSettle();
    expect(_key('collection-chart-brands'), findsOneWidget);
    expect(_sheetCount(tester), alone + 2);
    _File file = await _share(tester, sink);
    expect(file.name, 'ink-lab-collection-sheet-a4.pdf');

    await _tap(tester, _key('collection-chart-brands'));
    expect(_sheetCount(tester), alone);
    file = await _share(tester, sink);
    expect(file.name, 'ink-lab-ohuhu-sheet-a4.pdf');
  });

  testWidgets('a brand with nothing still makes the sheet of the others', (
    WidgetTester tester,
  ) async {
    final FakeShareSink sink = FakeShareSink();
    final AppScope scope = await _pump(tester, sink);
    await scope.settings.setBrand(MarkerBrand.decoTime);
    await tester.pumpAndSettle();
    await _tap(tester, _key('collection-chart'));
    expect(find.text(l10n.collectionChartEmpty), findsOneWidget);
    expect(_enabled(tester), isFalse);

    await _tap(
      tester,
      _segment('collection-chart-format', l10n.collectionChartOneSheet),
    );
    expect(_enabled(tester), isTrue);
    final _File file = await _share(tester, sink);
    expect(file.name, 'ink-lab-ohuhu-sheet-a4.pdf');

    await _tap(tester, _key('collection-chart-brands'));
    expect(_enabled(tester), isFalse);
    expect(find.text(l10n.collectionChartEmpty), findsOneWidget);
  });

  testWidgets('with no markers the sheet cannot be made either', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await _pump(tester, FakeShareSink());
    await scope.settings.setCollection(AppSettings());
    await tester.pumpAndSettle();
    await _openSheet(tester);

    expect(_key('collection-chart-brands'), findsNothing);
    expect(find.text(l10n.collectionChartEmpty), findsOneWidget);
    expect(_enabled(tester), isFalse);
  });

  testWidgets('a failed sheet shows the notice', (WidgetTester tester) async {
    await _pump(tester, FakeShareSink(fail: true));
    await _openSheet(tester);
    await tester.ensureVisible(_key('collection-chart-share'));
    await tester.pumpAndSettle();
    await tester.tap(_key('collection-chart-share'));
    await tester.pump();
    await _until(
      tester,
      () => _key('collection-chart-failed').evaluate().isNotEmpty,
    );
    expect(_key('collection-chart-failed'), findsOneWidget);
  });

  testWidgets('the card says when one sheet is not enough', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await _pump(tester, FakeShareSink());
    // Every colour of every catalogue: too many for one A4 sheet.
    final Set<String> codes = <String>{};
    await tester.runAsync(() async {
      for (final MarkerBrand brand in MarkerBrand.bundled) {
        for (final MarkerColor c in await scope.markers.loadColors(brand)) {
          codes.add('${brand.id}:${c.newCode}');
        }
      }
    });
    await scope.settings.setOwnedMarkerCodes(codes);
    await tester.pumpAndSettle();
    await _openSheet(tester);
    // The page loads the catalogues of the new brands off the test's clock.
    final Finder onePage = find.textContaining(l10n.collectionChartPages(1));
    await _until(tester, () => onePage.evaluate().isEmpty);

    expect(onePage, findsNothing);
    expect(
      <int>[for (int n = 2; n <= 9; n++) n].where(
        (int n) => find
            .textContaining(l10n.collectionChartPages(n))
            .evaluate()
            .isNotEmpty,
      ),
      hasLength(1),
    );
  });

  for (final Locale locale in AppLocalizations.supportedLocales) {
    testWidgets('fits at 320 dp and 1.3 text, and nothing moves: '
        '${locale.languageCode}', (WidgetTester tester) async {
      final AppLocalizations t = lookupAppLocalizations(locale);
      final AppScope scope = await _pump(
        tester,
        FakeShareSink(),
        locale: locale,
        width: 320,
        scale: 1.3,
      );
      await scope.settings.setOwnedMarkerCodes(<String>{
        ...scope.settings.settings.extraMarkerIds,
        'decotime:01',
      });
      await tester.pumpAndSettle();
      await _tap(tester, _key('collection-chart'));

      List<Rect> places() => <Rect>[
        for (final String key in <String>[
          'collection-chart',
          'collection-chart-format',
          'collection-chart-paper',
          'collection-chart-brands',
          'collection-chart-colour',
          'collection-chart-share',
        ])
          tester.getRect(_key(key)),
      ];
      expectNoTruncation(tester, 'detailed');
      final List<Rect> detailed = places();
      await _tap(
        tester,
        _segment('collection-chart-format', t.collectionChartOneSheet),
      );
      await tester.ensureVisible(_key('collection-chart'));
      await tester.pumpAndSettle();
      expectNoTruncation(tester, 'one sheet');
      final List<Rect> sheet = places();
      for (int i = 0; i < detailed.length; i++) {
        final Rect a = detailed[i].shift(-detailed.first.topLeft);
        final Rect b = sheet[i].shift(-sheet.first.topLeft);
        expect(b.top, moreOrLessEquals(a.top), reason: 'row $i top');
        expect(b.height, moreOrLessEquals(a.height), reason: 'row $i height');
      }
      await _tap(tester, _segment('collection-chart-paper', 'A3'));
      expectNoTruncation(tester, 'A3');
      await _tap(tester, _key('collection-chart-brands'));
      expectNoTruncation(tester, 'one brand');
    });
  }
}

/// The marker count in the summary of the sheet.
int _sheetCount(WidgetTester tester) {
  for (int count = 1; count < 1000; count++) {
    if (_summary(count, 1).evaluate().isNotEmpty) return count;
  }
  fail('no summary of one page');
}
