import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ai/ai.dart' show AiService;
import 'package:ink_lab/app.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/palette_advisor.dart';
import 'package:ink_lab/core/palette_generator.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/palette/palette_actions.dart';
import 'package:ink_lab/ui/pages/palette/palette_page.dart';
import 'package:ink_lab/ui/pages/palette/palette_toast.dart';
import 'package:ink_lab/ui/shell/app_shell.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/theme/tokens.dart';
import 'package:ink_lab/ui/widgets/ink_chip.dart';
import 'package:ink_lab/ui/widgets/page_header.dart';

import '../../ai/fake_on_device_platform.dart';
import '../../support/l10n.dart';

import 'package:ink_lab/ui/pages/palette/palette_result_header.dart';
import 'package:ink_lab/ui/pages/palette/palette_suggestion_row.dart';

import 'palette_test_support.dart';

Finder _key(String value) => find.byKey(ValueKey<String>(value));

Finder get _paintOrderHeader => find
    .descendant(of: _key('palette-paint-order'), matching: find.byType(InkWell))
    .first;

Finder _variationsIn(AppLocalizations strings) => find.byWidgetPredicate(
  (Widget widget) =>
      widget is InkChipRow &&
      widget.semanticLabel == strings.paletteVariationsLabel,
);

Finder get _variations => _variationsIn(l10n);

Finder get _pageHeader => find.descendant(
  of: find.byType(PalettePage),
  matching: find.byType(InkPageHeader),
);

Finder _verticalScroll(Finder parent) => find.descendant(
  of: parent,
  matching: find.byWidgetPredicate(
    (Widget widget) =>
        widget is Scrollable && widget.axisDirection == AxisDirection.down,
  ),
);

Finder get _pageScroll => _verticalScroll(find.byType(PalettePage));

void _setView(WidgetTester tester, Size size, double scale) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  useDeviceLocales(tester, const <Locale>[Locale('en')]);
}

Future<AppScope> _pumpResult(
  WidgetTester tester,
  Size size,
  double scale, {
  double safeBottom = 0,
}) async {
  _setView(tester, size, scale);
  final padding = FakeViewPadding(bottom: safeBottom);
  tester.view.viewPadding = padding;
  tester.view.padding = padding;

  final secrets = InMemorySecretStore();
  final aiSettings = StoredAiSettingsRepository(InMemoryKeyValueStore());
  await aiSettings.replace(
    AiSettings(enabled: true, provider: AiProvider.onDevice),
  );
  final aiService = AiService(
    aiSettings: aiSettings,
    secrets: secrets,
    onDevice: FakeOnDevicePlatform(),
  );
  addTearDown(aiService.dispose);
  final scope = AppScope.inMemory(
    markers: diskMarkerRepository(),
    secrets: secrets,
    aiSettings: aiSettings,
    aiService: aiService,
    child: const InkLabApp(),
  );
  await scope.settings.setOwnedMarkerCodes(<String>{
    'decotime:91',
    'decotime:92',
  });
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(
      of: find.byType(
        size.width >= AppShell.wideLayoutBreakpoint
            ? NavigationRail
            : InkNavigationBar,
      ),
      matching: find.text(l10n.paletteTitle),
    ),
  );
  await tester.pumpAndSettle();
  await chooseBase(tester, 'B08');
  return scope;
}

Future<void> _showActions(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    _key('palette-save'),
    200,
    scrollable: _pageScroll,
  );
  final position = _position(tester, _pageScroll);
  position.jumpTo(position.maxScrollExtent);
  await tester.pumpAndSettle();
}

ScrollPosition _position(WidgetTester tester, Finder scroll) =>
    tester.state<ScrollableState>(scroll).position;

Rect _noticeRect(WidgetTester tester, String key) => tester.getRect(
  find.descendant(of: _key(key), matching: find.byType(Material)).first,
);

void _expectClear(WidgetTester tester, Rect notice, List<Finder> controls) {
  for (final Finder control in controls) {
    expect(control, findsOneWidget);
    expect(
      notice.overlaps(tester.getRect(control)),
      isFalse,
      reason: '$control',
    );
  }
}

List<Rect> _rowRects(WidgetTester tester) => <Rect>[
  for (final Element row in find.byType(PaletteSuggestionRow).evaluate())
    tester.getRect(find.byWidget(row.widget)),
];

/// The notice covers no palette row, so none of their locks either.
void _expectClearOfRows(WidgetTester tester, Rect notice) {
  final List<Rect> rows = _rowRects(tester);
  expect(rows, isNotEmpty);
  for (final Rect row in rows) {
    expect(notice.overlaps(row), isFalse, reason: 'row $row, notice $notice');
  }
}

void _expectInsideBody(
  WidgetTester tester,
  Rect notice,
  Finder scroll, {
  bool fixedHeader = true,
}) {
  final Rect viewport = tester.getRect(scroll);
  expect(notice.top, greaterThanOrEqualTo(viewport.top));
  expect(notice.bottom, lessThanOrEqualTo(viewport.bottom));
  if (fixedHeader) {
    expect(
      notice.top,
      greaterThanOrEqualTo(tester.getRect(_pageHeader).bottom),
    );
  }
}

class _ShorterOnRegenerate implements PaletteAdvisor {
  @override
  PaletteAdvice advise(PaletteAdvisorRequest request) {
    final PaletteAdvice result = const PaletteGenerator().advise(request);
    if (request.variationToken != 0 || result is! PaletteAdviceSuccess) {
      return result;
    }
    return PaletteAdviceSuccess(<PaletteSuggestion>[
      for (final PaletteSuggestion suggestion in result.suggestions)
        PaletteSuggestion(
          color: suggestion.color,
          reason: 'First line\nSecond line\nThird line',
        ),
    ]);
  }
}

void main() {
  setUpAll(loadAppFonts);

  const Size iPad = Size(834, 1194);
  const Size iPhone = Size(390, 844);
  for (final Size size in <Size>[iPad, iPhone]) {
    for (final double scale in <double>[1, 1.3]) {
      testWidgets(
        'brand and Undo notices clear Palette controls at $size ×$scale',
        (tester) async {
          final AppScope scope = await _pumpResult(tester, size, scale);
          await _showActions(tester);
          expect(
            tester.getTopLeft(find.byType(PaletteActions)).dy,
            greaterThan(size.height / 2),
          );
          final List<Finder> controls = <Finder>[
            _key('palette-regenerate'),
            _key('palette-suggest-ai'),
            _key('palette-save'),
            _paintOrderHeader,
          ];
          for (final Finder control in controls) {
            expect(control.hitTestable(), findsOneWidget);
          }
          final List<Rect> before = controls.map(tester.getRect).toList();

          await tester.tap(_key('palette-regenerate'));
          await tester.pumpAndSettle();
          expect(find.text(l10n.paletteChanged), findsOneWidget);
          final Rect undo = _noticeRect(tester, 'palette-changed');
          _expectClear(tester, undo, controls);
          _expectInsideBody(tester, undo, _pageScroll);
          expect(controls.map(tester.getRect), orderedEquals(before));
          await tester.tap(find.text(l10n.paletteUndoButton));
          await tester.pumpAndSettle();

          await scope.settings.setBrand(MarkerBrand.decoTime);
          await tester.pumpAndSettle();
          final List<Rect> otherBrand = controls.map(tester.getRect).toList();
          await tester.tap(_key('palette-regenerate'));
          await tester.pumpAndSettle();
          final Rect warning = _noticeRect(tester, 'palette-other-brand-snack');
          _expectClear(tester, warning, controls);
          _expectInsideBody(tester, warning, _pageScroll);
          expect(controls.map(tester.getRect), orderedEquals(otherBrand));
        },
      );
    }
  }

  testWidgets('a rail notice respects the iPad bottom safe area', (
    tester,
  ) async {
    final AppScope scope = await _pumpResult(tester, iPad, 2, safeBottom: 20);
    expect(find.byType(NavigationRail), findsOneWidget);
    await _showActions(tester);
    await tester.tap(_paintOrderHeader);
    await tester.pumpAndSettle();
    await scope.settings.setBrand(MarkerBrand.decoTime);
    await tester.pumpAndSettle();
    await _showActions(tester);
    final Finder actions = find.byType(PaletteActions);
    final ScrollPosition position = _position(tester, _pageScroll);
    const double actionsTop = 1190;
    position.jumpTo(position.pixels + tester.getRect(actions).top - actionsTop);
    await tester.pumpAndSettle();
    expect(tester.getRect(actions).top, closeTo(actionsTop, 0.01));

    await tester.tap(find.text(l10n.variationLabelMoreVibrant).hitTestable());
    await tester.pumpAndSettle();
    final Rect notice = _noticeRect(tester, 'palette-other-brand-snack');
    // Inside the safe area, however high the rest of the page lets it sit.
    expect(notice.bottom, lessThanOrEqualTo(iPad.height - 20));
    _expectInsideBody(tester, notice, _pageScroll);
    _expectClear(tester, notice, <Finder>[
      _variations,
      _paintOrderHeader,
      actions,
    ]);
  });

  testWidgets('regenerate measures the shorter result at a mid-list offset', (
    tester,
  ) async {
    _setView(tester, iPhone, 1.3);
    await tester.pumpWidget(
      AppScope.inMemory(
        markers: diskMarkerRepository(),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          theme: AppTheme.light(),
          home: Scaffold(body: PalettePage(advisor: _ShorterOnRegenerate())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await chooseBase(tester, 'B08');
    await _showActions(tester);
    final ScrollPosition position = _position(tester, _pageScroll);
    position.jumpTo(position.maxScrollExtent - 28);
    await tester.pumpAndSettle();
    expect(position.pixels, inExclusiveRange(0, position.maxScrollExtent));
    final Rect previousChips = tester.getRect(_variations);
    final List<String> previousRows = rowCodes(tester);

    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    expect(tester.getRect(_variations).top, lessThan(previousChips.top));
    final Rect notice = _noticeRect(tester, 'palette-changed');
    _expectInsideBody(tester, notice, _pageScroll);
    _expectClear(tester, notice, <Finder>[
      _variations,
      _paintOrderHeader,
      find.byType(PaletteActions),
    ]);
    await tester.tap(find.text(l10n.paletteUndoButton));
    await tester.pumpAndSettle();
    expect(rowCodes(tester), previousRows);
  });

  testWidgets('variation notice translates and clears controls in German', (
    tester,
  ) async {
    final AppScope scope = await _pumpResult(tester, iPhone, 1.3);
    await _showActions(tester);
    final String variation = l10n.variationLabelMoreVibrant;
    final Finder chip = find.descendant(
      of: _variations,
      matching: find.text(variation),
    );
    expect(chip.hitTestable(), findsOneWidget);
    expect(_paintOrderHeader.hitTestable(), findsOneWidget);

    final List<String> previousRows = rowCodes(tester);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.text(l10n.paletteVariationApplied(variation)), findsOneWidget);
    final Rect before = _noticeRect(tester, 'palette-changed');
    _expectClear(tester, before, <Finder>[_variations, _paintOrderHeader]);
    _expectInsideBody(tester, before, _pageScroll);

    await scope.settings.setLanguage(AppLanguage.german);
    await tester.pumpAndSettle();
    expect(
      find.text(
        l10nDe.paletteVariationApplied(l10nDe.variationLabelMoreVibrant),
      ),
      findsOneWidget,
    );
    final Rect translated = _noticeRect(tester, 'palette-changed');
    _expectInsideBody(tester, translated, _pageScroll);
    _expectClear(tester, translated, <Finder>[
      _variationsIn(l10nDe),
      _paintOrderHeader,
      find.byType(PaletteActions),
    ]);
    await tester.tap(find.text(l10nDe.paletteUndoButton));
    await tester.pumpAndSettle();
    expect(rowCodes(tester), previousRows);
  });

  testWidgets('base replacement clears controls after a language change', (
    tester,
  ) async {
    final AppScope scope = await _pumpResult(tester, iPhone, 1.3);
    await _showActions(tester);
    await handBaseOver(tester, scope, 'BV19');
    await scope.settings.setLanguage(AppLanguage.german);
    await tester.pumpAndSettle();

    expect(find.text(l10nDe.paletteBaseReplaced('BV19')), findsOneWidget);
    final Rect notice = _noticeRect(tester, 'palette-base-replaced');
    _expectInsideBody(tester, notice, _pageScroll);
    _expectClear(tester, notice, <Finder>[
      _variationsIn(l10nDe),
      _paintOrderHeader,
      find.byType(PaletteActions),
    ]);
    await tester.tap(find.text(l10nDe.paletteUndoButton));
    await tester.pumpAndSettle();
    _position(tester, _pageScroll).jumpTo(0);
    await tester.pumpAndSettle();
    expect(baseInputOf(tester), 'B08');
  });

  testWidgets(
    'landscape tablet notice clears both independently scrolled lists',
    (tester) async {
      await _pumpResult(tester, const Size(1194, 500), 2);
      final Finder controls = _verticalScroll(_key('palette-controls-side'));
      final Finder result = _verticalScroll(_key('palette-result-side'));
      final ScrollPosition controlPosition = _position(tester, controls);
      final ScrollPosition resultPosition = _position(tester, result);
      controlPosition.jumpTo(controlPosition.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(resultPosition.pixels, 0);
      resultPosition.jumpTo(resultPosition.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(controlPosition.pixels, greaterThan(0));
      expect(resultPosition.pixels, greaterThan(0));
      for (final Finder control in <Finder>[
        _variations,
        _paintOrderHeader,
        _key('palette-regenerate'),
        _key('palette-save'),
      ]) {
        expect(control.hitTestable(), findsOneWidget);
      }

      await tester.tap(_key('palette-regenerate'));
      await tester.pumpAndSettle();
      final Rect notice = _noticeRect(tester, 'palette-changed');
      _expectInsideBody(tester, notice, result);
      _expectClear(tester, notice, <Finder>[
        _variations,
        _paintOrderHeader,
        find.byType(PaletteActions),
      ]);
    },
  );

  testWidgets('landscape phone notice stays in the scrolling body', (
    tester,
  ) async {
    await _pumpResult(tester, const Size(844, 390), 1.3);
    expect(
      find.ancestor(of: _pageHeader, matching: _pageScroll),
      findsOneWidget,
    );
    await _showActions(tester);
    expect(_pageHeader.hitTestable(), findsNothing);

    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    final Rect notice = _noticeRect(tester, 'palette-changed');
    _expectInsideBody(tester, notice, _pageScroll, fixedHeader: false);
    _expectClear(tester, notice, <Finder>[
      _variations,
      _paintOrderHeader,
      find.byType(PaletteActions),
    ]);
  });

  testWidgets('a base replacement at the top keeps its rows clear', (
    tester,
  ) async {
    final AppScope scope = await _pumpResult(tester, iPhone, 1.3);
    await _showActions(tester);
    _position(tester, _pageScroll).jumpTo(0);
    await tester.pumpAndSettle();
    expect(_key('palette-regenerate').hitTestable(), findsNothing);

    await handBaseOver(tester, scope, 'BV19');
    final Rect notice = _noticeRect(tester, 'palette-base-replaced');
    _expectInsideBody(tester, notice, _pageScroll);
    _expectClearOfRows(tester, notice);
    // At or above the usual gap over the navigation bar, never lower.
    final double navigationTop = tester
        .getTopLeft(find.byType(InkNavigationBar))
        .dy;
    expect(
      navigationTop - notice.bottom,
      greaterThanOrEqualTo(
        InkGeometry.buttonHeight +
            InkSpacing.pageBottomOf(tester.element(find.byType(PalettePage))) +
            InkSpacing.buttonGap -
            0.01,
      ),
    );
  });

  // F1 of the 1.6.0 QA: the notice covered the bottom of the last row and its
  // lock. A phone has no free gap under the palette, so the notice goes to
  // the strip above the rows; a tablet has one under the paint order.
  for (final (String, Size, double) device in <(String, Size, double)>[
    ('OnePlus 8T portrait', const Size(412, 915), 1),
    ('iPhone portrait', iPhone, 1),
    ('tablet portrait', const Size(800, 1280), 1),
    ('iPad portrait', iPad, 1),
  ]) {
    testWidgets('the notice clears every palette row on ${device.$1}', (
      tester,
    ) async {
      await _pumpResult(tester, device.$2, device.$3);
      await _showActions(tester);
      final List<String> codes = rowCodes(tester);
      expect(_rowRects(tester), isNotEmpty);

      await tester.tap(_key('palette-regenerate').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text(l10n.paletteChanged), findsOneWidget);
      final Rect notice = _noticeRect(tester, 'palette-changed');
      _expectInsideBody(tester, notice, _pageScroll);
      _expectClearOfRows(tester, notice);
      _expectClear(tester, notice, <Finder>[
        _variations,
        _paintOrderHeader,
        find.byType(PaletteActions),
      ]);
      // Nothing moves to make room: the rows of this very palette are where
      // they are once the notice is gone.
      final List<Rect> shown = _rowRects(tester);
      expect(shown, isNotEmpty);
      // The notice goes after its six seconds.
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('palette-changed')),
        findsNothing,
      );
      expect(_rowRects(tester), orderedEquals(shown));
      expect(rowCodes(tester), isNot(codes));
    });
  }

  testWidgets('a variation notice clears the rows on a phone', (tester) async {
    await _pumpResult(tester, const Size(412, 915), 1);
    await _showActions(tester);
    final List<Rect> before = _rowRects(tester);
    final String variation = l10n.variationLabelMoreVibrant;
    await tester.tap(
      find.descendant(of: _variations, matching: find.text(variation)),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.paletteVariationApplied(variation)), findsOneWidget);
    final Rect notice = _noticeRect(tester, 'palette-changed');
    _expectInsideBody(tester, notice, _pageScroll);
    _expectClearOfRows(tester, notice);
    _expectClear(tester, notice, <Finder>[
      _variations,
      _paintOrderHeader,
      find.byType(PaletteActions),
    ]);
    expect(_rowRects(tester), orderedEquals(before));
  });

  testWidgets('the German notice clears the rows on a phone', (tester) async {
    final AppScope scope = await _pumpResult(tester, iPhone, 1);
    await scope.settings.setLanguage(AppLanguage.german);
    await tester.pumpAndSettle();
    await _showActions(tester);
    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(l10nDe.paletteChanged), findsOneWidget);
    final Rect notice = _noticeRect(tester, 'palette-changed');
    _expectInsideBody(tester, notice, _pageScroll);
    _expectClearOfRows(tester, notice);
    _expectClear(tester, notice, <Finder>[
      _variationsIn(l10nDe),
      _paintOrderHeader,
      find.byType(PaletteActions),
    ]);
  });

  testWidgets('the notice clears the rows of a landscape tablet', (
    tester,
  ) async {
    await _pumpResult(tester, const Size(1280, 800), 1);
    final Finder controls = _verticalScroll(_key('palette-controls-side'));
    final Finder result = _verticalScroll(_key('palette-result-side'));
    _position(
      tester,
      controls,
    ).jumpTo(_position(tester, controls).maxScrollExtent);
    await tester.pumpAndSettle();
    _position(tester, result).jumpTo(_position(tester, result).maxScrollExtent);
    await tester.pumpAndSettle();
    final List<String> codes = rowCodes(tester);

    await tester.tap(_key('palette-regenerate'));
    await tester.pumpAndSettle();
    final Rect notice = _noticeRect(tester, 'palette-changed');
    _expectInsideBody(tester, notice, result);
    _expectClearOfRows(tester, notice);
    _expectClear(tester, notice, <Finder>[
      _variations,
      _paintOrderHeader,
      find.byType(PaletteActions),
    ]);
    await tester.tap(find.text(l10n.paletteUndoButton));
    await tester.pumpAndSettle();
    expect(rowCodes(tester), codes);
  });

  testWidgets('a landscape phone has no gap: the buttons stay clear', (
    tester,
  ) async {
    // 390 high with a four row palette: every place is taken, so the notice
    // covers the least. It is the rows that give way, never a button.
    await _pumpResult(tester, const Size(844, 390), 1);
    await _showActions(tester);
    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    final Rect notice = _noticeRect(tester, 'palette-changed');
    _expectInsideBody(tester, notice, _pageScroll, fixedHeader: false);
    _expectClear(tester, notice, <Finder>[
      _variations,
      _paintOrderHeader,
      find.byType(PaletteActions),
    ]);
    await tester.tap(find.text(l10n.paletteUndoButton));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('palette-changed')), findsNothing);
  });

  testWidgets('the title of the result at the bottom edge keeps its place', (
    tester,
  ) async {
    // A short phone: the title of the result sits less than a notice high
    // over the bottom edge of the list.
    final AppScope scope = await _pumpResult(tester, const Size(390, 560), 1);
    final Finder title = find.byType(PaletteResultHeader);
    // Scrolled so that the title ends less than a notice high over the
    // bottom edge and starts over the usual place of the notice.
    final ScrollPosition position = _position(tester, _pageScroll);
    final double edge = tester.getRect(_pageScroll).bottom;
    position.jumpTo(position.pixels + tester.getRect(title).top - (edge - 90));
    await tester.pumpAndSettle();
    final Rect shown = tester.getRect(title);
    expect(shown.bottom, greaterThan(edge - 52));
    expect(shown.top, lessThan(edge - 80));

    await handBaseOver(tester, scope, 'BV19');
    expect(title, findsOneWidget);
    final Rect notice = _noticeRect(tester, 'palette-base-replaced');
    _expectInsideBody(tester, notice, _pageScroll);
    // The title and the fields above it leave no gap as high as the notice:
    // it covers the least of them, never the whole title.
    final Rect titleRect = tester.getRect(title);
    expect(notice.intersect(titleRect).height, lessThan(titleRect.height / 2));
    for (final Rect row in _rowRects(tester)) {
      expect(notice.overlaps(row), isFalse);
    }
  });

  // F2 of the iOS QA of 1.7.4: a notice placed for a portrait phone sat off
  // screen after a turn to landscape and Undo could not be reached. The
  // notice is now laid out inside the page on every layout.
  void resize(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
  }

  void expectOnScreen(WidgetTester tester, Size size, String key) {
    expect(tester.takeException(), isNull);
    final Rect notice = _noticeRect(tester, key);
    expect(notice.top, greaterThanOrEqualTo(0));
    expect(notice.bottom, lessThanOrEqualTo(size.height));
    expect(notice.left, greaterThanOrEqualTo(0));
    expect(notice.right, lessThanOrEqualTo(size.width));
  }

  const Size landscapePhone = Size(844, 390);
  for (final (String, Size, Size) turn in <(String, Size, Size)>[
    ('portrait to landscape', iPhone, landscapePhone),
    ('landscape to portrait', landscapePhone, iPhone),
    ('a tablet to a low phone', iPad, landscapePhone),
  ]) {
    for (final (String, Duration) moment in <(String, Duration)>[
      ('as it appears', Duration.zero),
      ('half way', const Duration(seconds: 3)),
      ('while it leaves', const Duration(milliseconds: 6075)),
    ]) {
      testWidgets('the notice stays on screen in the first frame after a turn, '
          '${turn.$1}, ${moment.$1}', (tester) async {
        await _pumpResult(tester, turn.$2, 1);
        await _showActions(tester);
        await tester.tap(_key('palette-regenerate').hitTestable());
        // The notice is requested after the frame of the tap.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(find.text(l10n.paletteChanged), findsOneWidget);
        if (moment.$2 > Duration.zero) await tester.pump(moment.$2);

        resize(tester, turn.$3);
        await tester.pump();
        expectOnScreen(tester, turn.$3, 'palette-changed');
        await tester.pump(const Duration(milliseconds: 50));
        expectOnScreen(tester, turn.$3, 'palette-changed');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'Undo after a turn brings the palette back and closes the notice',
    (tester) async {
      await _pumpResult(tester, iPhone, 1);
      final List<String> before = rowCodes(tester);
      await _showActions(tester);
      await tester.tap(_key('palette-regenerate').hitTestable());
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      resize(tester, landscapePhone);
      await tester.pumpAndSettle();
      final Finder undo = find.text(l10n.paletteUndoButton);
      expect(undo.hitTestable(), findsOneWidget);
      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(find.text(l10n.paletteChanged), findsNothing);
      expect(find.text(l10n.paletteUndoButton), findsNothing);
      resize(tester, iPhone);
      await tester.pumpAndSettle();
      _position(tester, _pageScroll).jumpTo(0);
      await tester.pumpAndSettle();
      expect(rowCodes(tester), before);
      // Nothing comes back later.
      await tester.pump(const Duration(seconds: 8));
      expect(find.text(l10n.paletteChanged), findsNothing);
    },
  );

  testWidgets('a turn does not restart the six seconds of the notice', (
    tester,
  ) async {
    await _pumpResult(tester, iPhone, 1);
    await _showActions(tester);
    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(l10n.paletteChanged), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    resize(tester, landscapePhone);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    // 4.3 s in, with the 6 s counted from the start: still there at 5 s...
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text(l10n.paletteChanged), findsOneWidget);
    // ...and gone before 6 s plus the exit (a restart would keep it to 10 s).
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text(l10n.paletteChanged), findsNothing);
  });

  testWidgets('a new notice of the page replaces the one on screen', (
    tester,
  ) async {
    await _pumpResult(tester, iPhone, 1);
    await _showActions(tester);
    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(l10n.paletteChanged), findsOneWidget);
    expect(find.byType(PaletteToastBar), findsOneWidget);
    // The timer of the first did not take the second down at six seconds.
    await tester.pump(const Duration(seconds: 3));
    expect(find.text(l10n.paletteChanged), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text(l10n.paletteChanged), findsNothing);
  });

  testWidgets(
    'a snack bar of the app on screen first keeps its turn and button',
    (tester) async {
      final AppScope scope = await _pumpResult(tester, iPhone, 1);
      await _showActions(tester);
      final ScaffoldMessengerState messenger = ScaffoldMessenger.of(
        tester.element(find.byType(PalettePage)),
      );
      int pressed = 0;
      messenger.showSnackBar(
        SnackBar(
          content: const Text('Other notice'),
          action: SnackBarAction(
            label: 'Other action',
            onPressed: () => pressed++,
          ),
        ),
      );
      messenger.showSnackBar(const SnackBar(content: Text('Waiting notice')));
      await tester.pumpAndSettle();

      // The palette notice comes on top of it: both can be pressed.
      await handBaseOver(tester, scope, 'BV19');
      expect(find.byType(PaletteToastBar), findsOneWidget);
      expect(find.text('Other notice'), findsOneWidget);
      final Rect toast = _noticeRect(tester, 'palette-base-replaced');
      final Rect other = tester.getRect(find.byType(SnackBar));
      expect(toast.overlaps(other), isFalse);
      expect(find.text(l10n.paletteUndoButton).hitTestable(), findsOneWidget);
      expect(find.text('Other action').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Other action'));
      await tester.pumpAndSettle();
      expect(pressed, 1);
      // Its queue went on: the waiting notice came up, and being the later
      // one it took the place of the palette notice.
      expect(find.text('Waiting notice'), findsOneWidget);
      expect(find.byType(PaletteToastBar), findsNothing);
    },
  );

  testWidgets('a snack bar of the app that comes after takes the place', (
    tester,
  ) async {
    await _pumpResult(tester, iPhone, 1);
    await _showActions(tester);
    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(l10n.paletteChanged), findsOneWidget);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(
      tester.element(find.byType(PalettePage)),
    );
    int pressed = 0;
    messenger.showSnackBar(
      SnackBar(
        content: const Text('Other notice'),
        action: SnackBarAction(
          label: 'Other action',
          onPressed: () => pressed++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // As two snack bars would: the later one replaces the earlier.
    expect(find.text(l10n.paletteChanged), findsNothing);
    expect(find.text('Other action').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Other action'));
    await tester.pumpAndSettle();
    expect(pressed, 1);
  });

  testWidgets('the notice is announced to screen readers', (tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await _pumpResult(tester, iPhone, 1);
    await _showActions(tester);
    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.byType(PaletteToastBar)),
      isSemantics(isLiveRegion: true),
    );
    expect(find.bySemanticsLabel(l10n.paletteUndoButton), findsWidgets);
    handle.dispose();
  });

  testWidgets('swiping the notice down takes it away, as with a snack bar', (
    tester,
  ) async {
    await _pumpResult(tester, iPhone, 1);
    await _showActions(tester);
    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(PaletteToastBar), findsOneWidget);
    await tester.drag(find.byType(PaletteToastBar), const Offset(0, 200));
    await tester.pumpAndSettle();
    expect(find.byType(PaletteToastBar), findsNothing);
    expect(tester.takeException(), isNull);
    // The next notice comes up as usual.
    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(PaletteToastBar), findsOneWidget);
  });

  testWidgets('with a screen reader the notice waits and can be dismissed', (
    tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await _pumpResult(tester, iPhone, 1);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    await tester.pumpAndSettle();
    await _showActions(tester);
    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    final List<String> changed = <String>[
      for (final Element e in find.byType(PaletteSuggestionRow).evaluate())
        (e.widget as PaletteSuggestionRow).suggestion.color.newCode,
    ];
    // Past the six seconds it stays: its Undo is not for a timer to take.
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    expect(find.byType(PaletteToastBar), findsOneWidget);
    // The reader dismisses it; the change is kept.
    tester.semantics.performAction(
      find.semantics.byAction(SemanticsAction.dismiss),
      SemanticsAction.dismiss,
    );
    await tester.pumpAndSettle();
    expect(find.byType(PaletteToastBar), findsNothing);
    expect(tester.takeException(), isNull);
    final List<String> kept = <String>[
      for (final Element e in find.byType(PaletteSuggestionRow).evaluate())
        (e.widget as PaletteSuggestionRow).suggestion.color.newCode,
    ];
    expect(kept, changed);
    handle.dispose();
  });

  testWidgets('a screen reader turned on or off while the notice is up', (
    tester,
  ) async {
    await _pumpResult(tester, iPhone, 1);
    await _showActions(tester);
    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    // On: the notice no longer times out.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    expect(find.byType(PaletteToastBar), findsOneWidget);
    // Off: the six seconds start.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(find.byType(PaletteToastBar), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(PaletteToastBar), findsNothing);
  });

  testWidgets('two snack bars of the app with one key are told apart', (
    tester,
  ) async {
    final AppScope scope = await _pumpResult(tester, iPhone, 1);
    await _showActions(tester);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(
      tester.element(find.byType(PalettePage)),
    );
    const ValueKey<String> shared = ValueKey<String>('shared-key');
    messenger.showSnackBar(
      const SnackBar(key: shared, content: Text('First notice')),
    );
    await tester.pumpAndSettle();
    await handBaseOver(tester, scope, 'BV19');
    expect(find.byType(PaletteToastBar), findsOneWidget);
    int pressed = 0;
    messenger.showSnackBar(
      SnackBar(
        key: shared,
        content: const Text('Second notice'),
        action: SnackBarAction(
          label: 'Second action',
          onPressed: () => pressed++,
        ),
      ),
    );
    messenger.hideCurrentSnackBar();
    await tester.pumpAndSettle();
    // The second one, with the key of the first, still replaced the notice.
    expect(find.text('Second notice'), findsOneWidget);
    expect(find.byType(PaletteToastBar), findsNothing);
    await tester.tap(find.text('Second action'));
    await tester.pumpAndSettle();
    expect(pressed, 1);
  });

  for (final (String, Size, Size) turn in <(String, Size, Size)>[
    ('portrait to landscape', const Size(834, 1194), const Size(1194, 834)),
    ('landscape to portrait', const Size(1194, 834), const Size(834, 1194)),
  ]) {
    testWidgets('a tablet turn while the notice leaves keeps it in view: '
        '${turn.$1}', (tester) async {
      await _pumpResult(tester, turn.$2, 1);
      // Two lists side by side in landscape: bring the button into view.
      await tester.ensureVisible(_key('palette-regenerate'));
      await tester.pumpAndSettle();
      await tester.tap(_key('palette-regenerate').hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(PaletteToastBar), findsOneWidget);
      // The six seconds end: the exit starts and runs a little.
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.byType(PaletteToastBar), findsOneWidget);
      resize(tester, turn.$3);
      await tester.pump();
      // The painted rectangle, in the first frame after the turn.
      expect(tester.takeException(), isNull);
      // Still leaving in the first frame after the turn, and measured.
      final Finder bar = find.byType(PaletteToastBar);
      expect(bar, findsOneWidget);
      final Rect painted = tester.getRect(bar);
      expect(painted.top, greaterThanOrEqualTo(0));
      expect(painted.bottom, lessThanOrEqualTo(turn.$3.height));
      expect(painted.left, greaterThanOrEqualTo(0));
      expect(painted.right, lessThanOrEqualTo(turn.$3.width));
      await tester.pumpAndSettle();
      expect(find.byType(PaletteToastBar), findsNothing);
    });
  }

  testWidgets('Undo does nothing once the notice is leaving', (tester) async {
    await _pumpResult(tester, iPhone, 1);
    await _showActions(tester);
    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    List<String> codes() => <String>[
      for (final Element e in find.byType(PaletteSuggestionRow).evaluate())
        (e.widget as PaletteSuggestionRow).suggestion.color.newCode,
    ];

    final Finder button = find.descendant(
      of: find.byType(PaletteToastBar),
      matching: find.byType(TextButton),
    );
    final VoidCallback undo = tester.widget<TextButton>(button).onPressed!;
    final List<String> changed = codes();
    // The six seconds end and the notice fades out.
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.byType(PaletteToastBar), findsOneWidget);
    // The button is off (no key, no reader) and the handler it had is dead.
    expect(tester.widget<TextButton>(button).onPressed, isNull);
    undo();
    await tester.pumpAndSettle();
    expect(codes(), changed);
    expect(find.byType(PaletteToastBar), findsNothing);
  });

  testWidgets('a notice is not there when the tab comes back at once', (
    tester,
  ) async {
    await _pumpResult(tester, iPhone, 1);
    await _showActions(tester);
    await tester.tap(_key('palette-regenerate').hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(PaletteToastBar), findsOneWidget);
    Finder tab(String label) => find.descendant(
      of: find.byType(InkNavigationBar),
      matching: find.text(label),
    );
    await tester.tap(tab(l10n.ideasTitle));
    await tester.pump();
    await tester.tap(tab(l10n.paletteTitle));
    await tester.pump();
    expect(find.byType(PaletteToastBar, skipOffstage: false), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byType(PaletteToastBar, skipOffstage: false), findsNothing);
  });
}
