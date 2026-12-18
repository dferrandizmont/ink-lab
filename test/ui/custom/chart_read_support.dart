import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/chart_manifest.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/line_art/page_warp.dart';
import 'package:ink_lab/ui/pages/custom/chart_read/chart_read_engine.dart';
import 'package:ink_lab/ui/pages/custom/chart_read/chart_read_page.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/share/readable_chart_renderer.dart';

import '../../core/chart_reading/chart_fixtures.dart';
import '../../support/chart_photo.dart';
import '../page_try/page_try_test_support.dart' show FakePicker, settle;
import '../../support/l10n.dart';
import 'custom_ui_support.dart';

export '../page_try/page_try_test_support.dart' show FakePicker, settle;

/// Photos of printed pages, made once per test run with the real renderer.
final class ChartPhotos {
  ChartPhotos._(this.main, this.other, this.unknown, this.dark);

  /// Page 1 of [fixtureManifest]: boxes 0-35 painted with the fixture
  /// palette, except box 5 (left empty), box 9 (half painted) and box 12 (a
  /// very light colour).
  final Uint8List main;

  /// The only page of [otherSetManifest] (boxes for C41 and C42 painted).
  final Uint8List other;

  /// A page of [fixtureManifest]'s entries with a strip nobody printed.
  final Uint8List unknown;

  /// [main] in the dark.
  final Uint8List dark;

  static ChartPhotos? _cached;

  static const String veryLight = 'f1ebe0';

  static Future<ChartPhotos> of(WidgetTester tester) async {
    final ChartPhotos? cached = _cached;
    if (cached != null) return cached;
    final ChartPhotos made = (await tester.runAsync(_make))!;
    return _cached = made;
  }

  static Future<ChartPhotos> _make() async {
    ReadableChartSpec spec(ChartManifest m, List<ReadableChartEntry> e) =>
        ReadableChartSpec(
          setName: m.setId == fixtureSetId ? 'Studio 40' : 'Studio 48',
          title: 'Swatch chart',
          pageLabel: (int page, int count) => 'Page $page of $count',
          entries: e,
          manifest: m,
        );
    Future<PagePixels> render(ReadableChartSpec s, int page) async =>
        decodeToPixels(await renderReadableChartPage(s, page));

    final PagePixels mainPage = await render(
      spec(fixtureManifest, fixtureEntries()),
      0,
    );
    final Map<int, String> palette = <int, String>{
      for (int i = 0; i < 36; i++)
        if (i != 5) i: fixturePalette[i],
      12: veryLight,
    };
    final PagePixels painted = paintChartBoxes(
      mainPage,
      palette,
      coverage: const <int, double>{9: 0.5},
    );
    ChartPhoto shoot(PagePixels page, {double level = 0.85}) => photographChart(
      page,
      degrees: 6,
      tilt: 0.03,
      level: level,
      cast: const <double>[1.03, 1, 0.95],
      vignetting: 0.15,
      noise: 1.2,
    );
    final PagePixels otherPage = await render(
      spec(otherSetManifest, <ReadableChartEntry>[
        for (int i = 40; i < 42; i++)
          ReadableChartEntry(code: 'C${i + 1}', name: '', uid: fixtureUid(i)),
      ]),
      0,
    );
    final ChartManifest ghost = ChartManifest.print(
      id: 'ffffffffffff',
      setId: fixtureSetId,
      createdAtEpochMs: 5,
      mode: ChartPrintMode.all,
      entries: fixtureEntries(),
    );
    final PagePixels ghostPage = await render(spec(ghost, fixtureEntries()), 0);
    return ChartPhotos._(
      encodePng(shoot(painted).photo),
      encodePng(
        shoot(
          paintChartBoxes(otherPage, <int, String>{
            0: fixturePalette[0],
            1: fixturePalette[1],
          }),
        ).photo,
      ),
      encodePng(
        shoot(
          paintChartBoxes(ghostPage, <int, String>{
            for (int i = 0; i < 36; i++) i: fixturePalette[i],
          }),
        ).photo,
      ),
      encodePng(shoot(painted, level: 0.06).photo),
    );
  }
}

/// A picker that hands out [photo] for any source.
FakePicker pickerOf(Uint8List photo) => FakePicker(PhotoPicked(photo));

/// The read page, opened from a button, over the custom set of the fixtures.
Future<CustomHarness> pumpChartRead(
  WidgetTester tester, {
  required FakePicker picker,
  List<ChartManifest> manifests = const <ChartManifest>[],
  Set<int> coloured = const <int>{},
  String setId = fixtureSetId,
  Size size = const Size(390, 844),
  bool dark = false,
  Locale locale = const Locale('en'),
}) async {
  final CustomHarness h = await CustomHarness.pump(
    tester,
    Launcher(
      onOpen: (BuildContext c) => ChartReadPage.open(
        c,
        setId,
        imagePicker: picker,
        engine: const DirectChartReadEngine(),
      ),
    ),
    catalog: fixtureCatalog(colored: coloured),
    size: size,
    dark: dark,
    locale: locale,
  );
  for (final ChartManifest m in manifests) {
    await h.scope.chartPrints!.add(m);
  }
  await tester.tap(find.byKey(const ValueKey<String>('launch')));
  await tester.pumpAndSettle();
  return h;
}

Finder byKey(String key) => find.byKey(ValueKey<String>(key));

/// Takes the photo from the gallery and waits for the corners screen.
Future<void> choosePhoto(WidgetTester tester) async {
  await tester.tap(byKey('chart-read-gallery'));
  await tester.pump();
  await settle(tester, () => byKey('page-try-crop').evaluate().isNotEmpty);
  // The marks are snapped in the isolate-free engine; let the notice settle.
  await tester.pump(const Duration(milliseconds: 50));
}

/// Taps Read and waits until the page is read (the review) or refused (a
/// notice).
Future<void> readPage(WidgetTester tester) async {
  await tester.tap(byKey('chart-read-go'));
  await tester.pump();
  await settle(
    tester,
    () => find.text(l10n.chartReadReading).evaluate().isEmpty,
  );
  await tester.pumpAndSettle();
}
