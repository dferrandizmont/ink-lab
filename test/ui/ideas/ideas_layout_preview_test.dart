// Renders the sectioned Ideas tab to PNG for review on a phone. Off by
// default; run it with
//
//   flutter test test/ui/ideas/ideas_layout_preview_test.dart \
//     --dart-define=IDEA_LAYOUT_PREVIEWS=true
//
// The files land in build/ideas-layout/ (never committed).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/ui/pages/ideas/ideas_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/l10n.dart';
import 'ideas_test_support.dart';

const bool _enabled = bool.fromEnvironment('IDEA_LAYOUT_PREVIEWS');
final Directory _out = Directory('build/ideas-layout');

Future<void> _save(WidgetTester tester, GlobalKey key, String name) async {
  final RenderRepaintBoundary boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final ui.Image image = await boundary.toImage(
      pixelRatio: tester.view.devicePixelRatio,
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    _out.createSync(recursive: true);
    File('${_out.path}/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

Future<GlobalKey> _pump(
  WidgetTester tester, {
  required Size size,
  required double pixelRatio,
}) async {
  tester.view.physicalSize = size * pixelRatio;
  tester.view.devicePixelRatio = pixelRatio;
  addTearDown(tester.view.reset);
  final GlobalKey key = GlobalKey();
  final AppScope scope = AppScope.inMemory(
    markers: diskMarkerRepository(),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('es'),
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      home: Scaffold(body: IdeasPage(today: DateTime(2026, 11, 8))),
    ),
  );
  await tester.pumpWidget(RepaintBoundary(key: key, child: scope));
  await tester.pumpAndSettle();
  return key;
}

Future<void> _chip(WidgetTester tester, String name) async {
  final Finder chip = find.byKey(ValueKey<String>('ideas-category-$name'));
  await revealChip(tester, chip);
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

/// Scrolls so that [head] sits [alignment] of the way down the list.
Future<void> _bring(WidgetTester tester, String head, double alignment) async {
  final Finder finder = find.byKey(ValueKey<String>(head));
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find
        .byWidgetPredicate(
          (Widget w) =>
              w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .first,
  );
  await Scrollable.ensureVisible(tester.element(finder), alignment: alignment);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('phone, Spanish', (WidgetTester tester) async {
    final GlobalKey key = await _pump(
      tester,
      size: const Size(412, 892),
      pixelRatio: 2,
    );
    await _save(tester, key, 'phone-todas');

    // Two sections on view: the end of one and the start of the next.
    await _bring(tester, 'ideas-section-category-colorChallenge', 0.1);
    await _save(tester, key, 'phone-todas-scroll');

    await _chip(tester, 'technique');
    await _save(tester, key, 'phone-tecnicas');
    await _bring(tester, 'ideas-section-medium', 0.1);
    await _save(tester, key, 'phone-tecnicas-medio');

    await _chip(tester, 'season');
    await _save(tester, key, 'phone-temporadas');
    await _bring(tester, 'ideas-section-any-time', 0.3);
    await _save(tester, key, 'phone-temporadas-siempre');
  }, skip: !_enabled);

  testWidgets('tablet landscape, Spanish', (WidgetTester tester) async {
    final GlobalKey key = await _pump(
      tester,
      size: const Size(1280, 800),
      pixelRatio: 1.5,
    );
    await _save(tester, key, 'tablet-todas');
    await _bring(tester, 'ideas-section-category-mood', 0.1);
    await _save(tester, key, 'tablet-todas-scroll');
  }, skip: !_enabled);
}
