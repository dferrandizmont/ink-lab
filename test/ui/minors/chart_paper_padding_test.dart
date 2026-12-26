import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';
import 'chart_card_support.dart';

void main() {
  setUpAll(loadAppFonts);

  for (final double width in <double>[320, 412, 1024]) {
    testWidgets('the paper control keeps the card padding ($width dp)', (
      WidgetTester tester,
    ) async {
      await pumpCollection(
        tester,
        FakeShareSink(),
        width: width,
        scale: width < 400 ? 1.3 : 1,
      );
      await tapOn(tester, byName('collection-chart'));
      expect(
        tester.getRect(byName('collection-chart-paper')).right,
        tester.getRect(byName('collection-chart-format')).right,
      );
    });
  }
}
