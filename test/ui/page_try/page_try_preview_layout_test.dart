import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
import 'package:ink_lab/ui/theme/app_typography.dart';

import '../../support/l10n.dart';
import '../../support/truncation.dart';
import '../tools/tools_test_support.dart' show mixOnSettings;
import 'page_try_test_support.dart';

/// The preview step ("Check the zones"): the page, its sliders, the note and
/// the buttons. The page must never sit over the controls, and on a tall phone
/// the controls hug the buttons, with no hole between them.

typedef _Device = ({String name, Size size, bool tall});

const List<_Device> _devices = <_Device>[
  (name: 'tall phone 412x915', size: Size(412, 915), tall: true),
  (name: 'small phone 360x640', size: Size(360, 640), tall: false),
  (name: 'phone landscape 844x390', size: Size(844, 390), tall: false),
  (name: 'tablet portrait 768x1024', size: Size(768, 1024), tall: true),
  (name: 'tablet landscape 1024x768', size: Size(1024, 768), tall: false),
];

typedef _Look = ({String name, Locale locale, double scale, bool dark});

const List<_Look> _looks = <_Look>[
  (name: 'en light', locale: Locale('en'), scale: 1, dark: false),
  (name: 'en dark', locale: Locale('en'), scale: 1, dark: true),
  (name: 'es x1.3 light', locale: Locale('es'), scale: 1.3, dark: false),
  (name: 'es x1.3 dark', locale: Locale('es'), scale: 1.3, dark: true),
];

Rect _rect(WidgetTester tester, Finder finder) => tester.getRect(finder);

Finder _inside(String keyValue, Finder matching) =>
    find.descendant(of: key(keyValue), matching: matching);

bool _meet(Rect a, Rect b) => a.overlaps(b);

bool _within(Rect outer, Rect inner) =>
    outer.inflate(0.5).contains(inner.topLeft) &&
    outer.inflate(0.5).contains(inner.bottomRight);

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  for (final _Device device in _devices) {
    for (final _Look look in _looks) {
      testWidgets('the preview step, ${device.name}, ${look.name}', (
        WidgetTester tester,
      ) async {
        final PageTrySession session = fakeSession();
        addTearDown(session.dispose);
        await pumpPageTry(
          tester,
          session,
          size: device.size,
          locale: look.locale,
          dark: look.dark,
          textScale: look.scale,
          settingsState: mixOnSettings(),
        );
        await settle(tester, () => session.collection != null);
        await tester.runAsync(() => session.loadPhoto(Uint8List(4)));
        await settle(tester, () => session.stage == PageTryStage.crop);
        await tester.runAsync(session.processCrop);
        await settle(tester, () => session.stage == PageTryStage.preview);
        await tester.pumpAndSettle();
        final AppLocalizations t = lookupAppLocalizations(look.locale);

        expect(tester.takeException(), isNull, reason: 'overflow');
        expect(truncatedTexts(tester), isEmpty, reason: 'cut text');

        final Finder scrollFinder = key('page-try-controls-scroll');
        final Finder label = _inside(
          'page-try-intensity',
          find.text(t.pageTryIntensity),
        );
        final Finder hint = _inside(
          'page-try-closing',
          find.text(t.pageTryClosingHint),
        );
        final Rect image = _rect(tester, key('page-try-preview'));
        final Rect chip = _rect(tester, key('page-try-preview-chip'));
        final Rect viewport = _rect(tester, scrollFinder);
        final Rect intensity = _rect(tester, label);
        final Rect closingHint = _rect(tester, hint);
        final Rect note = _rect(tester, key('page-try-closing-fixed'));
        final Rect buttons = _rect(tester, key('page-try-back-to-crop'));
        final Rect start = _rect(tester, key('page-try-start'));
        final Size screen = device.size;

        // The page never sits over the controls, nor over the buttons.
        expect(_meet(image, viewport), isFalse, reason: 'image over controls');
        expect(_meet(image, intensity), isFalse, reason: 'image over label');
        expect(_meet(image, buttons), isFalse, reason: 'image over button');
        expect(_meet(image, start), isFalse, reason: 'image over button');
        expect(
          image.width > 0 && image.height > 0,
          isTrue,
          reason: 'the page has room: $image',
        );
        // The label is whole in the viewport, not cut by its edge.
        expect(
          viewport.inflate(0.5).contains(intensity.topLeft) &&
              viewport.inflate(0.5).contains(intensity.bottomRight),
          isTrue,
          reason: 'Intensity label cut: $intensity in $viewport',
        );
        // Everything fits the screen, the chip stays on the page.
        expect(
          _within(Offset.zero & screen, start),
          isTrue,
          reason: "buttons off screen",
        );
        expect(_within(Offset.zero & screen, viewport), isTrue);
        expect(image.inflate(0.5).contains(chip.topLeft), isTrue);
        expect(
          _meet(chip, viewport),
          isFalse,
          reason: 'the chip is over the controls',
        );

        // The buttons sit at the bottom, the controls right above them.
        expect(viewport.bottom, lessThanOrEqualTo(buttons.top));
        expect(
          buttons.top - viewport.bottom,
          lessThan(16),
          reason: 'a hole between the controls and the buttons',
        );

        if (device.tall) {
          // Room for everything: nothing scrolls, and the note is right under
          // the last control, with only the room of a notice before the
          // buttons.
          final ScrollableState scroll = tester.state<ScrollableState>(
            find.descendant(
              of: scrollFinder,
              matching: find.byType(Scrollable),
            ),
          );
          expect(
            scroll.position.maxScrollExtent,
            0,
            reason: 'the controls scroll on a tall screen',
          );
          expect(
            note.top - closingHint.bottom,
            lessThanOrEqualTo(16),
            reason: 'a hole between the Close gaps hint and the note',
          );
          final double notice =
              2 *
              look.scale *
              AppTypography.secondary.fontSize! *
              AppTypography.secondary.height!;
          expect(
            buttons.top - note.bottom,
            lessThanOrEqualTo(notice + 24),
            reason: 'a hole between the note and the buttons',
          );
          expect(
            buttons.top - closingHint.bottom,
            lessThan(note.height + notice + 40),
            reason: 'the controls are not together with the buttons',
          );
        } else {
          // Little room: the controls scroll, and the buttons stay in view.
          // The end of the controls is reachable.
          final Finder end = key('page-try-closing-fixed');
          await tester.ensureVisible(end);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            _meet(_rect(tester, key('page-try-preview')), viewport),
            isFalse,
            reason: 'image over controls once scrolled',
          );
          final Rect seen = _rect(tester, end);
          expect(
            viewport.inflate(0.5).contains(seen.topLeft) &&
                viewport.inflate(0.5).contains(seen.bottomRight),
            isTrue,
            reason: 'the note could not be scrolled into view',
          );
        }
      });
    }
  }

  testWidgets('a slider moved or a busy preview moves nothing', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    addTearDown(session.dispose);
    await pumpPageTry(
      tester,
      session,
      size: const Size(412, 915),
      settingsState: mixOnSettings(),
    );
    await settle(tester, () => session.collection != null);
    await tester.runAsync(() => session.loadPhoto(Uint8List(4)));
    await settle(tester, () => session.stage == PageTryStage.crop);
    await tester.runAsync(session.processCrop);
    await settle(tester, () => session.stage == PageTryStage.preview);
    await tester.pumpAndSettle();

    final Rect image = _rect(tester, key('page-try-preview'));
    final Rect label = _rect(
      tester,
      _inside('page-try-intensity', find.byType(Slider)),
    );
    final Rect note = _rect(tester, key('page-try-closing-fixed'));
    final Rect start = _rect(tester, key('page-try-start'));

    await tester.drag(
      _inside('page-try-closing', find.byType(Slider)),
      const Offset(400, 0),
    );
    await tester.pump();
    // Busy while the zones are worked out.
    expect(_rect(tester, key('page-try-preview')), image);
    expect(_rect(tester, key('page-try-closing-fixed')), note);
    await settle(tester, () => session.closing == 3 && !session.previewBusy);
    await tester.pumpAndSettle();
    expect(_rect(tester, key('page-try-preview')), image);
    expect(
      _rect(tester, _inside('page-try-intensity', find.byType(Slider))),
      label,
    );
    expect(_rect(tester, key('page-try-closing-fixed')), note);
    expect(_rect(tester, key('page-try-start')), start);
    expect(tester.takeException(), isNull);
  });
}
