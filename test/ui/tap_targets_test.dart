import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/data/marker_extras_repository.dart';
import 'package:ink_lab/ui/icons/ink_icons.dart';
import 'package:ink_lab/ui/pages/swatches/ink_level_section.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/theme/tokens.dart';
import 'package:ink_lab/ui/widgets/ink_adaptive.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../support/l10n.dart';

/// Pumps [child] in a 360 x 640 phone, in English.
Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(360, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      home: Scaffold(body: Center(child: child)),
    ),
  );
  await tester.pumpAndSettle();
}

/// The app's tap target is [InkGeometry.target] (44 dp). Android's own
/// guideline asks for 48 and is checked only where a screen is used while
/// looking at something else (Match); these controls follow the 44 of the app
/// and of the iOS guideline.
void expectTarget(WidgetTester tester, Finder finder, {String? reason}) {
  final Size size = tester.getSize(finder);
  expect(size.width, greaterThanOrEqualTo(InkGeometry.target), reason: reason);
  expect(size.height, greaterThanOrEqualTo(InkGeometry.target), reason: reason);
}

void main() {
  testWidgets('InkIconButton is a 44 dp, labelled target', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await _pump(
      tester,
      InkIconButton(icon: InkIcons.x, tooltip: 'Close', onPressed: () {}),
    );
    expectTarget(tester, find.byType(IconButton));
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });

  testWidgets('the close button of the detail pane is a 44 dp target', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await _pump(
      tester,
      SizedBox(
        width: 320,
        height: 320,
        child: InkDetailPane(onClose: () {}, child: const SizedBox.shrink()),
      ),
    );
    expectTarget(
      tester,
      find.byKey(const ValueKey<String>('detail-pane-close')),
    );
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });

  for (final double scale in <double>[1, 2]) {
    testWidgets('ink level: chips and note row are 44 dp targets '
        '(text x$scale)', (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pump(
        tester,
        SingleChildScrollView(
          child: InkLevelSection(
            level: InkLevel.full,
            onChanged: (InkLevel _) {},
            note: 'Buy at the shop',
            onEditNote: () {},
          ),
        ),
      );
      for (final InkLevel value in InkLevel.values) {
        expectTarget(
          tester,
          find.byKey(ValueKey<String>('swatch-ink-${value.name}')),
          reason: value.name,
        );
      }
      expectTarget(
        tester,
        find.byKey(const ValueKey<String>('swatch-refill-note-row')),
      );
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  }
}
