import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/l10n.dart';
import 'page_try_test_support.dart';

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  testWidgets('the zone check says what it is and explains itself', (
    WidgetTester tester,
  ) async {
    final PageTrySession session = fakeSession();
    await pumpPageTry(tester, session);
    await settle(tester, () => session.collection != null);
    await tester.runAsync(() => session.loadPhoto(Uint8List(4)));
    await settle(tester, () => session.stage == PageTryStage.crop);
    await tester.pump();
    await tester.tap(key('page-try-continue'));
    await settle(tester, () => session.stage == PageTryStage.preview);
    await tester.pump(const Duration(seconds: 3));

    // Always visible: the one-line explanation and the label on the image.
    expect(
      find.text(l10n.pageTryZonesIntro(l10n.pageTryClosing)),
      findsOneWidget,
    );
    expect(find.text(l10n.pageTryZonesChip), findsOneWidget);
    expect(find.text(l10n.pageTryZonesInfoClosing), findsNothing);

    // The "i" is a 44 dp target with a tooltip, and opens the sheet.
    final Finder info = key('page-try-zones-info');
    expect(tester.getSize(info), const Size.square(44));
    expect(find.byTooltip(l10n.pageTryZonesInfo), findsOneWidget);
    await tester.tap(info);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      find.text(l10n.pageTryZonesInfoColours(l10n.pageTryStartPainting)),
      findsOneWidget,
    );
    expect(find.text(l10n.pageTryZonesInfoIntensity), findsOneWidget);
    expect(find.text(l10n.pageTryZonesInfoClosing), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
