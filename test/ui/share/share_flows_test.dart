import 'dart:ui' as ui;
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/palette_card_layout.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/collection/collection_page.dart';
import 'package:ink_lab/ui/pages/palette/saved_palettes_sheet.dart';
import 'package:ink_lab/ui/pages/settings/dialogs.dart';
import 'package:ink_lab/ui/share/share_sink.dart';
import 'package:ink_lab/ui/share/swatch_chart_renderer.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';
import '../palette/palette_test_support.dart';

Finder _key(String key) => find.byKey(ValueKey<String>(key));

/// Lets the real asynchronous rendering finish (the image encoder runs off
/// the test's fake clock), then settles the widgets.
Future<void> _untilShared(WidgetTester tester, FakeShareSink sink) async {
  await tester.runAsync(() async {
    for (int i = 0; i < 600 && sink.shared.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      // The page started the work on the test's fake clock: pumping lets its
      // continuations run.
      await tester.pump();
    }
    // The page then clears its busy state.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await tester.pump();
  });
  await tester.pump();
  await tester.pumpAndSettle();
}

/// Like [_untilShared], for a share that fails: waits for [finder].
Future<void> _untilFound(WidgetTester tester, Finder finder) async {
  await tester.runAsync(() async {
    for (int i = 0; i < 600; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
      if (finder.evaluate().isNotEmpty) break;
    }
  });
  await tester.pumpAndSettle();
}

/// Settings as the real shell hosts it: its page sits in a Scaffold that
/// registers with a messenger of its own (the root messenger holds no
/// Scaffold), inside a [NoticeTab] that [tabVisible] turns off.
Future<AppScope> _pumpShellLikeSettings(
  WidgetTester tester,
  ShareSink sink,
  ValueNotifier<bool> tabVisible,
) async {
  tester.view.physicalSize = const Size(600, 3000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: _markers(),
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      home: ScaffoldMessenger(
        child: Scaffold(
          body: NoticeTab(
            isVisible: () => tabVisible.value,
            child: const SizedBox.expand(
              key: ValueKey<String>('settings-owner'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

MarkerRepository _markers() =>
    MarkerRepository(loadAsset: (String path) => File(path).readAsStringSync());

Future<AppScope> _pumpCollection(
  WidgetTester tester,
  FakeShareSink sink, {
  AppSettingsState? state,
}) async {
  tester.view.physicalSize = const Size(412, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: _markers(),
    settingsState: state,
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      home: CollectionPage(shareSink: sink),
    ),
  );
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

/// Opens the folded "Printable swatch chart" card of My collection (spec §2.6):
/// the switch and the share button live inside.
Future<void> _openChart(WidgetTester tester) async {
  await tester.ensureVisible(_key('collection-chart'));
  await tester.pumpAndSettle();
  await tester.tap(_key('collection-chart'));
  await tester.pumpAndSettle();
}

class _DelayedFailureSink extends FakeShareSink {
  final Completer<void> started = Completer<void>();
  final Completer<void> completion = Completer<void>();

  @override
  Future<void> shareImages(
    List<ShareImage> images, {
    String? subject,
    Rect? origin,
  }) async {
    started.complete();
    await completion.future;
    throw StateError('share failed');
  }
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

  group('Palette: Share', () {
    testWidgets('is offered only once there is a palette', (
      WidgetTester tester,
    ) async {
      await pumpPalette(tester, shareSink: FakeShareSink());
      expect(_key('palette-overflow'), findsNothing);
      await chooseBase(tester, 'B08');
      // Share lives in the result's "⋯" now, which appears with a result.
      expect(_key('palette-overflow'), findsOneWidget);
      await tester.tap(_key('palette-overflow'));
      await tester.pumpAndSettle();
      expect(_key('palette-share'), findsOneWidget);
      await closeSheet(tester);
    });

    testWidgets('renders the palette on screen and opens the share sheet', (
      WidgetTester tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      await pumpPalette(tester, shareSink: sink);
      await chooseBase(tester, 'B08');

      await tapResultItem(tester, 'palette-share', settle: false);
      await _untilShared(tester, sink);

      expect(sink.shared, hasLength(1));
      final ShareImage image = sink.shared.single.single;
      expect(image.name, 'ink-lab-palette.png');
      final ({int width, int height})? size = pngSize(image.bytes);
      expect(size?.width, 1080);
      // The base and four companions (the default size of five).
      expect(size?.height, PaletteCardLayout(5).height.round());
      expect(sink.subjects.single, l10n.modeLabel(PaletteMode.recommended));
    });

    testWidgets('a scene palette is titled with the scene', (
      WidgetTester tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      await pumpPalette(tester, shareSink: sink);
      await choosePaletteType(tester, 'palette-scenario-toggle');
      await tapResultItem(tester, 'palette-share', settle: false);
      await _untilShared(tester, sink);

      expect(sink.shared, hasLength(1));
      expect(
        sink.subjects.single,
        isNot(l10n.modeLabel(PaletteMode.recommended)),
      );
      expect(sink.subjects.single, isNotEmpty);
    });

    testWidgets('a saved palette is shared with its own name', (
      WidgetTester tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      await pumpPalette(
        tester,
        shareSink: sink,
        setup: (AppScope scope) => scope.savedPalettes.save(
          SavedPalette(
            id: 'p1',
            name: 'Stored sky',
            baseCode: 'B08',
            baseName: 'Cotton Candy Blue',
            mode: PaletteMode.triad,
            paletteSize: 3,
            createdAtEpochMs: 1,
            colorCodes: const <String>['B08', '120', 'BV19'],
          ),
        ),
      );
      await openSavedPalettesSheet(tester);
      await tapOverflowItem(
        tester,
        'palette-saved-menu-p1',
        'palette-share-p1',
        settle: false,
      );
      await _untilShared(tester, sink);

      expect(sink.subjects.single, 'Stored sky');
      expect(
        pngSize(sink.shared.single.single.bytes)?.height,
        PaletteCardLayout(3).height.round(),
      );
    });

    for (final bool fromSettings in <bool>[false, true]) {
      for (final String ending in <String>['open', 'closed', 'tab']) {
        // `tab`: the owner's Settings tab is left while the share runs.
        if (ending == 'tab' && !fromSettings) continue;
        testWidgets(
          'saved share failure: settings=$fromSettings sheet=$ending',
          (tester) async {
            final _DelayedFailureSink sink = _DelayedFailureSink();
            final SavedPalette saved = SavedPalette(
              id: 'p1',
              name: 'Stored sky',
              baseCode: 'B08',
              baseName: 'Cotton Candy Blue',
              mode: PaletteMode.triad,
              paletteSize: 3,
              createdAtEpochMs: 1,
              colorCodes: const <String>['B08', '120', 'BV19'],
            );
            final ValueNotifier<bool> tabVisible = ValueNotifier<bool>(true);
            addTearDown(tabVisible.dispose);
            late AppScope scope;
            if (fromSettings) {
              scope = await _pumpShellLikeSettings(tester, sink, tabVisible);
              await scope.savedPalettes.save(saved);
              final BuildContext owner = tester.element(
                find.byKey(const ValueKey<String>('settings-owner')),
              );
              unawaited(
                SavedPalettesSheet.show(
                  owner,
                  scope: scope,
                  brand: MarkerBrand.ohuhuOahu,
                  shareSink: sink,
                ),
              );
              await tester.pumpAndSettle();
            } else {
              scope = await pumpPalette(
                tester,
                shareSink: sink,
                setup: (AppScope scope) => scope.savedPalettes.save(saved),
              );
              await openSavedPalettesSheet(tester);
            }
            await tapOverflowItem(
              tester,
              'palette-saved-menu-p1',
              'palette-share-p1',
              settle: false,
            );
            await tester.runAsync(() async {
              for (int i = 0; i < 600 && !sink.started.isCompleted; i++) {
                await Future<void>.delayed(const Duration(milliseconds: 50));
                await tester.pump();
              }
            });
            expect(sink.started.isCompleted, isTrue);
            if (ending == 'closed') {
              await tester.binding.handlePopRoute();
              await tester.pumpAndSettle();
            } else if (ending == 'tab') {
              tabVisible.value = false;
            }
            sink.completion.complete();
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            if (ending != 'open') {
              expect(_key('palette-share-failed'), findsNothing);
              expect(tester.takeException(), isNull);
              return;
            }
            // The sheet is still open: the notice is on screen, above the
            // scrim, and reachable, not just in the tree.
            final Finder notice = _key('palette-share-failed');
            expect(notice, findsOneWidget);
            expect(find.text(l10n.shareFailed), findsOneWidget);
            expect(notice.hitTestable(), findsOneWidget);
            final Rect sheet = tester.getRect(_key('palette-saved-list'));
            final Rect snack = tester.getRect(notice);
            expect(snack.height, greaterThan(0));
            expect(sheet.overlaps(snack), isTrue);
            expect(
              tester.getRect(find.byType(Scaffold).last).contains(snack.center),
              isTrue,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets('a failure shows a notice instead of crashing', (
      WidgetTester tester,
    ) async {
      final FakeShareSink sink = FakeShareSink(fail: true);
      await pumpPalette(tester, shareSink: sink);
      await chooseBase(tester, 'B08');
      await tapResultItem(tester, 'palette-share', settle: false);
      await _untilFound(tester, _key('palette-share-failed'));

      expect(_key('palette-share-failed'), findsOneWidget);
      expect(find.text(l10n.shareFailed), findsOneWidget);
    });
  });

  group('My collection: printable swatch chart', () {
    testWidgets('shares every page at once, in A4', (
      WidgetTester tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      await _pumpCollection(tester, sink);

      await tester.ensureVisible(_key('collection-chart'));
      await tester.pumpAndSettle();
      // Oahu 160 plus one extra marker, 36 per page.
      expect(
        find.text(
          '${l10n.collectionMarkers(161)} · ${l10n.collectionChartPages(5)}',
        ),
        findsOneWidget,
      );
      await _openChart(tester);
      await tester.ensureVisible(_key('collection-chart-share'));
      await tester.pumpAndSettle();
      await tester.tap(_key('collection-chart-share'));
      await tester.pump();
      await _untilShared(tester, sink);

      expect(sink.shared, hasLength(1));
      final List<ShareImage> pages = sink.shared.single;
      expect(pages, hasLength(5));
      for (final ShareImage page in pages) {
        expect(pngSize(page.bytes)?.width, 2480);
        expect(pngSize(page.bytes)?.height, 3508);
      }
      expect(pages.first.name, 'ink-lab-ohuhu-chart-1-of-5.png');
      expect(find.text(l10n.collectionChartCreate), findsOneWidget);
    });

    testWidgets('the catalogue colour switch is off by default', (
      WidgetTester tester,
    ) async {
      await _pumpCollection(tester, FakeShareSink());
      await _openChart(tester);
      expect(find.text(l10n.collectionChartShowColour), findsOneWidget);
      final Finder toggled = find.descendant(
        of: _key('collection-chart-colour'),
        matching: find.byWidgetPredicate(
          (Widget w) => w is Semantics && w.properties.toggled == true,
        ),
      );
      expect(toggled, findsNothing);
      await tester.tap(_key('collection-chart-colour'));
      await tester.pumpAndSettle();
      expect(toggled, findsWidgets);
    });

    testWidgets('with no markers the button is off and says why', (
      WidgetTester tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      final AppScope scope = await _pumpCollection(tester, sink);
      await scope.settings.setBrand(MarkerBrand.decoTime);
      await tester.pumpAndSettle();
      await _openChart(tester);

      expect(find.text(l10n.collectionChartEmpty), findsOneWidget);
      expect(
        tester.widget<InkButton>(_key('collection-chart-share')).onPressed,
        isNull,
      );
    });

    testWidgets('a failure shows a notice', (WidgetTester tester) async {
      await _pumpCollection(tester, FakeShareSink(fail: true));
      await _openChart(tester);
      await tester.ensureVisible(_key('collection-chart-share'));
      await tester.pumpAndSettle();
      await tester.tap(_key('collection-chart-share'));
      await tester.pump();
      await _untilFound(tester, _key('collection-chart-failed'));
      expect(_key('collection-chart-failed'), findsOneWidget);
    });
  });
}
