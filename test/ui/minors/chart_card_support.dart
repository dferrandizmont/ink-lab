import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/ui/pages/collection/collection_page.dart';
import 'package:ink_lab/ui/share/share_sink.dart';
import 'package:ink_lab/ui/share/swatch_chart_renderer.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/l10n.dart';

/// Pumps "My collection" with [sink] as the share sheet.
Future<AppScope> pumpCollection(
  WidgetTester tester,
  ShareSink sink, {
  Locale locale = const Locale('en'),
  double width = 412,
  double height = 2400,
  double scale = 1,
  bool dark = false,
}) async {
  // The background isolate never answers under the fake clock of a test.
  swatchChartEncoderForTesting = (ui.Image image) async {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  };
  addTearDown(() => swatchChartEncoderForTesting = null);
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    ),
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: dark ? AppTheme.dark() : AppTheme.light(),
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: CollectionPage(shareSink: sink),
    ),
  );
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

Finder byName(String key) => find.byKey(ValueKey<String>(key));

Future<void> tapOn(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

InkButton shareButton(WidgetTester tester) =>
    tester.widget<InkButton>(byName('collection-chart-share'));

/// Lets the real rendering finish (the image encoder runs off the test's fake
/// clock) until [done], then settles the widgets.
Future<void> until(WidgetTester tester, bool Function() done) async {
  await tester.runAsync(() async {
    for (int i = 0; i < 600 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await tester.pump();
  });
  await tester.pump(const Duration(milliseconds: 500));
}
