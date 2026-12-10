import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';

import '../../support/l10n.dart';
import '../../support/pill_shapes.dart';
import '../../support/tap_targets.dart';
import '../../support/truncation.dart';
import '../tools/tools_test_support.dart' show mixOnSettings;
import 'page_try_test_support.dart';

typedef _Env = ({String name, Size size, double scale, Locale locale});

const List<_Env> _envs = <_Env>[
  (name: 'phone', size: Size(412, 892), scale: 1, locale: Locale('en')),
  (
    name: 'small phone, es, x1.3',
    size: Size(360, 640),
    scale: 1.3,
    locale: Locale('es'),
  ),
  (
    name: 'narrow phone, x1.6',
    size: Size(320, 568),
    scale: 1.6,
    locale: Locale('en'),
  ),
  (name: 'landscape', size: Size(844, 390), scale: 1, locale: Locale('en')),
  (name: 'tablet', size: Size(1024, 768), scale: 1, locale: Locale('en')),
];

void _clean(WidgetTester tester, String where) {
  expect(tester.takeException(), isNull, reason: where);
  expect(smallTapTargets(tester), isEmpty, reason: 'tap targets, $where');
  expect(truncatedTexts(tester), isEmpty, reason: 'cut text, $where');
  expect(pillShapes(tester), isEmpty, reason: 'pills, $where');
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  for (final _Env env in _envs) {
    testWidgets('every step fits and is touchable (${env.name})', (
      WidgetTester tester,
    ) async {
      final PageTrySession session = fakeSession();
      await pumpPageTry(
        tester,
        session,
        size: env.size,
        locale: env.locale,
        textScale: env.scale,
        settingsState: mixOnSettings(),
      );
      await settle(tester, () => session.collection != null);
      final AppLocalizations t = lookupAppLocalizations(env.locale);

      _clean(tester, 'capture');
      await tester.scrollUntilVisible(
        key('page-try-tips'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(key('page-try-tips'));
      await tester.pumpAndSettle();
      _clean(tester, 'capture with the tips open');

      await tester.scrollUntilVisible(
        key('page-try-camera'),
        -100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(key('page-try-camera'));
      await tester.pumpAndSettle();
      await tester.tap(key('page-try-camera'));
      await settle(tester, () => session.stage == PageTryStage.crop);
      await tester.pumpAndSettle();
      _clean(tester, 'crop');

      await tester.tap(key('page-try-continue'));
      await settle(tester, () => session.stage == PageTryStage.preview);
      await tester.pumpAndSettle();
      _clean(tester, 'preview');

      await tester.tap(key('page-try-start'));
      await settle(
        tester,
        () => session.stage == PageTryStage.paint && !session.loadingTiles,
      );
      await tester.pumpAndSettle();
      _clean(tester, 'paint');

      // Painting moves nothing: the page and its controls stay where they are.
      final Rect canvas = tester.getRect(key('page-try-canvas'));
      final Rect dock = tester.getRect(key('page-try-open-colours'));
      await tester.tapAt(canvasPoint(tester, session, 100, 240));
      await settle(tester, () => session.revision > 0);
      await tester.pumpAndSettle();
      expect(tester.getRect(key('page-try-canvas')), canvas);
      expect(tester.getRect(key('page-try-open-colours')), dock);

      // A view on moves nothing either.
      await tester.tap(key('page-try-view-open'));
      await tester.pumpAndSettle();
      _clean(tester, 'view sheet');
      await tester.tap(key('page-try-view-values'));
      await settle(tester, () => session.view.values && !session.loadingTiles);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(t.commonClose));
      await tester.pumpAndSettle();
      expect(tester.getRect(key('page-try-canvas')), canvas);
      expect(tester.getRect(key('page-try-open-colours')), dock);
      expect(key('page-try-view-badge'), findsOneWidget);

      final colours = key('page-try-open-colours');
      await tester.ensureVisible(colours);
      await tester.pumpAndSettle();
      await tester.tap(colours);
      await tester.pumpAndSettle();
      expect(find.text(t.pageTryColours), findsAtLeastNWidgets(2));
      _clean(tester, 'colour sheet');
    });
  }
}
