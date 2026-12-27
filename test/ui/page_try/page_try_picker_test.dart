import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_colors.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/l10n.dart';
import '../tools/tools_test_support.dart' show emptySettings, mixOnSettings;
import 'page_try_test_support.dart';

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(key('page-try-open-colours'));
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<AppScope> _paintStage(
  WidgetTester tester,
  PageTrySession session, {
  AppSettingsState? settings,
  Locale locale = const Locale('en'),
  double textScale = 1,
  Future<void> Function(AppScope scope)? before,
}) async {
  final AppScope scope = await pumpPageTry(
    tester,
    session,
    settingsState: settings ?? mixOnSettings(),
    locale: locale,
    textScale: textScale,
  );
  await settle(tester, () => session.collection != null);
  if (before != null) {
    await before(scope);
    await session.loadCollection(scope);
  }
  await openPaintStage(tester, session);
  await tester.pumpAndSettle();
  return scope;
}

Set<String> _ids(Iterable<MarkerColor> colors) => <String>{
  for (final MarkerColor c in colors) c.colorId,
};

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  testWidgets(
    'my markers: only the ones owned, with ink, never the colourless blender',
    (WidgetTester tester) async {
      final PageTrySession session = fakeSession();
      await _paintStage(
        tester,
        session,
        before: (AppScope scope) => scope.dried.add('ohuhu_oahu:BV04'),
      );
      expect(session.source, PageTrySource.mine);
      final Set<String> mine = _ids(session.sourceColors);
      // Classic 160 of Ohuhu, the Copic markers and the DecoTime ones, mixed.
      expect(mine.any((String id) => id.startsWith('ohuhu_oahu:')), isTrue);
      expect(
        mine,
        containsAll(<String>['copic:B00', 'copic:R20', 'decotime:01']),
      );
      // Not dried out, not the blender.
      expect(mine, isNot(contains('ohuhu_oahu:BV04')));
      expect(mine, isNot(contains('ohuhu_oahu:0')));
      expect(
        session.sourceColors.any(
          (MarkerColor c) => c.newName.toLowerCase().contains('blender'),
        ),
        isFalse,
      );
      // Nothing it does not own: fewer Ohuhu markers than the whole range.
      final PageTryCollection collection = session.collection!;
      expect(
        collection.mineOf(MarkerBrand.ohuhuOahu).length,
        lessThan(collection.rangeOf(MarkerBrand.ohuhuOahu).length),
      );
      await _openSheet(tester);
      expect(key('page-try-source'), findsOneWidget);
      expect(find.text(l10n.collectionMarkers(mine.length)), findsOneWidget);
      // The first markers are on screen, as swatches.
      expect(
        key('page-try-marker-${session.sourceColors.first.colorId}'),
        findsOneWidget,
      );
    },
  );

  testWidgets('my markers can be narrowed to a brand, a set or a range', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    await _paintStage(tester, session);
    await _openSheet(tester);

    // A brand.
    await tester.tap(key('page-try-brand-field'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageTryAllMyBrands), findsWidgets);
    expect(find.text('Copic'), findsOneWidget);
    expect(find.text('DecoTime'), findsOneWidget);
    // A brand the user owns nothing of is not offered.
    expect(find.text('Arrtx'), findsNothing);
    await tester.tap(find.text('Copic'));
    await tester.pumpAndSettle();
    expect(
      session.sourceColors.every((MarkerColor c) => c.brandId == 'copic'),
      isTrue,
    );
    expect(session.sourceColors, isNotEmpty);

    // A range of Copic: not a set, because only Ohuhu has them.
    await tester.tap(key('page-try-group-field'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageTryAllRanges), findsWidgets);
    expect(find.text('Sketch'), findsOneWidget);
    await tester.tap(find.text('Sketch'));
    await tester.pumpAndSettle();
    expect(session.mineFilter.group, 'sketch');

    // Back to Ohuhu: its sets, the ones the user owns.
    await tester.tap(key('page-try-brand-field'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ohuhu'));
    await tester.pumpAndSettle();
    await tester.tap(key('page-try-group-field'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageTryAllSets), findsWidgets);
    expect(
      find.text(l10n.packSetFullLabel(OahuSet.classic160)),
      findsOneWidget,
    );
    expect(find.text(l10n.packSetFullLabel(OahuSet.classic320)), findsNothing);
  });

  testWidgets('the whole brand offers markers the user does not own', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    await _paintStage(tester, session);
    final int owned = session.collection!.mineOf(MarkerBrand.ohuhuOahu).length;
    await _openSheet(tester);
    await _choose(tester, l10n.pageTrySourceRange);
    expect(session.source, PageTrySource.range);
    expect(session.rangeFilter.brand, MarkerBrand.ohuhuOahu);
    final List<MarkerColor> range = session.sourceColors;
    expect(range.length, greaterThan(owned));
    expect(range.every((MarkerColor c) => c.brandId == 'ohuhu_oahu'), isTrue);
    expect(find.text(l10n.pageTryRangeNote), findsOneWidget);
    // A set of the whole range, owned or not.
    await tester.tap(key('page-try-group-field'));
    await tester.pumpAndSettle();
    // The sets are a long list: the one wanted is down it.
    await tester.scrollUntilVisible(
      find.text(l10n.packSetFullLabel(OahuSet.classic320)),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(
      find.text(l10n.packSetFullLabel(OahuSet.classic320)),
      findsOneWidget,
    );
  });

  testWidgets('a collection with no markers opens on the whole brand', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    await _paintStage(tester, session, settings: emptySettings());
    expect(session.collection!.mine, isEmpty);
    expect(session.source, PageTrySource.range);
    expect(session.sourceColors, isNotEmpty);
    expect(session.selected, isNotNull);
    await _openSheet(tester);
    expect(find.text(l10n.pageTryRangeNote), findsOneWidget);
    // "My markers" says there is none and offers the whole brand.
    await _choose(tester, l10n.pageTrySourceMine);
    expect(find.text(l10n.pageTryNoMarkersOwned), findsOneWidget);
    expect(key('page-try-open-range'), findsOneWidget);
  });

  testWidgets('search narrows by code or name and a pick closes the sheet', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    await _paintStage(tester, session);
    await _openSheet(tester);
    await tester.enterText(key('page-try-search'), 'B00');
    await tester.pumpAndSettle();
    expect(key('page-try-marker-copic:B00'), findsOneWidget);
    await tester.tap(key('page-try-marker-copic:B00'));
    await tester.pumpAndSettle();
    expect(session.selected!.colorId, 'copic:B00');
    expect(key('page-try-search'), findsNothing);
  });

  testWidgets('a palette is offered as the colours to paint with', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    final AppScope scope = await _paintStage(tester, session);
    final List<MarkerColor> colors = session.collection!.mine.take(4).toList();
    session.loadPalette(
      PageTryPalette(name: l10n.pageTryFromPalette, colors: colors),
    );
    expect(session.source, PageTrySource.palette);
    expect(session.selected!.colorId, colors.first.colorId);
    await tester.pumpAndSettle();
    await _openSheet(tester);
    expect(find.text(l10n.pageTryFromPalette), findsOneWidget);
    expect(find.text(l10n.collectionMarkers(4)), findsWidgets);
    // The saved palettes are on offer next to it.
    await scope.savedPalettes.save(
      SavedPalette(
        id: 'p1',
        brandId: 'copic',
        name: 'Rosas',
        baseCode: 'R20',
        baseName: 'Blush',
        mode: PaletteMode.analogous,
        paletteSize: 3,
        createdAtEpochMs: 1,
        colorCodes: const <String>['R20', 'E00', 'B00'],
      ),
    );
    await tester.tap(key('page-try-palette-field'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageTryFromPalette), findsWidgets);
    expect(find.text('Rosas'), findsOneWidget);
    await tester.tap(find.text('Rosas'));
    await tester.pumpAndSettle();
    expect(session.palette!.name, 'Rosas');
    expect(_ids(session.sourceColors), <String>{
      'copic:R20',
      'copic:E00',
      'copic:B00',
    });
  });

  testWidgets('an incoming palette never selects its blender as paint', (
    tester,
  ) async {
    final PageTrySession session = fakeSession();
    await _paintStage(tester, session);
    final MarkerColor blender = session
        .collection!
        .catalogues[MarkerBrand.ohuhuOahu]!
        .firstWhere((c) => c.colorId == 'ohuhu_oahu:0');
    final MarkerColor pigment = MarkerColor(
      brandId: MarkerBrand.custom.id,
      newCode: '0',
      newName: 'Red',
      oldCode: '0',
      oldName: 'Red',
      hex: 'cc2222',
      sets: const [],
      blender: false,
    );
    session.loadPalette(
      PageTryPalette(name: l10n.pageTryFromPalette, colors: [blender, pigment]),
    );
    expect(session.selected?.colorId, pigment.colorId);
    expect(_ids(session.sourceColors), {pigment.colorId});
    await tester.pumpAndSettle();
    await _openSheet(tester);
    expect(key('page-try-marker-ohuhu_oahu:0'), findsNothing);
    expect(key('page-try-marker-${pigment.colorId}'), findsOneWidget);
  });

  testWidgets('a restored blender-only palette stays saved with no paint', (
    tester,
  ) async {
    final PageTrySession session = fakeSession();
    final AppScope scope = await _paintStage(tester, session);
    final SavedPalette legacy = SavedPalette.fromJson({
      'id': 'legacy',
      'name': 'Legacy tools',
      'baseCode': '0',
      'baseName': 'Colorless Blender',
      'mode': PaletteMode.analogous.toJson(),
      'paletteSize': 1,
      'createdAtEpochMs': 1,
      'colorCodes': ['0'],
    });
    await scope.savedPalettes.restore({
      MarkerBrand.ohuhuOahu.id: [legacy],
    });
    final PageTryPalette restored = await resolveSavedPalette(scope, legacy);
    expect(restored.colors, isEmpty);

    await _openSheet(tester);
    await _choose(tester, l10n.pageTrySourcePalette);
    await tester.tap(key('page-try-palette-field'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(legacy.name));
    await tester.pumpAndSettle();
    expect(session.palette?.id, legacy.id);
    expect(session.sourceColors, isEmpty);
    expect(key('page-try-empty'), findsOneWidget);
    expect(key('page-try-marker-ohuhu_oahu:0'), findsNothing);
    await scope.savedPalettes.load();
    expect(
      scope.savedPalettes.palettesOf(MarkerBrand.ohuhuOahu).single,
      legacy,
    );
  });

  for (final ({Locale locale, double scale}) env
      in <({Locale locale, double scale})>[
        (locale: const Locale('en'), scale: 1),
        (locale: const Locale('es'), scale: 1),
        (locale: const Locale('en'), scale: 1.6),
      ]) {
    testWidgets(
      'nothing in the sheet moves between sources (${env.locale} x${env.scale})',
      (WidgetTester tester) async {
        final PageTrySession session = fakeSession();
        await _paintStage(
          tester,
          session,
          locale: env.locale,
          textScale: env.scale,
        );
        await _openSheet(tester);
        final AppLocalizations t = lookupAppLocalizations(env.locale);
        Rect search() => tester.getRect(key('page-try-search'));
        Rect segmented() => tester.getRect(key('page-try-source'));
        Rect note() => tester.getRect(key('page-try-note'));
        final Rect s0 = search(), g0 = segmented();
        final double fieldsTop = tester
            .getTopLeft(key('page-try-brand-field'))
            .dy;
        final double fieldsHeight = tester
            .getSize(key('page-try-brand-field'))
            .height;
        final double noteBottom = note().bottom;

        await _choose(tester, t.pageTrySourceRange);
        expect(search(), s0);
        expect(segmented(), g0);
        expect(tester.getTopLeft(key('page-try-brand-field')).dy, fieldsTop);
        expect(
          tester.getSize(key('page-try-brand-field')).height,
          fieldsHeight,
        );
        expect(note().bottom, noteBottom);

        await _choose(tester, t.pageTrySourcePalette);
        expect(search(), s0);
        expect(segmented(), g0);
        expect(tester.getTopLeft(key('page-try-palette-field')).dy, fieldsTop);
        expect(
          tester.getSize(key('page-try-palette-field')).height,
          fieldsHeight,
        );
        expect(note().bottom, noteBottom);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
