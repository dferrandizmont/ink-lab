import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/settings/settings_widgets.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_segmented.dart';

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    theme: AppTheme.light(),
    home: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  testWidgets(
    'the chosen segment says so on both systems, once',
    (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      String chosen = 'a';
      await _pump(
        tester,
        StatefulBuilder(
          builder: (BuildContext context, StateSetter setState) =>
              InkSegmented<String>(
                selected: chosen,
                onChanged: (String v) => setState(() => chosen = v),
                segments: const <InkSegment<String>>[
                  InkSegment<String>(value: 'a', label: 'Detailed'),
                  InkSegment<String>(value: 'b', label: 'One sheet'),
                ],
              ),
        ),
      );
      final bool ios = defaultTargetPlatform == TargetPlatform.iOS;
      void expectChosen(String label, {required bool on}) => expect(
        tester.getSemantics(find.bySemanticsLabel(label)),
        isSemantics(
          label: label,
          isButton: true,
          isInMutuallyExclusiveGroup: true,
          hasCheckedState: true,
          isChecked: on,
          hasSelectedState: ios,
          isSelected: ios && on,
          hasTapAction: !on,
        ),
      );
      expectChosen('Detailed', on: true);
      expectChosen('One sheet', on: false);

      tester.semantics.tap(find.semantics.byLabel('One sheet'));
      await tester.pumpAndSettle();
      expectChosen('Detailed', on: false);
      expectChosen('One sheet', on: true);
      handle.dispose();
    },
    variant: const TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('a disabled switch row is a node of its own', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await _pump(
      tester,
      const Column(
        children: <Widget>[
          Text('Paper'),
          SettingsSwitchRow(
            label: 'All my brands',
            value: false,
            onChanged: null,
          ),
          Text('Print at actual size'),
        ],
      ),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('All my brands')),
      isSemantics(
        label: 'All my brands',
        hasToggledState: true,
        isToggled: false,
        hasEnabledState: true,
        isEnabled: false,
        hasTapAction: false,
      ),
    );
    handle.dispose();
  });
}
