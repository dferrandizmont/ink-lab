import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/l10n.dart';
import '../../support/truncation.dart';
import 'page_try_test_support.dart';

/// The preview of "Try on a page" tells, quietly, when the photo cuts off part
/// of the drawing; it never stops the user from painting.

/// The synthetic page with its frame run off the bottom edge of the photo: the
/// two sides and the divider reach the edge, there is no bottom line.
SampledImage _cutPage() {
  final SampledImage page = syntheticPage();
  final int w = page.width;
  final int h = page.height;
  for (var y = h - 26; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final bool ink =
          x >= 20 && x < 26 ||
          x >= w - 26 && x < w - 20 ||
          x >= w ~/ 2 - 3 && x < w ~/ 2 + 3;
      final int v = ink ? 30 : 250;
      final int i = (y * w + x) * 4;
      page.rgba[i] = v;
      page.rgba[i + 1] = v;
      page.rgba[i + 2] = v;
    }
  }
  return page;
}

Future<void> _toPreview(WidgetTester tester, PageTrySession session) async {
  await tester.runAsync(() => session.loadPhoto(Uint8List(4)));
  await settle(tester, () => session.stage == PageTryStage.crop);
  await tester.runAsync(session.processCrop);
  await settle(tester, () => session.stage == PageTryStage.preview);
  await tester.pumpAndSettle();
}

void _clean(WidgetTester tester, String where) {
  expect(tester.takeException(), isNull, reason: 'overflow, $where');
  expect(truncatedTexts(tester), isEmpty, reason: 'cut text, $where');
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  testWidgets('a cut page shows the notice and still lets the user paint', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession(page: _cutPage());
    addTearDown(session.dispose);
    await pumpPageTry(tester, session);
    await _toPreview(tester, session);

    expect(session.drawingCutOff, isTrue);
    expect(key('page-try-cut-off'), findsOneWidget);
    expect(find.text(l10n.pageTryCutOff), findsOneWidget);
    // Informs, in the quiet colour: it is not an error.
    final Text text = tester.widget<Text>(find.text(l10n.pageTryCutOff));
    final ColorScheme scheme = Theme.of(tester.element(key('page-try-cut-off')))
        .colorScheme;
    expect(text.style!.color, isNot(scheme.error));
    // Start painting is on and works.
    await tester.tap(key('page-try-start'));
    await settle(
      tester,
      () => session.stage == PageTryStage.paint && !session.loadingTiles,
    );
    expect(session.drawingCutOff, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a whole page shows no notice', (WidgetTester tester) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(tester, session);
    await _toPreview(tester, session);

    expect(session.drawingCutOff, isFalse);
    expect(key('page-try-cut-off'), findsNothing);
    expect(find.text(l10n.pageTryCutOff), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('going back to the crop forgets the notice', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession(page: _cutPage());
    addTearDown(session.dispose);
    await pumpPageTry(tester, session);
    await _toPreview(tester, session);
    expect(session.drawingCutOff, isTrue);

    session.backToCrop();
    await tester.pumpAndSettle();
    expect(session.drawingCutOff, isFalse);
    expect(key('page-try-cut-off'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a screen reader reads the notice and hears it appear', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    final PageTrySession session = fakeSession(page: _cutPage());
    addTearDown(session.dispose);
    await pumpPageTry(tester, session);
    await _toPreview(tester, session);

    final SemanticsNode node = tester.getSemantics(
      find.bySemanticsLabel(RegExp('^${RegExp.escape(l10n.pageTryCutOff)}')),
    );
    expect(node.label, contains(l10n.pageTryCutOff));
    final SemanticsData data = node.getSemanticsData();
    expect(data.flagsCollection.isLiveRegion, isTrue);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  for (final ({String name, Size size}) env in <({String name, Size size})>[
    (name: 'phone 360x740', size: const Size(360, 740)),
    (name: 'phone 390x844', size: const Size(390, 844)),
    (name: 'iPad landscape 1133x744', size: const Size(1133, 744)),
    (name: 'phone landscape 844x390', size: const Size(844, 390)),
  ]) {
    for (final Locale locale in const <Locale>[
      Locale('en'),
      Locale('es'),
      Locale('de'),
      Locale('fr'),
      Locale('it'),
      Locale('pt'),
    ]) {
      testWidgets(
        'the notice is whole at large text (${env.name}, ${locale.languageCode})',
        (WidgetTester tester) async {
          final PageTrySession session = fakeSession(page: _cutPage());
          addTearDown(session.dispose);
          final AppLocalizations t = lookupAppLocalizations(locale);
          await pumpPageTry(tester, session, size: env.size, locale: locale);
          await _toPreview(tester, session);
          // Usual size, AX2 and AX5 (as measured on iOS); light, dark, dark.
          for (final ({double scale, bool dark}) mode
              in <({double scale, bool dark})>[
                (scale: 1.0, dark: false),
                (scale: 1.94, dark: true),
                (scale: 3.12, dark: false),
              ]) {
            await tester.pumpWidget(const SizedBox());
            await pumpPageTry(
              tester,
              session,
              size: env.size,
              locale: locale,
              textScale: mode.scale,
              dark: mode.dark,
            );
            await tester.pumpAndSettle();
            final String where =
                '${env.name} ${locale.languageCode} x${mode.scale}';
            await tester.ensureVisible(key('page-try-cut-off'));
            await tester.pumpAndSettle();
            expect(find.text(t.pageTryCutOff), findsOneWidget, reason: where);
            _clean(tester, where);
            // The buttons that go on are whole on the screen, and the notice
            // does not run under them.
            final Rect screen = (Offset.zero & env.size).inflate(0.5);
            for (final String k in <String>[
              'page-try-back-to-crop',
              'page-try-start',
            ]) {
              final Rect r = tester.getRect(key(k));
              expect(screen.contains(r.topLeft), isTrue, reason: '$k, $where');
              expect(
                screen.contains(r.bottomRight),
                isTrue,
                reason: '$k, $where',
              );
            }
          }
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
