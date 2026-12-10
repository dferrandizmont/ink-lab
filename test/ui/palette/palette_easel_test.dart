import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/color_vision.dart';
import 'package:ink_lab/core/value_view.dart';
import 'package:ink_lab/ui/pages/palette/palette_easel_page.dart';
import 'package:ink_lab/ui/screen_awake.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/theme/tokens.dart';

import '../../support/l10n.dart';
import '../../support/truncation.dart';

// Easel mode: the palette as big swatches beside the paper. Checked in all six
// languages, on a narrow and a normal phone and on a tablet, in portrait and
// landscape, at normal and 1.3x text, light and dark: nothing is cut, nothing
// leaves its swatch, the code is large and readable, and the exit button is a
// 48 dp target. The screen is kept awake while the page is open and released on
// back, pause and dispose.

/// Records what the page asked of the wakelock.
class FakeScreenAwake implements ScreenAwake {
  FakeScreenAwake({this.fail = false});

  /// Throws, like a platform without a wakelock.
  final bool fail;

  /// `enable` / `disable`, in order.
  final List<String> calls = <String>[];

  bool get awake => calls.isNotEmpty && calls.last == 'enable';

  @override
  Future<void> enable() async {
    calls.add('enable');
    if (fail) throw StateError('no wakelock');
  }

  @override
  Future<void> disable() async {
    calls.add('disable');
    if (fail) throw StateError('no wakelock');
  }
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

const List<(double, double)> _screens = <(double, double)>[
  (360, 800), // narrow phone, portrait
  (412, 915), // Pixel, portrait
  (800, 360), // narrow phone, landscape
  (915, 412), // Pixel, landscape
  (768, 1024), // tablet, portrait
  (1024, 768), // tablet, landscape
];

List<EaselColor> _colors(AppLocalizations t, {int count = 5}) {
  const List<(String, String, String, String)> all =
      <(String, String, String, String)>[
        ('B08', 'Pale Sky Blue', 'Base', '#a9cde8'),
        ('BV04', 'Lavender Mist Violet', 'Shadow', '#5b4f8c'),
        ('WG0.5', 'Warm Grey Light', 'Neutral', '#d8d2c8'),
        ('R16', 'Coral Pink Blush Rose', 'Complement', '#f2a6a0'),
        ('Y02', 'Butter Yellow', 'Highlight', '#fbf1a4'),
        ('C-10', 'Deep Cool Grey', 'Shadow', '#2a2d33'),
        ('E08', 'Dusty Brick', 'Accent', '#b5523b'),
        ('G14', 'Forest', 'Companion', '#2f6b43'),
        ('V02', 'Pale Lilac', 'Highlight', '#e3d5f0'),
        ('N-3', 'Neutral Grey', 'Neutral', '#9a9a9a'),
        ('RV23', 'Pale Rose', 'Highlight', '#f6d7dc'),
        ('YR07', 'Cadmium Orange', 'Accent', '#f08a24'),
      ];
  return <EaselColor>[
    for (final (String, String, String, String) c in all.take(count))
      (code: c.$1, name: c.$2, role: t.roleLabel(c.$3), hex: c.$4),
  ];
}

Future<void> _pumpEasel(
  WidgetTester tester, {
  required Locale locale,
  required Size size,
  double scale = 1.0,
  bool dark = false,
  ColorVisionType? vision,
  bool values = false,
  int count = 5,
  ScreenAwake? awake,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: dark ? AppTheme.dark() : AppTheme.light(),
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: PaletteEaselPage(
        colors: _colors(lookupAppLocalizations(locale), count: count),
        vision: vision,
        values: values,
        awake: awake ?? FakeScreenAwake(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The size a widget is drawn at, with the scale of any FittedBox above it.
Size _drawn(WidgetTester tester, Finder finder) {
  final Offset topLeft = tester.getTopLeft(finder);
  final Offset bottomRight = tester.getBottomRight(finder);
  return Size(bottomRight.dx - topLeft.dx, bottomRight.dy - topLeft.dy);
}

Rect _drawnRect(WidgetTester tester, Finder finder) =>
    Rect.fromPoints(tester.getTopLeft(finder), tester.getBottomRight(finder));

void main() {
  setUpAll(loadAppFonts);

  group('Easel mode: layout', () {
    for (final Locale locale in AppLocalizations.supportedLocales) {
      for (final (double, double) screen in _screens) {
        for (final double scale in const <double>[1.0, 1.3]) {
          for (final bool dark in const <bool>[false, true]) {
            final String tag =
                '${locale.languageCode} ${screen.$1.toInt()}x'
                '${screen.$2.toInt()} x$scale ${dark ? 'dark' : 'light'}';
            testWidgets(tag, (WidgetTester tester) async {
              final Size size = Size(screen.$1, screen.$2);
              await _pumpEasel(
                tester,
                locale: locale,
                size: size,
                scale: scale,
                dark: dark,
              );
              expectNoTruncation(tester, tag);

              final Rect screenRect = Offset.zero & size;
              final List<Rect> tiles = <Rect>[];
              for (int i = 0; i < 5; i++) {
                final Finder tile = _key('palette-easel-tile-$i');
                expect(tile, findsOneWidget, reason: '$tag tile $i');
                final Rect rect = tester.getRect(tile);
                expect(
                  screenRect.inflate(0.5).contains(rect.topLeft) &&
                      screenRect.inflate(0.5).contains(rect.bottomRight),
                  isTrue,
                  reason: '$tag tile $i is on screen: $rect',
                );
                for (final Rect other in tiles) {
                  expect(
                    rect.deflate(0.5).overlaps(other),
                    isFalse,
                    reason: '$tag tile $i overlaps another',
                  );
                }
                tiles.add(rect);

                // The code is inside its swatch, large, and reads on it.
                final Finder code = _key('palette-easel-code-$i');
                final Rect codeRect = _drawnRect(tester, code);
                expect(
                  rect.inflate(0.5).contains(codeRect.topLeft) &&
                      rect.inflate(0.5).contains(codeRect.bottomRight),
                  isTrue,
                  reason: '$tag code $i leaves its swatch: $codeRect',
                );
                expect(
                  _drawn(tester, code).height,
                  greaterThanOrEqualTo(22),
                  reason: '$tag code $i is large enough to read at arm length',
                );
                final Text codeText = tester.widget<Text>(code);
                final Color fill =
                    (tester.widget<DecoratedBox>(tile).decoration
                            as BoxDecoration)
                        .color!;
                expect(
                  contrastRatio(codeText.style!.color!, fill),
                  greaterThanOrEqualTo(4.5),
                  reason: '$tag code $i contrast',
                );
              }

              // The swatches fill the room: most of the screen is colour.
              final double covered = tiles.fold<double>(
                0,
                (double sum, Rect r) => sum + r.width * r.height,
              );
              expect(
                covered / (size.width * size.height),
                greaterThan(0.6),
                reason: '$tag the swatches fill the screen',
              );

              // The exit button is a 48 dp target on screen.
              final Size exit = tester.getSize(_key('palette-easel-exit'));
              expect(exit.width, greaterThanOrEqualTo(48), reason: tag);
              expect(exit.height, greaterThanOrEqualTo(48), reason: tag);
              expect(
                screenRect.contains(
                  tester.getRect(_key('palette-easel-exit')).bottomRight,
                ),
                isTrue,
                reason: '$tag exit on screen',
              );
            });
          }
        }
      }
    }

    testWidgets('portrait stacks the swatches, landscape lines them up', (
      WidgetTester tester,
    ) async {
      await _pumpEasel(
        tester,
        locale: const Locale('en'),
        size: const Size(412, 915),
      );
      final Rect first = tester.getRect(_key('palette-easel-tile-0'));
      final Rect second = tester.getRect(_key('palette-easel-tile-1'));
      expect(second.top, greaterThan(first.top));
      expect(second.left, first.left);

      await _pumpEasel(
        tester,
        locale: const Locale('en'),
        size: const Size(915, 412),
      );
      final Rect a = tester.getRect(_key('palette-easel-tile-0'));
      final Rect b = tester.getRect(_key('palette-easel-tile-1'));
      expect(b.left, greaterThan(a.left));
      expect(b.top, a.top);
    });

    testWidgets('a long palette (12 markers) still fits in both layouts', (
      WidgetTester tester,
    ) async {
      for (final Size size in const <Size>[Size(360, 800), Size(915, 412)]) {
        await _pumpEasel(
          tester,
          locale: const Locale('de'),
          size: size,
          scale: 1.3,
          count: 12,
        );
        expectNoTruncation(tester, 'twelve $size');
        for (int i = 0; i < 12; i++) {
          expect(
            _key('palette-easel-tile-$i'),
            findsOneWidget,
            reason: 'tile $i at $size',
          );
          expect(
            (Offset.zero & size)
                .inflate(0.5)
                .contains(
                  tester.getRect(_key('palette-easel-tile-$i')).bottomRight,
                ),
            isTrue,
            reason: 'tile $i at $size is on screen',
          );
        }
      }
    });

    testWidgets('names the marker and its role in each swatch', (
      WidgetTester tester,
    ) async {
      await _pumpEasel(
        tester,
        locale: const Locale('en'),
        size: const Size(412, 915),
      );
      expect(find.text('B08'), findsOneWidget);
      expect(find.text('Pale Sky Blue'), findsOneWidget);
      expect(find.text('BASE'), findsOneWidget);
      expect(find.text(l10n.paletteEaselTitle), findsOneWidget);
    });
  });

  group('Easel mode: colour vision', () {
    Color fillOf(WidgetTester tester, int index) =>
        (tester
                    .widget<DecoratedBox>(_key('palette-easel-tile-$index'))
                    .decoration
                as BoxDecoration)
            .color!;

    testWidgets('draws the true colours with normal vision', (
      WidgetTester tester,
    ) async {
      await _pumpEasel(
        tester,
        locale: const Locale('en'),
        size: const Size(412, 915),
      );
      expect(fillOf(tester, 0), const Color(0xFFA9CDE8));
      expect(_key('palette-easel-vision'), findsNothing);
    });

    testWidgets('values draws every swatch as its grey', (
      WidgetTester tester,
    ) async {
      await _pumpEasel(
        tester,
        locale: const Locale('en'),
        size: const Size(412, 915),
        values: true,
      );
      for (int i = 0; i < 5; i++) {
        final Color fill = fillOf(tester, i);
        final String expected = ValueView.greyHex(_colors(l10n)[i].hex);
        expect(
          fill.toARGB32() & 0xFFFFFF,
          int.parse(expected, radix: 16),
          reason: 'swatch $i',
        );
        expect(fill.r, fill.g, reason: 'swatch $i is grey');
        expect(fill.g, fill.b, reason: 'swatch $i is grey');
        // The code still reads on the grey.
        final Text code = tester.widget<Text>(_key('palette-easel-code-$i'));
        expect(
          contrastRatio(code.style!.color!, fill),
          greaterThanOrEqualTo(4.5),
        );
      }
      expect(find.text(l10n.matchValuesButton), findsOneWidget);
    });

    testWidgets('a deficiency is previewed too, and nothing moves', (
      WidgetTester tester,
    ) async {
      await _pumpEasel(
        tester,
        locale: const Locale('fr'),
        size: const Size(360, 800),
        scale: 1.3,
      );
      final Rect before = tester.getRect(_key('palette-easel-tile-0'));
      final Rect exitBefore = tester.getRect(_key('palette-easel-exit'));

      await _pumpEasel(
        tester,
        locale: const Locale('fr'),
        size: const Size(360, 800),
        scale: 1.3,
        vision: ColorVisionType.protanopia,
      );
      expect(tester.getRect(_key('palette-easel-tile-0')), before);
      expect(tester.getRect(_key('palette-easel-exit')), exitBefore);
      expect(
        fillOf(tester, 0).toARGB32() & 0xFFFFFF,
        int.parse(
          ColorVision.simulate('#a9cde8', ColorVisionType.protanopia),
          radix: 16,
        ),
      );
      expectNoTruncation(tester, 'protanopia caption');
    });
  });

  group('Easel mode: the screen stays awake', () {
    /// A host that opens Easel mode from a button, like the palette page.
    Future<FakeScreenAwake> openFromHost(
      WidgetTester tester, {
      bool fail = false,
    }) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final FakeScreenAwake awake = FakeScreenAwake(fail: fail);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          theme: AppTheme.light(),
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: Center(
                child: TextButton(
                  key: const ValueKey<String>('host-open'),
                  onPressed: () => PaletteEaselPage.open(
                    context,
                    colors: _colors(l10n),
                    awake: awake,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(_key('host-open'));
      await tester.pumpAndSettle();
      return awake;
    }

    testWidgets('is enabled once when the page opens', (
      WidgetTester tester,
    ) async {
      final FakeScreenAwake awake = await openFromHost(tester);
      expect(find.byKey(PaletteEaselPage.pageKey), findsOneWidget);
      expect(awake.calls, <String>['enable']);
      expect(awake.awake, isTrue);
    });

    testWidgets('is released by the exit button', (WidgetTester tester) async {
      final FakeScreenAwake awake = await openFromHost(tester);
      await tester.tap(_key('palette-easel-exit'));
      await tester.pumpAndSettle();
      expect(find.byKey(PaletteEaselPage.pageKey), findsNothing);
      expect(awake.calls, <String>['enable', 'disable']);
    });

    testWidgets('is released by back', (WidgetTester tester) async {
      final FakeScreenAwake awake = await openFromHost(tester);
      final NavigatorState navigator = tester.state<NavigatorState>(
        find.byType(Navigator),
      );
      await navigator.maybePop();
      await tester.pumpAndSettle();
      expect(find.byKey(PaletteEaselPage.pageKey), findsNothing);
      expect(awake.calls, <String>['enable', 'disable']);
    });

    testWidgets('is released when the app is paused and held on resume', (
      WidgetTester tester,
    ) async {
      final FakeScreenAwake awake = await openFromHost(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(awake.calls, <String>['enable', 'disable']);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(awake.calls, <String>['enable', 'disable', 'enable']);

      // Leaving releases it again, once.
      await tester.tap(_key('palette-easel-exit'));
      await tester.pumpAndSettle();
      expect(awake.calls, <String>['enable', 'disable', 'enable', 'disable']);
    });

    testWidgets('is not released twice when paused and then closed', (
      WidgetTester tester,
    ) async {
      final FakeScreenAwake awake = await openFromHost(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.tap(_key('palette-easel-exit'));
      await tester.pumpAndSettle();
      expect(awake.calls, <String>['enable', 'disable']);
    });

    testWidgets('is released when the page is disposed some other way', (
      WidgetTester tester,
    ) async {
      final FakeScreenAwake awake = FakeScreenAwake();
      await _pumpEasel(
        tester,
        locale: const Locale('en'),
        size: const Size(412, 915),
        awake: awake,
      );
      expect(awake.calls, <String>['enable']);
      await tester.pumpWidget(const SizedBox());
      expect(awake.calls, <String>['enable', 'disable']);
    });

    testWidgets('a platform without a wakelock does not break the page', (
      WidgetTester tester,
    ) async {
      final FakeScreenAwake awake = await openFromHost(tester, fail: true);
      expect(find.byKey(PaletteEaselPage.pageKey), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(_key('palette-easel-exit'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(awake.calls, <String>['enable', 'disable']);
    });

    testWidgets('an empty palette opens nothing', (WidgetTester tester) async {
      final FakeScreenAwake awake = FakeScreenAwake();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => PaletteEaselPage.open(
                context,
                colors: const <EaselColor>[],
                awake: awake,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(PaletteEaselPage.pageKey), findsNothing);
      expect(awake.calls, isEmpty);
    });
  });
}
