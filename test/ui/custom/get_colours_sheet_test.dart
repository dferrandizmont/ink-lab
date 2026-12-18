import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/ui/pages/custom/chart_read/chart_print_page.dart';
import 'package:ink_lab/ui/pages/custom/chart_tap_page.dart';
import 'package:ink_lab/ui/pages/custom/custom_marker_page.dart';
import 'package:ink_lab/ui/pages/custom/custom_set_page.dart';

import '../../support/l10n.dart';
import 'custom_ui_support.dart';

// "Get colours" on the page of a set (spec §4.6): three ways, one sheet.

Future<void> _open(WidgetTester tester) async {
  await CustomHarness.pump(
    tester,
    Launcher(onOpen: (BuildContext c) => CustomSetPage.open(c, 'sbox00001')),
    catalog: seedCatalog(
      <CustomMarkerSet>[
        seedSet('sbox00001', 'Maker 3', <String>['A1', 'A2', 'A3']),
      ],
      <CustomMarker>[
        seedMarker('A1', hex: '336699'),
        seedMarker('A2', name: 'Two'),
        seedMarker('A3', name: 'Three'),
      ],
    ),
  );
  await tester.tap(find.byKey(const ValueKey<String>('launch')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey<String>('custom-get-colours')));
  await tester.pumpAndSettle();
}

Finder _row(String key) => find.byKey(ValueKey<String>(key));

void main() {
  tearDown(tearDownCustom);

  testWidgets('the sheet offers the three methods, in order, each with its '
      'line', (tester) async {
    await _open(tester);
    expect(find.text(l10n.customGetColours), findsWidgets);
    for (final String text in <String>[
      l10n.customMethodChart,
      l10n.customMethodChartHint,
      l10n.customMethodPhoto,
      l10n.customMethodPhotoHint,
      l10n.customMethodOne,
      l10n.customMethodOneHint,
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    final double a = tester.getTopLeft(_row('custom-method-chart')).dy;
    final double b = tester.getTopLeft(_row('custom-method-photo')).dy;
    final double c = tester.getTopLeft(_row('custom-method-one')).dy;
    expect(a, lessThan(b));
    expect(b, lessThan(c));
  });

  testWidgets('A opens the chart: print it, then read its pages', (
    tester,
  ) async {
    await _open(tester);
    await tester.tap(_row('custom-method-chart'));
    await tester.pumpAndSettle();
    expect(find.byType(ChartPrintPage), findsOneWidget);
  });

  testWidgets('B opens tapping a photo', (tester) async {
    await _open(tester);
    await tester.tap(_row('custom-method-photo'));
    await tester.pumpAndSettle();
    expect(find.byType(ChartTapPage), findsOneWidget);
    expect(_row('chart-tap-camera'), findsOneWidget);
  });

  testWidgets('C opens the editor of the first marker without colour', (
    tester,
  ) async {
    await _open(tester);
    await tester.tap(_row('custom-method-one'));
    await tester.pumpAndSettle();
    expect(find.byType(CustomMarkerPage), findsOneWidget);
    expect(find.text('A2'), findsWidgets);
  });

  testWidgets('closing the sheet opens nothing', (tester) async {
    await _open(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(_row('custom-method-chart'), findsNothing);
    expect(find.byType(CustomSetPage), findsOneWidget);
  });
}
