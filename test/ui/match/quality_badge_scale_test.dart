import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/theme/app_typography.dart';
import 'package:ink_lab/ui/theme/tokens.dart';
import 'package:ink_lab/ui/widgets/ink_chip.dart';

import '../../support/l10n.dart';

void main() {
  setUpAll(loadAppFonts);

  testWidgets('quality labels fit badges at large text scales in every locale', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    const List<Locale> locales = <Locale>[
      Locale('en'),
      Locale('es'),
      Locale('de'),
      Locale('fr'),
      Locale('it'),
      Locale('pt'),
    ];
    const List<double> qualityBands = <double>[0.5, 4, 9, 20, 20.1];
    final int longestLabelLength = locales
        .expand(
          (Locale locale) => qualityBands.map(
            lookupAppLocalizations(locale).matchQualityLabel,
          ),
        )
        .map((String label) => label.length)
        .reduce((int a, int b) => a > b ? a : b);
    bool sawLongLabelWrap = false;

    for (final Locale locale in locales) {
      for (final double scale in <double>[2, 3.1]) {
        final AppLocalizations messages = lookupAppLocalizations(locale);
        final List<String> labels = qualityBands
            .map(messages.matchQualityLabel)
            .toList();

        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            localizationsDelegates: testLocalizationsDelegates,
            supportedLocales: testSupportedLocales,
            theme: AppTheme.light(),
            builder: (BuildContext context, Widget? child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: SizedBox(
                // BestMatchTile has 224 dp after its page gutters, swatch,
                // and gap. Its ΔE text shares the Wrap with the badge.
                width: 224,
                child: Wrap(
                  spacing: InkSpacing.s8,
                  runSpacing: InkSpacing.s8,
                  children: <Widget>[
                    Text(
                      messages.commonDeltaE(0.5),
                      style: AppTypography.data,
                    ),
                    ...labels.map(QualityBadge.new),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.takeException(),
          isNull,
          reason: '${locale.languageCode} at text scale $scale',
        );
        final List<Finder> badges = <Finder>[
          for (int i = 0; i < labels.length; i++)
            find.byType(QualityBadge).at(i),
        ];
        for (int i = 0; i < badges.length; i++) {
          final Finder badge = badges[i];
          final Finder container = find.descendant(
            of: badge,
            matching: find.byType(Container),
          );
          final Finder text = find.descendant(
            of: badge,
            matching: find.byType(Text),
          );
          final Rect badgeRect = tester.getRect(container);
          final Rect textRect = tester.getRect(text);
          final Element textElement = tester.element(text);
          final TextScaler textScaler = MediaQuery.textScalerOf(textElement);
          final TextPainter fullLabel = TextPainter(
            text: TextSpan(
              text: AppTypography.caps(labels[i]),
              style: AppTypography.capsStyle,
            ),
            textDirection: Directionality.of(textElement),
            textScaler: textScaler,
          )..layout(maxWidth: textRect.width);
          final int lineCount = fullLabel.computeLineMetrics().length;
          expect(
            fullLabel.height,
            lessThanOrEqualTo(textRect.height),
            reason: '${locale.languageCode} $scale: ${labels[i]}',
          );
          expect(
            fullLabel.height + 2 * InkSpacing.s2,
            lessThanOrEqualTo(badgeRect.height),
            reason: '${locale.languageCode} $scale: ${labels[i]}',
          );
          expect(
            fullLabel.didExceedMaxLines,
            isFalse,
            reason: '${locale.languageCode} $scale: ${labels[i]}',
          );
          if (scale == 3.1 && labels[i].length == longestLabelLength) {
            expect(
              lineCount,
              greaterThanOrEqualTo(2),
              reason: 'long translation should wrap: ${locale.languageCode}: ${labels[i]}',
            );
            sawLongLabelWrap = true;
          }
          fullLabel.dispose();
        }
      }
    }

    expect(sawLongLabelWrap, isTrue, reason: 'a longest label must wrap');
  });

  testWidgets('quality badge remains 24 dp high at the default text scale', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: QualityBadge('Rough')),
      ),
    );

    expect(tester.getSize(find.byType(QualityBadge)).height, 24);
    expect(tester.takeException(), isNull);
  });
}
