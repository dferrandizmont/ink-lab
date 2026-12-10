import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/collection/collection_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_chip.dart';

import '../../support/l10n.dart';
import '../../support/truncation.dart';

// The "Add by family" chips of a DecoTime collection: a grid of two equal
// columns that fills the card, one height for every chip, in every language,
// at 360 and 412 dp and at text scale 1.0 and 1.3. Where even two lines of
// label cannot hold the longest family (German and Portuguese at 1.3x on the
// narrowest phone), every chip takes a row of its own instead.

const List<String> _keys = <String>[
  'collection-family-all',
  'collection-family-decotime_base',
  'collection-family-decotime_warm_grey',
  'collection-family-decotime_cool_grey',
  'collection-family-decotime_blue_grey',
  'collection-family-decotime_green_grey',
];

Finder _key(String key) => find.byKey(ValueKey<String>(key));

class _GatedStore implements KeyValueStore {
  final InMemoryKeyValueStore inner = InMemoryKeyValueStore();
  Completer<void>? gate;
  @override
  Future<void> setStringList(String key, List<String> value) async {
    if (key == StoredAppSettingsRepository.keyExtraMarkerIds && gate != null) {
      final wait = gate!;
      gate = null;
      await wait.future;
    }
    await inner.setStringList(key, value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<AppScope> _pump(
  WidgetTester tester, {
  required Locale locale,
  required double width,
  required double scale,
  double height = 1600,
  KeyValueStore? store,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope base = AppScope.inMemory(
    markers: MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    ),
    settingsState: AppSettingsState(
      brand: MarkerBrand.decoTime,
      onboardingCompleted: true,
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
      home: const CollectionPage(),
    ),
  );
  final AppScope scope = store == null
      ? base
      : AppScope(
          settings: StoredAppSettingsRepository(
            store,
            initial: AppSettingsState(
              brand: MarkerBrand.decoTime,
              onboardingCompleted: true,
            ),
          ),
          savedPalettes: base.savedPalettes,
          matchHistory: base.matchHistory,
          ownColors: base.ownColors,
          wishlist: base.wishlist,
          dried: base.dried,
          markerExtras: base.markerExtras,
          artworkDiary: base.artworkDiary,
          blendRecipes: base.blendRecipes,
          aiSettings: base.aiSettings,
          ideaFavorites: base.ideaFavorites,
          secrets: base.secrets,
          markers: base.markers,
          aiService: base.aiService,
          child: base.child,
        );
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

List<Rect> _rects(WidgetTester tester) => <Rect>[
  for (final String key in _keys) tester.getRect(_key(key)),
];

/// Checks the grid on screen: equal columns, one height, nothing cut.
/// Returns whether it is in two columns.
bool _expectGrid(WidgetTester tester, String reason) {
  final List<Rect> rects = _rects(tester);
  final bool twoColumns = (rects[0].top - rects[1].top).abs() < 1;
  // One height for every chip.
  for (final Rect r in rects) {
    expect(
      r.height,
      moreOrLessEquals(rects.first.height, epsilon: 0.5),
      reason: '$reason: same height',
    );
  }
  if (twoColumns) {
    // Rows of two: the same top, equal columns, the same two edges.
    for (int i = 0; i < rects.length; i += 2) {
      final Rect left = rects[i];
      final Rect right = rects[i + 1];
      expect(left.top, moreOrLessEquals(right.top, epsilon: 0.5));
      expect(left.width, moreOrLessEquals(right.width, epsilon: 0.5));
      expect(left.left, moreOrLessEquals(rects[0].left, epsilon: 0.5));
      expect(right.right, moreOrLessEquals(rects[1].right, epsilon: 0.5));
      expect(
        right.left - left.right,
        moreOrLessEquals(6, epsilon: 0.5),
        reason: '$reason: chip gap',
      );
      if (i > 0) expect(left.top, greaterThan(rects[i - 2].top));
    }
  } else {
    // One column: every chip as wide as the card, one under the other.
    for (int i = 0; i < rects.length; i++) {
      expect(rects[i].width, moreOrLessEquals(rects[0].width, epsilon: 0.5));
      expect(rects[i].left, moreOrLessEquals(rects[0].left, epsilon: 0.5));
      if (i > 0) expect(rects[i].top, greaterThan(rects[i - 1].top));
    }
  }
  expectNoTruncation(tester, reason);
  // No label hides behind an ellipsis.
  for (final String key in _keys) {
    final Finder paragraph = find.descendant(
      of: _key(key),
      matching: find.byType(RichText),
    );
    final RenderParagraph p = tester.renderObject(paragraph.first);
    expect(p.didExceedMaxLines, isFalse, reason: '$reason: $key');
  }
  return twoColumns;
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('family add can be undone without removing owned markers', (
    WidgetTester tester,
  ) async {
    final scope = await _pump(
      tester,
      locale: const Locale('en'),
      width: 412,
      scale: 1,
    );
    final colors = await scope.markers.loadColors(MarkerBrand.decoTime);
    final family = colors
        .where((c) => c.sets.contains('decotime_warm_grey'))
        .toList();
    final original = family.take(2).map((c) => c.colorId).toSet();
    await scope.settings.addExtraMarkerIds(original);
    await tester.pumpAndSettle();
    await tester.ensureVisible(_key('collection-family-decotime_warm_grey'));
    await tester.tap(_key('collection-family-decotime_warm_grey'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      scope.settings.settings.extraMarkerIds,
      family.map((c) => c.colorId).toSet(),
    );
    expect(
      find.text('Added ${family.length - 2} markers from Warm greys'),
      findsOneWidget,
    );
    final unrelated = colors.firstWhere((c) => !family.contains(c)).colorId;
    await scope.settings.addExtraMarkerIds({unrelated});
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(scope.settings.settings.extraMarkerIds, {...original, unrelated});
  });

  testWidgets('whole range undo preserves the original collection', (
    tester,
  ) async {
    final scope = await _pump(
      tester,
      locale: const Locale('en'),
      width: 412,
      scale: 1,
    );
    final colors = await scope.markers.loadColors(MarkerBrand.decoTime);
    final original = colors.take(2).map((c) => c.colorId).toSet();
    await scope.settings.addExtraMarkerIds(original);
    await tester.pumpAndSettle();
    await tester.ensureVisible(_key('collection-family-all'));
    await tester.tap(_key('collection-family-all'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      scope.settings.settings.extraMarkerIds,
      colors.map((c) => c.colorId).toSet(),
    );
    expect(find.textContaining('Added '), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(scope.settings.settings.extraMarkerIds, original);
  });

  testWidgets('an older undo cannot act after another family add', (
    tester,
  ) async {
    final scope = await _pump(
      tester,
      locale: const Locale('en'),
      width: 412,
      scale: 1,
    );
    final colors = await scope.markers.loadColors(MarkerBrand.decoTime);
    final warm = colors
        .where((c) => c.sets.contains('decotime_warm_grey'))
        .map((c) => c.colorId)
        .toSet();
    final cool = colors
        .where((c) => c.sets.contains('decotime_cool_grey'))
        .map((c) => c.colorId)
        .toSet();
    await tester.ensureVisible(_key('collection-family-decotime_warm_grey'));
    await tester.tap(_key('collection-family-decotime_warm_grey'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final oldUndo = tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'Undo'))
        .onPressed!;
    await tester.ensureVisible(_key('collection-family-decotime_cool_grey'));
    await tester.tap(_key('collection-family-decotime_cool_grey'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final before = Set<String>.of(scope.settings.settings.extraMarkerIds);
    expect(before, {...warm, ...cool});
    oldUndo();
    await tester.pump(const Duration(milliseconds: 300));
    expect(scope.settings.settings.extraMarkerIds, before);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('Added ${cool.length} markers from Cool greys'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(scope.settings.settings.extraMarkerIds, warm);
  });

  testWidgets('overlapping writes undo only the IDs inserted by the second', (
    tester,
  ) async {
    final store = _GatedStore();
    final scope = await _pump(
      tester,
      locale: const Locale('en'),
      width: 412,
      scale: 1,
      store: store,
    );
    final colors = await scope.markers.loadColors(MarkerBrand.decoTime);
    final warm = colors
        .where((c) => c.sets.contains('decotime_warm_grey'))
        .map((c) => c.colorId)
        .toSet();
    final gate = store.gate = Completer<void>();
    await tester.ensureVisible(_key('collection-family-decotime_warm_grey'));
    await tester.tap(_key('collection-family-decotime_warm_grey'));
    await tester.pump();
    await tester.tap(_key('collection-family-all'));
    await tester.pump();
    gate.complete();
    // Both adds finish in the same frame: the first notice is already stale
    // when it comes up, drops itself, and the second one slides in.
    await tester.pumpAndSettle();
    expect(
      scope.settings.settings.extraMarkerIds,
      colors.map((c) => c.colorId).toSet(),
    );
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.textContaining('Warm greys'),
      ),
      findsNothing,
    );
    expect(
      find.text('Added ${colors.length - warm.length} markers'),
      findsOneWidget,
    );
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(scope.settings.settings.extraMarkerIds, warm);
  });

  testWidgets('a zero-insertion second write keeps the first undo', (
    tester,
  ) async {
    final store = _GatedStore();
    final scope = await _pump(
      tester,
      locale: const Locale('en'),
      width: 412,
      scale: 1,
      store: store,
    );
    final colors = await scope.markers.loadColors(MarkerBrand.decoTime);
    final gate = store.gate = Completer<void>();
    await tester.ensureVisible(_key('collection-family-decotime_warm_grey'));
    await tester.tap(_key('collection-family-all'));
    await tester.pump();
    await tester.tap(_key('collection-family-decotime_warm_grey'));
    await tester.pump();
    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Added ${colors.length} markers'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(scope.settings.settings.extraMarkerIds, isEmpty);
  });

  testWidgets('three rapid adds show only the latest notice', (tester) async {
    await _pump(tester, locale: const Locale('en'), width: 412, scale: 1);
    await tester.ensureVisible(_key('collection-family-decotime_warm_grey'));
    await tester.tap(_key('collection-family-decotime_warm_grey'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(_key('collection-family-decotime_cool_grey'));
    await tester.pump();
    await tester.tap(_key('collection-family-decotime_blue_grey'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.textContaining('Blue greys'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.textContaining('Cool greys'),
      ),
      findsNothing,
    );
  });

  testWidgets('leaving the route invalidates a pending notice', (tester) async {
    final store = _GatedStore();
    final scope = await _pump(
      tester,
      locale: const Locale('en'),
      width: 412,
      scale: 1,
      store: store,
    );
    final gate = store.gate = Completer<void>();
    await tester.ensureVisible(_key('collection-family-decotime_warm_grey'));
    await tester.tap(_key('collection-family-decotime_warm_grey'));
    await tester.pump();
    await tester.ensureVisible(_key('collection-add-loose'));
    await tester.tap(_key('collection-add-loose'));
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(scope.settings.settings.extraMarkerIds, isNotEmpty);
  });

  testWidgets('leaving the route ends the Undo of its visible notice', (
    tester,
  ) async {
    final scope = await _pump(
      tester,
      locale: const Locale('en'),
      width: 412,
      scale: 1,
    );
    await tester.ensureVisible(_key('collection-family-decotime_warm_grey'));
    await tester.tap(_key('collection-family-decotime_warm_grey'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final undo = tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'Undo'))
        .onPressed!;
    final before = Set<String>.of(scope.settings.settings.extraMarkerIds);
    await tester.ensureVisible(_key('collection-add-loose'));
    await tester.tap(_key('collection-add-loose'));
    await tester.pumpAndSettle();
    // The notice may still be running out, but without its Undo button.
    expect(find.widgetWithText(TextButton, 'Undo'), findsNothing);
    undo();
    await tester.pump();
    expect(scope.settings.settings.extraMarkerIds, before);
  });

  testWidgets('route cleanup preserves notices on the shared messenger', (
    tester,
  ) async {
    await _pump(tester, locale: const Locale('en'), width: 412, scale: 1);
    final shared = tester.state<ScaffoldMessengerState>(
      find.byType(ScaffoldMessenger).first,
    );
    await tester.ensureVisible(_key('collection-family-decotime_warm_grey'));
    await tester.tap(_key('collection-family-decotime_warm_grey'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(_key('collection-add-loose'));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Another feature replaces the notice on screen in the same frame the
      // route changes: the family notice must not take it down afterwards.
      shared
        ..removeCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Other notice')));
    });
    await tester.tap(_key('collection-add-loose'));
    await tester.pumpAndSettle();
    expect(find.text('Other notice'), findsOneWidget);
    // Nor once the frame is over and the family notice would have run out.
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Other notice'), findsOneWidget);
  });

  testWidgets('notice stays inside a short screen and its Undo works', (
    tester,
  ) async {
    final scope = await _pump(
      tester,
      locale: const Locale('de'),
      width: 360,
      height: 300,
      scale: 1.3,
    );
    final warmChip = _key('collection-family-decotime_warm_grey');
    await tester.ensureVisible(warmChip);
    await tester.pumpAndSettle();
    await tester.tap(warmChip);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final Rect snack = tester.getRect(find.byType(SnackBar));
    expect(snack.top, greaterThanOrEqualTo(0));
    expect(snack.bottom, lessThanOrEqualTo(300));
    expect(scope.settings.settings.extraMarkerIds, isNotEmpty);
    await tester.tap(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.byType(TextButton),
      ),
    );
    await tester.pumpAndSettle();
    expect(scope.settings.settings.extraMarkerIds, isEmpty);
  });

  final List<(String, Locale)> languages = <(String, Locale)>[
    ('en', const Locale('en')),
    ('es', const Locale('es')),
    ('de', const Locale('de')),
    ('fr', const Locale('fr')),
    ('pt', const Locale('pt')),
    ('it', const Locale('it')),
  ];
  for (final (String name, Locale locale) in languages) {
    for (final double width in <double>[360, 412]) {
      for (final double scale in <double>[1.0, 1.3]) {
        final String tag = '$name ${width.toInt()} dp x$scale';
        testWidgets('$tag: equal chips, one height, nothing cut', (
          WidgetTester tester,
        ) async {
          final AppScope scope = await _pump(
            tester,
            locale: locale,
            width: width,
            scale: scale,
          );
          // Last chip first: ensureVisible puts the chip at the top of the
          // view, so the first chip, scrolled to last, leaves the rest of
          // the grid below it, on screen, however long the page is.
          for (final String key in _keys.reversed) {
            await tester.ensureVisible(_key(key));
          }
          await tester.pumpAndSettle();
          final bool twoColumns = _expectGrid(tester, tag);
          final List<Rect> before = _rects(tester);

          // Selecting a family changes its look, not the grid (the page may
          // move as a whole: the summary above it changes).
          await tester.tap(_key('collection-family-decotime_warm_grey'));
          await tester.pumpAndSettle();
          expect(scope.settings.settings.extraMarkerIds, hasLength(10));
          await tester.tap(_key('collection-family-all'));
          await tester.pumpAndSettle();
          expect(_expectGrid(tester, '$tag (selected)'), twoColumns);
          final List<Rect> after = _rects(tester);
          for (int i = 0; i < before.length; i++) {
            expect(after[i].size, before[i].size);
            expect(after[i].left, before[i].left);
            expect(
              after[i].top - after[0].top,
              moreOrLessEquals(before[i].top - before[0].top, epsilon: 0.5),
            );
          }
        });
      }
    }
  }

  testWidgets('English at 412 dp: two columns of one line each', (
    WidgetTester tester,
  ) async {
    await _pump(tester, locale: const Locale('en'), width: 412, scale: 1.0);
    final List<InkChip> chips = <InkChip>[
      for (final String key in _keys) tester.widget<InkChip>(_key(key)),
    ];
    expect(chips.every((InkChip c) => c.lines == 1), isTrue);
    expect(chips.every((InkChip c) => c.expand), isTrue);
    expect(_expectGrid(tester, 'en 412'), isTrue);
  });

  testWidgets('a chip that asks for more lines is taller than a single line', (
    WidgetTester tester,
  ) async {
    await _pump(tester, locale: const Locale('en'), width: 412, scale: 1.0);
    final BuildContext context = tester.element(_key(_keys.first));
    expect(InkChip.visualHeight(context, 1), 36);
    expect(InkChip.visualHeight(context, 2), greaterThan(36));
  });
}
