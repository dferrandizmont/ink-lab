import 'dart:async' show Completer, unawaited;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/palette/palette_toast.dart';
import 'package:ink_lab/app.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/collection/collection_page.dart';
import 'package:ink_lab/ui/pages/palette/palette_page.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/pages/ideas/ideas_page.dart';
import 'package:ink_lab/ui/pages/tools/collection_transfer_page.dart';
import 'package:ink_lab/ui/shell/app_shell.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/theme/tokens.dart';
import 'package:ink_lab/ui/widgets/ink_chip.dart';
import 'package:ink_lab/ui/widgets/ink_segmented.dart';
import 'package:ink_lab/ui/widgets/page_header.dart';
import 'package:ink_lab/ui/widgets/palette_strip.dart';

import '../support/l10n.dart';
import '../support/fake_share_sink.dart';
import '../support/truncation.dart';
import 'palette/palette_test_support.dart';

Finder _key(String value) => find.byKey(ValueKey<String>(value));

void _window(WidgetTester tester, Size size, double scale) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
}

Future<AppScope> _shell(
  WidgetTester tester,
  Size size, {
  double scale = 1,
  bool expanded = false,
  Locale locale = const Locale('en'),
}) async {
  _window(tester, size, scale);
  useDeviceLocales(tester, <Locale>[locale]);
  final AppScope scope = AppScope.inMemory(
    markers: diskMarkerRepository(),
    settingsState: AppScope.previewSettings().copyWith(railExpanded: expanded),
    child: const InkLabApp(),
  );
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

Finder _nav(String label) => find.descendant(
  of: find.byType(NavigationRail).evaluate().isNotEmpty
      ? find.byType(NavigationRail)
      : find.byType(InkNavigationBar),
  matching: find.text(label),
);

ScrollPosition _position(WidgetTester tester, Type page) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(page),
            matching: find.byWidgetPredicate(
              (Widget w) =>
                  w is Scrollable && w.axisDirection == AxisDirection.down,
            ),
          )
          .first,
    )
    .position;

class _DelayedShareSink extends FakeShareSink {
  final Completer<void> started = Completer<void>();
  final Completer<void> completion = Completer<void>();

  @override
  Future<void> shareTextFile(
    String text, {
    required String name,
    String? subject,
    String mimeType = 'text/plain',
  }) async {
    started.complete();
    await completion.future;
    throw StateError('share failed after Back');
  }
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('iPad Palette save anchor survives rotation in a hidden tab', (
    tester,
  ) async {
    await _shell(tester, const Size(1032, 1376));
    await tester.tap(_nav('Palette'));
    await tester.pumpAndSettle();
    await chooseBase(tester, 'B08');
    await tester.ensureVisible(_key('palette-save'));
    await tester.pumpAndSettle();
    for (final size in [const Size(1376, 1032), const Size(1032, 1376)]) {
      await tester.tap(_nav('Settings'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(_nav('Palette'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('palette-save'));
      await tester.pumpAndSettle();
      final Rect save = tester.getRect(_key('palette-save'));
      await tester.tap(_key('palette-regenerate'));
      await tester.pumpAndSettle();
      expect(_key('palette-changed'), findsOneWidget);
      final Rect notice = tester.getRect(
        find
            .descendant(
              of: find.byType(PaletteToastBar),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(notice.overlaps(save), isFalse);
      expect(tester.getRect(_key('palette-save')), save);
      expect(_key('palette-save').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  for (final Size size in <Size>[
    const Size(834, 1194),
    const Size(1194, 834),
    const Size(800, 360),
  ]) {
    testWidgets('status bar scrolls only the active rail page at $size', (
      tester,
    ) async {
      await _shell(tester, size);
      tester.view.padding = const FakeViewPadding(top: 40);
      tester.view.viewPadding = const FakeViewPadding(top: 40);
      await tester.pumpAndSettle();
      final ScrollPosition swatches = _position(tester, SwatchesPage);
      swatches.jumpTo(swatches.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(swatches.pixels, greaterThan(0));
      final double before = swatches.pixels;
      await tester.tap(_nav('Ideas'));
      await tester.pumpAndSettle();
      final ScrollPosition ideas = _position(tester, IdeasPage);
      ideas.jumpTo(ideas.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(ideas.pixels, greaterThan(0));
      Future<void> statusTap() async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          SystemChannels.statusBar.name,
          SystemChannels.statusBar.codec.encodeMethodCall(
            const MethodCall('handleScrollToTop'),
          ),
          (ByteData? _) {},
        );
        await tester.pumpAndSettle();
      }

      await statusTap();
      expect(ideas.pixels, 0);
      expect(swatches.pixels, before);
      await tester.tap(_nav('Swatches'));
      await tester.pumpAndSettle();
      await statusTap();
      expect(swatches.pixels, 0);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }

  for (final double scale in <double>[2, 3.1]) {
    for (final bool expanded in <bool>[false, true]) {
      testWidgets(
        'rail stays inside safe viewport, de x$scale expanded=$expanded',
        (tester) async {
          await _shell(
            tester,
            Size(expanded ? 1280 : 800, 360),
            scale: scale,
            expanded: expanded,
            locale: const Locale('de'),
          );
          tester.view.padding = const FakeViewPadding(top: 40, bottom: 24);
          tester.view.viewPadding = const FakeViewPadding(top: 40, bottom: 24);
          await tester.pumpAndSettle();
          final Finder rail = expanded
              ? find.byKey(extendedRailKey)
              : find.byType(NavigationRail);
          final Finder scroll = find
              .descendant(of: rail, matching: find.byType(Scrollable))
              .first;
          final ScrollPosition position = tester
              .state<ScrollableState>(scroll)
              .position;
          final Finder first = find.descendant(
            of: rail,
            matching: find.text('Farbmuster'),
          );
          final Finder last = find.descendant(
            of: rail,
            matching: find.text('Optionen'),
          );
          // Labels are complete at the two ends, and the viewport never enters
          // either system inset, including after scrolling.
          expect(tester.getRect(first).top, greaterThanOrEqualTo(40));
          for (final double offset in <double>[0, position.maxScrollExtent]) {
            position.jumpTo(offset);
            await tester.pumpAndSettle();
            final RenderAbstractViewport viewport = RenderAbstractViewport.of(
              tester.renderObject(
                find.descendant(of: rail, matching: find.byType(Text)).first,
              ),
            );
            final RenderBox box = viewport as RenderBox;
            expect(box.localToGlobal(Offset.zero).dy, greaterThanOrEqualTo(40));
            expect(
              box.localToGlobal(Offset(0, box.size.height)).dy,
              lessThanOrEqualTo(336),
            );
            expect(tester.takeException(), isNull);
          }
          expect(tester.getRect(last).bottom, lessThanOrEqualTo(336));
          for (final Element element
              in find
                  .descendant(of: rail, matching: find.byType(RichText))
                  .evaluate()) {
            expect(
              (element.renderObject! as RenderParagraph).didExceedMaxLines,
              isFalse,
            );
          }
        },
      );
    }
  }

  for (final Size size in <Size>[const Size(390, 844), const Size(915, 412)]) {
    testWidgets('pending Settings copy is discarded on tab change at $size', (
      tester,
    ) async {
      final Completer<void> clipboard = Completer<void>();
      bool started = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            started = true;
            await clipboard.future;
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
      await _shell(tester, size);
      await tester.tap(_nav('Settings'));
      await tester.pumpAndSettle();
      final Finder copy = find.byTooltip(l10n.settingsCopyRepository).first;
      await tester.ensureVisible(copy);
      await tester.pumpAndSettle();
      await tester.tap(copy);
      await tester.pump();
      expect(started, isTrue);
      await tester.tap(_nav('Ideas'));
      await tester.pumpAndSettle();
      clipboard.complete();
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar, skipOffstage: false), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('pushed share error ends on Back at $size', (tester) async {
      await _shell(tester, size);
      final BuildContext shellContext = tester.element(find.byType(AppShell));
      final _DelayedShareSink sink = _DelayedShareSink();
      unawaited(CollectionTransferPage.open(shellContext, shareSink: sink));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('transfer-text'));
      await tester.pumpAndSettle();
      await tester.tap(_key('transfer-text'));
      await tester.pump();
      expect(sink.started.isCompleted, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(CollectionTransferPage), findsNothing);
      sink.completion.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(SnackBar, skipOffstage: false), findsNothing);
      await tester.tap(_nav('Ideas'));
      await tester.pumpAndSettle();
      unawaited(CollectionPage.open(shellContext));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar, skipOffstage: false), findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final bool delayedClipboard in <bool>[false, true]) {
      testWidgets(
        'pushed wishlist notice ends on Back and tab change at $size (delayed Clipboard: $delayedClipboard)',
        (tester) async {
          String? copied;
          final Completer<void> clipboard = Completer<void>();
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (MethodCall call) async {
              if (call.method == 'Clipboard.setData') {
                copied =
                    (call.arguments as Map<Object?, Object?>)['text'] as String;
                if (delayedClipboard) await clipboard.future;
              }
              return null;
            },
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null),
          );
          final AppScope scope = await _shell(tester, size);
          await scope.wishlist.add('B08');
          await tester.pumpAndSettle();
          final BuildContext shellContext = tester.element(
            find.byType(AppShell),
          );
          final ScaffoldMessengerState root = ScaffoldMessenger.of(
            shellContext,
          );

          unawaited(CollectionPage.open(shellContext));
          await tester.pumpAndSettle();
          for (final String key in <String>[
            'wishlist-disclosure',
            'wishlist-copy',
          ]) {
            await tester.ensureVisible(_key(key));
            await tester.pumpAndSettle();
            await tester.tap(_key(key));
            await tester.pumpAndSettle();
          }
          expect(copied, contains('B08'));
          expect(
            find.text(l10n.wishlistCopied),
            delayedClipboard ? findsNothing : findsOneWidget,
          );
          // The shell is still mounted under the pushed route. It must not
          // receive a second, full-window copy of the root messenger's notice.
          expect(
            find.byType(SnackBar, skipOffstage: false),
            delayedClipboard ? findsNothing : findsOneWidget,
          );
          root.showSnackBar(
            const SnackBar(content: Text('queued route notice')),
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byType(CollectionPage), findsNothing);
          if (delayedClipboard) {
            clipboard.complete();
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
          expect(find.byType(SnackBar, skipOffstage: false), findsNothing);

          await tester.tap(_nav('Ideas'));
          await tester.pumpAndSettle();
          expect(find.byType(SnackBar, skipOffstage: false), findsNothing);
          // Returning to a new pushed page must not revive the queued notice.
          unawaited(CollectionPage.open(shellContext));
          await tester.pumpAndSettle();
          expect(find.byType(SnackBar, skipOffstage: false), findsNothing);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          // A fresh tab notice still uses the page area and clears on tab change.
          ScaffoldMessenger.of(tester.element(find.byType(IdeasPage)))
              .showSnackBar(const SnackBar(content: Text('tab notice')));
          await tester.pumpAndSettle();
          expect(find.text('tab notice'), findsOneWidget);
          if (size.width >= AppShell.wideLayoutBreakpoint) {
            expect(
              tester.getRect(find.byType(SnackBar)).left,
              greaterThan(tester.getRect(find.byType(NavigationRail)).right),
            );
          }
          await tester.tap(_nav('Swatches'));
          await tester.pumpAndSettle();
          expect(find.byType(SnackBar, skipOffstage: false), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'Palette Undo clears on leaving and stays clear of the rail at $size',
      (tester) async {
        await _shell(tester, size);
        await tester.tap(_nav('Palette'));
        await tester.pumpAndSettle();
        await chooseBase(tester, 'B08');
        final ScrollPosition list = _position(tester, PalettePage);
        list.jumpTo(list.maxScrollExtent);
        await tester.pumpAndSettle();
        await tester.ensureVisible(_key('palette-regenerate'));
        await tester.tap(_key('palette-regenerate'));
        await tester.pumpAndSettle();
        expect(_key('palette-changed'), findsOneWidget);
        if (size.width >= 720) {
          expect(
            tester.getRect(find.byType(PaletteToastBar)).left,
            greaterThan(tester.getRect(find.byType(NavigationRail)).right),
          );
        }
        await tester.tap(_nav('Ideas'));
        await tester.pumpAndSettle();
        expect(find.byType(PaletteToastBar, skipOffstage: false), findsNothing);
        await tester.tap(_nav('Palette'));
        await tester.pumpAndSettle();
        expect(find.byType(PaletteToastBar, skipOffstage: false), findsNothing);
      },
    );
  }

  testWidgets(
    'two-line unused-brand notice leaves Save visible without moving it',
    (tester) async {
      final AppScope scope = await _shell(tester, const Size(834, 1194));
      await tester.tap(_nav('Palette'));
      await tester.pumpAndSettle();
      await chooseBase(tester, 'B08');
      await scope.settings.setBrand(MarkerBrand.copic);
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('palette-save'));
      await tester.pumpAndSettle();
      final Rect before = tester.getRect(_key('palette-save'));
      await tester.tap(_key('palette-regenerate'));
      await tester.pumpAndSettle();
      final Rect notice = tester.getRect(
        find
            .descendant(
              of: find.byType(PaletteToastBar),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(notice.overlaps(before), isFalse);
      expect(tester.getRect(_key('palette-save')), before);
      await tester.tap(_nav('Ideas'));
      await tester.pumpAndSettle();
      expect(find.byType(PaletteToastBar, skipOffstage: false), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final double scale in <double>[2, 3.1]) {
    for (final String language in <String>[
      'en',
      'es',
      'de',
      'fr',
      'it',
      'pt',
    ]) {
      testWidgets(
        'chips, segments, title and mixed brand labels fit $language x$scale',
        (tester) async {
          _window(tester, const Size(390, 1400), scale);
          final AppLocalizations t = lookupAppLocalizations(Locale(language));
          int selected = 0;
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) => Column(
                    children: <Widget>[
                      InkPageHeader(
                        title: t.swatchesTitle,
                        trailing: t.swatchesCountOf(503, 503),
                      ),
                      InkChipRow(
                        wrap: true,
                        children: <Widget>[
                          for (final String label in <String>[
                            t.swatchesAllFilter,
                            t.swatchesOwnedOnly,
                            t.swatchesFavoritesOnly,
                          ])
                            InkChip(
                              label: label,
                              selected: false,
                              onSelected: (_) {},
                            ),
                        ],
                      ),
                      InkSegmented<int>(
                        expand: true,
                        selected: selected,
                        onChanged: (value) => setState(() => selected = value),
                        segments: <InkSegment<int>>[
                          InkSegment<int>(
                            value: 0,
                            label: t.settingsAppearanceSystem,
                          ),
                          InkSegment<int>(
                            value: 1,
                            label: t.settingsAppearanceLight,
                          ),
                          InkSegment<int>(
                            value: 2,
                            label: t.settingsAppearanceDark,
                          ),
                        ],
                      ),
                      const PaletteStrip(
                        colors: <String>['#112233', '#223344', '#334455'],
                        labels: <String>['B115', 'V234', 'G724'],
                        brandLabels: <String>[
                          'Ohuhu',
                          'Promarker',
                          'Promarker',
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expectNoTruncation(tester, '$language x$scale');
          final Rect segment = tester.getRect(find.byType(InkSegmented<int>));
          await tester.tap(find.text(t.settingsAppearanceLight));
          await tester.pumpAndSettle();
          expect(tester.getRect(find.byType(InkSegmented<int>)), segment);
          for (final Finder controls in <Finder>[
            find.byType(InkChip),
            find.byType(InkSegmented<int>),
          ]) {
            for (final Element control in controls.evaluate()) {
              final Finder target = find.byElementPredicate(
                (e) => identical(e, control),
              );
              final Rect bounds = tester.getRect(target);
              for (final Element text
                  in find
                      .descendant(of: target, matching: find.byType(RichText))
                      .evaluate()) {
                final RenderParagraph paragraph =
                    text.renderObject! as RenderParagraph;
                expect(
                  paragraph.localToGlobal(Offset.zero).dy,
                  greaterThanOrEqualTo(bounds.top),
                );
                expect(
                  paragraph.localToGlobal(Offset(0, paragraph.size.height)).dy,
                  lessThanOrEqualTo(bounds.bottom),
                );
              }
            }
          }
        },
      );
    }
  }

  for (final Brightness brightness in Brightness.values) {
    for (final LogicalKeyboardKey key in <LogicalKeyboardKey>[
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.space,
    ]) {
      testWidgets(
        'base field has a strong theme focus ring and opens with $key in $brightness',
        (tester) async {
          await pumpPalette(tester);
          tester.platformDispatcher.platformBrightnessTestValue = brightness;
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          await tester.pumpAndSettle();
          final Finder field = _key('palette-base-field');
          Focus.of(tester.element(_key('palette-base-value'))).requestFocus();
          await tester.pumpAndSettle();
          final Material material = tester.widget<Material>(
            find.descendant(of: field, matching: find.byType(Material)).first,
          );
          final BorderSide side =
              (material.shape! as RoundedRectangleBorder).side;
          expect(side.color, InkColors.of(tester.element(field)).action);
          expect(side.width, greaterThanOrEqualTo(3));
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
          expect(_key('palette-base-picker'), findsOneWidget);
        },
      );
    }
  }

  for (final String language in <String>['en', 'es', 'de', 'fr', 'it', 'pt']) {
    for (final double scale in <double>[1, 3.1]) {
      testWidgets(
        'Swatches title bounds stay fixed across filters $language x$scale',
        (tester) async {
          await _shell(
            tester,
            // Keep the phone width while allowing the AX3 empty-state
            // illustration and instructions below the header to fit.
            const Size(390, 1800),
            scale: scale,
            locale: Locale(language),
          );
          final AppLocalizations t = lookupAppLocalizations(Locale(language));
          final Finder header = find.byType(InkPageHeader);
          final Finder title = find.descendant(
            of: header,
            matching: find.text(t.swatchesTitle),
          );
          Rect renderedTitle() {
            final RenderParagraph paragraph = tester
                .renderObject<RenderParagraph>(
                  find.descendant(of: title, matching: find.byType(RichText)),
                );
            // Include FittedBox's paint transform: the layout size alone hides
            // a change in the rendered font size and its vertical position.
            return MatrixUtils.transformRect(
              paragraph.getTransformTo(null),
              paragraph.paintBounds,
            );
          }

          await tester.tap(find.text(t.swatchesAllFilter));
          await tester.pumpAndSettle();
          final String allCount = tester
              .widget<InkPageHeader>(header)
              .trailing!;
          final Rect before = renderedTitle();
          final Rect headerBefore = tester.getRect(header);
          for (final String filter in <String>[
            t.swatchesFavoritesOnly,
            t.swatchesAllFilter,
            t.swatchesOwnedOnly,
            t.swatchesAllFilter,
          ]) {
            await tester.tap(find.text(filter));
            await tester.pumpAndSettle();
            final String count = tester.widget<InkPageHeader>(header).trailing!;
            if (filter == t.swatchesFavoritesOnly) {
              expect(count, startsWith('0 '));
              expect(count, isNot(allCount));
            } else if (filter == t.swatchesAllFilter) {
              expect(count, allCount);
            } else {
              expect(count, isNot(allCount));
            }
            expect(renderedTitle(), before, reason: filter);
            expect(tester.getRect(header), headerBefore, reason: filter);
            expect(tester.takeException(), isNull);
          }
        },
      );
    }

    testWidgets('phone headers fit AX3 in $language', (tester) async {
      await _shell(
        tester,
        const Size(390, 844),
        scale: 3.1,
        locale: Locale(language),
      );
      final AppLocalizations t = lookupAppLocalizations(Locale(language));
      expect(tester.takeException(), isNull);
      final Finder header = find.byType(InkPageHeader);
      final Finder title = find.descendant(
        of: header,
        matching: find.text(t.swatchesTitle),
      );
      final Finder counter = find
          .descendant(of: header, matching: find.byType(Text))
          .at(1);
      expect(
        tester.getRect(title).right,
        lessThanOrEqualTo(tester.getRect(counter).left),
      );
      await tester.tap(_nav(t.ideasTitle));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final Rect before = tester.getRect(_key('ideas-view'));
      final Rect search = tester.getRect(_key('ideas-search'));
      await tester.tap(find.text(t.ideasDiarySegment));
      await tester.pumpAndSettle();
      expect(tester.getRect(_key('ideas-view')), before);
      expect(tester.getRect(_key('diary-add-slot')), search);
      expect(tester.takeException(), isNull);
    });
  }
}
