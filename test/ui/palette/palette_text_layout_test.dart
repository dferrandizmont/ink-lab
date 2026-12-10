import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/ui/pages/palette/palette_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/l10n.dart';
import '../../support/layout_stability.dart';
import '../../support/tap_targets.dart';
import '../../support/truncation.dart';
import 'palette_test_support.dart';

// The new palette surfaces (Import from text, the result's "⋯" menu with its
// Share as text and Easel mode entries, and the Values chip) in all six
// languages, at 360 and 412 dp, at 1.0 and 1.3 text, light and dark: nothing
// is cut, every target is at least 44 dp, and the error of the import sheet
// moves nothing.

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Future<AppScope> _pump(
  WidgetTester tester,
  StabilityEnv env, {
  required bool dark,
}) async {
  tester.view.physicalSize = Size(env.width, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: diskMarkerRepository(),
    child: MaterialApp(
      locale: env.locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(env.scale)),
        child: child!,
      ),
      home: const Scaffold(body: PalettePage()),
    ),
  );
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

void main() {
  setUpAll(loadAppFonts);

  for (final bool dark in const <bool>[false, true]) {
    group('palette text surfaces (${dark ? 'dark' : 'light'})', () {
      for (final StabilityEnv env in stabilityEnvs()) {
        testWidgets('import sheet: ${env.tag}', (WidgetTester tester) async {
          await _pump(tester, env, dark: dark);
          await tester.tap(_key('palette-saved-palettes'));
          await tester.pumpAndSettle();
          expect(_key('palette-import-open'), findsOneWidget);
          expectNoTruncation(tester, '${env.tag} saved sheet');
          expect(smallTapTargets(tester), isEmpty, reason: env.tag);

          await tester.tap(_key('palette-import-open'));
          await tester.pumpAndSettle();
          expect(find.text(env.t.paletteImportTitle), findsWidgets);
          expectNoTruncation(tester, '${env.tag} import sheet');
          expect(smallTapTargets(tester), isEmpty, reason: env.tag);

          // The labels of both buttons are one line, and they are full width.
          for (final String key in const <String>[
            'palette-import-paste',
            'palette-import-load',
          ]) {
            expect(
              tester.getSize(_key(key)).height,
              lessThanOrEqualTo(48),
              reason: '${env.tag} $key is one line',
            );
            expect(
              tester.getSize(_key(key)).width,
              tester.getSize(_key('palette-import-field')).width,
              reason: '${env.tag} $key is as wide as the field',
            );
          }

          // An error moves nothing: the field and the buttons stay put.
          final Map<String, Rect> before = <String, Rect>{
            for (final String key in const <String>[
              'palette-import-field',
              'palette-import-paste',
              'palette-import-load',
            ])
              key: tester.getRect(_key(key)),
          };
          await tester.enterText(_key('palette-import-field'), 'just words');
          await tester.pumpAndSettle();
          await tester.tap(_key('palette-import-load'));
          await tester.pumpAndSettle();
          expect(_key('palette-import-error'), findsOneWidget);
          expectNoTruncation(tester, '${env.tag} import error');
          for (final MapEntry<String, Rect> entry in before.entries) {
            expect(
              tester.getRect(_key(entry.key)),
              entry.value,
              reason: '${env.tag} ${entry.key} moved when the error showed',
            );
          }

          // The longest error (an unknown brand) still fits its slot.
          await tester.enterText(
            _key('palette-import-field'),
            'inklab:palette:v1:finecolour:A1',
          );
          await tester.pumpAndSettle();
          await tester.tap(_key('palette-import-load'));
          await tester.pumpAndSettle();
          expectNoTruncation(tester, '${env.tag} brand error');
          final Rect error = tester.getRect(_key('palette-import-error'));
          final Rect load = tester.getRect(_key('palette-import-load'));
          expect(
            error.bottom,
            lessThanOrEqualTo(load.top + 0.5),
            reason: '${env.tag} the error does not run into the buttons',
          );
        });

        testWidgets('result menu and Values: ${env.tag}', (
          WidgetTester tester,
        ) async {
          await _pump(tester, env, dark: dark);
          await chooseBase(tester, 'B08');
          expectNoTruncation(tester, '${env.tag} result');

          await tester.tap(_key('palette-overflow'));
          await tester.pumpAndSettle();
          for (final String key in const <String>[
            'palette-share',
            'palette-share-text',
            'palette-easel-open',
            'palette-vision-open',
          ]) {
            expect(_key(key), findsOneWidget, reason: '${env.tag} $key');
          }
          expect(find.text(env.t.paletteShareTextButton), findsOneWidget);
          expect(find.text(env.t.paletteEaselTitle), findsOneWidget);
          expectNoTruncation(tester, '${env.tag} result menu');
          expect(smallTapTargets(tester), isEmpty, reason: env.tag);
          await tester.tap(_key('palette-vision-open'));
          await tester.pumpAndSettle();

          // Every chip of the vision sheet, Values included, is one line.
          expect(_key('palette-vision-values'), findsOneWidget);
          final double chipHeight = tester
              .getSize(_key('palette-vision-values'))
              .height;
          for (final String type in const <String>[
            'normal',
            'protanopia',
            'deuteranopia',
            'tritanopia',
            'achromatopsia',
          ]) {
            expect(
              tester.getSize(_key('palette-vision-$type')).height,
              chipHeight,
              reason: '${env.tag} $type chip is as tall as the Values chip',
            );
          }
          await tester.tap(_key('palette-vision-values'));
          await tester.pumpAndSettle();
          expectNoTruncation(tester, '${env.tag} values selected');
        });
      }
    });
  }
}
