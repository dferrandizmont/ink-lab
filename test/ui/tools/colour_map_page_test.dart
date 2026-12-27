import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/blending_chain.dart' show isColourlessBlender;
import 'package:ink_lab/core/collection_wheel.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/tools/collection_snapshot.dart';
import 'package:ink_lab/ui/pages/tools/colour_map_page.dart';
import 'package:ink_lab/ui/pages/tools/colour_map_painter.dart';
import 'package:ink_lab/ui/pages/tools/tools_widgets.dart';
import 'package:ink_lab/ui/widgets/empty_state.dart';
import 'package:ink_lab/ui/widgets/ink_sheet.dart';
import 'package:ink_lab/ui/widgets/section_card.dart';

import '../../support/l10n.dart';
import 'tools_test_support.dart';

/// The collection as the page reads it: the markers of the active brand, or
/// of every brand with "Mix my brands". What a test expects of the map is
/// always computed from the markers the map really shows.
Future<CollectionSnapshot> snapshotOf(
  WidgetTester tester,
  AppScope scope,
) async => (await tester.runAsync(
  () => CollectionSnapshot.load(scope, respectScope: true),
))!;

/// The map on screen.
ColourMapPainter mapPainter(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((CustomPaint w) => w.painter)
    .whereType<ColourMapPainter>()
    .first;

/// The dots of the map on screen match [wheel], the one a test computed.
void expectMapShows(WidgetTester tester, CollectionWheel wheel) {
  Set<String> ids(List<WheelDot> dots) => <String>{
    for (final WheelDot d in dots) d.color.colorId,
  };
  final CollectionWheel shown = mapPainter(tester).wheel;
  expect(ids(shown.coloured), ids(wheel.coloured));
  expect(ids(shown.greys), ids(wheel.greys));
}

Future<void> tapChartAt(WidgetTester tester, Offset local) async {
  final Offset origin = tester.getTopLeft(key('colour-map-chart'));
  await tester.tapAt(origin + local);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('single scope narrows the colour map to the active brand', (
    tester,
  ) async {
    final scope = await pumpTools(
      tester,
      const ColourMapPage(),
      settingsState: mixOffSettings(),
    );
    final selected = await snapshotOf(tester, scope);
    expect(selected.ownedBrands, [MarkerBrand.ohuhuOahu]);
    expect(key('colour-map-chart'), findsOneWidget);
    ColourMapPainter painter() => mapPainter(tester);
    expect(
      painter().wheel.coloured.every((d) => d.color.brandId == 'ohuhu_oahu'),
      isTrue,
    );
    expect(
      painter().wheel.greys.every((d) => d.color.brandId == 'ohuhu_oahu'),
      isTrue,
    );
    expectMapShows(tester, CollectionWheel.of(selected.usable));
    await scope.settings.setScope(BrandScope.mixedBrands);
    await tester.pumpAndSettle();
    expect(
      painter().wheel.coloured.any((d) => d.color.brandId == 'decotime'),
      isTrue,
    );
    expectMapShows(
      tester,
      CollectionWheel.of((await snapshotOf(tester, scope)).usable),
    );
  });

  testWidgets(
    'a dot of another brand opens its marker with the mix on, and is not on '
    'the map with it off',
    (tester) async {
      final AppScope scope = await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: mixOnSettings(),
      );
      final CollectionSnapshot snapshot = await snapshotOf(tester, scope);
      final CollectionWheel wheel = CollectionWheel.of(snapshot.usable);
      expectMapShows(tester, wheel);
      final Size size = tester.getSize(key('colour-map-chart'));
      final ColourMapLayout layout = ColourMapLayout(size);
      // A Copic or DecoTime dot that a tap on it reaches (no Ohuhu dot
      // nearer to the finger).
      final WheelDot other = wheel.coloured.firstWhere(
        (WheelDot d) =>
            d.color.brandId != MarkerBrand.ohuhuOahu.id &&
            colourMapHit(layout.position(d), size, wheel)?.dot.color.colorId ==
                d.color.colorId,
      );
      final String brandLine =
          '${MarkerBrand.fromId(other.color.brandId).label} · '
          '#${other.color.hex.toUpperCase()}';

      await tapChartAt(tester, layout.position(other));
      expect(key('tools-marker-info'), findsOneWidget);
      expect(find.text(brandLine), findsOneWidget);
      expect(find.text(l10n.toolsMarkerOwned), findsOneWidget);
      await tester.tap(find.byTooltip(l10n.commonClose));
      await tester.pumpAndSettle();

      // The mix off: the map is the active brand's, and that marker is not
      // on it any more, whatever is now under the finger.
      await scope.settings.setScope(BrandScope.singleBrand);
      await tester.pumpAndSettle();
      expect(
        mapPainter(tester).wheel.coloured
            .any((WheelDot d) => d.color.colorId == other.color.colorId),
        isFalse,
      );
      await tapChartAt(tester, layout.position(other));
      expect(find.text(brandLine), findsNothing);
    },
  );
  setUpAll(loadAppFonts);

  group('ColourMapPage', () {
    testWidgets('a blender stays in inventory without making map coverage', (
      tester,
    ) async {
      const String blender = 'ohuhu_oahu:0';
      final AppScope scope = await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: AppSettingsState(
          onboardingCompleted: true,
          settings: AppSettings(extraMarkerIds: const {blender}),
        ),
      );
      final CollectionSnapshot snapshot = await snapshotOf(tester, scope);
      expect(snapshot.ownedIds, {blender});
      expect(snapshot.ownedCounts, {MarkerBrand.ohuhuOahu: 1});
      expect(snapshot.usablePigments, isEmpty);
      expect(find.text(l10n.errNoAvailableColors), findsOneWidget);
      expect(find.text(l10n.allMarkersDried), findsNothing);
      expect(key('colour-map-chart'), findsNothing);

      await scope.dried.add(blender);
      await tester.pumpAndSettle();
      expect(find.text(l10n.errNoAvailableColors), findsOneWidget);
      expect(find.text(l10n.allMarkersDried), findsNothing);
    });

    testWidgets('a usable blender does not hide that every colour is dried', (
      tester,
    ) async {
      const String blender = 'ohuhu_oahu:0';
      final AppScope scope = await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: AppSettingsState(
          onboardingCompleted: true,
          settings: AppSettings(ownedSetIds: const {'classic_40'}),
        ),
      );
      final CollectionSnapshot snapshot = await snapshotOf(tester, scope);
      for (final MarkerColor c in snapshot.owned) {
        if (!isColourlessBlender(c)) await scope.dried.add(c.colorId);
      }
      expect(scope.dried.contains(blender), isFalse);
      await tester.pumpAndSettle();
      expect(find.text(l10n.allMarkersDried), findsOneWidget);
      expect(find.text(l10n.errNoAvailableColors), findsNothing);
    });

    testWidgets('whole-range dots exclude a blender with a colour override', (
      tester,
    ) async {
      const String blender = 'ohuhu_oahu:0';
      final scope = await pumpTools(
        tester,
        const ColourMapPage(),
        // An older own-colour override can make a bundled blender chromatic.
        setup: (AppScope scope) => scope.ownColors.set(blender, 'cc2222'),
      );
      final snapshot = await snapshotOf(tester, scope);
      expect(
        snapshot
            .rangeOf(MarkerBrand.ohuhuOahu)
            .singleWhere((c) => c.colorId == blender)
            .hex,
        'cc2222',
      );
      await tester.tap(key('colour-map-range-switch'));
      await tester.pumpAndSettle();
      final ColourMapPainter painter = mapPainter(tester);
      expect(painter.range, isNotEmpty);
      expect(
        painter.range.map((dot) => dot.color.colorId),
        isNot(contains(blender)),
      );
    });

    testWidgets('lists every hue band with the counts of the collection', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: mixOnSettings(),
      );
      final CollectionSnapshot snapshot = await snapshotOf(tester, scope);
      final CollectionWheel wheel = CollectionWheel.of(snapshot.usable);

      expect(key('colour-map-chart'), findsOneWidget);
      expect(key('colour-map-greys'), findsOneWidget);
      int shown = 0;
      for (final HueFamily family in HueFamily.values) {
        final Finder row = key('colour-map-family-${family.name}');
        expect(row, findsOneWidget, reason: family.name);
        expect(
          find.descendant(
            of: row,
            matching: find.text('${wheel.familyCount(family)}'),
          ),
          findsOneWidget,
          reason: family.name,
        );
        shown += wheel.familyCount(family);
      }
      expect(shown, wheel.coloured.length);
      // The colourless blender is owned and has no dot.
      expect(
        shown + wheel.greys.length,
        snapshot.usable.where((c) => !isColourlessBlender(c)).length,
      );
      expect(
        find.descendant(
          of: key('colour-map-family-greys'),
          matching: find.text('${wheel.greys.length}'),
        ),
        findsOneWidget,
      );
      expect(find.text(l10n.toolsMapIntro), findsOneWidget);
    });

    testWidgets(
      'mixes brands: Ohuhu set plus single Copic and DecoTime markers',
      (WidgetTester tester) async {
        final AppScope scope = await pumpTools(
          tester,
          const ColourMapPage(),
          settingsState: mixOnSettings(),
        );
        final CollectionSnapshot snapshot = await snapshotOf(tester, scope);
        expectMapShows(tester, CollectionWheel.of(snapshot.usable));
        expect(snapshot.ownedBrands, <MarkerBrand>[
          MarkerBrand.ohuhuOahu,
          MarkerBrand.decoTime,
          MarkerBrand.copic,
        ]);
        int of(MarkerBrand b) =>
            snapshot.owned.where((MarkerColor c) => c.brandId == b.id).length;
        expect(of(MarkerBrand.ohuhuOahu), greaterThanOrEqualTo(160));
        expect(of(MarkerBrand.copic), 7);
        expect(of(MarkerBrand.decoTime), 2);
      },
    );

    testWidgets('tapping an owned dot shows its code, name, brand and hex', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: mixOnSettings(),
      );
      final CollectionSnapshot snapshot = await snapshotOf(tester, scope);
      final CollectionWheel wheel = CollectionWheel.of(snapshot.usable);
      expectMapShows(tester, wheel);
      final Size size = tester.getSize(key('colour-map-chart'));
      final ColourMapLayout layout = ColourMapLayout(size);
      final WheelDot dot = wheel.coloured.first;
      final ColourMapHit expected = colourMapHit(
        layout.position(dot),
        size,
        wheel,
      )!;
      expect(expected.owned, isTrue);

      await tapChartAt(tester, layout.position(dot));
      expect(key('tools-marker-info'), findsOneWidget);
      final MarkerColor shown = expected.dot.color;
      expect(find.text(shown.newCode), findsWidgets);
      expect(find.text(shown.newName), findsOneWidget);
      expect(find.text(l10n.toolsMarkerOwned), findsOneWidget);
      expect(
        find.text(
          '${MarkerBrand.fromId(shown.brandId).label} · '
          '#${shown.hex.toUpperCase()}',
        ),
        findsOneWidget,
      );

      // The sheet hugs its content: it is not a full-height sheet that is
      // empty below the header.
      final double screen =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(
        tester.getSize(find.byType(InkSheet)).height,
        lessThan(screen / 3),
      );

      // Closing the sheet clears the ring and leaves the page as it was.
      await tester.tap(find.byTooltip(l10n.commonClose));
      await tester.pumpAndSettle();
      expect(key('tools-marker-info'), findsNothing);
    });

    testWidgets('tapping empty space does nothing', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: mixOnSettings(),
      );
      final CollectionSnapshot snapshot = await snapshotOf(tester, scope);
      final CollectionWheel wheel = CollectionWheel.of(snapshot.usable);
      expectMapShows(tester, wheel);
      final Size size = tester.getSize(key('colour-map-chart'));
      // A point of the map with no dot within reach of a finger.
      Offset? empty;
      for (double y = 10; y < size.height && empty == null; y += 8) {
        for (double x = 10; x < size.width && empty == null; x += 8) {
          if (colourMapHit(Offset(x, y), size, wheel) == null) {
            empty = Offset(x, y);
          }
        }
      }
      expect(empty, isNotNull);
      await tapChartAt(tester, empty!);
      expect(key('tools-marker-info'), findsNothing);
    });

    testWidgets('the whole range appears faintly and its dots can be tapped', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: mixOnSettings(),
      );
      final CollectionSnapshot snapshot = await snapshotOf(tester, scope);
      final CollectionWheel wheel = CollectionWheel.of(snapshot.usable);
      expectMapShows(tester, wheel);
      final Size size = tester.getSize(key('colour-map-chart'));
      final ColourMapLayout layout = ColourMapLayout(size);
      final List<WheelDot> range = <WheelDot>[
        for (final MarkerBrand b in snapshot.ownedBrands)
          for (final MarkerColor c in snapshot.rangeOf(b))
            if (WheelDot.of(c) case final WheelDot d)
              if (!d.isGrey) d,
      ];
      // A range dot with no owned dot within reach.
      final WheelDot lonely = range.firstWhere((WheelDot d) {
        final ColourMapHit? hit = colourMapHit(
          layout.position(d),
          size,
          wheel,
          range: range,
        );
        return hit != null &&
            !hit.owned &&
            hit.dot.color.colorId == d.color.colorId;
      });

      await tapChartAt(tester, layout.position(lonely));
      expect(
        key('tools-marker-info'),
        findsNothing,
        reason: 'range dots are hidden until asked for',
      );

      await tester.tap(key('colour-map-range-switch'));
      await tester.pumpAndSettle();
      await tapChartAt(tester, layout.position(lonely));
      expect(key('tools-marker-info'), findsOneWidget);
      expect(find.text(l10n.toolsMarkerNotOwned), findsOneWidget);
      expect(find.text(lonely.color.newName), findsOneWidget);
    });

    testWidgets('the grey strip opens a grey', (WidgetTester tester) async {
      final AppScope scope = await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: mixOnSettings(),
      );
      final CollectionSnapshot snapshot = await snapshotOf(tester, scope);
      final CollectionWheel wheel = CollectionWheel.of(snapshot.usable);
      expectMapShows(tester, wheel);
      expect(wheel.greys, isNotEmpty);
      final Size size = tester.getSize(key('colour-map-greys'));
      final List<Offset> places = valueStripPositions(wheel.greys, size);
      final Offset origin = tester.getTopLeft(key('colour-map-greys'));
      await tester.ensureVisible(key('colour-map-greys'));
      await tester.pumpAndSettle();
      final Offset moved = tester.getTopLeft(key('colour-map-greys'));
      expect(moved.dx, origin.dx);
      final WheelDot expected = valueStripHit(places.first, size, wheel.greys)!;
      await tester.tapAt(moved + places.first);
      await tester.pumpAndSettle();
      expect(key('tools-marker-info'), findsOneWidget);
      expect(find.text(expected.color.newName), findsOneWidget);
    });

    testWidgets(
      'a hue band opens the list of its markers, brand shown when mixed',
      (WidgetTester tester) async {
        await pumpTools(
          tester,
          const ColourMapPage(),
          settingsState: mixOnSettings(),
        );
        final Finder row = key('colour-map-family-red');
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(key('tools-marker-list'), findsOneWidget);
        expect(find.text(l10n.toolsHueRed), findsWidgets);
        expect(find.byType(ToolsMarkerRow), findsWidgets);
        expect(find.text('Ohuhu'), findsWidgets, reason: 'brands are shown');
      },
    );

    testWidgets('a band with nothing in it does not open', (
      WidgetTester tester,
    ) async {
      await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: copicOnlySettings(),
      );
      // E00 / B00 / R20: no green at all.
      final Finder green = key('colour-map-family-green');
      await tester.ensureVisible(green);
      await tester.pumpAndSettle();
      await tester.tap(green);
      await tester.pumpAndSettle();
      expect(key('tools-marker-list'), findsNothing);
    });

    testWidgets('a dried-out marker leaves the map', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: copicOnlySettings(),
        setup: (AppScope s) => s.dried.add('copic:E00'),
      );
      final CollectionSnapshot snapshot = await snapshotOf(tester, scope);
      expect(snapshot.owned.length, 3);
      expect(snapshot.usable.length, 2);
      // The map counts the two that still have ink.
      int rows(String id) =>
          int.parse(tester.widget<InkListRow>(key(id)).value!);
      expect(
        <String>[
          ...HueFamily.values.map(
            (HueFamily f) => 'colour-map-family-${f.name}',
          ),
          'colour-map-family-greys',
        ].map(rows).fold<int>(0, (int a, int b) => a + b),
        2,
      );
      expect(find.text(l10n.toolsMapDriedNote), findsOneWidget);
    });

    testWidgets(
      'with nothing owned it explains instead of drawing an empty map',
      (WidgetTester tester) async {
        await pumpTools(
          tester,
          const ColourMapPage(),
          settingsState: emptySettings(),
        );
        expect(find.byType(EmptyState), findsOneWidget);
        expect(
          find.text(l10n.missingMarkersTitle(MarkerBrand.ohuhuOahu.label)),
          findsOneWidget,
        );
        expect(key('colour-map-empty-action'), findsOneWidget);
        expect(key('colour-map-chart'), findsNothing);
        // The header that promises "a marker you own" is not shown.
        expect(find.text(l10n.toolsMapIntro), findsNothing);
      },
    );

    testWidgets('with nothing owned the whole range can still be shown', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: emptySettings(),
      );
      final CollectionSnapshot snapshot = await snapshotOf(tester, scope);

      // The empty state, and the switch under it.
      expect(find.byType(EmptyState), findsOneWidget);
      expect(key('colour-map-range-switch'), findsOneWidget);
      expect(key('colour-map-chart'), findsNothing);

      await tester.tap(key('colour-map-range-switch'));
      await tester.pumpAndSettle();

      // The range of the brand is drawn, faintly, so the user sees what
      // there is.
      expect(key('colour-map-chart'), findsOneWidget);
      final List<WheelDot> range = <WheelDot>[
        for (final MarkerColor c in snapshot.rangeOf(snapshot.activeBrand))
          if (WheelDot.of(c) case final WheelDot d)
            if (!d.isGrey) d,
      ];
      expect(range, isNotEmpty);
      final Finder chart = key('colour-map-chart');
      final Finder painted = find.descendant(
        of: chart,
        matching: find.byType(CustomPaint),
      );
      final ColourMapPainter painter =
          tester.widget<CustomPaint>(painted).painter! as ColourMapPainter;
      expect(painter.range, isNotEmpty);

      // And its dots can be tapped: they are the ones the user does not own.
      await tester.ensureVisible(key('colour-map-chart'));
      await tester.pumpAndSettle();
      final Size size = tester.getSize(key('colour-map-chart'));
      final ColourMapLayout layout = ColourMapLayout(size);
      await tapChartAt(tester, layout.position(range.first));
      expect(key('tools-marker-info'), findsOneWidget);
      expect(find.text(l10n.toolsMarkerNotOwned), findsOneWidget);
    });

    testWidgets('with every marker dried out: it says so, not that nothing is '
        'owned', (WidgetTester tester) async {
      await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: copicOnlySettings(),
        setup: (AppScope s) async {
          for (final String id in <String>[
            'copic:B00',
            'copic:E00',
            'copic:R20',
          ]) {
            await s.dried.add(id);
          }
        },
      );

      // The collection is not empty: the page does not say the user owns
      // nothing, it says the markers ran dry.
      expect(find.byType(EmptyState), findsOneWidget);
      expect(
        find.text(l10n.missingMarkersTitle(MarkerBrand.copic.label)),
        findsNothing,
      );
      expect(find.text(l10n.driedTitle), findsOneWidget);
      expect(find.text(l10n.allMarkersDried), findsOneWidget);
    });

    testWidgets('a screen reader gets a summary of the chart and the list', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final AppScope scope = await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: mixOnSettings(),
      );
      final CollectionSnapshot snapshot = await snapshotOf(tester, scope);
      final CollectionWheel wheel = CollectionWheel.of(snapshot.usable);
      final String summary = l10n.toolsMapSummary(
        l10n.collectionMarkers(wheel.coloured.length + wheel.greys.length),
        wheel.emptyCells,
        CollectionWheel.cellCount,
      );
      expect(find.bySemanticsLabel(summary), findsOneWidget);
      // The dots themselves are not hundreds of nodes: the list says it all.
      expect(find.bySemanticsLabel(RegExp(r'^BV04,')), findsNothing);
      expect(find.bySemanticsLabel(RegExp(l10n.toolsHueRed)), findsWidgets);
      handle.dispose();
    });

    testWidgets('the range switch moves nothing', (WidgetTester tester) async {
      await pumpTools(
        tester,
        const ColourMapPage(),
        settingsState: mixOnSettings(),
      );
      final Rect chart = tester.getRect(key('colour-map-chart'));
      final Rect greys = tester.getRect(key('colour-map-greys'));
      final Rect red = tester.getRect(key('colour-map-family-red'));
      await tester.tap(key('colour-map-range-switch'));
      await tester.pumpAndSettle();
      expect(tester.getRect(key('colour-map-chart')), chart);
      expect(tester.getRect(key('colour-map-greys')), greys);
      expect(tester.getRect(key('colour-map-family-red')), red);
    });
  });

  group('colourMapHit', () {
    final CollectionWheel wheel = CollectionWheel.of(<MarkerColor>[
      MarkerColor(
        brandId: 'copic',
        newCode: 'R1',
        newName: 'Red',
        oldCode: 'R1',
        oldName: 'Red',
        hex: 'ff0000',
        sets: const <String>[],
      ),
    ]);
    const Size size = Size(320, 248);

    test('reaches an owned dot within a finger, not beyond', () {
      final Offset at = const ColourMapLayout(size)
          .position(wheel.coloured.single);
      expect(colourMapHit(at, size, wheel)?.owned, isTrue);
      expect(colourMapHit(at + const Offset(20, 0), size, wheel), isNotNull);
      expect(colourMapHit(at + const Offset(40, 0), size, wheel), isNull);
    });

    test('dots stay inside the map', () {
      const ColourMapLayout layout = ColourMapLayout(size);
      for (final double hue in <double>[0, 90, 180, 270, 359.9]) {
        for (final double l in <double>[0, 0.5, 1]) {
          final Offset p = layout.position(
            WheelDot(
              color: wheel.coloured.single.color,
              hue: hue,
              chroma: 0.1,
              lightness: l,
            ),
          );
          expect(layout.plot.contains(p), isTrue, reason: '$hue $l $p');
        }
      }
    });

    test('the cells tile the plot', () {
      const ColourMapLayout layout = ColourMapLayout(size);
      double area = 0;
      for (final HueFamily f in HueFamily.values) {
        for (final LightnessBand b in LightnessBand.values) {
          final Rect cell = layout.cell(f, b);
          expect(cell.width, greaterThan(0));
          expect(cell.height, greaterThan(0));
          area += cell.width * cell.height;
        }
      }
      expect(area, closeTo(layout.plot.width * layout.plot.height, 0.5));
    });

    test('greys keep apart in the value strip', () {
      final List<WheelDot> greys = CollectionWheel.of(<MarkerColor>[
        for (int i = 0; i < 30; i++)
          MarkerColor(
            brandId: 'copic',
            newCode: 'N$i',
            newName: 'N$i',
            oldCode: 'N$i',
            oldName: 'N$i',
            hex: (0x10 + i * 2).toRadixString(16).padLeft(2, '0') * 3,
            sets: const <String>[],
          ),
      ]).greys;
      final List<Offset> places = valueStripPositions(
        greys,
        const Size(320, valueStripHeight),
      );
      expect(places.length, 30);
      for (final Offset p in places) {
        expect(p.dx, inInclusiveRange(0, 320));
        expect(p.dy, inInclusiveRange(0, valueStripHeight));
      }
      // Darker to the left.
      expect(places.first.dx, lessThan(places.last.dx));
    });

    test('the darkest and lightest grey clear the left and right borders', () {
      final List<WheelDot> greys = CollectionWheel.of(<MarkerColor>[
        for (final String hex in <String>['000000', 'ffffff'])
          MarkerColor(
            brandId: 'copic',
            newCode: hex,
            newName: hex,
            oldCode: hex,
            oldName: hex,
            hex: hex,
            sets: const <String>[],
          ),
      ]).greys;
      const Size size = Size(320, valueStripHeight);
      final List<Offset> places = valueStripPositions(greys, size);
      for (final Offset p in places) {
        // A whole dot, with room to spare, on both sides.
        expect(
          p.dx - colourMapOwnedRadius,
          greaterThanOrEqualTo(colourMapInset),
        );
        expect(
          size.width - p.dx - colourMapOwnedRadius,
          greaterThanOrEqualTo(colourMapInset),
        );
      }
    });

    test('the map keeps its edge dots, and their selection ring, inside', () {
      const Size size = Size(320, 300);
      const ColourMapLayout layout = ColourMapLayout(size);
      const double ring = colourMapOwnedRadius + 4;
      // Hues at the very start and the very end of the map.
      for (final double hue in <double>[HueFamily.red.from, 349.9]) {
        final WheelDot dot = WheelDot(
          color: MarkerColor(
            brandId: 'copic',
            newCode: 'X',
            newName: 'X',
            oldCode: 'X',
            oldName: 'X',
            hex: 'ff0000',
            sets: const <String>[],
          ),
          hue: hue,
          chroma: 0.2,
          lightness: 0.6,
        );
        final Offset at = layout.position(dot);
        expect(at.dx - ring, greaterThanOrEqualTo(0));
        expect(at.dx + ring, lessThanOrEqualTo(size.width));
      }
    });
  });
}
