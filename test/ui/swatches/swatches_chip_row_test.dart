import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/ui/icons/ink_icons.dart';
import 'package:ink_lab/ui/pages/swatches/swatches_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_chip.dart';
import 'package:ink_lab/ui/widgets/ink_sheet.dart';

import '../../support/l10n.dart';
import '../../support/truncation.dart';

// The row of filters of the Swatches page: the three chips that narrow the
// list and the pinned chip that opens the filters sheet.
//
// The three chips are whole on screen at any text size, and so is the
// Filters chip, with its word: when the row would overflow, the chips wrap
// and Filters goes with them as the last one. No chip is ever cut by the edge
// of the screen, hidden behind the pinned one or reduced to an icon.

/// The screen of the Swatches page at [width] dp, [locale] and [scale].
Future<AppScope> pumpSwatchesRow(
  WidgetTester tester, {
  required Locale locale,
  required double width,
  required double scale,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    ),
    child: const SwatchesPage(),
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(body: scope),
    ),
  );
  await tester.pumpAndSettle();
  return scope;
}

/// The rect of the chip with [label].
Rect chipRect(WidgetTester tester, String label) =>
    tester.getRect(find.widgetWithText(InkChip, label));

void main() {
  setUpAll(loadAppFonts);

  for (final Locale locale in testSupportedLocales) {
    for (final double width in [360.0, 412.0]) {
      testWidgets(
        'empty favourites action wraps without clipping (${locale.languageCode}, $width dp, x2)',
        (tester) async {
          final t = lookupAppLocalizations(locale);
          await pumpSwatchesRow(tester, locale: locale, width: width, scale: 2);
          await tester.tap(
            find.widgetWithText(InkChip, t.swatchesFavoritesOnly),
          );
          await tester.pumpAndSettle();
          final Finder action = find.text(t.swatchesEmptyNoFavoritesAction);
          expect(action, findsOneWidget);
          await tester.ensureVisible(action);
          await tester.pumpAndSettle();
          expect(
            truncatedTexts(tester),
            isNot(contains(t.swatchesEmptyNoFavoritesAction)),
          );
          expect(tester.takeException(), isNull);
          await tester.tap(action);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey<String>('swatches-empty-no-favorites')),
            findsNothing,
          );
        },
      );
    }
  }

  for (final Locale locale in const <Locale>[
    Locale('en'),
    Locale('es'),
    Locale('de'),
    Locale('fr'),
    Locale('it'),
    Locale('pt'),
  ]) {
    for (final double width in <double>[360, 412]) {
      for (final double scale in <double>[1.0, 1.3, 1.5, 2.0]) {
        final String tag = '${locale.languageCode} ${width.toInt()} dp x$scale';
        testWidgets(
          'the three chips are whole and clear of the pinned one ($tag)',
          (WidgetTester tester) async {
            final AppLocalizations t = lookupAppLocalizations(locale);
            await pumpSwatchesRow(
              tester,
              locale: locale,
              width: width,
              scale: scale,
            );

            // The row of the three chips and the pinned one.
            final Rect row = tester.getRect(find.byType(InkChipRow));
            final Rect pinned = tester.getRect(
              find.byKey(const ValueKey<String>('swatches-filters')),
            );
            expect(pinned.right, lessThanOrEqualTo(width));
            expect(pinned.left, greaterThanOrEqualTo(0));

            for (final String label in <String>[
              t.swatchesAllFilter,
              t.swatchesOwnedOnly,
              t.swatchesFavoritesOnly,
            ]) {
              final Rect chip = chipRect(tester, label);
              expect(
                chip.left,
                greaterThanOrEqualTo(row.left - 0.5),
                reason: '$tag: "$label" starts outside the row',
              );
              expect(
                chip.right,
                lessThanOrEqualTo(row.right + 0.5),
                reason: '$tag: "$label" is cut by the edge of the row',
              );
              expect(
                chip.overlaps(pinned),
                isFalse,
                reason: '$tag: "$label" is under the pinned chip',
              );
            }
          },
        );
      }
    }
  }

  testWidgets('the pinned chip keeps its word when the row fits', (
    WidgetTester tester,
  ) async {
    final AppLocalizations t = lookupAppLocalizations(const Locale('en'));
    await pumpSwatchesRow(
      tester,
      locale: const Locale('en'),
      width: 412,
      scale: 1.0,
    );

    expect(find.text(t.swatchesFilters), findsOneWidget);
    final InkChip chip = tester.widget<InkChip>(
      find.byKey(const ValueKey<String>('swatches-filters')),
    );
    expect(chip.label, t.swatchesFilters);
  });

  for (final Locale locale in testSupportedLocales) {
    for (final double width in <double>[360, 390, 412]) {
      for (final double scale in <double>[1.0, 1.3, 1.5, 2.0]) {
        final String tag = '${locale.languageCode} ${width.toInt()} dp x$scale';
        testWidgets('the Filters chip keeps its word ($tag)', (
          WidgetTester tester,
        ) async {
          final AppLocalizations t = lookupAppLocalizations(locale);
          await pumpSwatchesRow(
            tester,
            locale: locale,
            width: width,
            scale: scale,
          );
          final Finder chip = find.byKey(
            const ValueKey<String>('swatches-filters'),
          );
          final InkChip widget = tester.widget<InkChip>(chip);
          expect(widget.label, t.swatchesFilters, reason: tag);
          expect(widget.icon, InkIcons.filterLines);
          expect(
            find.descendant(of: chip, matching: find.text(t.swatchesFilters)),
            findsOneWidget,
            reason: '$tag: the word is on screen',
          );
          final Rect rect = tester.getRect(chip);
          expect(rect.left, greaterThanOrEqualTo(0), reason: tag);
          expect(rect.right, lessThanOrEqualTo(width), reason: tag);
          // The word is not cut inside its chip.
          expect(
            truncatedTexts(tester),
            isNot(contains(t.swatchesFilters)),
            reason: tag,
          );
          expect(tester.takeException(), isNull, reason: tag);
        });
      }
    }
  }

  testWidgets('the Filters chip wraps under the chips at a large text size', (
    WidgetTester tester,
  ) async {
    final AppLocalizations t = lookupAppLocalizations(const Locale('es'));
    await pumpSwatchesRow(
      tester,
      locale: const Locale('es'),
      width: 360,
      scale: 1.5,
    );
    expect(find.text(t.swatchesFilters), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const ValueKey<String>('swatches-filters'))),
      isNot(
        predicate<Rect>(
          (Rect r) => r.overlaps(chipRect(tester, t.swatchesFavoritesOnly)),
        ),
      ),
    );
  });

  testWidgets('the count of the filters stays on the Filters chip', (
    WidgetTester tester,
  ) async {
    final AppLocalizations t = lookupAppLocalizations(const Locale('de'));
    final AppScope scope = await pumpSwatchesRow(
      tester,
      locale: const Locale('de'),
      width: 360,
      scale: 2.0,
    );

    // The Honolulu series filters the list: the chip says so.
    final Rect before = tester.getRect(
      find.byKey(const ValueKey<String>('swatches-filters')),
    );
    await tester.tap(find.byKey(const ValueKey<String>('swatches-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(InkChip, 'Honolulu').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(t.commonClose));
    await tester.pumpAndSettle();

    final Finder chip = find.byKey(const ValueKey<String>('swatches-filters'));
    expect(tester.widget<InkChip>(chip).label, t.swatchesFiltersCount(1));
    expect(find.text(t.swatchesFiltersCount(1)), findsOneWidget);
    // Turning a filter on moves nothing.
    final Rect after = tester.getRect(chip);
    expect(after.left, moreOrLessEquals(before.left, epsilon: 1));
    expect(after.top, moreOrLessEquals(before.top, epsilon: 1));
    expect(scope.settings.settings.ownedSeries, isNotEmpty);
  });

  testWidgets('the measured width of a chip is the width it takes', (
    WidgetTester tester,
  ) async {
    for (final double scale in <double>[1.0, 1.5, 2.0]) {
      final AppLocalizations t = lookupAppLocalizations(const Locale('de'));
      await pumpSwatchesRow(
        tester,
        locale: const Locale('de'),
        width: 412,
        scale: scale,
      );
      final BuildContext context = tester.element(
        find.byKey(const ValueKey<String>('swatches-mine')),
      );
      final double measured = InkChip.naturalWidth(
        context,
        t.swatchesOwnedOnly,
      );
      final double real = chipRect(tester, t.swatchesOwnedOnly).width;
      expect(measured, moreOrLessEquals(real, epsilon: 0.5), reason: 'x$scale');
    }
  });

  testWidgets('activating a filter does not move the other chips', (
    WidgetTester tester,
  ) async {
    final AppLocalizations t = lookupAppLocalizations(const Locale('en'));
    for (final ({double width, double scale}) scenario
        in <({double width, double scale})>[
          (width: 360, scale: 1.5),
          (width: 412, scale: 1.0),
          (width: 360, scale: 2.0),
        ]) {
      await pumpSwatchesRow(
        tester,
        locale: const Locale('en'),
        width: scenario.width,
        scale: scenario.scale,
      );

      Rect rectOf(String label) =>
          tester.getRect(find.widgetWithText(InkChip, label));
      final Map<String, Rect> before = <String, Rect>{
        for (final String label in <String>[
          t.swatchesAllFilter,
          t.swatchesOwnedOnly,
          t.swatchesFavoritesOnly,
        ])
          label: rectOf(label),
      };

      await tester.tap(find.byKey(const ValueKey<String>('swatches-filters')));
      await tester.pumpAndSettle();
      final Finder pack = find.widgetWithText(InkChip, 'Honolulu');
      if (pack.evaluate().isNotEmpty) {
        await tester.tap(pack.first);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip(t.commonClose));
      await tester.pumpAndSettle();

      for (final String label in before.keys) {
        final Rect after = rectOf(label);
        expect(
          after.left,
          moreOrLessEquals(before[label]!.left, epsilon: 1.0),
          reason:
              '${scenario.width}x${scenario.scale}: $label moved horizontally',
        );
        expect(
          after.right,
          moreOrLessEquals(before[label]!.right, epsilon: 1.0),
          reason:
              '${scenario.width}x${scenario.scale}: $label moved horizontally',
        );
        expect(
          after.top,
          moreOrLessEquals(before[label]!.top, epsilon: 1.0),
          reason:
              '${scenario.width}x${scenario.scale}: $label moved vertically',
        );
      }
    }
  });

  for (final ({double width, double scale}) env
      in <({double width, double scale})>[
        (width: 412, scale: 1.0),
        (width: 360, scale: 1.5),
        (width: 360, scale: 2.0),
      ]) {
    testWidgets('the Filters chip is one rect with no, one or two filters '
        '(${env.width.toInt()} dp x${env.scale})', (WidgetTester tester) async {
      final AppLocalizations t = lookupAppLocalizations(const Locale('de'));
      await pumpSwatchesRow(
        tester,
        locale: const Locale('de'),
        width: env.width,
        scale: env.scale,
      );
      final Finder chip = find.byKey(
        const ValueKey<String>('swatches-filters'),
      );
      final Rect none = tester.getRect(chip);
      final Map<String, Rect> others = <String, Rect>{
        for (final String label in <String>[
          t.swatchesAllFilter,
          t.swatchesOwnedOnly,
          t.swatchesFavoritesOnly,
        ])
          label: chipRect(tester, label),
      };

      Future<void> expectSame(String what) async {
        final Rect now = tester.getRect(chip);
        expect(
          now.left,
          moreOrLessEquals(none.left, epsilon: 0.5),
          reason: what,
        );
        expect(now.top, moreOrLessEquals(none.top, epsilon: 0.5), reason: what);
        expect(
          now.width,
          moreOrLessEquals(none.width, epsilon: 0.5),
          reason: what,
        );
        expect(
          now.height,
          moreOrLessEquals(none.height, epsilon: 0.5),
          reason: what,
        );
        others.forEach((String label, Rect before) {
          expect(chipRect(tester, label), before, reason: '$what: $label');
        });
      }

      // One filter: a line.
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(InkChip, 'Honolulu').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(t.commonClose));
      await tester.pumpAndSettle();
      expect(tester.widget<InkChip>(chip).label, t.swatchesFiltersCount(1));
      await expectSame('one filter');

      // Two: the line and a pack.
      await tester.tap(chip);
      await tester.pumpAndSettle();
      final Finder inSheet = find.descendant(
        of: find.byType(InkSheet),
        matching: find.byType(InkChip),
      );
      await tester.tap(find.text(t.swatchesAllPacks));
      await tester.pumpAndSettle();
      await tester.ensureVisible(inSheet.last);
      await tester.pumpAndSettle();
      await tester.tap(inSheet.last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(t.commonClose));
      await tester.pumpAndSettle();
      expect(tester.widget<InkChip>(chip).label, t.swatchesFiltersCount(2));
      await expectSame('two filters');
    });
  }
}
