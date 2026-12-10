import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/data/page_try_draft.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_page.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/l10n.dart';

/// Width and height of the synthetic page.
const int pagePixelsWide = 360;
const int pagePixelsHigh = 480;

/// A page of a coloring book as a photo would show it: white paper, a thick
/// frame and a thick line down the middle. It has a left zone, a right zone
/// and the background outside the frame.
SampledImage syntheticPage({
  int width = pagePixelsWide,
  int height = pagePixelsHigh,
  int tableBorder = 0,
}) {
  final Uint8List rgba = Uint8List(width * height * 4);
  bool ink(int x, int y) {
    final bool frame =
        (x >= 20 && x < 26 || x >= width - 26 && x < width - 20) &&
            y >= 20 &&
            y < height - 20 ||
        (y >= 20 && y < 26 || y >= height - 26 && y < height - 20) &&
            x >= 20 &&
            x < width - 20;
    final bool divider =
        x >= width ~/ 2 - 3 && x < width ~/ 2 + 3 && y >= 20 && y < height - 20;
    return frame || divider;
  }

  for (var y = 0, i = 0; y < height; y++) {
    for (var x = 0; x < width; x++, i += 4) {
      final table =
          x < tableBorder ||
          y < tableBorder ||
          x >= width - tableBorder ||
          y >= height - tableBorder;
      final int v = table ? 90 : (ink(x, y) ? 30 : 250);
      rgba[i] = v;
      rgba[i + 1] = v;
      rgba[i + 2] = v;
      rgba[i + 3] = 255;
    }
  }
  return SampledImage(width: width, height: height, rgba: rgba);
}

/// A pixel inside the left zone of [syntheticPage], far from any ink.
const ({int x, int y}) leftZonePixel = (x: 100, y: 240);

/// A picker that returns [result] at once and records what it was asked.
final class FakePicker implements ImagePickerService {
  FakePicker([PhotoPickResult? result])
    : result = result ?? PhotoPicked(Uint8List.fromList(<int>[1]));

  PhotoPickResult result;
  final List<PhotoSource> calls = <PhotoSource>[];

  @override
  Future<PhotoPickResult> pick(PhotoSource source) async {
    calls.add(source);
    return result;
  }
}

/// A session that reads the synthetic page as if it was the photo.
PageTrySession fakeSession({
  FakePicker? picker,
  SampledImage? page,
  PageTryDraftStore? draftStore,
  bool detectCorners = false,
}) => PageTrySession(
  picker: picker ?? FakePicker(),
  decoder: (Uint8List _) async => page ?? syntheticPage(),
  draftStore: draftStore,
  detectCorners: detectCorners,
);

MarkerRepository diskMarkers() =>
    MarkerRepository(loadAsset: (String path) => File(path).readAsStringSync());

/// Waits, in real time, until [done]: the engine lives in an isolate and the
/// textures are uploaded by the engine of Flutter, neither of which moves
/// under the fake clock of a widget test.
Future<void> settle(
  WidgetTester tester,
  bool Function() done, {
  int tries = 400,
}) async {
  for (var i = 0; i < tries && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'it did not settle in time');
}

/// The page of the session, ready to paint with, without any widget.
Future<void> openPaintStage(WidgetTester tester, PageTrySession session) async {
  await tester.runAsync(() => session.loadPhoto(Uint8List(4)));
  await settle(tester, () => session.stage == PageTryStage.crop);
  await tester.runAsync(session.processCrop);
  await settle(tester, () => session.stage == PageTryStage.preview);
  await tester.runAsync(session.startPainting);
  await settle(
    tester,
    () => session.stage == PageTryStage.paint && !session.loadingTiles,
  );
}

/// The RGB of a pixel of the tile images the session shows.
Future<List<int>> tilePixel(
  WidgetTester tester,
  PageTrySession session,
  int x,
  int y,
) async {
  final ui.Image image = session.tiles.entries
      .firstWhere(
        (MapEntry<({int x, int y}), ui.Image> e) =>
            e.key.x == x ~/ 256 && e.key.y == y ~/ 256,
      )
      .value;
  final ByteData data = (await tester.runAsync<ByteData?>(
    () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
  ))!;
  final int at = ((y % 256) * image.width + (x % 256)) * 4;
  return <int>[data.getUint8(at), data.getUint8(at + 1), data.getUint8(at + 2)];
}

/// An app with the page of [session] as its home.
Future<AppScope> pumpPageTry(
  WidgetTester tester,
  PageTrySession session, {
  Size size = const Size(412, 892),
  Locale locale = const Locale('en'),
  bool dark = false,
  double textScale = 1,
  TextScaler? textScaler,
  AppSettingsState? settingsState,
  ArtworkDiaryRepository? artworkDiary,
  MarkerRepository? markers,
  Widget? home,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: markers ?? diskMarkers(),
    settingsState: settingsState,
    artworkDiary: artworkDiary,
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: textScaler ?? TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home ?? PageTryPage(session: session),
    ),
  );
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

/// The screen point of the pixel ([x], [y]) of the page in the canvas.
Offset canvasPoint(WidgetTester tester, PageTrySession session, int x, int y) {
  final Rect box = tester.getRect(
    find.byKey(const ValueKey<String>('page-try-canvas')),
  );
  final double scale = <double>[
    box.width / session.pageWidth,
    box.height / session.pageHeight,
  ].reduce((double a, double b) => a < b ? a : b);
  final double left = box.left + (box.width - session.pageWidth * scale) / 2;
  final double top = box.top + (box.height - session.pageHeight * scale) / 2;
  return Offset(left + (x + 0.5) * scale, top + (y + 0.5) * scale);
}

Finder key(String value) => find.byKey(ValueKey<String>(value));

/// Reads the canvas as the screen draws it.
Future<ByteData> canvasPixels(
  WidgetTester tester, {
  required Finder boundary,
}) async {
  final RenderRepaintBoundary render = tester
      .renderObject<RenderRepaintBoundary>(boundary);
  return (await tester.runAsync(() async {
    final ui.Image image = await render.toImage();
    final ByteData? data = await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    image.dispose();
    return data;
  }))!;
}
