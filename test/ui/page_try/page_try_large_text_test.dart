import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/line_art/page_quad.dart' show PageQuadSuggestion;
import 'package:ink_lab/core/color_vision.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/palette/palette_vision.dart'
    show colorVisionLabel;
import 'package:ink_lab/ui/pages/page_try/page_try_view.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/l10n.dart';
import '../../support/truncation.dart';
import '../tools/tools_test_support.dart' show mixOnSettings;
import 'page_try_test_support.dart';

/// "Try on a page" at the largest accessibility text size (iOS AX5, about
/// 3x): on a phone and on a tablet held wide. No word is ever broken in the
/// middle, nothing overflows, and the buttons that go on are whole and in
/// reach.

const double _ax5 = 3.0;

typedef _Env = ({String name, Size size, Locale locale, double? scale});

const List<_Env> _envs = <_Env>[
  (
    name: 'phone 414x896, en',
    size: Size(414, 896),
    locale: Locale('en'),
    scale: null,
  ),
  (
    name: 'phone 414x896, es',
    size: Size(414, 896),
    locale: Locale('es'),
    scale: null,
  ),
  (
    name: 'phone 414x896, de',
    size: Size(414, 896),
    locale: Locale('de'),
    scale: null,
  ),
  (
    name: 'iPad landscape 1180x820, en',
    size: Size(1180, 820),
    locale: Locale('en'),
    scale: null,
  ),
  (
    name: 'iPad landscape 1180x820, de',
    size: Size(1180, 820),
    locale: Locale('de'),
    scale: null,
  ),
  (
    name: 'iPad landscape 1180x820, es',
    size: Size(1180, 820),
    locale: Locale('es'),
    scale: null,
  ),
  // Sizes and text scales measured on iOS: AX2 (1.94) and AX5 (3.12).
  (
    name: 'iPad Pro 13 landscape 1376x1032, AX2',
    size: Size(1376, 1032),
    locale: Locale('en'),
    scale: 1.94,
  ),
  (
    name: 'iPad Pro 13 landscape 1376x1032, AX5',
    size: Size(1376, 1032),
    locale: Locale('en'),
    scale: 3.12,
  ),
  (
    name: 'iPad landscape 1133x744, AX2',
    size: Size(1133, 744),
    locale: Locale('en'),
    scale: 1.94,
  ),
  (
    name: 'iPad landscape 1133x744, AX5',
    size: Size(1133, 744),
    locale: Locale('en'),
    scale: 3.12,
  ),
  (
    name: 'iPad landscape 1133x744, AX5, de',
    size: Size(1133, 744),
    locale: Locale('de'),
    scale: 3.12,
  ),
  (
    name: 'iPhone 17e 390x844, AX5',
    size: Size(390, 844),
    locale: Locale('en'),
    scale: 3.12,
  ),
  (
    name: 'iPhone 17e 390x844, AX5, es',
    size: Size(390, 844),
    locale: Locale('es'),
    scale: 3.12,
  ),
];

/// The words shown that are wider than the line they are on: Flutter breaks
/// such a word in the middle ("Conti" and "nue"). Text made of spans of
/// several styles is measured span by span.
List<String> brokenWords(WidgetTester tester) {
  final List<String> broken = <String>[];
  for (final Element element in find.byType(RichText).evaluate()) {
    final RenderObject? render = element.renderObject;
    if (render is! RenderParagraph || !render.hasSize) continue;
    if (!isShown(element)) continue;
    final InlineSpan root = render.text;
    if (root is! TextSpan) continue;
    void measure(String text, TextStyle? style) {
      for (final String word in text.split(RegExp(r'\s+'))) {
        if (word.isEmpty) continue;
        final TextPainter painter = TextPainter(
          text: TextSpan(text: word, style: style),
          textDirection: render.textDirection,
          textScaler: render.textScaler,
        )..layout();
        final bool wider = painter.width > render.size.width + 0.5;
        painter.dispose();
        if (wider) broken.add(word);
      }
    }

    void walk(TextSpan span, TextStyle? inherited) {
      final TextStyle? style = inherited == null
          ? span.style
          : inherited.merge(span.style);
      if (span.text != null) measure(span.text!, style);
      for (final InlineSpan child in span.children ?? const <InlineSpan>[]) {
        if (child is TextSpan) walk(child, style);
      }
    }

    walk(root, null);
  }
  return broken;
}

void _clean(WidgetTester tester, String where) {
  expect(tester.takeException(), isNull, reason: 'overflow, $where');
  expect(brokenWords(tester), isEmpty, reason: 'broken words, $where');
  expect(truncatedTexts(tester), isEmpty, reason: 'cut text, $where');
}

/// Whether the whole of [target] is on the screen of [size].
bool _onScreen(WidgetTester tester, Finder target, Size size) {
  final Rect r = tester.getRect(target);
  final Rect screen = Offset.zero & size;
  return screen.inflate(0.5).contains(r.topLeft) &&
      screen.inflate(0.5).contains(r.bottomRight);
}

SampledImage _colouredPage() {
  final SampledImage page = syntheticPage();
  for (var y = 26; y < page.height - 26; y++) {
    for (var x = 26; x < page.width - 26; x++) {
      final int i = (y * page.width + x) * 4;
      if (page.rgba[i] != 250) continue;
      page.rgba.setAll(
        i,
        x < page.width ~/ 2 ? <int>[119, 27, 73] : <int>[24, 59, 97],
      );
    }
  }
  return page;
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  for (final _Env env in _envs) {
    testWidgets(
      'every step at large text keeps its words whole (${env.name})',
      (WidgetTester tester) async {
        final PageTrySession session = fakeSession();
        addTearDown(session.dispose);
        await pumpPageTry(
          tester,
          session,
          size: env.size,
          locale: env.locale,
          textScale: env.scale ?? _ax5,
          settingsState: mixOnSettings(),
        );
        await settle(tester, () => session.collection != null);
        final AppLocalizations t = lookupAppLocalizations(env.locale);
        _clean(tester, 'capture');

        await tester.ensureVisible(key('page-try-camera'));
        await tester.pumpAndSettle();
        await tester.tap(key('page-try-camera'));
        await settle(tester, () => session.stage == PageTryStage.crop);
        await tester.pumpAndSettle();
        _clean(tester, 'crop');
        for (final String k in <String>[
          'page-try-other-photo',
          'page-try-continue',
        ]) {
          expect(_onScreen(tester, key(k), env.size), isTrue, reason: k);
        }
        // The hint is whole, and the controls under it are not covering it.
        final Rect hint = tester.getRect(key('page-try-crop-hint'));
        expect(
          hint.bottom,
          lessThanOrEqualTo(
            tester.getRect(key('page-try-turn-left')).top + 0.5,
          ),
          reason: 'hint over the turn buttons',
        );
        // The page to cut keeps room to be used.
        expect(
          tester.getRect(key('page-try-crop')).shortestSide,
          greaterThan(120),
          reason: 'the page to cut has room',
        );

        await tester.tap(key('page-try-continue'));
        await settle(tester, () => session.stage == PageTryStage.preview);
        await tester.pumpAndSettle();
        _clean(tester, 'preview');
        for (final String k in <String>[
          'page-try-back-to-crop',
          'page-try-start',
        ]) {
          expect(_onScreen(tester, key(k), env.size), isTrue, reason: k);
        }
        expect(find.text(t.pageTryPreviewTitle), findsOneWidget);
        expect(
          tester.getRect(key('page-try-preview')).shortestSide,
          greaterThan(100),
          reason: 'the preview has room',
        );

        await tester.tap(key('page-try-start'));
        await settle(
          tester,
          () => session.stage == PageTryStage.paint && !session.loadingTiles,
        );
        await tester.pumpAndSettle();
        _clean(tester, 'paint');
        expect(find.text(t.pageTryToolPaint), findsOneWidget);
        expect(find.text(t.pageTryToolErase), findsOneWidget);
        expect(
          _onScreen(tester, key('page-try-open-colours'), env.size),
          isTrue,
        );
        // The page is not left a thin strip.
        expect(
          tester.getRect(key('page-try-canvas')).shortestSide,
          greaterThan(200),
          reason: 'the canvas has room',
        );
      },
    );
  }

  testWidgets('the zones title keeps its width: the counter has its own line', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(
      tester,
      session,
      size: const Size(414, 896),
      textScale: _ax5,
    );
    await tester.runAsync(() => session.loadPhoto(Uint8List(4)));
    await settle(tester, () => session.stage == PageTryStage.crop);
    await tester.runAsync(session.processCrop);
    await settle(tester, () => session.stage == PageTryStage.preview);
    await tester.pumpAndSettle();
    final Rect title = tester.getRect(find.text(l10n.pageTryPreviewTitle));
    final Rect counter = tester.getRect(key('page-try-zone-count'));
    expect(counter.top, greaterThanOrEqualTo(title.bottom - 0.5));
    // Two lines at the most: "Check the" and "zones".
    expect(title.height, lessThan(2.2 * 18 * _ax5 * 24 / 18));
    expect(brokenWords(tester), isEmpty);
    // At the usual size the counter stays at the end of the title's line.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('iPad landscape at AX5 gives the controls a wider column', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(
      tester,
      session,
      size: const Size(1180, 820),
      textScale: _ax5,
    );
    await tester.runAsync(() => session.loadPhoto(Uint8List(4)));
    await settle(tester, () => session.stage == PageTryStage.crop);
    await tester.pumpAndSettle();
    final double column = tester.getSize(key('page-try-controls-scroll')).width;
    expect(column, greaterThan(500));
    expect(column, lessThanOrEqualTo(1180 / 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the paint dock shows the whole code of the marker at AX5', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(
      tester,
      session,
      size: const Size(1180, 820),
      textScale: _ax5,
      settingsState: mixOnSettings(),
    );
    await settle(tester, () => session.collection != null);
    await openPaintStage(tester, session);
    await tester.pumpAndSettle();
    // The code is whole, not cut to its tail ("0" for "120").
    expect(find.textContaining(session.selected!.newCode), findsWidgets);
    _clean(tester, 'paint dock');
    await tester.pumpWidget(const SizedBox());
  });

  group('the camera notice', () {
    for (final Locale locale in <Locale>[
      const Locale('es'),
      const Locale('de'),
    ]) {
      testWidgets('keeps the gallery hint, whole (${locale.languageCode})', (
        WidgetTester tester,
      ) async {
        final PageTrySession session = fakeSession(
          picker: FakePicker(const PhotoPickDenied(PhotoSource.camera)),
        );
        addTearDown(session.dispose);
        await pumpPageTry(
          tester,
          session,
          size: const Size(414, 896),
          locale: locale,
        );
        await tester.tap(key('page-try-camera'));
        await settle(
          tester,
          () => key('page-try-notice').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        final AppLocalizations t = lookupAppLocalizations(locale);
        expect(find.text(t.matchCameraDenied), findsOneWidget);
        _clean(tester, 'camera denied');
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  group('the camera notice at AX5', () {
    for (final ({String name, Size size, Locale locale}) env
        in <({String name, Size size, Locale locale})>[
          (
            name: 'iPhone 17e 390x844, es',
            size: const Size(390, 844),
            locale: const Locale('es'),
          ),
          (
            name: 'iPad portrait 820x1180, es',
            size: const Size(820, 1180),
            locale: const Locale('es'),
          ),
        ]) {
      testWidgets('keeps its words and the gallery hint (${env.name})', (
        WidgetTester tester,
      ) async {
        final PageTrySession session = fakeSession(
          picker: FakePicker(const PhotoPickDenied(PhotoSource.camera)),
        );
        addTearDown(session.dispose);
        await pumpPageTry(
          tester,
          session,
          size: env.size,
          locale: env.locale,
          textScale: 3.12,
        );
        await tester.ensureVisible(key('page-try-camera'));
        await tester.pumpAndSettle();
        await tester.tap(key('page-try-camera'));
        await settle(
          tester,
          () => key('page-try-notice').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        final AppLocalizations t = lookupAppLocalizations(env.locale);
        final Finder text = find.text(t.matchCameraDenied);
        expect(text, findsOneWidget);
        // The whole notice is laid out: no line is left out, so the end of the
        // message ("... galería") is on the page, reachable by scrolling.
        await tester.ensureVisible(text);
        await tester.pumpAndSettle();
        _clean(tester, 'camera denied at AX5');
        final RenderParagraph paragraph = tester.renderObject<RenderParagraph>(
          text,
        );
        final Rect notice = tester.getRect(key('page-try-notice'));
        expect(paragraph.size.height, greaterThan(0));
        expect(
          notice.bottom,
          greaterThanOrEqualTo(tester.getRect(text).bottom - 0.5),
        );
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  group('the entry page on an iPad', () {
    for (final ({String name, Size size, double scale}) env
        in <({String name, Size size, double scale})>[
          (name: 'portrait 820x1180', size: const Size(820, 1180), scale: 1),
          (name: 'landscape 1180x820', size: const Size(1180, 820), scale: 1),
          (name: 'portrait AX2', size: const Size(820, 1180), scale: 1.94),
          (name: 'portrait AX5', size: const Size(820, 1180), scale: 3.12),
        ]) {
      testWidgets('the tips and notes keep the width of the buttons '
          '(${env.name})', (WidgetTester tester) async {
        final PageTrySession session = fakeSession();
        addTearDown(session.dispose);
        await pumpPageTry(
          tester,
          session,
          size: env.size,
          textScale: env.scale,
        );
        final Rect camera = tester.getRect(key('page-try-camera'));
        final Rect brightness = tester.getRect(key('page-try-brightness'));
        // One column: nothing runs wider than the buttons, plus the margins.
        expect(brightness.right, lessThanOrEqualTo(camera.right + 0.5));
        expect(brightness.left, greaterThanOrEqualTo(camera.left - 0.5));
        expect(camera.width, lessThan(env.size.width * 0.8));
        _clean(tester, 'entry page');
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  testWidgets('"photo discarded" informs, it is not in the error colour', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(tester, session);
    await tester.tap(key('page-try-camera'));
    await settle(tester, () => session.stage == PageTryStage.crop);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, () => session.stage == PageTryStage.capture);
    await pumpPageTry(tester, session);
    final Finder line = find.descendant(
      of: key('page-try-notice'),
      matching: find.text(l10n.pageTryPhotoDiscarded),
    );
    expect(line, findsOneWidget);
    final Text text = tester.widget<Text>(line);
    final ColorScheme scheme = Theme.of(tester.element(line)).colorScheme;
    expect(text.style!.color, isNot(scheme.error));
    await tester.pumpWidget(const SizedBox());
  });

  group('Another photo asks only when the user did something', () {
    Future<PageTrySession> openColoured(WidgetTester tester) async {
      final PageTrySession session = fakeSession(page: _colouredPage());
      addTearDown(session.dispose);
      await pumpPageTry(tester, session);
      await settle(tester, () => session.collection != null);
      await tester.runAsync(() => session.loadPhoto(Uint8List(4)));
      await settle(tester, () => session.stage == PageTryStage.crop);
      await tester.runAsync(session.processCrop);
      await settle(tester, () => session.stage == PageTryStage.preview);
      await tester.runAsync(session.startPainting);
      await settle(
        tester,
        () => session.stage == PageTryStage.paint && !session.loadingTiles,
      );
      await tester.pumpAndSettle();
      return session;
    }

    Future<void> another(WidgetTester tester) async {
      await tester.tap(key('page-try-overflow'));
      await tester.pumpAndSettle();
      await tester.tap(key('page-try-new'));
      await tester.pumpAndSettle();
    }

    testWidgets('colours kept from the page are not work to lose', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = await openColoured(tester);
      await tester.tap(key('page-try-prefill-keep'));
      await settle(tester, () => session.revision > 0);
      await tester.pumpAndSettle();
      expect(session.hasPaint, isTrue);
      expect(session.hasUnsavedPage, isFalse);
      expect(session.hasWorkToLose, isFalse);
      await another(tester);
      expect(find.text(l10n.pageTryNewTitle), findsNothing);
      await settle(tester, () => session.stage == PageTryStage.capture);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('paint of the user is; undone again, it is not', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = fakeSession();
      addTearDown(session.dispose);
      await pumpPageTry(tester, session, settingsState: mixOnSettings());
      await settle(tester, () => session.collection != null);
      await openPaintStage(tester, session);
      await tester.pumpAndSettle();
      expect(session.hasWorkToLose, isFalse);

      await tester.runAsync(
        () => session.tapAt(leftZonePixel.x, leftZonePixel.y),
      );
      await settle(tester, () => session.hasPaint);
      expect(session.hasWorkToLose, isTrue);
      await another(tester);
      await settle(
        tester,
        () => find.text(l10n.pageTryNewTitle).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.settingsCancel));
      await tester.pumpAndSettle();
      expect(session.stage, PageTryStage.paint);

      await tester.tap(key('page-try-undo'));
      await settle(tester, () => !session.hasPaint);
      await tester.pumpAndSettle();
      expect(session.hasWorkToLose, isFalse);
      await another(tester);
      expect(find.text(l10n.pageTryNewTitle), findsNothing);
      await settle(tester, () => session.stage == PageTryStage.capture);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('paint over kept colours is work, undone it is not', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = await openColoured(tester);
      await tester.tap(key('page-try-prefill-keep'));
      await settle(tester, () => session.revision > 0);
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => session.tapAt(leftZonePixel.x, leftZonePixel.y),
      );
      await settle(tester, () => session.canUndo);
      await tester.pumpAndSettle();
      expect(session.hasWorkToLose, isTrue);
      await tester.tap(key('page-try-undo'));
      await settle(tester, () => session.revision > 2);
      await tester.pumpAndSettle();
      expect(session.hasPaint, isTrue);
      expect(session.hasWorkToLose, isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  });

  for (final _Env env in <_Env>[_envs[0], _envs[3]]) {
    testWidgets(
      'the dock shows a long label whole in Both mode (${env.name})',
      (WidgetTester tester) async {
        final PageTrySession session = fakeSession();
        addTearDown(session.dispose);
        await pumpPageTry(
          tester,
          session,
          size: env.size,
          locale: env.locale,
          textScale: _ax5,
          settingsState: mixOnSettings().copyWith(
            nameDisplayMode: NameDisplayMode.both,
          ),
        );
        await settle(tester, () => session.collection != null);
        await openPaintStage(tester, session);
        // A real entry of the catalogue: «BV514 / B463», «Vintage Navy /
        // Prussian Blue».
        final MarkerColor navy = session
            .collection!
            .catalogues[MarkerBrand.ohuhuOahu]!
            .firstWhere((MarkerColor c) => c.newCode == 'BV514');
        expect(navy.oldCode, 'B463');
        session.selectColor(navy);
        await tester.pumpAndSettle();
        expect(find.text('BV514 / B463'), findsOneWidget);
        expect(
          find.textContaining('Vintage Navy', findRichText: true),
          findsOneWidget,
        );
        _clean(tester, 'dock in Both mode');
        expect(
          _onScreen(tester, key('page-try-open-colours'), env.size),
          isTrue,
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final _Env env in <_Env>[_envs[0], _envs[1], _envs[3]]) {
    testWidgets('the prefill question is whole at AX5 (${env.name})', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = fakeSession(page: _colouredPage());
      addTearDown(session.dispose);
      await pumpPageTry(
        tester,
        session,
        size: env.size,
        locale: env.locale,
        textScale: _ax5,
      );
      await settle(tester, () => session.collection != null);
      await tester.runAsync(() => session.loadPhoto(Uint8List(4)));
      await settle(tester, () => session.stage == PageTryStage.crop);
      await tester.runAsync(session.processCrop);
      await settle(tester, () => session.stage == PageTryStage.preview);
      await tester.runAsync(session.startPainting);
      await settle(
        tester,
        () => session.stage == PageTryStage.paint && !session.loadingTiles,
      );
      await tester.pumpAndSettle();
      expect(key('page-try-prefill'), findsOneWidget);
      final AppLocalizations t = lookupAppLocalizations(env.locale);
      // Both answers are there, with all their words, once scrolled to.
      for (final String k in <String>[
        'page-try-prefill-keep',
        'page-try-prefill-blank',
      ]) {
        await tester.ensureVisible(key(k));
        await tester.pumpAndSettle();
        _clean(tester, k);
      }
      expect(find.text(t.pageTryPrefillKeep), findsOneWidget);
      expect(find.text(t.pageTryPrefillBlank), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a long notice over the page is bounded and scrolls (XR, de)', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(
      tester,
      session,
      size: const Size(414, 896),
      locale: const Locale('de'),
      textScale: _ax5,
    );
    // The notch and the home indicator of an iPhone XR.
    tester.view.padding = const FakeViewPadding(top: 48, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 48, bottom: 34);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await openPaintStage(tester, session);
    session.debugSetNotice(PageTryNotice.markerReplacementUnavailable);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final AppLocalizations t = lookupAppLocalizations(const Locale('de'));
    expect(find.text(t.pageTryReplacementUnavailable), findsOneWidget);
    final Rect canvas = tester.getRect(key('page-try-canvas'));
    final Rect notice = tester.getRect(key('page-try-notice-scroll'));
    expect(canvas.contains(notice.topLeft), isTrue);
    expect(canvas.inflate(0.5).contains(notice.bottomRight), isTrue);
    expect(notice.height, lessThanOrEqualTo(canvas.height * 0.45 + 0.5));
    expect(notice.bottom, lessThanOrEqualTo(896 - 34));
    // It does not take the whole canvas: the page is still there to touch.
    expect(canvas.height - notice.height, greaterThan(100));
    // The words are all there: the rest is a scroll away.
    final ScrollableState scroll = tester.state(
      find.descendant(
        of: key('page-try-notice-scroll'),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('at the usual size the crop hint keeps its two lines', (
    WidgetTester tester,
  ) async {
    // A wide portrait: both hints fit on one line, and the room stays as it
    // always was.
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(tester, session, size: const Size(820, 1180));
    await tester.tap(key('page-try-camera'));
    await settle(tester, () => session.stage == PageTryStage.crop);
    await tester.pumpAndSettle();
    final Finder room = find
        .ancestor(
          of: key('page-try-crop-hint'),
          matching: find.byType(SizedBox),
        )
        .first;
    expect(tester.getSize(room).height, 40);
    await tester.pumpWidget(const SizedBox());
  });

  for (final ({String name, Locale locale, double scale, Size size}) c in [
    (
      name: 'es x2',
      locale: const Locale('es'),
      scale: 2.0,
      size: const Size(360, 640),
    ),
    (
      name: 'de x2.4',
      locale: const Locale('de'),
      scale: 2.4,
      size: const Size(414, 896),
    ),
    (
      name: 'en x3',
      locale: const Locale('en'),
      scale: 3.0,
      size: const Size(414, 896),
    ),
  ]) {
    testWidgets(
      'The main button working moves nothing and splits no word (${c.name})',
      (WidgetTester tester) async {
        // While the corners are looked for the main button shows its spinner.
        final corners = Completer<PageQuadSuggestion?>();
        final PageTrySession session = PageTrySession(
          picker: FakePicker(),
          decoder: (Uint8List _) async => syntheticPage(),
          cornerDetector: (_) => corners.future,
        );
        addTearDown(session.dispose);
        await pumpPageTry(
          tester,
          session,
          size: c.size,
          locale: c.locale,
          textScale: c.scale,
        );
        await tester.ensureVisible(key('page-try-camera'));
        await tester.pumpAndSettle();
        await tester.tap(key('page-try-camera'));
        await settle(tester, () => session.stage == PageTryStage.crop);
        await tester.pump();
        expect(session.busy, isTrue);
        final Rect other = tester.getRect(key('page-try-other-photo'));
        final Rect cont = tester.getRect(key('page-try-continue'));
        expect(brokenWords(tester), isEmpty, reason: 'while it works');
        corners.complete(null);
        await settle(tester, () => !session.busy);
        await tester.pumpAndSettle();
        expect(tester.getRect(key('page-try-other-photo')), other);
        expect(tester.getRect(key('page-try-continue')), cont);
        expect(brokenWords(tester), isEmpty);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final double scale in <double>[1.3, 1.5, 1.7, 2.0]) {
    testWidgets('Start painting at work moves nothing (414x896, x$scale)', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = fakeSession();
      addTearDown(session.dispose);
      await pumpPageTry(
        tester,
        session,
        size: const Size(414, 896),
        textScale: scale,
      );
      await tester.ensureVisible(key('page-try-camera'));
      await tester.pumpAndSettle();
      await tester.tap(key('page-try-camera'));
      await settle(tester, () => session.stage == PageTryStage.crop);
      await tester.pumpAndSettle();
      await tester.tap(key('page-try-continue'));
      await settle(tester, () => session.stage == PageTryStage.preview);
      await tester.pumpAndSettle();
      Map<String, Rect> rects() => <String, Rect>{
        for (final String k in <String>[
          'page-try-back-to-crop',
          'page-try-start',
          'page-try-preview',
        ])
          k: tester.getRect(key(k)),
      };
      final Map<String, Rect> atRest = rects();
      // Start painting: the button shows its spinner while the page opens.
      unawaited(session.startPainting());
      await tester.pump();
      expect(session.busy, isTrue);
      expect(rects(), atRest);
      expect(brokenWords(tester), isEmpty);
      await settle(tester, () => session.stage == PageTryStage.paint);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the name of a view on the canvas wraps at AX5 (XR, de)', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(
      tester,
      session,
      size: const Size(414, 896),
      locale: const Locale('de'),
      textScale: _ax5,
    );
    await openPaintStage(tester, session);
    unawaited(
      session.setView(
        PageTryView.normal.withVision(ColorVisionType.achromatopsia),
      ),
    );
    await settle(
      tester,
      () => session.view.vision != null && !session.loadingTiles,
    );
    await tester.pumpAndSettle();
    final Rect canvas = tester.getRect(key('page-try-canvas'));
    final Rect badge = tester.getRect(key('page-try-view-badge'));
    expect(badge.left, greaterThanOrEqualTo(canvas.left));
    expect(badge.right, lessThanOrEqualTo(canvas.right));
    expect(brokenWords(tester), isEmpty);
    // The whole name is there, on as many lines as it takes.
    final AppLocalizations t = lookupAppLocalizations(const Locale('de'));
    expect(
      find.text(
        t.pageTryBadgeVision(
          colorVisionLabel(
            tester.element(key('page-try-view-badge')),
            ColorVisionType.achromatopsia,
          ),
        ),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
