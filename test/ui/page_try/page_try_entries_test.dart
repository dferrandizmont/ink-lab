import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_colors.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_page.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/l10n.dart';
import '../palette/palette_test_support.dart';
import 'page_try_test_support.dart';

/// Taps the button of the Palette result that opens "Try on a page".
Future<void> tapTryButton(WidgetTester tester) async {
  final Finder button = key('palette-try-page');
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  testWidgets('the Palette result opens the page with its markers', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = PageTrySession.shared = fakeSession();
    await pumpPalette(tester);
    await chooseBase(tester, 'B08');
    final List<String> codes = rowCodes(tester);

    await tapTryButton(tester);
    expect(find.byType(PageTryPage), findsOneWidget);
    expect(session.source, PageTrySource.palette);
    final PageTryPalette palette = session.palette!;
    expect(palette.name, l10n.pageTryFromPalette);
    // The base and its companions, in the order of the strip.
    expect(palette.colors.first.newCode, 'B08');
    expect(
      palette.colors.skip(1).map((MarkerColor c) => c.newCode).toList(),
      codes,
    );
    expect(session.selected, palette.colors.first);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(PageTryPage), findsNothing);
    // The palette is where it was.
    expect(rowCodes(tester), codes);
  });

  testWidgets('a page already open takes the palette and keeps its paint', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = PageTrySession.shared = fakeSession();
    await openPaintStage(tester, session);
    await tester.runAsync(
      () => session.tapAt(leftZonePixel.x, leftZonePixel.y),
    );
    // Nothing is chosen yet: the first tap has no marker.
    expect(session.revision, 0);
    session.selectColor(
      MarkerColor(
        newCode: 'K1',
        newName: 'Kept',
        oldCode: 'K1',
        oldName: 'Kept',
        hex: '123456',
        sets: const <String>[],
      ),
    );
    await tester.runAsync(
      () => session.tapAt(leftZonePixel.x, leftZonePixel.y),
    );
    await settle(tester, () => session.revision > 0);

    await pumpPalette(tester);
    await chooseBase(tester, 'B08');
    await tapTryButton(tester);
    await settle(tester, () => !session.loadingTiles && !session.suspended);
    expect(find.byType(PageTryPage), findsOneWidget);
    // The page is not asked for again: it is the one that was open.
    expect(session.stage, PageTryStage.paint);
    expect(session.palette!.colors.first.newCode, 'B08');
    expect(session.canUndo, isTrue);
    expect(key('page-try-canvas'), findsOneWidget);
    expect(key('page-try-camera'), findsNothing);
  });

  testWidgets('a saved palette opens the page from the saved list', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = PageTrySession.shared = fakeSession();
    final SavedPalette stored = SavedPalette(
      id: 'p1',
      brandId: MarkerBrand.ohuhuOahu.id,
      name: 'Stored three',
      baseCode: 'B08',
      baseName: 'Base',
      mode: PaletteMode.triad,
      paletteSize: 3,
      createdAtEpochMs: 1,
      colorCodes: const <String>['B08', '120', 'BV19'],
    );
    final AppScope scope = await pumpPalette(
      tester,
      setup: (AppScope scope) => scope.savedPalettes.save(stored),
    );
    expect(scope, isNotNull);
    await openSavedPalettesSheet(tester);
    await tapOverflowItem(
      tester,
      'palette-saved-menu-p1',
      'palette-try-p1',
      settle: false,
    );
    await settle(tester, () => session.palette != null);
    await tester.pumpAndSettle();
    expect(find.byType(PageTryPage), findsOneWidget);
    expect(session.palette!.id, 'p1');
    expect(session.palette!.name, 'Stored three');
    expect(
      session.palette!.colors.map((MarkerColor c) => c.newCode).toList(),
      <String>['B08', '120', 'BV19'],
    );
    expect(session.source, PageTrySource.palette);
  });

  testWidgets('Tools picks an owned marker and refreshes its current hex', (
    WidgetTester tester,
  ) async {
    final session = fakeSession();
    addTearDown(session.dispose);
    final AppScope scope = await pumpPageTry(
      tester,
      session,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            key: const ValueKey('test-open-tools'),
            onPressed: () =>
                PageTryPage.open(context, ownMarkers: true, session: session),
            child: const Text('Tools'),
          ),
        ),
      ),
    );
    await session.loadCollection(scope);
    final MarkerColor own = session.sourceColors.first;
    final MarkerColor foreign = session.collection!
        .rangeOf(MarkerBrand.copic)
        .first;
    session.loadPalette(
      PageTryPalette(name: 'Foreign palette', colors: [foreign]),
    );
    expect(session.selected, foreign);

    await tester.tap(key('test-open-tools'));
    await settle(tester, () => find.byType(PageTryPage).evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(session.source, PageTrySource.mine);
    expect(session.selected!.colorId, own.colorId);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await scope.ownColors.set(own.colorId, '123456');
    await tester.tap(key('test-open-tools'));
    await settle(tester, () => find.byType(PageTryPage).evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(session.selected!.colorId, own.colorId);
    expect(session.selected!.hex, '123456');
    await tester.pageBack();
    await tester.pumpAndSettle();
  });
}
