import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/collection/collection_page.dart';
import 'package:ink_lab/ui/pages/tools/blend_chart_page.dart';
import 'package:ink_lab/ui/pages/tools/blend_recipes_page.dart';
import 'package:ink_lab/ui/pages/tools/collection_transfer_page.dart';
import 'package:ink_lab/ui/pages/tools/colour_map_page.dart';
import 'package:ink_lab/ui/pages/tools/recipe_translate_page.dart';

import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';
import 'tools_test_support.dart';

Future<void> open(WidgetTester tester, String row) async {
  await tester.ensureVisible(key(row));
  await tester.pumpAndSettle();
  await tester.tap(key(row));
  await tester.pumpAndSettle();
}

Future<void> back(WidgetTester tester) async {
  await tester.pageBack();
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('My collection > Tools opens its pages and comes back', (
    WidgetTester tester,
  ) async {
    await pumpTools(
      tester,
      CollectionPage(shareSink: FakeShareSink()),
      height: 1400,
    );
    // The swatch chart stays where it was, the five entries follow it. "Try on
    // a page" is not here: it has its own row in Settings.
    expect(key('collection-chart'), findsOneWidget);
    expect(key('tools-try-page'), findsNothing);
    for (final String row in <String>[
      'tools-map',
      'tools-blend-chart',
      'tools-translate',
      'tools-recipes',
      'tools-transfer',
    ]) {
      expect(key(row), findsOneWidget, reason: row);
    }
    expect(find.text(l10n.collectionToolsGroup.toUpperCase()), findsOneWidget);

    await open(tester, 'tools-map');
    expect(find.byType(ColourMapPage), findsOneWidget);
    await back(tester);
    expect(find.byType(ColourMapPage), findsNothing);

    await open(tester, 'tools-blend-chart');
    expect(find.byType(BlendChartPage), findsOneWidget);
    await back(tester);

    await open(tester, 'tools-translate');
    expect(find.byType(RecipeTranslatePage), findsOneWidget);
    await back(tester);

    await open(tester, 'tools-recipes');
    expect(find.byType(BlendRecipesPage), findsOneWidget);
    await back(tester);

    await open(tester, 'tools-transfer');
    expect(find.byType(CollectionTransferPage), findsOneWidget);
    await back(tester);

    expect(find.byType(CollectionPage), findsOneWidget);
  });

  testWidgets(
    'the Tools group lists the chart first, then the five tools in order',
    (WidgetTester tester) async {
      await pumpTools(tester, const CollectionPage(), height: 1400);
      final List<double> tops = <double>[
        for (final String row in <String>[
          'collection-chart',
          'tools-map',
          'tools-blend-chart',
          'tools-translate',
          'tools-recipes',
          'tools-transfer',
        ])
          tester.getTopLeft(key(row)).dy,
      ];
      expect(tops, orderedEquals(List<double>.of(tops)..sort()));
    },
  );
}
