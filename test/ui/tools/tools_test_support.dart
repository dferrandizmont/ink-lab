import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_chip.dart';
import 'package:ink_lab/ui/widgets/page_header.dart';
import 'package:ink_lab/ui/widgets/section_card.dart';

import '../../support/l10n.dart';
import '../../support/pill_shapes.dart';
import '../../support/tap_targets.dart';
import '../../support/truncation.dart';

/// A marker repository that reads the real asset JSON from disk.
MarkerRepository diskMarkers() =>
    MarkerRepository(loadAsset: (String path) => File(path).readAsStringSync());

Finder key(String value) => find.byKey(ValueKey<String>(value));

/// A collection of several brands: Ohuhu's Oahu 160 set plus single Copic
/// and DecoTime markers. Ohuhu is the active brand.
///
/// "Mix my brands" is off, as it is in the app by default: the pages that
/// follow it (Palette, Ideas, the Colour map) work with the Ohuhu markers
/// alone. The same collection with the mix on is [mixOnSettings]. A test
/// whose result depends on the mix names the one it wants, so nobody has to
/// guess it from the default of [pumpTools].
AppSettingsState mixOffSettings() => AppSettingsState(
  onboardingCompleted: true,
  settings: AppSettings(
    ownedSetIds: const <String>{'classic_160'},
    extraMarkerIds: const <String>{
      'copic:B00',
      'copic:B01',
      'copic:E00',
      'copic:E21',
      'copic:R20',
      'copic:C-3',
      'copic:100',
      'decotime:01',
      'decotime:02',
    },
  ),
);

/// [mixOffSettings] with "Mix my brands" on: Palette, Ideas and the Colour
/// map work with the markers of every brand of the collection.
AppSettingsState mixOnSettings() =>
    mixOffSettings().copyWith(scope: BrandScope.mixedBrands);

/// A collection of a few Copic markers only (no Ohuhu set).
AppSettingsState copicOnlySettings() => AppSettingsState(
  brand: MarkerBrand.copic,
  onboardingCompleted: true,
  settings: AppSettings(
    extraMarkerIds: const <String>{'copic:B00', 'copic:E00', 'copic:R20'},
  ),
);

/// Nothing owned at all.
AppSettingsState emptySettings() =>
    AppSettingsState(onboardingCompleted: true, settings: AppSettings());

/// The state of one layout run.
class ToolsEnv {
  const ToolsEnv(this.locale, this.width, this.scale, {this.dark = false});

  final Locale locale;
  final double width;
  final double scale;
  final bool dark;

  AppLocalizations get t => lookupAppLocalizations(locale);

  String get tag =>
      '${locale.languageCode} ${width.toInt()}dp x$scale ${dark ? 'dark' : 'light'}';
}

/// Pumps [page] in a Material app at [env] (default: English, 412 dp, 1.0x,
/// light) and returns the scope.
///
/// Without [settingsState] the collection is [mixOffSettings]: several
/// brands, "Mix my brands" off. A test of a page that follows the mix passes
/// [mixOffSettings] or [mixOnSettings] itself.
Future<AppScope> pumpTools(
  WidgetTester tester,
  Widget page, {
  ToolsEnv env = const ToolsEnv(Locale('en'), 412, 1.0),
  AppSettingsState? settingsState,
  ArtworkDiaryRepository? artworkDiary,
  BlendRecipeRepository? blendRecipes,
  double height = 900,
  MarkerRepository? markers,
  Future<void> Function(AppScope scope)? setup,
}) async {
  tester.view.physicalSize = Size(env.width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: markers ?? diskMarkers(),
    settingsState: settingsState ?? mixOffSettings(),
    artworkDiary: artworkDiary,
    blendRecipes: blendRecipes,
    child: MaterialApp(
      locale: env.locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: env.dark ? ThemeMode.dark : ThemeMode.light,
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(env.scale)),
        child: child!,
      ),
      home: Scaffold(body: page),
    ),
  );
  await setup?.call(scope);
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

/// Records what is put on the clipboard while the test runs.
List<String> captureClipboard(WidgetTester tester) {
  final List<String> copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (MethodCall call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add(
          (call.arguments as Map<Object?, Object?>)['text']! as String,
        );
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return copied;
}

/// Every layout rule of the app on the screen as it is now: no layout error,
/// no truncated text, no tap target under 44 dp, no pill shape and no control
/// label (button, chip, list row title, heading) on more than one line.
void expectLayoutRules(WidgetTester tester, String where) {
  final Object? error = tester.takeException();
  expect(error, isNull, reason: '$where: layout error');
  expect(truncatedTexts(tester), isEmpty, reason: '$where: truncated text');
  expect(smallTapTargets(tester), isEmpty, reason: '$where: small tap target');
  expect(pillShapes(tester), isEmpty, reason: '$where: pill shape');
  expect(
    wrappedControlLabels(tester),
    isEmpty,
    reason: '$where: wrapped label',
  );
}

/// The labels of buttons, chips, list rows and headings that wrap onto a
/// second line.
List<String> wrappedControlLabels(WidgetTester tester) {
  final List<String> wrapped = <String>[];
  for (final Element element in find.byType(RichText).evaluate()) {
    final RenderObject? render = element.renderObject;
    if (render is! RenderParagraph || !render.hasSize) continue;
    if (!isShown(element)) continue;
    final String text = render.text.toPlainText();
    if (!_isControlLabel(element, text)) continue;
    if (_lineCount(render) > 1) wrapped.add(text);
  }
  return wrapped;
}

int _lineCount(RenderParagraph p) {
  final int length = p.text.toPlainText().length;
  if (length == 0) return 0;
  return p
      .getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: length))
      .map((TextBox b) => b.top.round())
      .toSet()
      .length;
}

bool _isControlLabel(Element element, String text) {
  var control = false;
  element.visitAncestorElements((Element a) {
    final Widget w = a.widget;
    if (w is FilledButton ||
        w is OutlinedButton ||
        w is TextButton ||
        w is InkChip ||
        w is InkGroupHead ||
        w is InkSectionHeading) {
      control = true;
      return false;
    }
    if (w is InkListRow) {
      control = text == w.label || (w.value != null && text == w.value);
      return false;
    }
    return true;
  });
  return control;
}
