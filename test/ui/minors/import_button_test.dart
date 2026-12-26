import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/ui/pages/custom/custom_paste_page.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/l10n.dart';
import '../../support/truncation.dart';
import '../custom/custom_ui_support.dart';

Future<void> _check(
  WidgetTester tester,
  String text, {
  Locale locale = const Locale('en'),
  Size size = const Size(390, 844),
  double scale = 1,
}) async {
  await CustomHarness.pump(
    tester,
    Launcher(
      onOpen: (BuildContext c) => CustomPastePage.open(c, setId: 'sbox00001'),
    ),
    catalog: seedCatalog(
      <CustomMarkerSet>[
        seedSet('sbox00001', 'Box', <String>['3572', '193']),
      ],
      <CustomMarker>[
        seedMarker('3572', hex: 'e8a0a8', name: 'Pink'),
        seedMarker('193', hex: 'cc2222', name: 'Red'),
      ],
    ),
    locale: locale,
    size: size,
    textScale: scale,
  );
  await tester.tap(find.byKey(const ValueKey<String>('launch')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey<String>('custom-paste-field')),
    text,
  );
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey<String>('custom-paste-check')));
  await tester.pumpAndSettle();
}

String _label(WidgetTester tester) => tester
    .widget<InkButton>(find.byKey(const ValueKey<String>('import-apply')))
    .label;

Future<void> _useShared(WidgetTester tester) async {
  await tester.ensureVisible(
    find.byKey(const ValueKey<String>('import-use-shared')),
  );
  await tester.tap(find.byKey(const ValueKey<String>('import-use-shared')));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(tearDownCustom);

  testWidgets('says both when it adds and updates', (tester) async {
    await _check(tester, '006 Black\n3572 Pinker\n193 Red #112233');
    expect(_label(tester), 'Add 1, update 1');
    await _useShared(tester);
    expect(_label(tester), 'Add 1, update 2');
  });

  testWidgets('says only adds, or only updates', (tester) async {
    await _check(tester, '006 Black\n007 White');
    expect(_label(tester), 'Add 2 markers');
    await tester.pumpWidget(const SizedBox());
    await _check(tester, '3572 Pinker\n193 Red');
    expect(_label(tester), 'Update 1 marker');
  });

  for (final (Locale locale, String label) in <(Locale, String)>[
    (const Locale('es'), 'Añadir 1, actualizar 1'),
    (const Locale('de'), '1 neu, 1 aktualisieren'),
    (const Locale('fr'), 'Ajouter 1, modifier 1'),
    (const Locale('it'), 'Aggiungi 1, aggiorna 1'),
    (const Locale('pt'), 'Adicionar 1, atualizar 1'),
  ]) {
    testWidgets('both, whole, on a narrow phone at 1.3x: '
        '${locale.languageCode}', (tester) async {
      await _check(
        tester,
        '006 Black\n3572 Pinker',
        locale: locale,
        size: const Size(320, 800),
        scale: 1.3,
      );
      expect(_label(tester), label);
      expectNoTruncation(tester, 'import button');
      expect(tester.takeException(), isNull);
    });
  }
}
