import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
// The plugins expose their test interfaces through these packages.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

import '../../support/l10n.dart';
import '../../support/pill_shapes.dart';
import '../../support/tap_targets.dart';
import '../../support/truncation.dart';
import '../tools/tools_test_support.dart' show mixOnSettings;
import 'page_try_test_support.dart';

/// "Highlight a marker" on "Try on a page": the list, the row of "How it
/// looks", the bar over the page and the action of the zone sheet.

const Size _phone = Size(412, 892);

/// A point of each zone of [syntheticPage].
const ({int x, int y}) _left = (x: 100, y: 240);
const ({int x, int y}) _right = (x: 260, y: 240);
const ({int x, int y}) _around = (x: 5, y: 5);

Future<PageTrySession> _page(
  WidgetTester tester, {
  Size size = _phone,
  Locale locale = const Locale('en'),
  bool dark = false,
  double scale = 1,
  SampledImage? page,
}) async {
  final PageTrySession session = fakeSession(page: page);
  addTearDown(session.dispose);
  await pumpPageTry(
    tester,
    session,
    size: size,
    locale: locale,
    dark: dark,
    textScale: scale,
    settingsState: mixOnSettings(),
  );
  await settle(tester, () => session.collection != null);
  await openPaintStage(tester, session);
  await tester.pumpAndSettle();
  return session;
}

/// Two Copic markers the user has, and one of another brand.
({MarkerColor first, MarkerColor second, MarkerColor other}) _markers(
  PageTrySession session,
) {
  final List<MarkerColor> mine = session.collection!.mine;
  final List<MarkerColor> copic = mine
      .where((MarkerColor c) => c.brandId == MarkerBrand.copic.id)
      .toList();
  return (
    first: copic[4],
    second: copic[0],
    other: mine.firstWhere((MarkerColor c) => c.brandId != copic[0].brandId),
  );
}

Future<void> _paint(
  WidgetTester tester,
  PageTrySession session,
  MarkerColor marker,
  List<({int x, int y})> points,
) async {
  await tester.runAsync(() async {
    session.selectColor(marker);
    for (final ({int x, int y}) p in points) {
      await session.tapAt(p.x, p.y);
    }
  });
  await settle(tester, () => !session.loadingTiles);
  await tester.pumpAndSettle();
}

Future<void> _settled(WidgetTester tester, PageTrySession session) async {
  await tester.pump();
  await settle(tester, () => !session.loadingTiles);
  await tester.pumpAndSettle();
}

Future<void> _tap(
  WidgetTester tester,
  PageTrySession session,
  String name,
) async {
  await tester.ensureVisible(key(name));
  await tester.pumpAndSettle();
  await tester.tap(key(name));
  await _settled(tester, session);
}

/// Turns the highlight of [marker] on the way a user does.
Future<void> _highlight(
  WidgetTester tester,
  PageTrySession session,
  MarkerColor marker,
) async {
  await _tap(tester, session, 'page-try-view-open');
  await _tap(tester, session, 'page-try-view-highlight');
  await _tap(tester, session, 'page-try-highlight-${marker.colorId}');
}

/// A tap on the page, waited until the paint it makes is on screen.
Future<void> _tapPage(
  WidgetTester tester,
  PageTrySession session,
  ({int x, int y}) point,
) async {
  final int before = session.revision;
  await tester.tapAt(canvasPoint(tester, session, point.x, point.y));
  await settle(tester, () => session.revision > before);
  await _settled(tester, session);
}

/// Taps the highlight action of the zone sheet, which acts once the sheet is
/// gone, and waits for [marker] to be the highlighted one.
Future<void> _zoneAction(
  WidgetTester tester,
  PageTrySession session,
  String? marker,
) async {
  await tester.tap(key('page-try-zone-marker-highlight'));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await settle(
    tester,
    () => session.highlightedMarkerId == marker && !session.loadingTiles,
  );
  await tester.pumpAndSettle();
}

Finder _inBar(String text) => find.descendant(
  of: key('page-try-highlight-bar'),
  matching: find.textContaining(text, findRichText: true),
);

bool _eyeSelected(WidgetTester tester) => tester
    .widget<IconButton>(
      find.descendant(
        of: key('page-try-view-open'),
        matching: find.byType(IconButton),
      ),
    )
    .isSelected!;

Iterable<String> _liveLabels(WidgetTester tester) => tester
    .widgetList<Semantics>(find.byType(Semantics))
    .where((Semantics s) => s.properties.liveRegion ?? false)
    .map((Semantics s) => s.properties.label ?? '');

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  testWidgets('with nothing painted the row is off and says why', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _page(tester);
    await _tap(tester, session, 'page-try-view-open');
    expect(find.text(l10n.pageTryHighlightTitle), findsOneWidget);
    expect(find.text(l10n.pageTryHighlightUnpainted), findsOneWidget);
    await tester.tap(key('page-try-view-highlight'));
    await tester.pumpAndSettle();
    expect(key('page-try-highlight-list'), findsNothing);
    expect(key('page-try-view-values'), findsOneWidget);
  });

  testWidgets('the list, the bar over the page and the ways back', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _page(tester);
    final (:first, :second, :other) = _markers(session);
    await _paint(tester, session, first, [_left, _right]);
    await _paint(tester, session, other, [_around]);
    final Rect canvas = tester.getRect(key('page-try-canvas'));
    expect(_eyeSelected(tester), isFalse);

    await _tap(tester, session, 'page-try-view-open');
    expect(find.text(l10n.pageTryHighlightUnpainted), findsNothing);
    expect(
      find.descendant(
        of: key('page-try-view-highlight'),
        matching: find.text(l10n.pageTryHighlightNone),
      ),
      findsOneWidget,
    );
    await _tap(tester, session, 'page-try-view-highlight');
    // The view sheet is gone, not under the list.
    expect(key('page-try-view-values'), findsNothing);
    // None first, then the marker with more zones, though the other one
    // covers more paper.
    double top(String name) => tester.getTopLeft(key(name)).dy;
    expect(
      top('page-try-highlight-none'),
      lessThan(top('page-try-highlight-${first.colorId}')),
    );
    expect(
      top('page-try-highlight-${first.colorId}'),
      lessThan(top('page-try-highlight-${other.colorId}')),
    );
    expect(find.text(l10n.pageTryZones(2)), findsOneWidget);
    expect(find.text(l10n.pageTryZones(1)), findsOneWidget);
    // Two brands on the page: each row says its own.
    expect(find.text(MarkerBrand.copic.shortLabel), findsWidgets);
    expect(smallTapTargets(tester), isEmpty);

    await _tap(tester, session, 'page-try-highlight-${first.colorId}');
    expect(key('page-try-highlight-list'), findsNothing);
    expect(session.highlightedMarkerId, first.colorId);
    expect(key('page-try-hint'), findsNothing);
    expect(_inBar(first.newCode), findsWidgets);
    expect(_inBar(l10n.pageTryZones(2)), findsOneWidget);
    expect(tester.getRect(key('page-try-canvas')), canvas);
    expect(_eyeSelected(tester), isTrue);
    expect(
      _liveLabels(tester),
      contains(
        l10n.pageTryHighlightSemantics(
          '${first.newCode}, ${first.newName}, ${MarkerBrand.copic.shortLabel}',
          l10n.pageTryZones(2),
        ),
      ),
    );

    // The bar opens the list, where the chosen one is ticked.
    await _tap(tester, session, 'page-try-highlight-change');
    await _tap(tester, session, 'page-try-highlight-${other.colorId}');
    expect(session.highlightedMarkerId, other.colorId);
    expect(_inBar(other.newName), findsOneWidget);

    await _tap(tester, session, 'page-try-highlight-change');
    await _tap(tester, session, 'page-try-highlight-none');
    expect(session.highlightedMarkerId, isNull);
    expect(key('page-try-hint'), findsOneWidget);
    expect(_liveLabels(tester), contains(l10n.pageTryHighlightRemoved));

    await _highlight(tester, session, first);
    await _tap(tester, session, 'page-try-highlight-remove');
    expect(session.highlightedMarkerId, isNull);
    expect(key('page-try-highlight-bar'), findsNothing);
    expect(key('page-try-hint'), findsOneWidget);
    expect(_eyeSelected(tester), isFalse);
    expect(tester.getRect(key('page-try-canvas')), canvas);
  });

  testWidgets('painting and erasing go on, and the count follows', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _page(tester);
    final (:first, :second, :other) = _markers(session);
    await _paint(tester, session, first, [_left]);
    final Rect canvas = tester.getRect(key('page-try-canvas'));
    await _highlight(tester, session, first);
    expect(_inBar(l10n.pageTryZones(1)), findsOneWidget);

    await _tapPage(tester, session, _right);
    expect(_inBar(l10n.pageTryZones(2)), findsOneWidget);

    session.setTool(PageTryTool.erase);
    await tester.pumpAndSettle();
    await _tapPage(tester, session, _right);
    expect(_inBar(l10n.pageTryZones(1)), findsOneWidget);

    // The last zone of the marker goes: the strip is the hint again.
    await _tapPage(tester, session, _left);
    expect(session.hasPaint, isFalse);
    expect(key('page-try-highlight-bar'), findsNothing);
    expect(key('page-try-hint'), findsOneWidget);
    expect(_liveLabels(tester), contains(l10n.pageTryHighlightRemoved));
    expect(tester.getRect(key('page-try-canvas')), canvas);
    expect(_eyeSelected(tester), isFalse);
  });

  testWidgets('the zone sheet highlights its marker and takes it off', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _page(tester);
    final (:first, :second, :other) = _markers(session);
    await _paint(tester, session, first, [_left]);
    await _paint(tester, session, second, [_right]);

    Future<void> inspect() async {
      await tester.longPressAt(canvasPoint(tester, session, _left.x, _left.y));
      await settle(
        tester,
        () => key('page-try-zone-marker').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
    }

    await inspect();
    expect(find.text(l10n.pageTryHighlightZones), findsOneWidget);
    await _zoneAction(tester, session, first.colorId);
    expect(key('page-try-highlight-bar'), findsOneWidget);

    await inspect();
    expect(find.text(l10n.pageTryHighlightOff), findsOneWidget);
    await _zoneAction(tester, session, null);
    expect(key('page-try-hint'), findsOneWidget);
  });

  testWidgets('the badge of another view stays beside the highlight', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _page(tester);
    final (:first, :second, :other) = _markers(session);
    await _paint(tester, session, first, [_left]);
    await _highlight(tester, session, first);
    await _tap(tester, session, 'page-try-view-open');
    await _tap(tester, session, 'page-try-view-values');
    await tester.tap(find.byTooltip(l10n.commonClose));
    await _settled(tester, session);
    expect(session.highlightedMarkerId, first.colorId);
    expect(find.text(l10n.pageTryBadgeValues), findsOneWidget);
    final Rect badge = tester.getRect(key('page-try-view-badge'));
    final Rect bar = tester.getRect(key('page-try-highlight-bar'));
    expect(badge.overlaps(bar), isFalse);
  });

  // Every language the app has, at the sizes and themes that differ.
  for (final (String name, Size size, String locale, bool dark, double scale)
      in <(String, Size, String, bool, double)>[
        ('phone es light', _phone, 'es', false, 1),
        ('small phone de x1.3', const Size(360, 640), 'de', false, 1.3),
        ('small phone fr dark x1.3', const Size(360, 640), 'fr', true, 1.3),
        ('phone it x1.3', _phone, 'it', false, 1.3),
        ('phone pt dark', _phone, 'pt', true, 1),
        ('tablet de landscape', const Size(1280, 800), 'de', false, 1),
        ('tablet es landscape x1.3', const Size(1280, 800), 'es', true, 1.3),
        ('tablet de portrait x1.3', const Size(800, 1280), 'de', false, 1.3),
        ('small tablet es landscape', const Size(960, 600), 'es', false, 1.3),
      ]) {
    testWidgets('every state fits and nothing moves ($name)', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = await _page(
        tester,
        size: size,
        locale: Locale(locale),
        dark: dark,
        scale: scale,
      );
      void clean(String where) {
        expect(tester.takeException(), isNull, reason: where);
        expect(smallTapTargets(tester), isEmpty, reason: where);
        expect(truncatedTexts(tester), isEmpty, reason: where);
        expect(pillShapes(tester), isEmpty, reason: where);
      }

      await _tap(tester, session, 'page-try-view-open');
      clean('view sheet, nothing painted');
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();

      final (:first, :second, :other) = _markers(session);
      await _paint(tester, session, first, [_left]);
      await _paint(tester, session, other, [_right]);
      final Rect canvas = tester.getRect(key('page-try-canvas'));
      final Rect dock = tester.getRect(key('page-try-open-colours'));

      await _tap(tester, session, 'page-try-view-open');
      clean('view sheet');
      await _tap(tester, session, 'page-try-view-highlight');
      clean('list');
      await _tap(tester, session, 'page-try-highlight-${other.colorId}');
      clean('bar');
      expect(key('page-try-highlight-bar'), findsOneWidget);
      expect(tester.getRect(key('page-try-canvas')), canvas);
      expect(tester.getRect(key('page-try-open-colours')), dock);
      final Rect bar = tester.getRect(key('page-try-highlight-bar'));
      expect(bar.bottom, lessThanOrEqualTo(canvas.top + 1));
      for (final String control in const <String>[
        'page-try-highlight-change',
        'page-try-highlight-remove',
      ]) {
        expect(
          tester.getSize(key(control)).height,
          greaterThanOrEqualTo(48),
          reason: control,
        );
      }
    });
  }

  testWidgets('with no strip over the page the bar is at its foot', (
    WidgetTester tester,
  ) async {
    // A text size at which the hint does not fit its strip.
    final PageTrySession session = await _page(
      tester,
      size: const Size(360, 640),
      locale: const Locale('de'),
      scale: 2,
    );
    final (:first, :second, :other) = _markers(session);
    await _paint(tester, session, first, [_left]);
    expect(key('page-try-hint'), findsNothing);
    final Rect canvas = tester.getRect(key('page-try-canvas'));
    await tester.runAsync(() => session.setHighlight(first.colorId));
    await _settled(tester, session);
    expect(tester.takeException(), isNull);
    final Rect bar = tester.getRect(key('page-try-highlight-bar'));
    expect(canvas.contains(bar.center), isTrue);
    expect(tester.getRect(key('page-try-canvas')), canvas);
    await _tap(tester, session, 'page-try-highlight-remove');
    expect(session.highlightedMarkerId, isNull);
  });

  testWidgets('sixty markers are a list that scrolls, built as it goes', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = await _page(tester, page: _squares(8));
    final List<MarkerColor> range = session.collection!
        .rangeOf(MarkerBrand.copic)
        .take(60)
        .toList();
    await tester.runAsync(() async {
      for (var i = 0; i < range.length; i++) {
        session.selectColor(range[i]);
        await session.tapAt(
          i % 8 * _cell + _cell ~/ 2,
          i ~/ 8 * _cell + _cell ~/ 2,
        );
      }
    });
    await _settled(tester, session);
    expect(session.usedMarkers, hasLength(60));
    await _tap(tester, session, 'page-try-view-open');
    await _tap(tester, session, 'page-try-view-highlight');
    final Finder rows = find.textContaining(l10n.pageTryZones(1));
    expect(rows.evaluate().length, lessThan(30));
    // All have one zone: the last row is the last of the session's order.
    final String last = session.usedMarkers.last.markerId;
    await tester.scrollUntilVisible(
      key('page-try-highlight-$last'),
      300,
      scrollable: find.descendant(
        of: key('page-try-highlight-rows'),
        matching: find.byType(Scrollable),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('what is shared never has the highlight', (
    WidgetTester tester,
  ) async {
    final Directory root = Directory.systemTemp.createTempSync('highlight');
    final PathProviderPlatform paths = PathProviderPlatform.instance;
    final SharePlatform sharing = SharePlatform.instance;
    final _Share share = _Share();
    PathProviderPlatform.instance = _Paths(root.path);
    SharePlatform.instance = share;
    addTearDown(() {
      PathProviderPlatform.instance = paths;
      SharePlatform.instance = sharing;
      root.deleteSync(recursive: true);
    });
    final PageTrySession session = await _page(tester);
    final (:first, :second, :other) = _markers(session);
    await _paint(tester, session, first, [_left]);
    await _paint(tester, session, second, [_right]);
    await _highlight(tester, session, first);

    await _tap(tester, session, 'page-try-overflow');
    await _tap(tester, session, 'page-try-share');
    await tester.tap(find.text(l10n.pageTryShare).last);
    await settle(tester, () => share.bytes != null);
    await tester.pumpAndSettle(const Duration(minutes: 6));
    final image.Image png = image.decodePng(share.bytes!)!;
    final image.Pixel faded = png.getPixel(_right.x, _right.y);
    final int rgb = int.parse(second.hex.replaceAll('#', ''), radix: 16);
    expect(
      <num>[faded.r, faded.g, faded.b],
      <int>[rgb >> 16, rgb >> 8 & 255, rgb & 255],
    );
    expect(session.highlightedMarkerId, first.colorId);
  });
}

const int _cell = 48;

/// A page of [side] x [side] squares, so that it can hold many markers.
SampledImage _squares(int side) {
  final int size = side * _cell;
  final Uint8List rgba = Uint8List(size * size * 4);
  for (var y = 0, i = 0; y < size; y++) {
    for (var x = 0; x < size; x++, i += 4) {
      final bool ink =
          x % _cell < 3 || y % _cell < 3 || x >= size - 3 || y >= size - 3;
      final int v = ink ? 30 : 250;
      rgba[i] = v;
      rgba[i + 1] = v;
      rgba[i + 2] = v;
      rgba[i + 3] = 255;
    }
  }
  return SampledImage(width: size, height: size, rgba: rgba);
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);

  final String root;

  @override
  Future<String?> getTemporaryPath() async => root;
}

class _Share extends SharePlatform {
  Uint8List? bytes;

  @override
  Future<ShareResult> share(ShareParams params) async {
    bytes = await File(params.files!.single.path).readAsBytes();
    return ShareResult.unavailable;
  }
}
