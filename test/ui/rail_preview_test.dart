import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/data/data.dart';

import '../support/l10n.dart';

// Renders the navigation rail of a tablet to PNG files, to look at it:
//
//   flutter test test/ui/rail_preview_test.dart --dart-define=RAIL_PREVIEW=true
//
// The files go to build/rail-preview/. Without the define the test is skipped,
// so a normal run neither renders nor writes anything.

const bool _enabled = bool.fromEnvironment('RAIL_PREVIEW');

/// One picture: the language, whether the rail is unfolded and the appearance.
class _Shot {
  const _Shot(this.locale, this.unfolded, this.dark);

  final Locale locale;
  final bool unfolded;
  final bool dark;

  String get name =>
      'rail-${locale.languageCode}-${unfolded ? 'unfolded' : 'folded'}'
      '-${dark ? 'dark' : 'light'}.png';
}

const List<_Shot> _shots = <_Shot>[
  _Shot(Locale('es'), true, false),
  _Shot(Locale('de'), true, false),
  _Shot(Locale('es'), true, true),
  _Shot(Locale('es'), false, false),
];

void main() {
  setUpAll(loadAppFonts);

  for (final _Shot shot in _shots) {
    testWidgets('renders ${shot.name}', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      useDeviceLocales(tester, <Locale>[shot.locale]);
      final GlobalKey boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: AppScope.inMemory(
            markers: MarkerRepository(
              loadAsset: (String path) => File(path).readAsStringSync(),
            ),
            settingsState: AppSettingsState(
              onboardingCompleted: true,
              railExpanded: shot.unfolded,
              themeMode: shot.dark ? AppThemeMode.dark : AppThemeMode.light,
            ),
            child: const InkLabApp(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        final RenderRepaintBoundary render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final ui.Image image = await render.toImage();
        final ByteData data = (await image.toByteData(
          format: ui.ImageByteFormat.png,
        ))!;
        final Directory dir = Directory('build/rail-preview')
          ..createSync(recursive: true);
        File('${dir.path}/${shot.name}')
            .writeAsBytesSync(data.buffer.asUint8List());
        image.dispose();
      });
    }, skip: !_enabled);
  }
}
