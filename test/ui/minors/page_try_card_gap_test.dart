import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_entry_card.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';

import '../../support/l10n.dart';
import '../page_try/page_try_test_support.dart';

/// The empty room between the words of the hint and the button under it.
double _gap(WidgetTester tester, Locale locale) {
  final String hint = lookupAppLocalizations(locale).pageTryEntryHint;
  // The box keeps a fixed height: the last line of words is what counts.
  final RenderParagraph words = tester.renderObject<RenderParagraph>(
    find.text(hint),
  );
  final double bottom = words
      .getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: hint.length),
      )
      .map((TextBox box) => box.bottom)
      .reduce(math.max);
  return tester.getRect(find.byKey(PageTryEntryCard.buttonKey)).top -
      (tester.getTopLeft(find.text(hint)).dy + bottom);
}

Future<void> _pump(
  WidgetTester tester,
  Locale locale,
  Size size,
  bool dark,
) async {
  final PageTrySession session = fakeSession();
  addTearDown(session.dispose);
  await pumpPageTry(
    tester,
    session,
    locale: locale,
    textScale: 1.3,
    dark: dark,
    size: size,
    home: const Scaffold(body: SwatchesPage()),
  );
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  for (final Size size in const <Size>[Size(800, 1280), Size(1280, 800)]) {
    testWidgets('no gap above the button on a tablet at 1.3x, one height for '
        'every language (${size.width.toInt()}x${size.height.toInt()})', (
      WidgetTester tester,
    ) async {
      final Set<double> heights = <double>{};
      for (final Locale locale in AppLocalizations.supportedLocales) {
        await _pump(tester, locale, size, false);
        // The text box is as tall as its lines: what is left between it and
        // the button is the room nobody uses.
        expect(
          _gap(tester, locale),
          lessThanOrEqualTo(24),
          reason: locale.languageCode,
        );
        heights.add(
          tester.getSize(find.byKey(PageTryEntryCard.cardKey)).height,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
      expect(heights, hasLength(1));
    });
  }
}
