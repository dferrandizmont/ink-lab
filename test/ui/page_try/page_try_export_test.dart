import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:ink_lab/app.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/line_art/line_art_engine.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/main.dart' as app;
import 'package:ink_lab/ui/pages/page_try/page_try_export.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
import 'package:ink_lab/ui/widgets/ink_overflow_menu.dart';
// ignore: depend_on_referenced_packages
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
// The plugins expose their test interfaces through these packages.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

void main() {
  // SharePlus.instance retains the platform it captured on its first call.
  final share = _TestShare();
  late SharePlatform previousShare;
  setUpAll(() async {
    await loadAppFonts();
    previousShare = SharePlatform.instance;
    SharePlatform.instance = share;
  });
  tearDownAll(() => SharePlatform.instance = previousShare);
  setUp(() {
    share.calls = 0;
    share.name = null;
    share.mime = null;
    share.bytes = null;
  });

  testWidgets('a failed share can retry using the same engine', (tester) async {
    final root = Directory.systemTemp.createTempSync('share-png');
    final previousPaths = PathProviderPlatform.instance;
    final paths = _TestPaths(root);
    PathProviderPlatform.instance = paths;
    addTearDown(() {
      PathProviderPlatform.instance = previousPaths;
      root.deleteSync(recursive: true);
    });
    final engine = (await tester.runAsync(LineArtEngine.start))!;
    final session = PageTrySession(
      decoder: (_) async => syntheticPage(),
      startEngine: () async => engine,
      detectCorners: false,
    );
    addTearDown(session.dispose);
    await pumpPageTry(tester, session);
    await openPaintStage(tester, session);
    await settle(tester, () => session.collection != null);
    session.selectColor(
      MarkerColor(
        newCode: 'T2',
        newName: 'Orange',
        oldCode: 'T2',
        oldName: 'Orange',
        hex: 'f08a24',
        sets: [],
      ),
    );
    await tester.runAsync(() => session.tapAt(100, 240));

    Future<void> confirmShare() async {
      const shareKey = Key('page-try-share');
      final overflow = find.byKey(const Key('page-try-overflow'));
      await tester.pumpAndSettle();
      await settle(
        tester,
        () =>
            overflow.evaluate().isNotEmpty &&
            tester
                .widget<InkOverflowMenu>(overflow)
                .items
                .singleWhere((item) => item.key == shareKey)
                .enabled,
      );
      await tester.tap(overflow);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(shareKey));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, l10n.pageTryShare));
      await tester.pump();
    }

    await tester.runAsync(engine.debugFailNextExport);
    final starts = LineArtEngine.debugStartCount;
    await confirmShare();
    await settle(
      tester,
      () => find.text(l10n.shareFailed).evaluate().isNotEmpty,
    );
    expect(share.bytes, isNull);
    await confirmShare();
    await settle(tester, () => share.bytes != null);
    expect(LineArtEngine.debugStartCount, starts);
    expect(image.decodePng(share.bytes!), isNotNull);

    final cacheRequested = Completer<void>();
    final releaseCache = Completer<void>();
    paths.beforeCache = () {
      cacheRequested.complete();
      return releaseCache.future;
    };
    await confirmShare();
    await settle(tester, () => cacheRequested.isCompleted);
    await tester.pumpWidget(const SizedBox());
    releaseCache.complete();
    await settle(tester, () => session.suspended);
    expect(share.calls, 1);
  });

  testWidgets('share writes a PNG with the image/png MIME type', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('share-png');
    final previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPaths(root);
    addTearDown(() {
      PathProviderPlatform.instance = previousPaths;
      root.deleteSync(recursive: true);
    });
    final bytes = Uint8List.fromList([1, 2, 3]);
    await tester.runAsync(() => sharePageTryPng(bytes));
    expect(share.name, matches(RegExp(r'^ink-lab-page-\d+-[a-z0-9]+\.png$')));
    expect(share.mime, 'image/png');
    expect(share.bytes, bytes);
  });

  test(
    'a cancelled share cleans up the PNG before launching the sheet',
    () async {
      final root = Directory.systemTemp.createTempSync('share-png');
      final previousPaths = PathProviderPlatform.instance;
      final paths = _TestPaths(root);
      PathProviderPlatform.instance = paths;
      addTearDown(() {
        PathProviderPlatform.instance = previousPaths;
        root.deleteSync(recursive: true);
      });
      await sharePageTryPng(
        Uint8List.fromList([1, 2, 3]),
        wanted: () => paths.cache.listSync().isEmpty,
      );
      expect(share.bytes, isNull);
      expect(share.calls, 0);
      expect(paths.cache.listSync(), isEmpty);
    },
  );

  testWidgets(
    'the share sweep deletes expired shares and schedules recent ones',
    (WidgetTester tester) async {
      final Directory cache = Directory.systemTemp.createTempSync('share-test');
      addTearDown(() => cache.deleteSync(recursive: true));
      final Directory copies = Directory('${cache.path}/share_plus')
        ..createSync();
      final DateTime now = tester.binding.clock.now();
      File share(Directory folder, String name, Duration age) =>
          File('${folder.path}/$name')
            ..writeAsBytesSync([1])
            ..setLastModifiedSync(now.subtract(age));

      final File expired = share(
        cache,
        'ink-lab-page-1-a.jpg',
        const Duration(minutes: 5),
      );
      final File recent = share(
        copies,
        'ink-lab-page-2-b.png',
        const Duration(minutes: 4),
      );
      final File other = share(
        copies,
        'another-share.jpg',
        const Duration(minutes: 6),
      );
      bool swept = false;
      unawaited(
        removeExpiredPageTryShares(
          cacheDirectory: () async => cache,
          android: true,
          now: tester.binding.clock.now,
        ).then((_) => swept = true),
      );
      await settle(tester, () => swept);
      expect(expired.existsSync(), isFalse);
      expect(recent.existsSync(), isTrue);
      await tester.pump(const Duration(seconds: 59));
      expect(recent.existsSync(), isTrue);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester, () => !recent.existsSync());
      expect(other.existsSync(), isTrue);
    },
  );

  testWidgets('app startup and opening the page each sweep expired shares', (
    WidgetTester tester,
  ) async {
    final Directory root = Directory.systemTemp.createTempSync(
      'share-entrypoints',
    );
    addTearDown(() => root.deleteSync(recursive: true));
    final paths = _TestPaths(root);
    final PathProviderPlatform originalPaths = PathProviderPlatform.instance;
    final SharedPreferencesAsyncPlatform? originalPrefs =
        SharedPreferencesAsyncPlatform.instance;
    PathProviderPlatform.instance = paths;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() {
      PathProviderPlatform.instance = originalPaths;
      SharedPreferencesAsyncPlatform.instance = originalPrefs;
    });
    File expired(String name) => File('${paths.cache.path}/$name')
      ..writeAsBytesSync([1])
      ..setLastModifiedSync(
        DateTime.now().subtract(const Duration(minutes: 6)),
      );

    final File startupCopy = expired('ink-lab-page-1-startup.jpg');
    final onFlutterError = FlutterError.onError;
    final onPlatformError = PlatformDispatcher.instance.onError;
    try {
      app.main();
      await settle(tester, () => find.byType(InkLabApp).evaluate().isNotEmpty);
      await settle(tester, () => !startupCopy.existsSync());
    } finally {
      FlutterError.onError = onFlutterError;
      PlatformDispatcher.instance.onError = onPlatformError;
    }
    paths.cache = Directory('${root.path}/page-cache')..createSync();
    final File pageCopy = expired('ink-lab-page-2-open.jpg');
    final session = fakeSession();
    addTearDown(session.dispose);
    expect(session.canOfferDraft, isFalse);
    await pumpPageTry(tester, session);
    await settle(
      tester,
      () => !pageCopy.existsSync() && session.collection != null,
    );
    await tester.pumpWidget(const SizedBox());
  });

  test('PNG preserves the rendered paint and paper colors exactly', () async {
    final page = syntheticPage(width: 1200, height: 1600);
    final LineArtEngine engine = await LineArtEngine.start();
    addTearDown(engine.dispose);
    await engine.preview(page.rgba, page.width, page.height);
    await engine.commit();
    const String marker = 'fff772';
    await engine.tap(200, 600, hexToRgb(marker).colorInt);

    final Uint8List png = await encodePageTryPng(await engine.snapshot());
    expect(png.length, lessThanOrEqualTo(pageTryMaxPngBytes));
    final image.Image output = image.decodePng(png)!;
    expect((output.width, output.height), (1200, 1600));
    expect(_pixelHex(output.getPixel(900, 600)), 'ffffff');
    expect(output.getPixel(23, 600).r, lessThan(40));
    expect(_pixelHex(output.getPixel(200, 600)), marker);
  });

  test('large PNG is reduced to the cap without changing sampled colors', () {
    final random = math.Random(42);
    final original = image.Image(width: 1201, height: 1601, numChannels: 3);
    for (final pixel in original) {
      pixel.setRgb(
        random.nextInt(256),
        random.nextInt(256),
        random.nextInt(256),
      );
    }
    for (var y = 400; y < 800; y++) {
      for (var x = 400; x < 800; x++) {
        original.setPixelRgb(x, y, 23, 145, 207);
      }
    }
    expect(image.encodePng(original).length, greaterThan(pageTryMaxPngBytes));
    final bytes = encodePageTryPngImage(original);
    expect(bytes.length, lessThanOrEqualTo(pageTryMaxPngBytes));
    final output = image.decodePng(bytes)!;
    expect(output.width, lessThan(original.width));
    expect(
      _pixelHex(output.getPixel(output.width ~/ 2, output.height * 3 ~/ 8)),
      '1791cf',
    );
    var iteration = 1;
    while ((original.width * math.pow(0.8, iteration)).floor() > output.width) {
      iteration++;
    }
    expect(output.width, (original.width * math.pow(0.8, iteration)).floor());
    expect(output.height, (original.height * math.pow(0.8, iteration)).floor());
    expect(
      bytes,
      image.encodePng(
        image.copyResize(
          original,
          width: output.width,
          height: output.height,
          interpolation: image.Interpolation.average,
        ),
      ),
    );
  });
}

class _TestPaths extends PathProviderPlatform {
  _TestPaths(Directory root)
    : cache = Directory('${root.path}/cache')..createSync(),
      support = Directory('${root.path}/support')..createSync(),
      documents = Directory('${root.path}/documents')..createSync();

  Directory cache;
  Future<void> Function()? beforeCache;
  final Directory support;
  final Directory documents;

  @override
  Future<String?> getTemporaryPath() async {
    await beforeCache?.call();
    return cache.path;
  }

  @override
  Future<String?> getApplicationSupportPath() async => support.path;

  @override
  Future<String?> getApplicationDocumentsPath() async => documents.path;
}

String _pixelHex(image.Pixel pixel) =>
    ((pixel.r.toInt() << 16) | (pixel.g.toInt() << 8) | pixel.b.toInt())
        .toRadixString(16)
        .padLeft(6, '0');

class _TestShare extends SharePlatform {
  int calls = 0;
  String? name;
  String? mime;
  Uint8List? bytes;

  @override
  Future<ShareResult> share(ShareParams params) async {
    calls++;
    final file = params.files!.single;
    name = File(file.path).uri.pathSegments.last;
    mime = file.mimeType;
    bytes = await File(file.path).readAsBytes();
    return ShareResult.unavailable;
  }
}
