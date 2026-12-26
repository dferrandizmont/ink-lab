import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';

import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';
import 'chart_card_support.dart';

/// Ohuhu (161 markers by default) and two Deco Time ones.
Future<AppScope> _twoBrands(WidgetTester tester) async {
  final AppScope scope = await pumpCollection(tester, FakeShareSink());
  await scope.settings.setOwnedMarkerCodes(<String>{
    ...scope.settings.settings.extraMarkerIds,
    'decotime:01',
    'decotime:02',
  });
  await tester.pumpAndSettle();
  return scope;
}

String _count(int markers, int pages) =>
    '${l10n.collectionMarkers(markers)} · '
    '${l10n.collectionChartPages(pages)}';

void main() {
  setUpAll(loadAppFonts);

  testWidgets('with several brands the detailed summary names the one it '
      'prints', (WidgetTester tester) async {
    await _twoBrands(tester);
    final String summary = '${MarkerBrand.ohuhuOahu.label} · ${_count(161, 5)}';
    expect(find.text(summary), findsOneWidget);
  });

  testWidgets('one sheet of all brands counts them all, naming none', (
    WidgetTester tester,
  ) async {
    await _twoBrands(tester);
    await tapOn(tester, byName('collection-chart'));
    await tapOn(tester, find.text(l10n.collectionChartOneSheet));
    // Folded again by its title: the middle of the open card is a switch.
    await tapOn(tester, find.text(l10n.collectionChartTitle));
    // 160 of Ohuhu (the blender is left out) and 2 of Deco Time.
    expect(find.text(_count(162, 1)), findsOneWidget);
  });
}
