import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/colourless_blender.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/shading_set.dart';
import 'package:ink_lab/ui/pages/swatches/swatch_neighbours_section.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/brand_label.dart';
import 'package:ink_lab/ui/widgets/color_swatch_tile.dart';
import 'package:ink_lab/ui/widgets/ink_adaptive.dart';
import 'package:ink_lab/ui/widgets/ink_sheet.dart';

import '../../support/l10n.dart';
import '../../support/layout_stability.dart';
import '../../support/tap_targets.dart';
import '../../support/truncation.dart';
import '../match/match_test_support.dart' show diskMarkerRepository;

// The warm, neutral and cool shadows under "Shadow and light". The states are
// built from whatever the logic offers for a marker that is not a blue, so the
// rules for blues can change without touching these.

Finder _key(String key) => find.byKey(ValueKey<String>(key));

/// [text] in the shadow rows (the slots above say "None" too).
Finder _inRows(String text) =>
    find.descendant(of: _key('swatch-shading'), matching: find.text(text));

/// What follows the section: it must never move.
Finder get _after => _key('after');

Future<List<MarkerColor>> _load(MarkerBrand brand) =>
    diskMarkerRepository().loadColors(brand);

bool _blue(MarkerColor c) {
  final OklabColor lab = hexToOklab(c.hex);
  return lab.b < -0.03 && lab.b.abs() > lab.a.abs();
}

/// A marker of [all] with a warm shadow and at least two markers in one of
/// the other rows, so that every kind of state can be built from it.
MarkerColor _baseWithWarm(List<MarkerColor> all) => all.firstWhere(
  (MarkerColor c) {
    if (_blue(c) || isColourlessBlender(c)) return false;
    final ShadingSet set = findShadingSet(c, all);
    return set.warm.isNotEmpty &&
        set.warm.length < ShadingRules.maxOptions &&
        set.neutral.length + set.cool.length >= 2;
  },
  orElse: () => all.firstWhere((MarkerColor c) {
    return !_blue(c) &&
        !isColourlessBlender(c) &&
        findShadingSet(c, all).warm.isNotEmpty;
  }),
);

/// Pumps the section, with a line after it, at [env].
Future<void> _pump(
  WidgetTester tester, {
  required StabilityEnv env,
  required MarkerColor marker,
  required Future<List<MarkerColor>> owned,
  ValueChanged<MarkerColor>? onSelect,
  bool dark = false,
}) async {
  tester.view.physicalSize = Size(env.width, env.height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      locale: env.locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: dark ? AppTheme.dark() : AppTheme.light(),
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(env.scale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              ShadowLightSection(
                marker: marker,
                owned: owned,
                onSelect: onSelect ?? (_) {},
              ),
              const SizedBox(key: ValueKey<String>('after'), height: 10),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

/// The list of the detail: in its sheet, or in the pane next to the grid.
Finder _detailScroll() => find
    .descendant(
      of: find.byWidgetPredicate(
        (Widget w) => w is InkSheet || w is InkDetailPane,
      ),
      matching: find.byType(Scrollable),
    )
    .first;

/// Opens the detail of [code] on the swatches page, at [size], with the
/// preview collection (Oahu 160) owned.
Future<AppScope> _openOnPage(
  WidgetTester tester,
  String code, {
  required Size size,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: diskMarkerRepository(),
    child: const SwatchesPage(),
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      home: Scaffold(body: scope),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(l10n.swatchesAllFilter));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), code);
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(
      of: find.byType(ColorSwatchTile),
      matching: find.text(code),
    ),
  );
  await tester.pumpAndSettle();
  return scope;
}

/// Brings the warm row on screen; a phone's sheet is taken to full height.
Future<void> _showRows(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    _key('swatch-shading-warm'),
    150,
    scrollable: _detailScroll(),
  );
  await tester.pumpAndSettle();
  await Scrollable.ensureVisible(
    tester.element(_key('swatch-shading-warm')),
    alignment: 0.4,
  );
  await tester.pumpAndSettle();
}

/// The code the header of the detail shows.
Finder _headerText(String code) =>
    find.descendant(of: _key('swatch-header'), matching: find.text(code));

const StabilityEnv _phone = StabilityEnv(Locale('en'), 390, 1.0, 844);

void main() {
  late List<MarkerColor> oahu;
  late MarkerColor base;

  setUpAll(() async {
    await loadAppFonts();
    oahu = await _load(MarkerBrand.ohuhuOahu);
    base = _baseWithWarm(oahu);
  });

  group('states', () {
    testWidgets('a pending collection does not show shadows from the old one', (
      WidgetTester tester,
    ) async {
      await _pump(
        tester,
        env: _phone,
        marker: base,
        owned: Future<List<MarkerColor>>.value(oahu),
      );
      final Finder warm = _key('swatch-shading-warm-0');
      expect(warm, findsOneWidget);

      final pending = Completer<List<MarkerColor>>();
      await _pump(tester, env: _phone, marker: base, owned: pending.future);
      expect(warm, findsNothing);
      pending.complete(<MarkerColor>[]);
      await tester.pumpAndSettle();
      expect(warm, findsNothing);
    });

    testWidgets('one row each, light to dark, with free places marked', (
      WidgetTester tester,
    ) async {
      final ShadingSet set = findShadingSet(base, oahu);
      await _pump(
        tester,
        env: _phone,
        marker: base,
        owned: Future<List<MarkerColor>>.value(oahu),
      );
      expect(find.text(l10n.swatchShadingTitle.toUpperCase()), findsOneWidget);
      expect(find.text(l10n.swatchShadingOrder), findsOneWidget);
      for (final ShadowTemperature t in ShadowTemperature.values) {
        final List<ShadowOption> options = set.forTemperature(t);
        for (int i = 0; i < options.length; i++) {
          expect(
            find.descendant(
              of: _key('swatch-shading-${t.name}-$i'),
              matching: find.text(options[i].color.newCode),
            ),
            findsOneWidget,
          );
        }
        expect(
          _key('swatch-shading-${t.name}-${options.length}'),
          findsNothing,
        );
        expect(
          find.descendant(
            of: _key('swatch-shading-${t.name}'),
            matching: find.text('—'),
          ),
          findsNWidgets(
            options.isEmpty ? 0 : ShadingRules.maxOptions - options.length,
          ),
        );
        expect(
          _key('swatch-shading-${t.name}-none'),
          options.isEmpty ? findsOneWidget : findsNothing,
        );
      }
      // Warm, neutral, cool, from the top.
      final List<double> tops = <double>[
        for (final String row in <String>['warm', 'neutral', 'cool'])
          tester.getTopLeft(_key('swatch-shading-$row')).dy,
      ];
      expect(tops[0], lessThan(tops[1]));
      expect(tops[1], lessThan(tops[2]));
    });

    testWidgets('a row with nothing says so', (WidgetTester tester) async {
      final ShadingSet set = findShadingSet(base, oahu);
      await _pump(
        tester,
        env: _phone,
        marker: base,
        owned: Future<List<MarkerColor>>.value(<MarkerColor>[
          base,
          for (final ShadowOption o in set.warm) o.color,
        ]),
      );
      expect(_key('swatch-shading-warm-0'), findsOneWidget);
      expect(_key('swatch-shading-neutral-none'), findsOneWidget);
      expect(_key('swatch-shading-cool-none'), findsOneWidget);
      expect(_inRows(l10n.swatchShadingRowNone), findsNWidgets(2));
      expect(_key('swatch-shading-none'), findsNothing);
    });

    testWidgets('with the three empty, one sentence takes their room', (
      WidgetTester tester,
    ) async {
      for (final List<MarkerColor> owned in <List<MarkerColor>>[
        <MarkerColor>[base],
        const <MarkerColor>[],
      ]) {
        await _pump(
          tester,
          env: _phone,
          marker: base,
          owned: Future<List<MarkerColor>>.value(owned),
        );
        expect(_key('swatch-shading-none'), findsOneWidget);
        expect(find.text(l10n.swatchShadingNone), findsOneWidget);
        // The three rows are only there to hold the room.
        final Finder rows = find.ancestor(
          of: _key('swatch-shading-warm'),
          matching: find.byType(Visibility),
        );
        expect(tester.widget<Visibility>(rows.first).visible, isFalse);
      }
    });

    testWidgets('empty temperature rows allow for a simple shadow', (
      WidgetTester tester,
    ) async {
      final List<MarkerColor> copic = await _load(MarkerBrand.copic);
      final MarkerColor rose = copic.firstWhere((c) => c.newCode == 'R01');
      final MarkerColor shade = copic.firstWhere((c) => c.newCode == 'RV14');
      await _pump(
        tester,
        env: _phone,
        marker: rose,
        owned: Future<List<MarkerColor>>.value(<MarkerColor>[shade]),
      );
      expect(
        find.descendant(
          of: _key('swatch-shadow'),
          matching: find.text(shade.newCode),
        ),
        findsOneWidget,
      );
      expect(_key('swatch-shading-none'), findsOneWidget);
      expect(_inRows('No shadow fits this colour.'), findsNothing);
      expect(_inRows(l10n.swatchShadingNone), findsOneWidget);
    });

    testWidgets('an unreadable collection is an empty one', (
      WidgetTester tester,
    ) async {
      final Completer<List<MarkerColor>> owned = Completer<List<MarkerColor>>();
      await _pump(tester, env: _phone, marker: base, owned: owned.future);
      owned.completeError(StateError('boom'));
      await tester.pump();
      await tester.pump();
      expect(_key('swatch-shading-none'), findsOneWidget);
    });

    testWidgets('tapping a shadow opens that marker', (
      WidgetTester tester,
    ) async {
      final ShadingSet set = findShadingSet(base, oahu);
      MarkerColor? picked;
      await _pump(
        tester,
        env: _phone,
        marker: base,
        owned: Future<List<MarkerColor>>.value(oahu),
        onSelect: (MarkerColor c) => picked = c,
      );
      await tester.tap(_key('swatch-shading-warm-0'));
      expect(picked?.colorId, set.warm.first.color.colorId);
      expect(smallTapTargets(tester), isEmpty);
    });

    testWidgets('a screen reader hears temperature, code, name and order', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      final ShadingSet set = findShadingSet(base, oahu);
      await _pump(
        tester,
        env: _phone,
        marker: base,
        owned: Future<List<MarkerColor>>.value(<MarkerColor>[
          base,
          for (final ShadowOption o in set.warm) o.color,
        ]),
      );
      final MarkerColor first = set.warm.first.color;
      expect(
        tester.getSemantics(_key('swatch-shading-warm-0')),
        matchesSemantics(
          label:
              '${l10n.swatchShadingWarm}, ${first.newCode}, ${first.newName}, '
              '1 of ${set.warm.length}, light to dark',
          isButton: true,
          hasTapAction: true,
        ),
      );
      expect(
        find.bySemanticsLabel(
          '${l10n.swatchShadingNeutral}, ${l10n.swatchShadingRowNone}',
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(l10n.swatchShadingTitle), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a shadow of another brand carries the brand', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      // The same markers, sold by somebody else.
      final ShadingSet set = findShadingSet(base, oahu);
      final MarkerColor other = set.warm.first.color.copyWith(
        brandId: MarkerBrand.copic.id,
      );
      await _pump(
        tester,
        env: _phone,
        marker: base,
        owned: Future<List<MarkerColor>>.value(<MarkerColor>[base, other]),
      );
      final String brand = brandShortLabel(l10n, MarkerBrand.copic);
      expect(
        find.descendant(
          of: _key('swatch-shading-warm-0'),
          matching: find.text(brand),
        ),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(_key('swatch-shading-warm-0')).label,
        contains('${MarkerBrand.copic.label} · ${other.newName}'),
      );
      semantics.dispose();
    });

    testWidgets('a new collection or marker is measured again', (
      WidgetTester tester,
    ) async {
      final Future<List<MarkerColor>> all = Future<List<MarkerColor>>.value(
        oahu,
      );
      await _pump(tester, env: _phone, marker: base, owned: all);
      expect(_key('swatch-shading-warm-0'), findsOneWidget);
      await _pump(
        tester,
        env: _phone,
        marker: base,
        owned: Future<List<MarkerColor>>.value(<MarkerColor>[base]),
      );
      expect(_key('swatch-shading-none'), findsOneWidget);
      // The darkest marker there is has nothing darker.
      final MarkerColor darkest = oahu.reduce(
        (MarkerColor a, MarkerColor b) =>
            hexToOklab(a.hex).l <= hexToOklab(b.hex).l ? a : b,
      );
      await _pump(tester, env: _phone, marker: base, owned: all);
      await _pump(tester, env: _phone, marker: darkest, owned: all);
      expect(_key('swatch-shading-none'), findsOneWidget);
    });
  });

  group('on the swatches page', () {
    /// A marker of the preview collection with a warm shadow in it, and the
    /// collection.
    ({MarkerColor marker, List<MarkerColor> owned}) pick() {
      final List<MarkerColor> owned = ownedColors(
        colors: oahu,
        brand: MarkerBrand.ohuhuOahu,
        ownedSetIds: const <String>{'classic_160'},
      );
      final pigments = owned.where((color) => !isColourlessBlender(color));
      return (marker: _baseWithWarm(pigments.toList()), owned: owned);
    }

    for (final (String name, Size size) in <(String, Size)>[
      ('a phone sheet', const Size(390, 844)),
      ('a tablet pane', const Size(1280, 800)),
    ]) {
      testWidgets('$name shows the shadows and opens the one tapped', (
        WidgetTester tester,
      ) async {
        final (:MarkerColor marker, :List<MarkerColor> owned) = pick();
        final ShadingSet set = findShadingSet(marker, owned);
        await _openOnPage(tester, marker.newCode, size: size);
        await _showRows(tester);
        await tester.tap(_key('swatch-shading-warm-0'));
        await tester.pumpAndSettle();
        tester.state<ScrollableState>(_detailScroll()).position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(_headerText(set.warm.first.color.newCode), findsOneWidget);
      });
    }

    testWidgets('a dried-out marker is not offered', (
      WidgetTester tester,
    ) async {
      final (:MarkerColor marker, :List<MarkerColor> owned) = pick();
      final MarkerColor shade = findShadingSet(marker, owned).warm.first.color;
      final AppScope scope = await _openOnPage(
        tester,
        marker.newCode,
        size: const Size(390, 844),
      );
      // The sheet is closed to dry it, as the app would have it.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await scope.dried.add(shade.colorId);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(ColorSwatchTile),
          matching: find.text(marker.newCode),
        ),
      );
      await tester.pumpAndSettle();
      await _showRows(tester);
      expect(
        find.descendant(
          of: _key('swatch-shading'),
          matching: find.text(shade.newCode),
        ),
        findsNothing,
      );
    });
  });

  group('nothing below moves', () {
    for (final StabilityEnv env in stabilityEnvs()) {
      testWidgets(env.tag, (WidgetTester tester) async {
        final ShadingSet set = findShadingSet(base, oahu);
        final MarkerColor foreign = set.warm.first.color.copyWith(
          brandId: MarkerBrand.spectrumNoir.id,
          newCode: 'XXXX000-LONG',
        );
        final Completer<List<MarkerColor>> loading =
            Completer<List<MarkerColor>>();
        final Map<String, double> after = <String, double>{};
        final Map<String, double> heights = <String, double>{};

        Future<void> state(String name, Future<List<MarkerColor>> owned) async {
          await _pump(
            tester,
            env: env,
            marker: base,
            owned: owned,
            dark: env.scale > 1,
          );
          after[name] = tester.getTopLeft(_after).dy;
          heights[name] = tester.getSize(_key('swatch-shading')).height;
          expectNoTruncation(tester, '${env.tag} $name');
        }

        await state('loading', loading.future);
        await state('full', Future<List<MarkerColor>>.value(oahu));
        await state(
          'one row',
          Future<List<MarkerColor>>.value(<MarkerColor>[base, foreign]),
        );
        await state(
          'none',
          Future<List<MarkerColor>>.value(<MarkerColor>[base]),
        );
        expect(heights.values.toSet(), hasLength(1), reason: '$heights');
        // The slots above reserve their own room; the names in them may be
        // longer than two lines only with another marker.
        expect(after['loading'], after['none'], reason: '$after');
        expect(after.values.toSet(), hasLength(1), reason: '$after');
      });
    }
  });
}
