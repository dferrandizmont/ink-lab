import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/pages/match/match_empty_state.dart';
import 'package:ink_lab/ui/pages/match/match_example.dart';
import 'package:ink_lab/ui/pages/match/match_result_tile.dart';
import 'package:ink_lab/ui/pages/match/photo_box.dart';
import 'package:ink_lab/ui/pages/match/photo_sample_loupe.dart';
import 'package:ink_lab/ui/pages/match/photo_sampling.dart';
import 'package:ink_lab/ui/theme/tokens.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/l10n.dart';
import 'match_test_support.dart';

Finder _key(String key) => find.byKey(ValueKey<String>(key));

final Finder _remove = _key('match-remove-photo');
final Finder _canvas = _key('match-canvas');
final Finder _empty = find.byType(MatchEmptyState);
final Finder _preview = find.byType(MatchExamplePreview);
final Finder _sample = _key('match-sampled-hex');
final Finder _best = find.byType(BestMatchTile);

SampledImage _photo() => sampledImage(64, 64, <int>[255, 0, 0]);

Iterable<SemanticsNode> _readingOrder(SemanticsNode node) sync* {
  for (final child in node.debugListChildrenInOrder(
    DebugSemanticsDumpOrder.traversalOrder,
  )) {
    yield child;
    yield* _readingOrder(child);
  }
}

Future<void> _press(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('removing a photo restores the example and keeps recent picks', (
    WidgetTester tester,
  ) async {
    final AppScope scope = await pumpMatch(
      tester,
      picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      image: _photo(),
    );
    final MatchExample example = tester
        .widget<MatchEmptyState>(_empty)
        .example!;
    expect(_remove, findsNothing);

    await _press(tester, _key('match-camera'));
    await _press(tester, _canvas);
    await _press(tester, _best);
    final history = scope.matchHistory.entries;
    final pick = history.single;
    expect(_sample, findsOneWidget);
    final String notice = l10n.matchRecorded(
      '${MarkerBrand.fromId(pick.brandId).label} ${pick.matchedCode}',
    );
    expect(find.text(notice), findsOneWidget);

    await _press(tester, _remove);

    expect(_canvas, findsNothing);
    expect(_remove, findsNothing);
    expect(tester.widget<MatchExamplePreview>(_preview).example, same(example));
    expect(_sample, findsNothing);
    expect(_best, findsNothing);
    expect(find.byType(MatchResultTile), findsNothing);
    expect(find.text(notice), findsNothing);
    expect(scope.matchHistory.entries, history);
    expect(_key('match-pick-${pick.id}'), findsOneWidget);
  });

  testWidgets('the corner tap reaches the button; a drag across it samples', (
    WidgetTester tester,
  ) async {
    await pumpMatch(
      tester,
      picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      image: _photo(),
    );
    await _press(tester, _key('match-camera'));
    final Rect canvas = tester.getRect(_canvas);
    final Rect photoRect = containRect(canvas.size, 1).shift(canvas.topLeft);
    final Offset corner = tester.getCenter(_remove);
    final canvasRender = tester.renderObject(_canvas);
    expect(photoRect.contains(corner), isTrue);
    final gesture = await tester.startGesture(canvas.center);
    await gesture.moveTo(corner);
    await tester.pump();
    final PhotoSampleCanvas photo = tester.widget(
      find.byType(PhotoSampleCanvas),
    );
    expect(
      photo.pick!.dx,
      closeTo((corner.dx - photoRect.left) / photoRect.width, 0.01),
    );
    expect(
      photo.pick!.dy,
      closeTo((corner.dy - photoRect.top) / photoRect.height, 0.01),
    );
    expect(find.byType(PhotoSampleLoupe), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();

    // Inspect the new tap's path before removal can hide a spurious sample.
    final targets = tester
        .hitTestOnBinding(corner)
        .path
        .map((entry) => entry.target);
    expect(targets, isNot(contains(canvasRender)));
    await tester.tapAt(corner);
    await tester.pumpAndSettle();
    expect(_empty, findsOneWidget);
    expect(_sample, findsNothing);
  });

  testWidgets('the example can be removed and loaded again', (tester) async {
    await pumpMatch(
      tester,
      picker: FakeImagePickerService(const PhotoPickCancelled()),
      image: _photo(),
    );
    final Finder example = _key('match-example');
    await _press(tester, example);
    expect(_best, findsOneWidget);

    await _press(tester, _remove);
    expect(_empty, findsOneWidget);
    expect(_sample, findsNothing);
    expect(_best, findsNothing);

    await _press(tester, example);
    expect(_empty, findsNothing);
    expect(_remove, findsOneWidget);
    expect(_sample, findsOneWidget);
    expect(_best, findsOneWidget);
  });

  testWidgets('removing a photo cancels white balance selection', (
    tester,
  ) async {
    await pumpMatch(
      tester,
      picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      image: _photo(),
    );
    final Finder cancelWhite = _key('white-balance-cancel');
    await _press(tester, _key('match-camera'));
    await _press(tester, _key('white-balance-start'));
    expect(cancelWhite, findsOneWidget);
    await _press(tester, _canvas);
    expect(find.text(l10n.matchWhiteBalanceTooDark), findsOneWidget);

    await _press(tester, _remove);
    expect(_empty, findsOneWidget);
    expect(cancelWhite, findsNothing);

    await _press(tester, _key('match-camera'));
    expect(cancelWhite, findsNothing);
    expect(find.text(l10n.matchWhiteBalanceTooDark), findsNothing);
    await _press(tester, _canvas);
    expect(_sample, findsOneWidget);
  });

  testWidgets('removal is disabled while a new photo is being decoded', (
    WidgetTester tester,
  ) async {
    final SampledImage image = _photo();
    final Uint8List replacement = Uint8List.fromList(tinyPng);
    final Completer<SampledImage> decoding = Completer<SampledImage>();
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    await pumpMatch(
      tester,
      picker: picker,
      image: image,
      decoder: (bytes) async =>
          identical(bytes, replacement) ? decoding.future : image,
    );
    await _press(tester, _key('match-camera'));
    picker.result = PhotoPicked(replacement);
    await _press(tester, _key('match-gallery'));
    expect(tester.widget<InkIconButton>(_remove).onPressed, isNull);
    await tester.tap(_remove);
    await tester.pump();
    expect(_canvas, findsOneWidget);

    decoding.complete(image);
    await tester.pumpAndSettle();
    expect(tester.widget<InkIconButton>(_remove).onPressed, isNotNull);
  });

  for (final bool rtl in <bool>[false, true]) {
    testWidgets(
      'remove button stays in the photo and follows it in reading order '
      '(${rtl ? 'RTL tablet' : 'Spanish phone at 200%'})',
      (tester) async {
        if (!rtl) {
          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        }
        await pumpMatch(
          tester,
          picker: FakeImagePickerService(PhotoPicked(tinyPng)),
          image: sampledImage(32, 64, <int>[255, 0, 0]),
          size: rtl ? const Size(1280, 800) : const Size(390, 844),
          locale: rtl ? const Locale('en') : const Locale('es'),
          textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
        );
        await _press(tester, _key('match-camera'));
        final Finder box = find.byType(PhotoBox);
        await tester.ensureVisible(box);
        await tester.pumpAndSettle();

        if (rtl) expect(_key('match-photo-side'), findsOneWidget);
        final String tooltip = rtl ? 'Remove photo' : 'Quitar foto';
        expect(find.byTooltip(tooltip), findsOneWidget);
        final SemanticsNode button = find.semantics
            .byPredicate((node) => node.tooltip == tooltip)
            .evaluate()
            .single;
        expect(button.flagsCollection.isButton, isTrue);
        expect(
          button.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
        );
        final AppLocalizations strings = rtl ? l10n : l10nEs;
        final SemanticsNode photo = find.semantics
            .byLabel(strings.matchPhotoSemantics)
            .evaluate()
            .single;
        final order = _readingOrder(photo.parent!).toList();
        expect(order, contains(button));
        expect(order.indexOf(button), greaterThan(order.indexOf(photo)));

        final Rect photoRect = tester.getRect(box);
        final Rect buttonRect = tester.getRect(_remove);
        expect(buttonRect.width, greaterThanOrEqualTo(44));
        expect(buttonRect.height, greaterThanOrEqualTo(44));
        expect(buttonRect.top - photoRect.top, InkSpacing.s4);
        expect(
          rtl
              ? buttonRect.left - photoRect.left
              : photoRect.right - buttonRect.right,
          InkSpacing.s4,
        );
        final RRect roundedPhoto = InkRadii.cardRadius.toRRect(photoRect);
        expect(roundedPhoto.contains(buttonRect.topLeft), isTrue);
        expect(roundedPhoto.contains(buttonRect.bottomRight), isTrue);
        final Rect actions = tester.getRect(_key('match-actions'));
        expect(actions.top, photoRect.bottom);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a gallery pick in the same frame wins over the X', (
    WidgetTester tester,
  ) async {
    final SampledImage image = _photo();
    final Uint8List replacement = Uint8List.fromList(tinyPng);
    final Completer<SampledImage> decoding = Completer<SampledImage>();
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    await pumpMatch(
      tester,
      picker: picker,
      image: image,
      decoder: (bytes) async =>
          identical(bytes, replacement) ? decoding.future : image,
    );
    await _press(tester, _key('match-camera'));
    picker.result = PhotoPicked(replacement);
    await tester.ensureVisible(_key('match-gallery'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(_remove);
    await tester.pumpAndSettle();
    // Both before the next frame: the X still holds its old callback.
    await tester.tap(_key('match-gallery'), warnIfMissed: false);
    await tester.tap(_remove, warnIfMissed: false);
    await tester.pump();
    expect(_canvas, findsOneWidget);
    expect(_empty, findsNothing);

    decoding.complete(image);
    await tester.pumpAndSettle();
    expect(_canvas, findsOneWidget);
  });

  testWidgets('removing the photo takes the page back to its top', (
    WidgetTester tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpMatch(
      tester,
      picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      image: _photo(),
      size: const Size(390, 844),
    );
    await _press(tester, _key('match-camera'));
    final ScrollableState list = tester.state<ScrollableState>(
      find.ancestor(of: _remove, matching: find.byType(Scrollable)).first,
    );
    await tester.ensureVisible(_remove);
    await tester.pumpAndSettle();
    expect(list.position.maxScrollExtent, greaterThan(0));
    list.position.jumpTo(list.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(list.position.pixels, greaterThan(0));
    await tester.ensureVisible(_remove);
    await tester.pumpAndSettle();
    expect(list.position.pixels, greaterThan(0));
    await tester.tap(_remove);
    await tester.pumpAndSettle();
    expect(_empty, findsOneWidget);
    expect(list.position.pixels, 0);
  });
}
