import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/palette_generator.dart';
import 'package:ink_lab/ui/pages/ideas/ideas_page.dart';
import 'package:ink_lab/ui/pages/match/match_page.dart';
import 'package:ink_lab/ui/pages/palette/palette_page.dart';
import 'package:ink_lab/ui/pages/settings/settings_page.dart';
import 'package:ink_lab/ui/pages/swatches/swatch_detail_sheet.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/theme/tokens.dart';
import 'package:ink_lab/ui/widgets/ink_adaptive.dart';
import 'package:ink_lab/ui/widgets/ink_chip.dart';
import 'package:ink_lab/ui/widgets/ink_sheet.dart';

import '../support/l10n.dart';
import '../support/layout_stability.dart';
import 'palette/palette_test_support.dart' show chooseBase;

// The tablet layout system (lib/ui/widgets/ink_adaptive.dart): the shared
// readable column, the column counts, the centred sheets and the switches to
// two panes (Swatches) and to split pages (Match, Palette), with the phone
// layout unchanged below each breakpoint.

Finder _key(String key) => find.byKey(ValueKey<String>(key));

StabilityEnv _env(double width, double height) =>
    StabilityEnv(const Locale('en'), width, 1.0, height);

/// Pumps [child] alone in a Material app of [size].
Future<void> _pumpBare(WidgetTester tester, Size size, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      home: Scaffold(body: child),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  group('InkLayout', () {
    test('columns: as many as fit, between min and max', () {
      // 360 dp minimum, 16 dp apart.
      expect(InkLayout.columns(328, minExtent: 360), 1);
      expect(InkLayout.columns(680, minExtent: 360), 1);
      expect(InkLayout.columns(736, minExtent: 360), 2);
      expect(InkLayout.columns(1008, minExtent: 360), 2);
      expect(InkLayout.columns(1200, minExtent: 360), 3);
      expect(InkLayout.columns(5000, minExtent: 360, max: 3), 3);
      expect(InkLayout.columns(10, minExtent: 360, min: 1), 1);
    });

    test('card columns: one on every phone, two on tablets', () {
      int cards(double pageWidth) => InkLayout.columns(
        // The page margins of both sides, inside the readable column.
        (pageWidth > InkLayout.wideWidth ? InkLayout.wideWidth : pageWidth) -
            32,
        minExtent: InkLayout.cardColumnMinWidth,
        max: 3,
      );
      for (final double phone in const <double>[320, 360, 412, 507, 600]) {
        expect(cards(phone), 1, reason: '$phone dp');
      }
      for (final double tablet in const <double>[800, 944, 1023, 1288]) {
        expect(cards(tablet), 2, reason: '$tablet dp');
      }
    });

    test('two panes from 1000 dp of page width only', () {
      expect(InkLayout.isTwoPane(412), isFalse);
      expect(InkLayout.isTwoPane(999), isFalse);
      expect(InkLayout.isTwoPane(1000), isTrue);
      expect(InkLayout.isTwoPane(1288), isTrue);
    });

    test('split pages only when wide and in landscape', () {
      expect(InkLayout.isSplit(const Size(412, 800)), isFalse);
      expect(InkLayout.isSplit(const Size(800, 600)), isFalse);
      expect(InkLayout.isSplit(const Size(944, 1376)), isFalse);
      expect(InkLayout.isSplit(const Size(840, 600)), isTrue);
      expect(InkLayout.isSplit(const Size(1192, 800)), isTrue);
    });
  });

  group('InkReadableWidth', () {
    for (final (double width, double expected) in const <(double, double)>[
      (360, 360),
      (720, 720),
      (1280, 720),
    ]) {
      testWidgets('$width dp wide gives a $expected dp column', (
        WidgetTester tester,
      ) async {
        await _pumpBare(
          tester,
          Size(width, 800),
          InkReadableWidth(
            child: ListView(
              children: const <Widget>[
                SizedBox(key: ValueKey<String>('row'), height: 40),
              ],
            ),
          ),
        );
        final Rect row = tester.getRect(_key('row'));
        expect(row.width, expected);
        // Centred.
        expect(row.left, moreOrLessEquals((width - expected) / 2));
      });
    }

    testWidgets('inside a scroll view it is as tall as its child', (
      WidgetTester tester,
    ) async {
      await _pumpBare(
        tester,
        const Size(1280, 800),
        ListView(
          children: const <Widget>[
            InkReadableWidth(
              maxWidth: 500,
              child: SizedBox(key: ValueKey<String>('box'), height: 120),
            ),
            SizedBox(key: ValueKey<String>('next'), height: 10),
          ],
        ),
      );
      expect(tester.getSize(_key('box')), const Size(500, 120));
      expect(tester.getTopLeft(_key('next')).dy, 120);
    });
  });

  group('InkCardColumns', () {
    Future<List<Offset>> corners(WidgetTester tester, double width) async {
      await _pumpBare(
        tester,
        Size(width, 800),
        SingleChildScrollView(
          child: InkCardColumns(
            children: <Widget>[
              for (int i = 0; i < 3; i++)
                SizedBox(key: ValueKey<String>('card$i'), height: 50.0 + i),
            ],
          ),
        ),
      );
      return <Offset>[
        for (int i = 0; i < 3; i++) tester.getTopLeft(_key('card$i')),
      ];
    }

    testWidgets('a phone stacks the cards', (WidgetTester tester) async {
      final List<Offset> at = await corners(tester, 412);
      expect(at.map((Offset o) => o.dx).toSet(), <double>{0});
      expect(at[1].dy, greaterThan(at[0].dy));
    });

    testWidgets('a tablet puts two in a row, of the same height', (
      WidgetTester tester,
    ) async {
      final List<Offset> at = await corners(tester, 800);
      expect(at[0].dy, at[1].dy);
      expect(at[1].dx, greaterThan(at[0].dx));
      expect(at[2].dx, 0);
      // The row is as tall as its tallest card.
      expect(tester.getSize(_key('card0')).height, 51);
    });
  });

  group('sheets', () {
    for (final (double width, double expected) in const <(double, double)>[
      (412, 412),
      (1280, InkLayout.sheetWidth),
      (1376, InkLayout.sheetWidth),
    ]) {
      testWidgets('$width dp wide: the sheet is $expected dp, centred', (
        WidgetTester tester,
      ) async {
        await _pumpBare(
          tester,
          Size(width, 800),
          Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => showInkSheet<void>(
                context: context,
                builder: (BuildContext context) => const SizedBox(height: 200),
              ),
              child: const Text('open'),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final Rect sheet = tester.getRect(find.byType(InkSheet));
        expect(sheet.width, expected);
        expect(sheet.center.dx, moreOrLessEquals(width / 2));
      });
    }
  });

  group('Swatches: grid and detail side by side', () {
    Future<AppScope> openB08(WidgetTester tester, StabilityEnv env) async {
      final AppScope scope = await pumpStability(
        tester,
        env,
        SwatchesPage(onBlendingChain: (_) {}),
      );
      await tester.tap(
        find.descendant(
          of: find.byType(InkChipRow),
          matching: find.text(env.t.swatchesAllFilter),
        ),
      );
      await tester.pumpAndSettle();
      final Finder swatch = find.text('B08');
      await tester.scrollUntilVisible(
        swatch,
        200,
        scrollable: find
            .byWidgetPredicate(
              (Widget w) =>
                  w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(swatch);
      await tester.pumpAndSettle();
      return scope;
    }

    for (final (double w, double h) in const <(double, double)>[
      (412, 915),
      (800, 1280),
      (999, 800),
    ]) {
      testWidgets('${w.toInt()}x${h.toInt()}: no pane, the detail is a sheet', (
        WidgetTester tester,
      ) async {
        await openB08(tester, _env(w, h));
        expect(_key('swatches-detail-pane'), findsNothing);
        expect(find.byType(InkSheet), findsOneWidget);
        expect(find.byType(SwatchDetailSheet), findsOneWidget);
      });
    }

    for (final (double w, double h) in const <(double, double)>[
      (1000, 800),
      (1280, 800),
      (1376, 1032),
    ]) {
      testWidgets('${w.toInt()}x${h.toInt()}: the detail opens in the pane', (
        WidgetTester tester,
      ) async {
        final StabilityEnv env = _env(w, h);
        await pumpStability(tester, env, SwatchesPage(onBlendingChain: (_) {}));
        // Nothing chosen yet: the pane says what to do.
        expect(_key('swatches-detail-pane'), findsOneWidget);
        expect(_key('swatches-detail-pane-empty'), findsOneWidget);
        expect(
          tester.getSize(_key('swatches-detail-pane')).width,
          InkLayout.detailPaneWidth,
        );
        await openB08(tester, env);
        expect(find.byType(InkSheet), findsNothing);
        expect(
          find.descendant(
            of: _key('swatches-detail-pane'),
            matching: find.byType(SwatchDetailSheet),
          ),
          findsOneWidget,
        );
        expect(_key('swatch-header'), findsOneWidget);
        // The grid stays where it was: the pane's width was reserved.
        // Closing the pane brings the hint back.
        await tester.tap(_key('detail-pane-close'));
        await tester.pumpAndSettle();
        expect(_key('swatches-detail-pane-empty'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    Future<void> rotate(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
    }

    Finder paneDetail() => find.descendant(
      of: _key('swatches-detail-pane'),
      matching: find.byType(SwatchDetailSheet),
    );

    testWidgets('the marker in the pane survives landscape, portrait, '
        'landscape', (WidgetTester tester) async {
      await openB08(tester, _env(1280, 800));
      expect(paneDetail(), findsOneWidget);

      // Portrait: the same marker goes on in a sheet.
      await rotate(tester, const Size(800, 1280));
      expect(_key('swatches-detail-pane'), findsNothing);
      expect(find.byType(InkSheet), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(InkSheet),
          matching: find.byType(SwatchDetailSheet),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byType(InkSheet), matching: find.text('B08')),
        findsWidgets,
      );

      await rotate(tester, const Size(1280, 800));
      expect(find.byType(InkSheet), findsNothing);
      expect(paneDetail(), findsOneWidget);
      expect(
        find.descendant(of: paneDetail(), matching: find.text('B08')),
        findsWidgets,
      );
      expect(_key('swatches-detail-pane-empty'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Back closes the detail in the pane before leaving the page', (
      WidgetTester tester,
    ) async {
      await openB08(tester, _env(1280, 800));
      expect(paneDetail(), findsOneWidget);
      Finder pops() => find.descendant(
        of: find.byType(SwatchesPage),
        matching: find.byWidgetPredicate((Widget w) => w is PopScope),
      );
      bool canPop() => (tester.widget(pops()) as PopScope).canPop;
      expect(canPop(), isFalse);

      // The first Back is taken by the page: the detail closes, the page stays.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_key('swatches-detail-pane-empty'), findsOneWidget);
      expect(paneDetail(), findsNothing);
      expect(find.byType(SwatchesPage), findsOneWidget);

      // With nothing open Back is no longer held back.
      expect(canPop(), isTrue);
    });

    testWidgets('a pane closed by the user stays closed after a rotation', (
      WidgetTester tester,
    ) async {
      await openB08(tester, _env(1280, 800));
      await tester.tap(_key('detail-pane-close'));
      await tester.pumpAndSettle();

      await rotate(tester, const Size(800, 1280));
      await rotate(tester, const Size(1280, 800));
      expect(_key('swatches-detail-pane-empty'), findsOneWidget);
      expect(paneDetail(), findsNothing);
    });

    testWidgets('an open sheet moves into the pane when the page gets wide', (
      WidgetTester tester,
    ) async {
      await openB08(tester, _env(800, 1280));
      expect(find.byType(InkSheet), findsOneWidget);

      await rotate(tester, const Size(1280, 800));
      expect(find.byType(InkSheet), findsNothing);
      expect(paneDetail(), findsOneWidget);
      expect(_key('swatches-detail-pane-empty'), findsNothing);
      expect(tester.takeException(), isNull);

      // And back to one pane: the pane becomes a sheet again.
      await rotate(tester, const Size(800, 1280));
      expect(find.byType(InkSheet), findsOneWidget);
      expect(_key('swatches-detail-pane'), findsNothing);
      await rotate(tester, const Size(1280, 800));
      expect(paneDetail(), findsOneWidget);
    });

    testWidgets('a notice of the sheet survives the turn into the pane', (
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
      await openB08(tester, _env(800, 1280));
      await tester.tap(
        find.descendant(
          of: find.byType(InkSheet),
          matching: find.text('#82DCFA'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(_env(800, 1280).t.swatchesHexCopied), findsOneWidget);

      // Turned before the notice is over: it is still there in the pane.
      await rotate(tester, const Size(1280, 800));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(InkSheet), findsNothing);
      expect(paneDetail(), findsOneWidget);
      expect(find.text(_env(800, 1280).t.swatchesHexCopied), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('a page that narrows while the detail is still opening ends '
        'with one sheet, not a pane over one column', (
      WidgetTester tester,
    ) async {
      await openB08(tester, _env(1280, 800));
      await tester.tap(_key('detail-pane-close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('B08').first);
      // Narrow before the opening has finished.
      tester.view.physicalSize = const Size(800, 1280);
      await tester.pumpAndSettle();
      expect(_key('swatches-detail-pane'), findsNothing);
      expect(find.byType(InkSheet), findsOneWidget);
      // And the marker goes back to the pane on the way back.
      await rotate(tester, const Size(1280, 800));
      expect(find.byType(InkSheet), findsNothing);
      expect(paneDetail(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a second sheet still moves to the pane after the first one '
        'was closed', (WidgetTester tester) async {
      await openB08(tester, _env(800, 1280));
      await tester.tap(find.byTooltip(_env(800, 1280).t.commonClose));
      await tester.pumpAndSettle();
      await tester.tap(find.text('B08').first);
      await tester.pumpAndSettle();
      expect(find.byType(InkSheet), findsOneWidget);

      await rotate(tester, const Size(1280, 800));
      expect(find.byType(InkSheet), findsNothing);
      expect(paneDetail(), findsOneWidget);
    });

    testWidgets('a sheet with a dialog over it waits for the dialog', (
      WidgetTester tester,
    ) async {
      await openB08(tester, _env(800, 1280));
      final BuildContext sheet = tester.element(find.byType(SwatchDetailSheet));
      unawaited(
        showDialog<void>(
          context: sheet,
          builder: (BuildContext context) => AlertDialog(
            title: const Text('Over the sheet'),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await rotate(tester, const Size(1280, 800));
      await tester.pump(InkMotion.sheetIn * 2);
      // Neither the sheet nor the dialog was pulled away.
      expect(find.text('Over the sheet'), findsOneWidget);
      expect(find.byType(InkSheet), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.pump(InkMotion.sheetIn * 2);
      await tester.pumpAndSettle();
      expect(find.byType(InkSheet), findsNothing);
      expect(paneDetail(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('another brand in Settings forgets the marker', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await openB08(tester, _env(1280, 800));
      expect(paneDetail(), findsOneWidget);

      await scope.settings.setBrand(MarkerBrand.copic);
      await tester.pumpAndSettle();
      expect(paneDetail(), findsNothing);
      expect(_key('swatches-detail-pane-empty'), findsOneWidget);

      await rotate(tester, const Size(800, 1280));
      await rotate(tester, const Size(1280, 800));
      expect(paneDetail(), findsNothing);
      expect(_key('swatches-detail-pane-empty'), findsOneWidget);
    });

    testWidgets('a sheet closed by the user is not reopened in the pane', (
      WidgetTester tester,
    ) async {
      await openB08(tester, _env(800, 1280));
      await tester.tap(find.byTooltip(_env(800, 1280).t.commonClose));
      await tester.pumpAndSettle();
      expect(find.byType(InkSheet), findsNothing);

      await rotate(tester, const Size(1280, 800));
      expect(_key('swatches-detail-pane-empty'), findsOneWidget);
    });
  });

  group('Match: photo and results side by side in landscape', () {
    for (final (double w, double h, bool split)
        in const <(double, double, bool)>[
          (412, 915, false),
          (800, 1280, false),
          (1032, 1376, false),
          (960, 600, true),
          (1280, 800, true),
          (1376, 1032, true),
        ]) {
      testWidgets(
        '${w.toInt()}x${h.toInt()}: ${split ? 'split' : 'one list'}',
        (WidgetTester tester) async {
          await pumpStability(tester, _env(w, h), const MatchPage());
          expect(
            _key('match-photo-side'),
            split ? findsOneWidget : findsNothing,
          );
          expect(
            _key('match-result-side'),
            split ? findsOneWidget : findsNothing,
          );
          final double width = tester
              .getSize(find.byKey(MatchPage.pageKey))
              .width;
          expect(
            width,
            lessThanOrEqualTo(
              split ? InkLayout.wideWidth : InkLayout.readableWidth,
            ),
          );
        },
      );
    }
  });

  group('Palette: controls and result side by side in landscape', () {
    for (final (double w, double h, bool split)
        in const <(double, double, bool)>[
          (412, 915, false),
          (800, 1280, false),
          (1280, 800, true),
          (1376, 1032, true),
        ]) {
      testWidgets(
        '${w.toInt()}x${h.toInt()}: ${split ? 'split' : 'one list'}',
        (WidgetTester tester) async {
          await pumpStability(tester, _env(w, h), const PalettePage());
          expect(
            _key('palette-result-side'),
            split ? findsOneWidget : findsNothing,
          );
          expect(
            _key('palette-controls-side'),
            split ? findsOneWidget : findsNothing,
          );
        },
      );
    }
  });

  group('Palette: the adjust chips fit their half in landscape', () {
    for (final (double w, double h) in const <(double, double)>[
      (840, 600),
      (1280, 800),
      (1376, 1032),
    ]) {
      testWidgets('${w.toInt()}x${h.toInt()}, six languages, large text', (
        WidgetTester tester,
      ) async {
        for (final Locale locale in AppLocalizations.supportedLocales) {
          for (final double scale in const <double>[1.0, 1.3]) {
            await pumpStability(
              tester,
              StabilityEnv(locale, w, scale, h),
              const PalettePage(),
            );
            await chooseBase(tester, 'B08');

            final Rect side = tester.getRect(_key('palette-result-side'));
            final Finder chips = find.descendant(
              of: find.descendant(
                of: _key('palette-result-side'),
                matching: find.byType(InkChipRow),
              ),
              matching: find.byType(InkChip),
            );
            expect(chips, findsNWidgets(QuickPaletteVariation.values.length));
            for (final Element chip in chips.evaluate()) {
              final Rect box = tester.getRect(find.byWidget(chip.widget));
              expect(
                box.right,
                lessThanOrEqualTo(side.right),
                reason:
                    '${locale.languageCode} x$scale at $w dp: a chip '
                    'goes past the edge of its half',
              );
              expect(box.left, greaterThanOrEqualTo(side.left));
            }
          }
        }
      });
    }
  });

  group('readable pages stop at the readable width', () {
    for (final Size size in const <Size>[
      Size(800, 1280),
      Size(1280, 800),
      Size(1032, 1376),
      Size(1376, 1032),
    ]) {
      testWidgets('settings ${size.width.toInt()}x${size.height.toInt()}', (
        WidgetTester tester,
      ) async {
        await pumpStability(
          tester,
          _env(size.width, size.height),
          const SettingsPage(),
        );
        final Rect page = tester.getRect(find.byKey(SettingsPage.pageKey));
        expect(page.width, lessThanOrEqualTo(InkLayout.readableWidth));
        expect(page.center.dx, moreOrLessEquals(size.width / 2));
      });

      testWidgets('ideas ${size.width.toInt()}x${size.height.toInt()}', (
        WidgetTester tester,
      ) async {
        await pumpStability(
          tester,
          _env(size.width, size.height),
          IdeasPage(today: DateTime(2026, 10, 29)),
        );
        final Rect page = tester.getRect(find.byKey(IdeasPage.pageKey));
        expect(page.width, lessThanOrEqualTo(InkLayout.wideWidth));
        // Two ideas share a row.
        final List<double> tops = <double>[
          for (final Element e
              in find
                  .byWidgetPredicate(
                    (Widget w) =>
                        w.key is ValueKey<String> &&
                        (w.key! as ValueKey<String>).value.startsWith(
                          'ideas-preset-',
                        ),
                  )
                  .evaluate()
                  .take(2))
            tester.getTopLeft(find.byWidget(e.widget)).dy,
        ];
        expect(tops, hasLength(2));
        expect(tops[0], tops[1]);
      });
    }
  });

  test('every target language is checked', () {
    expect(AppLocalizations.supportedLocales, hasLength(6));
  });
}
