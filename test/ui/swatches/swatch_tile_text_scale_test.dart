import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/theme/app_typography.dart';
import 'package:ink_lab/ui/widgets/color_swatch_tile.dart';

import '../../support/l10n.dart';

/// A scaler like Android's non-linear font scaling: small text grows by more
/// than large text, so the scaled 14 sp name is taller than 14/20 of a scaled
/// 20 would say.
class _NonlinearScaler extends TextScaler {
  const _NonlinearScaler();

  @override
  double scale(double fontSize) =>
      fontSize * (1 + 0.5 * 28 / (fontSize + 28)) * 1.1;

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => scale(14) / 14;
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('a grid name ellipsizes on the last full line at 300%', (
    WidgetTester tester,
  ) async {
    const String name = 'Colorless Blender';
    const double lineHeight = 1.55;
    const TextScaler scaler = TextScaler.linear(3);
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.lineHeightScaleFactorOverrideTestValue =
        lineHeight;
    addTearDown(
      tester.platformDispatcher.clearLineHeightScaleFactorOverrideTestValue,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: scaler),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => GridView.builder(
              gridDelegate: ColorSwatchTile.gridDelegate(
                context,
                showHex: false,
              ),
              itemCount: 1,
              itemBuilder: (context, index) => const ColorSwatchTile(
                hex: 'ffffff',
                code: '0',
                name: name,
                showHex: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Finder label = find.text(name);
    final RenderParagraph paragraph = tester.renderObject<RenderParagraph>(
      label,
    );
    final TextPainter painter = TextPainter(
      text: paragraph.text,
      textDirection: paragraph.textDirection,
      textScaler: paragraph.textScaler,
      ellipsis: '…',
      maxLines: 2,
    )..layout(maxWidth: paragraph.constraints.maxWidth);
    addTearDown(painter.dispose);
    expect(painter.height, greaterThan(paragraph.size.height));
    expect(paragraph.maxLines, 1);
    expect(paragraph.overflow, TextOverflow.ellipsis);
    expect(paragraph.didExceedMaxLines, isTrue);
    painter.maxLines = paragraph.maxLines;
    painter.layout(maxWidth: paragraph.constraints.maxWidth);
    expect(painter.height, lessThanOrEqualTo(paragraph.size.height));
    // 72 dp swatch, 24 dp body padding, 66 dp code and 120 dp name slot.
    expect(tester.getSize(find.byType(ColorSwatchTile)).height, 282);

    tester.platformDispatcher.clearLineHeightScaleFactorOverrideTestValue();
    await tester.pumpAndSettle();
    expect(tester.renderObject<RenderParagraph>(label).maxLines, 2);
    expect(tester.takeException(), isNull);
  });

  const String name = 'Dark Warm Greyish Brown Mix';

  for (final TextScaler scaler in <TextScaler>[
    const TextScaler.linear(1.5),
    const _NonlinearScaler(),
  ]) {
    testWidgets('a two-line name fits its grid cell on a tablet at $scaler', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: testLocalizationsDelegates,
          supportedLocales: testSupportedLocales,
          theme: AppTheme.light(),
          builder: (BuildContext context, Widget? child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: scaler),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => GridView.builder(
                gridDelegate: ColorSwatchTile.gridDelegate(
                  context,
                  showHex: false,
                ),
                itemCount: 6,
                itemBuilder: (BuildContext context, int i) => ColorSwatchTile(
                  hex: '#82DCFA',
                  code: 'B0$i',
                  name: name,
                  showHex: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final RenderParagraph paragraph = tester.renderObject<RenderParagraph>(
        find.text(name).first,
      );
      // The whole name, on two lines, is what the text needs ...
      final TextPainter painter = TextPainter(
        text: TextSpan(text: name, style: AppTypography.secondary),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 2,
      )..layout(maxWidth: paragraph.size.width);
      expect(painter.computeLineMetrics().length, 2);
      // ... and the cell gives that height (it used to be a few dp short).
      expect(
        paragraph.size.height,
        greaterThanOrEqualTo(painter.height - 0.01),
      );

      // The text ends inside the card.
      final Rect tile = tester.getRect(find.byType(ColorSwatchTile).first);
      final Rect text = tester.getRect(find.text(name).first);
      expect(text.bottom, lessThanOrEqualTo(tile.bottom));
    });
  }
}
