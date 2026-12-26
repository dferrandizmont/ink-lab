import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/ui/pages/custom/share/share_text_page.dart';

import '../../support/fake_share_sink.dart';
import '../custom/custom_ui_support.dart';

Future<void> _open(WidgetTester tester, {required bool uncoloured}) async {
  await CustomHarness.pump(
    tester,
    Launcher(
      onOpen: (BuildContext c) =>
          ShareTextPage.open(c, setId: 'sbox00001', shareSink: FakeShareSink()),
    ),
    catalog: seedCatalog(
      <CustomMarkerSet>[
        seedSet('sbox00001', 'Box', <String>['A1', 'A2']),
      ],
      <CustomMarker>[
        seedMarker('A1', hex: 'e8a0a8', name: 'Pink'),
        seedMarker('A2', hex: uncoloured ? null : 'cc2222', name: 'Red'),
      ],
    ),
  );
  await tester.tap(find.byKey(const ValueKey<String>('launch')));
  await tester.pumpAndSettle();
}

const String _hint = '“#none” marks a marker without a colour.';

void main() {
  tearDown(tearDownCustom);

  testWidgets('says what #none means when the text holds it', (tester) async {
    await _open(tester, uncoloured: true);
    expect(find.textContaining(_hint), findsOneWidget);
  });

  testWidgets('says nothing about it otherwise', (tester) async {
    await _open(tester, uncoloured: false);
    expect(find.textContaining(_hint), findsNothing);
  });
}
