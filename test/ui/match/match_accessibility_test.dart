import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/pages/match/match_page.dart';
import 'package:ink_lab/ui/pages/match/match_result_tile.dart';
import 'package:ink_lab/ui/theme/tokens.dart';

import '../../support/l10n.dart';
import 'match_page_test.dart' show widePaperAndInk;
import 'match_test_support.dart';

// What a screen reader gets from Match: the photo says what was sampled and
// the best match, it can be moved without dragging, the live region speaks
// every new sample, and every button has a label and a 48 dp target.

Finder _key(String key) => find.byKey(ValueKey<String>(key));

/// The semantics node of the photo.
SemanticsFinder _photo() => find.semantics.byLabel(l10n.matchPhotoSemantics);

SemanticsNode _photoNode(WidgetTester tester) => _photo().evaluate().single;

/// The labels of the custom actions of [node].
List<String> _customLabels(SemanticsNode node) => <String>[
  for (final int id
      in node.getSemanticsData().customSemanticsActionIds ?? const <int>[])
    CustomSemanticsAction.getAction(id)!.label!,
];

/// Performs the custom action called [label] on the photo.
void _perform(WidgetTester tester, String label) {
  final int id =
      (_photoNode(tester).getSemanticsData().customSemanticsActionIds ??
              <int>[])
          .firstWhere(
            (int id) => CustomSemanticsAction.getAction(id)!.label == label,
          );
  tester.semantics.performAction(
    _photo(),
    SemanticsAction.customAction,
    args: id,
  );
}

String _sampledHex(WidgetTester tester) =>
    tester.widget<Text>(_key('match-sampled-hex')).data!;

Future<void> _pumpWithPhoto(
  WidgetTester tester, {
  Size size = const Size(360, 740),
  TextDirection textDirection = TextDirection.ltr,
}) async {
  await pumpMatch(
    tester,
    picker: FakeImagePickerService(PhotoPicked(tinyPng)),
    image: widePaperAndInk(),
    size: size,
    textDirection: textDirection,
  );
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('the empty state: every button has a label and 48 dp', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await _pumpWithPhoto(tester);

    expect(find.bySemanticsLabel(l10n.matchTakePhotoButton), findsOneWidget);
    expect(
      find.bySemanticsLabel(l10n.matchChooseGalleryButton),
      findsOneWidget,
    );
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    handle.dispose();
  });

  testWidgets('the photo says what it is and how to move the sample point', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await _pumpWithPhoto(tester);
    await tester.tap(_key('match-camera'));
    await tester.pumpAndSettle();

    final SemanticsNode photo = _photoNode(tester);
    // Before a sample: the label, how to use it and no value.
    expect(photo.label, contains(l10n.matchPhotoSemantics));
    expect(photo.hint, l10n.matchPhotoSampleHint);
    expect(photo.value, isEmpty);
    // Tappable (double-tap samples the middle) and with the actions of the
    // menu.
    final SemanticsData data = photo.getSemanticsData();
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    expect(
      _customLabels(photo),
      containsAll(<String>[
        l10n.matchSampleMiddle,
        l10n.matchMoveLeft,
        l10n.matchMoveRight,
        l10n.matchMoveUp,
        l10n.matchMoveDown,
      ]),
    );
    handle.dispose();
  });

  testWidgets('a sample is spoken: colour, code, name and closeness', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await _pumpWithPhoto(tester);
    await tester.tap(_key('match-camera'));
    await tester.pumpAndSettle();
    final Rect canvas = tester.getRect(_key('match-canvas'));
    await tester.tapAt(
      Offset(canvas.left + canvas.width / 4, canvas.center.dy),
    );
    await tester.pumpAndSettle();

    final String hex = _sampledHex(tester);
    final MatchPageBest best = MatchPageBest.of(tester);
    final String spoken = l10n.matchSampleSpoken(
      hex,
      '${MarkerBrand.ohuhuOahu.label} ${best.code}',
      best.name,
      l10n.matchQualityLabel(best.deltaE),
    );
    // The live region carries the whole sentence...
    final SemanticsNode live = find.semantics.byLabel(spoken).evaluate().single;
    expect(live.getSemanticsData().flagsCollection.isLiveRegion, isTrue);
    // ...and so does the photo, as its value.
    expect(_photoNode(tester).value, spoken);
    expect(spoken, contains(hex));
    expect(spoken, contains(best.code));
    expect(spoken, contains(best.name));
    handle.dispose();
  });

  testWidgets('the custom actions move the point', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await _pumpWithPhoto(tester);
    await tester.tap(_key('match-camera'));
    await tester.pumpAndSettle();
    // The left half of the photo is paper, the right half ink.
    final Rect canvas = tester.getRect(_key('match-canvas'));
    await tester.tapAt(
      Offset(canvas.left + canvas.width * 0.30, canvas.center.dy),
    );
    await tester.pumpAndSettle();
    final String paper = _sampledHex(tester);
    expect(paper, '#E6D2B4'); // 230, 210, 180

    // Two steps right (0.30 + 0.10) are still paper...
    _perform(tester, l10n.matchMoveRight);
    _perform(tester, l10n.matchMoveRight);
    await tester.pumpAndSettle();
    expect(_sampledHex(tester), paper);
    // ...three more (0.55) are ink: the sample moved to the right.
    for (int i = 0; i < 3; i++) {
      _perform(tester, l10n.matchMoveRight);
    }
    await tester.pumpAndSettle();
    final String ink = _sampledHex(tester);
    expect(ink, isNot(paper));
    expect(ink, '#1E2878'); // 30, 40, 120
    // Left brings it back.
    for (int i = 0; i < 3; i++) {
      _perform(tester, l10n.matchMoveLeft);
    }
    await tester.pumpAndSettle();
    expect(_sampledHex(tester), paper);
    // Up and down move it on the other axis without leaving the photo.
    _perform(tester, l10n.matchMoveUp);
    _perform(tester, l10n.matchMoveDown);
    await tester.pumpAndSettle();
    expect(_sampledHex(tester), paper);
    handle.dispose();
  });

  testWidgets('the point never leaves the photo and the middle is a start', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await _pumpWithPhoto(tester);
    await tester.tap(_key('match-camera'));
    await tester.pumpAndSettle();
    // Nothing sampled yet: "sample the middle" starts it (the middle of the
    // photo is the edge between the paper and the ink).
    expect(_key('match-sampled-hex'), findsNothing);
    _perform(tester, l10n.matchSampleMiddle);
    await tester.pumpAndSettle();
    expect(_key('match-sampled-hex'), findsOneWidget);
    // Many steps to the left stop at the edge, on paper.
    for (int i = 0; i < 40; i++) {
      _perform(tester, l10n.matchMoveLeft);
    }
    await tester.pumpAndSettle();
    expect(_sampledHex(tester), '#E6D2B4');
    for (int i = 0; i < 60; i++) {
      _perform(tester, l10n.matchMoveRight);
    }
    await tester.pumpAndSettle();
    expect(_sampledHex(tester), '#1E2878');
    expect(tester.takeException(), isNull);
    handle.dispose();
  });

  for (final (scale, direction) in const <(double, TextDirection)>[
    (1, TextDirection.ltr),
    (3, TextDirection.ltr),
    (1, TextDirection.rtl),
    (3, TextDirection.rtl),
  ]) {
    testWidgets(
      'white balance stays at the end of the actions at ${scale}x (${direction.name})',
      (WidgetTester tester) async {
        final SemanticsHandle handle = tester.ensureSemantics();
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pumpWithPhoto(
          tester,
          size: Size(scale == 1 ? 412 : 300, 1800),
          textDirection: direction,
        );
        await tester.tap(_key('match-camera'));
        await tester.pumpAndSettle();

        final Rect gallery = tester.getRect(_key('match-gallery'));
        final Rect balance = tester.getRect(_key('white-balance-start'));
        final Rect canvas = tester.getRect(_key('match-canvas'));
        final bool rtl = direction == TextDirection.rtl;
        expect(
          rtl ? balance.left : balance.right,
          closeTo(rtl ? canvas.left - 1 : canvas.right + 1, 0.01),
        );
        if (scale == 1) {
          expect(balance.center.dy, gallery.center.dy);
          expect(
            rtl ? gallery.left - balance.right : balance.left - gallery.right,
            InkSpacing.buttonGap,
          );
        } else {
          expect(balance.top, greaterThan(gallery.bottom));
        }
        final name = tester.renderObject<RenderParagraph>(
          find.text(l10n.matchWhiteBalanceButton),
        );
        expect(name.didExceedMaxLines, isFalse);
        if (scale > 1) {
          final List<TextBox> boxes = name.getBoxesForSelection(
            TextSelection(
              baseOffset: 0,
              extentOffset: l10n.matchWhiteBalanceButton.length,
            ),
          );
          expect(
            boxes.map((box) => box.top).toSet(),
            hasLength(greaterThan(1)),
          );
        }
        expect(
          find.bySemanticsLabel(l10n.matchWhiteBalanceButton),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        handle.dispose();
      },
    );
  }

  for (final Size size in const <Size>[Size(360, 740), Size(412, 840)]) {
    for (final double scale in const <double>[1.0, 1.3]) {
      testWidgets('with a photo and a sample: labels and 48 dp targets '
          '(${size.width.toInt()} dp x$scale)', (WidgetTester tester) async {
        final SemanticsHandle handle = tester.ensureSemantics();
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pumpWithPhoto(tester, size: size);
        await tester.tap(_key('match-camera').hitTestable());
        await tester.pumpAndSettle();
        await tester.tap(_key('match-canvas').hitTestable());
        await tester.pumpAndSettle();

        expect(find.byType(BestMatchTile), findsOneWidget);
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });
    }
  }

  for (final Brightness brightness in Brightness.values) {
    testWidgets('empty state and photo in the ${brightness.name} '
        'theme: contrast, labels and targets', (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await _pumpWithPhoto(tester);
      Future<void> guidelines() async {
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      }

      await guidelines();
      await tester.tap(_key('match-camera'));
      await tester.pumpAndSettle();
      await tester.tap(_key('match-canvas'));
      await tester.pumpAndSettle();
      await guidelines();
      handle.dispose();
    });
  }

  test('the loupe step is a fraction that crosses the photo in 20 moves', () {
    expect(MatchPage.sampleStep, 0.05);
    expect(1 / MatchPage.sampleStep, closeTo(20, 1e-9));
    expect(InkGeometry.androidTarget, 48);
  });
}

/// The code, name and distance of the best match shown on the page.
class MatchPageBest {
  MatchPageBest(this.code, this.name, this.deltaE);

  final String code;
  final String name;
  final double deltaE;

  /// Reads them from the page: the best tile and its ΔE text.
  static MatchPageBest of(WidgetTester tester) {
    final BestMatchTile tile = tester.widget<BestMatchTile>(
      find.byType(BestMatchTile).first,
    );
    return MatchPageBest(
      tile.match.color.newCode,
      tile.match.color.newName,
      tile.match.deltaE,
    );
  }
}
