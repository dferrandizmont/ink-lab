import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/white_balance.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/pages/match/photo_sample_loupe.dart';
import 'package:ink_lab/ui/pages/match/photo_sampling.dart';
import 'package:ink_lab/ui/pages/swatches/own_color_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/theme/tokens.dart';

import '../../support/l10n.dart';
import '../match/match_test_support.dart';

const List<int> _paper = <int>[230, 210, 180];
const List<int> _ink = <int>[40, 120, 200];

SampledImage _paperAndInk() => imageFromRgb(8, 8, <List<int>>[
  for (var y = 0; y < 8; y++)
    for (var x = 0; x < 8; x++) x < 4 ? _paper : _ink,
]);

int _int(List<int> rgb) => RgbColor(rgb[0], rgb[1], rgb[2]).colorInt;

MarkerColor _marker({String hex = 'aa1122', String? catalogHex}) => MarkerColor(
  newCode: 'R1',
  newName: 'Red one',
  oldCode: 'R1',
  oldName: 'Red one',
  hex: hex,
  catalogHex: catalogHex,
  sets: const <String>['classic_160'],
);

/// Opens the page from a button and records what it returns.
class _Host {
  String? result;
  bool returned = false;
}

Future<_Host> _open(
  WidgetTester tester, {
  MarkerColor? color,
  ImagePickerService? picker,
  PhotoDecoder? decoder,
  Size size = const Size(390, 1400),
  Locale locale = const Locale('en'),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final _Host host = _Host();
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      home: Builder(
        builder: (BuildContext context) => TextButton(
          onPressed: () async {
            host.result = await OwnColorPage.open(
              context,
              color ?? _marker(),
              picker: picker,
              decoder: decoder,
            );
            host.returned = true;
          },
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return host;
}

Finder get _hexField => find.byKey(const ValueKey<String>('own-color-hex'));
Finder get _save => find.byKey(const ValueKey<String>('own-color-save'));
Finder get _canvas => find.byKey(const ValueKey<String>('own-color-canvas'));

String _typed(WidgetTester tester) =>
    tester.widget<TextField>(_hexField).controller!.text;

bool _saveEnabled(WidgetTester tester) =>
    tester
        .widget<FilledButton>(
          find.descendant(of: _save, matching: find.byType(FilledButton)),
        )
        .onPressed !=
    null;

Future<void> _tapHalf(WidgetTester tester, {required bool paper}) async {
  final Rect rect = tester.getRect(_canvas);
  final double side = rect.height < rect.width ? rect.height : rect.width;
  await tester.tapAt(
    Offset(rect.center.dx + (paper ? -1 : 1) * side / 4, rect.center.dy),
  );
  await tester.pumpAndSettle();
}

Future<void> _pickPhoto(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('own-color-gallery')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'a photo opens with white balance fully visible on a wide tablet',
    (tester) async {
      await _open(
        tester,
        size: const Size(1180, 820),
        picker: FakeImagePickerService(PhotoPicked(tinyPng)),
        decoder: fixedDecoder(_paperAndInk()),
      );
      await _pickPhoto(tester);
      final Finder whiteBalance = find.byKey(
        const ValueKey<String>('white-balance-start'),
      );
      final Finder page = find.byKey(const ValueKey<String>('own-color-page'));
      expect(
        tester.getRect(page).contains(tester.getTopLeft(whiteBalance)),
        isTrue,
      );
      expect(
        tester.getBottomLeft(whiteBalance).dy,
        lessThanOrEqualTo(tester.getBottomLeft(page).dy),
      );
      await tester.tap(whiteBalance);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('white-balance-cancel')),
        findsOneWidget,
      );
    },
  );

  for (final locale in testSupportedLocales) {
    testWidgets('hint space follows sampling state (${locale.languageCode})', (
      tester,
    ) async {
      await _open(
        tester,
        picker: FakeImagePickerService(PhotoPicked(tinyPng)),
        decoder: fixedDecoder(_paperAndInk()),
        locale: locale,
      );
      await _pickPhoto(tester);
      final gallery = find.byKey(const ValueKey<String>('own-color-gallery'));
      final bar = find.byType(WhiteBalanceBar);
      final start = find.byKey(const ValueKey<String>('white-balance-start'));
      final cancel = find.byKey(const ValueKey<String>('white-balance-cancel'));
      final initialGap =
          tester.getTopLeft(gallery).dy - tester.getBottomLeft(bar).dy;
      expect(initialGap, greaterThan(InkSpacing.block));
      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(
        tester.widget<PhotoSampleCanvas>(find.byType(PhotoSampleCanvas)).pick,
        isNull,
      );
      expect(
        tester.getTopLeft(gallery).dy - tester.getBottomLeft(bar).dy,
        closeTo(InkSpacing.block, 0.01),
      );
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      final beforeSample = tester.getRect(gallery);
      await _tapHalf(tester, paper: false);
      expect(tester.getRect(gallery), beforeSample);
      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(gallery).dy - tester.getBottomLeft(bar).dy,
        closeTo(initialGap, 0.01),
      );
    });
  }

  testWidgets('navigating back during a drag removes the loupe safely', (
    tester,
  ) async {
    final host = await _open(
      tester,
      picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      decoder: fixedDecoder(_paperAndInk()),
    );
    await _pickPhoto(tester);
    final gesture = await tester.startGesture(tester.getCenter(_canvas));
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(find.byType(PhotoSampleLoupe), findsOneWidget);
    await gesture.moveBy(const Offset(20, 0));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(host.returned, isTrue);
    expect(host.result, isNull);
    expect(find.byType(PhotoSampleLoupe), findsNothing);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'photo dragging updates my colour without scrolling and shows a loupe',
    (tester) async {
      final image = imageFromRgb(100, 100, <List<int>>[
        for (var y = 0; y < 100; y++)
          for (var x = 0; x < 100; x++) y < 50 ? _paper : _ink,
      ]);
      await _open(
        tester,
        picker: FakeImagePickerService(PhotoPicked(tinyPng)),
        decoder: fixedDecoder(image),
        size: const Size(390, 844),
      );
      final gallery = find.byKey(const ValueKey<String>('own-color-gallery'));
      await tester.ensureVisible(gallery);
      await _pickPhoto(tester);
      await tester.ensureVisible(_canvas);
      await tester.pumpAndSettle();
      final rect = tester.getRect(_canvas);
      final scroll = tester
          .state<ScrollableState>(
            find.ancestor(of: _canvas, matching: find.byType(Scrollable)).first,
          )
          .position;
      final offset = scroll.pixels;
      final gesture = await tester.startGesture(
        rect.center + Offset(0, rect.height / 4),
      );
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(0, -rect.height / 20));
        await tester.pump();
      }
      expect(_typed(tester), colorIntToHex(_int(_paper)));
      expect(
        tester
            .widget<PhotoSampleCanvas>(find.byType(PhotoSampleCanvas))
            .pick!
            .dy,
        closeTo(0.25, 0.01),
      );
      expect(scroll.pixels, offset);
      expect(tester.getRect(_canvas), rect);
      expect(find.byType(PhotoSampleLoupe), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byType(PhotoSampleLoupe), findsNothing);
      // The page still scrolls when a gesture starts outside the photo.
      await tester.dragFrom(Offset(8, rect.center.dy), const Offset(0, 80));
      await tester.pumpAndSettle();
      expect(scroll.pixels, lessThan(offset));
    },
  );

  testWidgets('shows the catalogue colour and starts from the current one', (
    tester,
  ) async {
    await _open(
      tester,
      color: _marker(hex: '112233', catalogHex: 'aa1122'),
    );

    expect(find.text(l10n.ownColorTitle('R1')), findsOneWidget);
    expect(find.text('#AA1122'), findsOneWidget);
    expect(find.text('#112233'), findsOneWidget);
    expect(_typed(tester), '112233');
  });

  testWidgets('a typed colour is saved and returned', (tester) async {
    final _Host host = await _open(tester);

    await tester.enterText(_hexField, '#3a7f9c');
    await tester.pumpAndSettle();
    expect(_saveEnabled(tester), isTrue);
    expect(find.text('#3A7F9C'), findsOneWidget);
    await tester.ensureVisible(_save);
    await tester.tap(_save);
    await tester.pumpAndSettle();

    expect(host.returned, isTrue);
    expect(host.result, '3a7f9c');
  });

  testWidgets('three digits are accepted, anything else is refused', (
    tester,
  ) async {
    final _Host host = await _open(tester);

    await tester.enterText(_hexField, 'f0a');
    await tester.pumpAndSettle();
    expect(_saveEnabled(tester), isTrue);

    await tester.enterText(_hexField, '12345');
    await tester.pumpAndSettle();
    expect(find.text(l10n.ownColorHexInvalid), findsOneWidget);
    expect(_saveEnabled(tester), isFalse);

    await tester.enterText(_hexField, '');
    await tester.pumpAndSettle();
    expect(find.text(l10n.ownColorHexInvalid), findsNothing);
    expect(_saveEnabled(tester), isFalse);
    expect(host.returned, isFalse);
  });

  testWidgets('only hex digits can be typed', (tester) async {
    await _open(tester);
    await tester.enterText(_hexField, 'zz12xy#3456789');
    await tester.pumpAndSettle();
    expect(_typed(tester), '12#3456');
  });

  testWidgets('leaving without saving returns nothing', (tester) async {
    final _Host host = await _open(tester);
    await tester.enterText(_hexField, '3a7f9c');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(host.returned, isTrue);
    expect(host.result, isNull);
  });

  testWidgets('tapping the painted swatch of a photo sets the colour', (
    tester,
  ) async {
    final FakeImagePickerService picker = FakeImagePickerService(
      PhotoPicked(tinyPng),
    );
    final _Host host = await _open(
      tester,
      picker: picker,
      decoder: fixedDecoder(_paperAndInk()),
    );
    expect(_canvas, findsNothing);

    await _pickPhoto(tester);
    expect(picker.calls, <PhotoSource>[PhotoSource.gallery]);
    expect(find.text(l10n.ownColorPhotoTap), findsOneWidget);
    await _tapHalf(tester, paper: false);

    expect(_typed(tester), colorIntToHex(_int(_ink)));
    expect(find.text(l10n.ownColorPhotoTap).hitTestable(), findsNothing);
    await tester.ensureVisible(_save);
    await tester.tap(_save);
    await tester.pumpAndSettle();
    expect(host.result, colorIntToHex(_int(_ink)).toLowerCase());
  });

  testWidgets('the white balance corrects what is sampled', (tester) async {
    await _open(
      tester,
      picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      decoder: fixedDecoder(_paperAndInk()),
    );
    await _pickPhoto(tester);
    await _tapHalf(tester, paper: false);
    expect(_typed(tester), colorIntToHex(_int(_ink)));

    await tester.tap(find.byKey(const ValueKey<String>('white-balance-start')));
    await tester.pumpAndSettle();
    await _tapHalf(tester, paper: true);

    final WhiteBalance balance = (WhiteBalanceFit.fromReference(
      _int(_paper),
    ) as WhiteBalanceApplied).balance;
    expect(find.text(l10n.matchWhiteBalanceOn), findsOneWidget);
    expect(_typed(tester), colorIntToHex(balance.apply(_int(_ink))));
    expect(find.byType(ColorFiltered), findsNWidgets(3));

    await tester.tap(find.byKey(const ValueKey<String>('white-balance-reset')));
    await tester.pumpAndSettle();
    expect(_typed(tester), colorIntToHex(_int(_ink)));
    expect(find.byType(ColorFiltered), findsNothing);
  });

  testWidgets('a white that is not paper is refused', (tester) async {
    await _open(
      tester,
      picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      decoder: fixedDecoder(_paperAndInk()),
    );
    await _pickPhoto(tester);
    await tester.tap(find.byKey(const ValueKey<String>('white-balance-start')));
    await tester.pumpAndSettle();
    // The blue stroke is far too dark and coloured to be paper.
    await _tapHalf(tester, paper: false);

    expect(find.text(l10n.matchWhiteBalanceTooDark), findsOneWidget);
    expect(find.text(l10n.matchWhiteBalanceOn), findsNothing);
  });

  testWidgets('a denied camera says so', (tester) async {
    await _open(
      tester,
      picker: FakeImagePickerService(const PhotoPickDenied(PhotoSource.camera)),
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('own-color-camera')),
    );
    await tester.tap(find.byKey(const ValueKey<String>('own-color-camera')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.matchCameraDenied), findsOneWidget);
  });

  testWidgets('a photo that cannot be read says so', (tester) async {
    await _open(
      tester,
      picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      decoder: (_) async => throw const PhotoDecodeException('broken'),
    );
    await _pickPhoto(tester);
    expect(find.text(l10n.matchDecodeFailed), findsOneWidget);
    expect(_canvas, findsNothing);
  });

  testWidgets('the photos stay on the phone, and the page says so', (
    tester,
  ) async {
    await _open(tester);
    expect(find.text(l10n.matchPrivacyCaption), findsOneWidget);
  });

  testWidgets('a portrait photo fills the box and taps map to the photo', (
    tester,
  ) async {
    // 24x32 (3:4): paper on the left half, ink on the right half.
    final SampledImage portrait = imageFromRgb(24, 32, <List<int>>[
      for (var y = 0; y < 32; y++)
        for (var x = 0; x < 24; x++) x < 12 ? _paper : _ink,
    ]);
    await _open(
      tester,
      picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      decoder: fixedDecoder(portrait),
    );
    await _pickPhoto(tester);

    Rect rect = tester.getRect(_canvas);
    expect(rect.height, greaterThan(196));
    // Not capped here: the photo is as tall as its width asks for.
    expect(rect.height, closeTo(rect.width * 4 / 3, 1.5));

    await tester.tapAt(Offset(rect.center.dx + rect.width / 4, rect.center.dy));
    await tester.pumpAndSettle();
    expect(_typed(tester), colorIntToHex(_int(_ink)));
    // The hint above the photo is gone, so the photo may have moved.
    rect = tester.getRect(_canvas);
    await tester.tapAt(Offset(rect.center.dx - rect.width / 4, rect.center.dy));
    await tester.pumpAndSettle();
    expect(_typed(tester), colorIntToHex(_int(_paper)));
  });

  testWidgets('the save button stays in view and the privacy note scrolls', (
    tester,
  ) async {
    await _open(
      tester,
      picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      decoder: fixedDecoder(_paperAndInk()),
      size: const Size(390, 700),
    );
    await _pickPhoto(tester);
    final Rect save = tester.getRect(_save);
    expect(save.bottom, lessThanOrEqualTo(700));
    expect(save.height, greaterThan(0));
    // The page above the button still has room and scrolls to its end.
    final Rect body = tester.getRect(
      find.byKey(const ValueKey<String>('own-color-page')),
    );
    expect(body.height, greaterThan(200));
    expect(body.bottom, lessThanOrEqualTo(save.top));
    await tester.ensureVisible(find.text(l10n.matchPrivacyCaption));
    await tester.pumpAndSettle();
    expect(find.text(l10n.matchPrivacyCaption).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the save button stays above the keyboard and can be tapped', (
    tester,
  ) async {
    final _Host host = await _open(tester, size: const Size(390, 700));
    await tester.enterText(_hexField, 'aa3344');
    // The soft keyboard: it covers the lower 320 px of the screen.
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final Rect save = tester.getRect(_save);
    expect(save.bottom, lessThanOrEqualTo(700 - 320));
    expect(save.height, greaterThan(0));
    expect(_saveEnabled(tester), isTrue);
    await tester.tap(_save);
    await tester.pumpAndSettle();
    expect(host.returned, isTrue);
    expect(host.result, 'aa3344');
  });

  testWidgets('the save bar never covers the end of the page (tablet)', (
    tester,
  ) async {
    await _open(
      tester,
      picker: FakeImagePickerService(PhotoPicked(tinyPng)),
      decoder: fixedDecoder(_paperAndInk()),
      size: const Size(1024, 700),
    );
    await _pickPhoto(tester);
    final Finder start = find.byKey(
      const ValueKey<String>('white-balance-start'),
    );
    await tester.ensureVisible(start);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(start).bottom,
      lessThanOrEqualTo(tester.getRect(_save).top),
    );
  });
}
