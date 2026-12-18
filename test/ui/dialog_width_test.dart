import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/settings/dialogs.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_adaptive.dart';

import '../support/l10n.dart';

/// The card of the dialog (the AlertDialog widget itself spans the screen).
Finder get _card => find
    .descendant(of: find.byType(AlertDialog), matching: find.byType(Material))
    .first;

void main() {
  testWidgets('a confirmation dialog stays narrow on a landscape tablet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1376, 1032);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        theme: AppTheme.light(),
        home: Builder(
          builder: (BuildContext context) => TextButton(
            onPressed: () => confirmAction(
              context,
              title: l10n.settingsImportConfirmTitle,
              body: l10n.settingsRestoreConfirmBody * 3,
              confirmLabel: l10n.settingsImportConfirm,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final double width = tester.getSize(_card).width;
    expect(width, lessThanOrEqualTo(InkLayout.dialogWidth));
    expect(width, greaterThanOrEqualTo(280));
  });

  testWidgets('on a phone the dialog still fits the screen', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        theme: AppTheme.light(),
        home: Builder(
          builder: (BuildContext context) => TextButton(
            onPressed: () => confirmAction(
              context,
              title: l10n.settingsImportConfirmTitle,
              body: l10n.settingsRestoreConfirmBody,
              confirmLabel: l10n.settingsImportConfirm,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.getSize(_card).width, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
  });
}
