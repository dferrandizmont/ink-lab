import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/purchase_advisor.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/theme/tokens.dart';
import 'package:ink_lab/ui/widgets/color_swatch_tile.dart';
import 'package:ink_lab/ui/widgets/ink_adaptive.dart';
import 'package:ink_lab/ui/widgets/ink_sheet.dart';

import '../../support/layout_stability.dart';
import '../../support/l10n.dart';
import '../../support/tap_targets.dart';
import '../../support/truncation.dart';
import '../match/match_test_support.dart'
    show FakeImagePickerService, diskMarkerRepository, tinyPng;

import 'package:ink_lab/ui/pages/match/image_picker_service.dart';

// The marker detail sheet with all its sections (ink level, refill note, real
// swatch, shadow and light, blend, duplicates, brands), in every language, at
// 360, 412 and 768 dp, at text scale 1.0 and 1.3, in the light and the dark
// theme. Rules, as in `text_fit_test` and `segment_stability_test`: nothing
// truncated or overflowing, every tap target at least 44 x 44, and switching
// the ink level moves nothing.

Finder _key(String key) => find.byKey(ValueKey<String>(key));

/// The list of the detail: in its sheet, or in the pane next to the grid on
/// a wide tablet.
Finder _sheetScroll() => find
    .descendant(
      of: find.byWidgetPredicate(
        (Widget w) => w is InkSheet || w is InkDetailPane,
      ),
      matching: find.byType(Scrollable),
    )
    .first;

class _Env {
  const _Env(
    this.locale,
    this.width,
    this.scale,
    this.dark, {
    this.height = 800,
  });

  final Locale locale;
  final double width;
  final double height;
  final double scale;
  final bool dark;

  AppLocalizations get t => lookupAppLocalizations(locale);

  String get tag =>
      '${locale.languageCode} ${width.toInt()}×${height.toInt()}dp x$scale '
      '${dark ? 'dark' : 'light'}';
}

Future<AppScope> _pump(WidgetTester tester, _Env env) async {
  tester.view.physicalSize = Size(env.width, env.height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: diskMarkerRepository(),
    child: MaterialApp(
      locale: env.locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: env.dark ? AppTheme.dark() : AppTheme.light(),
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(env.scale)),
        child: child!,
      ),
      home: Scaffold(
        body: SwatchesPage(
          picker: FakeImagePickerService(PhotoPicked(tinyPng)),
        ),
      ),
    ),
  );
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  await tester.tap(find.text(env.t.swatchesAllFilter));
  await tester.pumpAndSettle();
  return scope;
}

Future<void> _open(WidgetTester tester, String code) async {
  await tester.enterText(find.byType(TextField), code);
  await tester.pumpAndSettle();
  final Finder tile = find.descendant(
    of: find.byType(ColorSwatchTile),
    matching: find.text(code),
  );
  final Finder gridScroll = find
      .descendant(
        of: find.byKey(SwatchesPage.pageKey),
        matching: find.byWidgetPredicate(
          (Widget widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      )
      .first;
  await tester.scrollUntilVisible(tile, 120, scrollable: gridScroll);
  await tester.pumpAndSettle();
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

Future<void> _expand(WidgetTester tester) async {
  if (tester.getTopLeft(find.byType(InkSheet).first).dy <= 2) return;
  await tester.drag(_sheetScroll(), const Offset(0, -700));
  await tester.pumpAndSettle();
}

/// Fails when anything on screen is truncated or too small to tap.
void _check(WidgetTester tester, _Env env, String where) {
  expectNoTruncation(tester, '${env.tag}: $where');
  expect(
    smallTapTargets(tester),
    isEmpty,
    reason: '${env.tag}: $where: tap targets under 44 x 44',
  );
}

/// Scrolls the sheet from its top to its end, checking every screenful.
Future<void> _walk(WidgetTester tester, _Env env, String where) async {
  final ScrollPosition position = tester
      .state<ScrollableState>(_sheetScroll())
      .position;
  position.jumpTo(0);
  await tester.pumpAndSettle();
  double offset = 0;
  while (true) {
    position.jumpTo(offset.clamp(0, position.maxScrollExtent).toDouble());
    await tester.pumpAndSettle();
    _check(tester, env, '$where @${offset.toInt()}');
    if (offset >= position.maxScrollExtent) break;
    offset += 260;
  }
  // Back to the top, so the next `scrollUntilVisible` goes the right way.
  position.jumpTo(0);
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200, scrollable: _sheetScroll());
  await tester.pumpAndSettle();
}

/// A pair of Oahu markers that are almost the same colour.
(MarkerColor, MarkerColor) _nearPair() {
  final List<MarkerColor> oahu = parseColors(
    File(MarkerBrand.ohuhuOahu.assetPath).readAsStringSync(),
    brand: MarkerBrand.ohuhuOahu,
  );
  for (final MarkerColor a in oahu) {
    for (final MarkerColor b in oahu) {
      if (a.colorId != b.colorId &&
          findNearDuplicates(a, <MarkerColor>[b]).isNotEmpty) {
        return (a, b);
      }
    }
  }
  throw StateError('no near pair');
}

void main() {
  setUpAll(loadAppFonts);

  for (final double width in <double>[390, 1100]) {
    for (final bool dark in <bool>[false, true]) {
      final _Env env = _Env(const Locale('en'), width, 1, dark);
      testWidgets('opaque detail controls while scrolling at ${env.tag}', (
        WidgetTester tester,
      ) async {
        await _pump(tester, env);
        await _open(tester, 'B08');
        final Finder frame = find.byType(
          width == 390 ? InkSheet : InkDetailPane,
        );
        if (width == 390) await _expand(tester);
        final Finder close = find.descendant(
          of: frame,
          matching: find.byTooltip(env.t.commonClose),
        );
        final Rect closeBefore = tester.getRect(close);
        final double frameHeight = tester.getSize(frame).height;

        final ScrollPosition scroll = tester
            .state<ScrollableState>(_sheetScroll())
            .position;
        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(scroll.pixels, greaterThan(0));
        expect(tester.getRect(close), closeBefore);
        expect(tester.getSize(frame).height, frameHeight);

        final Color surface = InkColors.of(tester.element(frame)).raised;
        final Finder backdrop = find.descendant(
          of: frame,
          matching: find.byWidgetPredicate(
            (Widget widget) => widget is ColoredBox && widget.color == surface,
          ),
        );
        final Finder header = find.ancestor(of: close, matching: backdrop);
        expect(header, findsOneWidget);
        final Rect bounds = tester.getRect(header);
        expect(bounds.contains(tester.getCenter(close)), isTrue);
        expect(
          bounds.contains(tester.getCenter(_key('swatch-overflow'))),
          isTrue,
        );
      });
    }
  }

  group('the primary action keeps its space', () {
    for (final Locale locale in AppLocalizations.supportedLocales) {
      for (final _Env env in <_Env>[
        _Env(locale, 320, 1.6, false),
        _Env(locale, 412, 1.0, true),
        _Env(locale, 720, 1.6, false, height: 440),
        _Env(locale, 1100, 1.6, false),
      ]) {
        testWidgets(env.tag, (WidgetTester tester) async {
          final AppScope scope = await _pump(tester, env);
          await scope.settings.setCollection(AppSettings());
          await tester.pumpAndSettle();
          await _open(tester, 'B08');
          if (find.byType(InkSheet).evaluate().isNotEmpty) {
            await _expand(tester);
          }
          final Finder primary = _key('swatch-primary');
          final Rect bounds = tester.getRect(primary);
          expect(
            find.descendant(
              of: primary,
              matching: find.text(env.t.wishlistAdd),
            ),
            findsOneWidget,
          );
          _check(tester, env, 'wishlist add');

          await scope.wishlist.add('ohuhu_oahu:B08');
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: primary,
              matching: find.text(env.t.wishlistRemove),
            ),
            findsOneWidget,
          );
          expect(tester.getRect(primary), bounds);
          _check(tester, env, 'wishlist remove');

          await scope.settings.addExtraMarkerIds(<String>{'ohuhu_oahu:B08'});
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: primary,
              matching: find.text(env.t.swatchesAddToPalette),
            ),
            findsOneWidget,
          );
          expect(tester.getRect(primary), bounds);
          _check(tester, env, 'palette base');
        });
      }
    }
  });

  group('the detail sheet fits', () {
    for (final Locale locale in AppLocalizations.supportedLocales) {
      for (final double width in const <double>[360, 412, 768]) {
        for (final double scale in const <double>[1.0, 1.3]) {
          for (final bool dark in const <bool>[false, true]) {
            final _Env env = _Env(locale, width, scale, dark);
            testWidgets(env.tag, (WidgetTester tester) async {
              final AppScope scope = await _pump(tester, env);
              await scope.markerExtras.setLevel('B08', InkLevel.runningOut);
              await scope.markerExtras.setNote('B08', 'Refilled 3 Nov');
              await scope.markerExtras.setPhoto('B08', tinyPng);
              await _open(tester, 'B08');

              // The sheet as it opens, at half height.
              _check(tester, env, 'half height');
              await _expand(tester);
              await _walk(tester, env, 'owned marker');

              // Every level, with its note, and the note editor.
              for (final String level in <String>['dried', 'full']) {
                await _scrollTo(tester, _key('swatch-ink-$level'));
                await tester.tap(_key('swatch-ink-$level'));
                await tester.pumpAndSettle();
                if (find.byType(AlertDialog).evaluate().isNotEmpty) {
                  _check(tester, env, 'dried-out offer');
                  await tester.tap(find.text(env.t.settingsCancel));
                  await tester.pumpAndSettle();
                }
                _check(tester, env, 'level $level');
              }
              await tester.tap(_key('swatch-refill-note-row'));
              await tester.pumpAndSettle();
              _check(tester, env, 'refill note dialog');
              await tester.tap(find.text(env.t.settingsCancel));
              await tester.pumpAndSettle();

              // The photo actions.
              await tester.tap(_key('swatch-photo-row'));
              await tester.pumpAndSettle();
              _check(tester, env, 'photo actions');
              await tester.tapAt(const Offset(10, 10));
              await tester.pumpAndSettle();

              // A blend, with the picker and the result.
              await _scrollTo(tester, _key('swatch-blend-button'));
              await tester.tap(_key('swatch-blend-button'));
              await tester.pumpAndSettle();
              _check(tester, env, 'blend picker');
              final Finder choice = find
                  .byWidgetPredicate(
                    (Widget w) =>
                        w.key is ValueKey<String> &&
                        (w.key! as ValueKey<String>).value.startsWith(
                          'swatch-blend-choice-',
                        ),
                  )
                  .first;
              await tester.tap(choice);
              await tester.pumpAndSettle();
              await _scrollTo(tester, _key('swatch-blend-result'));
              _check(tester, env, 'blend result');

              // The groups at the end of the sheet, open.
              await _scrollTo(tester, _key('swatch-equivalents-disclosure'));
              await tester.tap(_key('swatch-equivalents-disclosure'));
              await tester.pumpAndSettle();
              await _scrollTo(tester, _key('swatch-equivalents-all'));
              await tester.tap(_key('swatch-equivalents-all'));
              await tester.pumpAndSettle();
              await _walk(tester, env, 'all brands open');
            });
          }
        }
      }
    }
  });

  group('the sheet of a marker the user does not own fits', () {
    for (final Locale locale in AppLocalizations.supportedLocales) {
      for (final double width in const <double>[360, 768]) {
        for (final double scale in const <double>[1.0, 1.3]) {
          final _Env env = _Env(locale, width, scale, scale > 1);
          testWidgets(env.tag, (WidgetTester tester) async {
            final AppScope scope = await _pump(tester, env);
            final (MarkerColor owned, MarkerColor wanted) = _nearPair();
            await scope.settings.setOwnedSetIds(const <String>{});
            await scope.settings.setOwnedMarkerCodes(<String>{owned.newCode});
            await tester.pumpAndSettle();
            await _open(tester, wanted.newCode);
            _check(tester, env, 'half height');
            await _expand(tester);
            await _walk(tester, env, 'duplicates');
            await _scrollTo(tester, _key('swatch-duplicates'));
            expect(_key('swatch-duplicates'), findsOneWidget);
          });
        }
      }
    }
  });

  group('the ink level moves nothing', () {
    stabilityTest('chips and notes keep every row where it is', (
      WidgetTester tester,
      StabilityEnv env,
    ) async {
      final AppScope scope = await pumpStability(
        tester,
        env,
        SwatchesPage(picker: FakeImagePickerService(PhotoPicked(tinyPng))),
      );
      await tester.tap(find.text(env.t.swatchesAllFilter));
      await tester.pumpAndSettle();
      await scope.markerExtras.setNote('B08', 'Refilled 3 Nov');
      await tester.enterText(find.byType(TextField), 'B08');
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(ColorSwatchTile),
          matching: find.text('B08'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(_sheetScroll(), const Offset(0, -700));
      await tester.pumpAndSettle();
      // The drag takes the sheet to full height but, in the pane, also goes
      // past the ink level: look for it from the top.
      tester.state<ScrollableState>(_sheetScroll()).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        _key('swatch-ink-level'),
        200,
        scrollable: _sheetScroll(),
      );
      await tester.pumpAndSettle();

      Future<void> choose(String level) async {
        await tester.tap(_key('swatch-ink-$level'));
        await tester.pumpAndSettle();
        // The offer to buy a refill when it ran dry.
        if (find.byType(AlertDialog).evaluate().isNotEmpty) {
          await tester.tap(find.text(env.t.settingsCancel));
          await tester.pumpAndSettle();
        }
      }

      await expectStableAcrossSegments(
        tester,
        env: env,
        anchors: <String, Finder>{
          'ink level': _key('swatch-ink-level'),
          'full chip': _key('swatch-ink-full'),
          'running out chip': _key('swatch-ink-runningOut'),
          'dried chip': _key('swatch-ink-dried'),
          'refill note': _key('swatch-refill-note-row'),
          'photo': _key('swatch-photo-row'),
          'shadow and light': _key('swatch-shadow-light'),
        },
        segments: <StabilitySegment>[
          (name: 'full', activate: () async {}),
          (name: 'running out', activate: () => choose('runningOut')),
          (name: 'dried out', activate: () => choose('dried')),
          (name: 'full again', activate: () => choose('full')),
        ],
      );
    });
  });
}
