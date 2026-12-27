import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/blending_chain.dart';
import 'package:ink_lab/core/models.dart';

import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';
import '../../support/truncation.dart';
import 'chart_card_support.dart';

const String _note = 'The colourless blender is left out.';

/// One plain Ohuhu colour and the Ohuhu colourless blender.
Future<(String, String)> _codes(WidgetTester tester, AppScope scope) async {
  late List<MarkerColor> colors;
  await tester.runAsync(() async {
    colors = await scope.markers.loadColors(MarkerBrand.ohuhuOahu);
  });
  final String plain = colors
      .firstWhere((MarkerColor c) => !isColourlessBlender(c))
      .newCode;
  final String blender = colors.firstWhere(isColourlessBlender).newCode;
  return ('ohuhu_oahu:$plain', 'ohuhu_oahu:$blender');
}

Future<AppScope> _open(
  WidgetTester tester,
  Set<String> Function(String plain, String blender) owned, {
  double width = 412,
  double scale = 1,
}) async {
  final AppScope scope = await pumpCollection(
    tester,
    FakeShareSink(),
    width: width,
    scale: scale,
  );
  final (String plain, String blender) = await _codes(tester, scope);
  await scope.settings.setCollection(
    AppSettings(extraMarkerIds: owned(plain, blender)),
  );
  await tester.pumpAndSettle();
  await tapOn(tester, byName('collection-chart'));
  return scope;
}

/// The rows of the open card, from its top.
List<Rect> _places(WidgetTester tester) {
  final List<Rect> rects = <Rect>[
    for (final String key in <String>[
      'collection-chart',
      'collection-chart-format',
      'collection-chart-paper',
      'collection-chart-colour',
      'collection-chart-share',
    ])
      tester.getRect(byName(key)),
  ];
  return <Rect>[for (final Rect r in rects) r.shift(-rects.first.topLeft)];
}

Finder _says() => find.textContaining(_note);

void main() {
  setUpAll(loadAppFonts);

  for (final double width in <double>[320, 1024]) {
    testWidgets('one sheet says the blender is left out, moving nothing '
        '($width dp)', (WidgetTester tester) async {
      await _open(
        tester,
        (String plain, String blender) => <String>{plain, blender},
        width: width,
        scale: 1.3,
      );
      // The detailed chart has the blender: nothing to say.
      expect(_says(), findsNothing);
      final List<Rect> detailed = _places(tester);

      await tapOn(tester, find.text(l10n.collectionChartOneSheet));
      expect(_says(), findsOneWidget);
      expect(_places(tester), detailed);
      expectNoTruncation(tester, 'blender note');
    });
  }

  testWidgets('owning only the blender says why the sheet is empty', (
    WidgetTester tester,
  ) async {
    await _open(tester, (String plain, String blender) => <String>{blender});
    expect(shareButton(tester).onPressed, isNotNull);
    await tapOn(tester, find.text(l10n.collectionChartOneSheet));
    expect(_says(), findsOneWidget);
    expect(shareButton(tester).onPressed, isNull);
  });

  testWidgets('without a blender there is no note', (
    WidgetTester tester,
  ) async {
    await _open(tester, (String plain, String blender) => <String>{plain});
    await tapOn(tester, find.text(l10n.collectionChartOneSheet));
    expect(_says(), findsNothing);
    expect(find.text(l10n.collectionChartSheetHint('A4')), findsOneWidget);
  });
}
