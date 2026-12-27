import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/theme/app_typography.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/theme/tokens.dart';

import '../../support/l10n.dart';
import 'match_page_test.dart' show matchCatalog, pickAndSample, widePaperAndInk;
import 'match_test_support.dart';

// Match with the example photo at the largest text size (iOS AX5, about
// 3.1x) on an iPhone: the photo actions and the "colour taken" row show
// whole, nothing overflows.

Finder _key(String key) => find.byKey(ValueKey<String>(key));

/// Whether [finder]'s single text is laid out whole: not cut mid-word, not
/// ellipsized and not clipped by its parent.
void _expectWhole(WidgetTester tester, Finder finder, String text) {
  final RenderParagraph paragraph = tester.renderObject<RenderParagraph>(
    finder,
  );
  expect(paragraph.didExceedMaxLines, isFalse, reason: text);
  expect(paragraph.overflow, isNot(TextOverflow.ellipsis));
  // Every word fits the paragraph's width: nothing was broken mid-word.
  for (final String word in text.split(' ')) {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: word, style: paragraph.text.style),
      textDirection: paragraph.textDirection,
      textScaler: paragraph.textScaler,
    )..layout();
    expect(
      painter.width,
      lessThanOrEqualTo(paragraph.size.width + 0.5),
      reason: '"$word" of "$text" must fit its width',
    );
    painter.dispose();
  }
}

void main() {
  setUpAll(loadAppFonts);

  for (final Locale locale in const <Locale>[
    Locale('es'),
    Locale('de'),
    Locale('en'),
    Locale('fr'),
    Locale('it'),
    Locale('pt'),
  ]) {
    testWidgets(
      'wishlist action keeps its slot at 3.1x in ${locale.languageCode}',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 3.1;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpMatch(
          tester,
          picker: FakeImagePickerService(PhotoPicked(tinyPng)),
          image: sampledImage(32, 32, [255, 0, 0]),
          markers: matchCatalog(decoTime: [('01', 'ff0000')]),
          brand: MarkerBrand.decoTime,
          size: const Size(390, 4000),
          locale: locale,
        );
        final t = lookupAppLocalizations(locale);
        await pickAndSample(tester);
        final add = find.byTooltip(t.wishlistAdd);
        final rect = tester.getRect(add);
        expect(rect.shortestSide, greaterThanOrEqualTo(InkGeometry.target));
        expect(find.bySemanticsLabel(t.wishlistAdd), findsOneWidget);
        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(tester.getRect(find.byTooltip(t.wishlistRemove)), rect);
        expect(find.bySemanticsLabel(t.wishlistRemove), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    for (final Size size in const <Size>[Size(390, 844), Size(440, 956)]) {
      testWidgets('example photo at 3.1x, ${locale.languageCode}, '
          '${size.width.toInt()}x${size.height.toInt()}: no overflow, '
          'whole labels and hex', (WidgetTester tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 3.1;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpMatch(
          tester,
          picker: FakeImagePickerService(const PhotoPickCancelled()),
          image: widePaperAndInk(),
          size: Size(size.width, 4000),
          locale: locale,
        );
        final AppLocalizations t = lookupAppLocalizations(locale);

        await tester.tap(_key('match-example'));
        await tester.pumpAndSettle();
        await tester.tap(_key('match-canvas').hitTestable());
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(_key('match-sampled-hex'), findsOneWidget);

        // The three actions, whole and with a 44 pt target.
        for (final (String key, String label) in <(String, String)>[
          ('match-camera', t.matchCameraButton),
          ('match-gallery', t.matchGalleryButton),
          ('white-balance-start', t.matchWhiteBalanceButton),
        ]) {
          final Finder button = _key(key);
          expect(button, findsOneWidget, reason: key);
          final Finder text = find.descendant(
            of: button,
            matching: find.text(label),
          );
          expect(text, findsOneWidget, reason: label);
          _expectWhole(tester, text, label);
          final Rect rect = tester.getRect(button);
          expect(rect.height, greaterThanOrEqualTo(InkGeometry.target - 8));
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(size.width));
        }

        // The hex is shown whole, inside the screen, on its own line when
        // the label and the hex do not fit side by side.
        final String hex = tester.widget<Text>(_key('match-sampled-hex')).data!;
        expect(hex, matches(RegExp(r'^#[0-9A-F]{6}$')));
        _expectWhole(tester, _key('match-sampled-hex'), hex);
        final Rect hexRect = tester.getRect(_key('match-sampled-hex'));
        expect(hexRect.left, greaterThanOrEqualTo(0));
        expect(hexRect.right, lessThanOrEqualTo(size.width));
        final Finder label = find.text(AppTypography.caps(t.matchSampledLabel));
        expect(label, findsOneWidget);
        _expectWhole(tester, label, AppTypography.caps(t.matchSampledLabel));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'at 1.0x the photo actions stay side by side with white balance',
    (WidgetTester tester) async {
      await pumpMatch(
        tester,
        picker: FakeImagePickerService(const PhotoPickCancelled()),
        image: widePaperAndInk(),
        size: const Size(390, 1800),
      );
      await tester.tap(_key('match-example'));
      await tester.pumpAndSettle();
      final Rect camera = tester.getRect(_key('match-camera'));
      final Rect gallery = tester.getRect(_key('match-gallery'));
      expect(camera.center.dy, gallery.center.dy);
      expect(gallery.left - camera.right, InkSpacing.buttonGap);
      expect(tester.takeException(), isNull);
    },
  );
}
