import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/share/share_sink.dart';

import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';
import 'chart_card_support.dart';

/// A share sheet that stays open until [close] is called.
class _OpenSheet extends FakeShareSink {
  Completer<void> _sheet = Completer<void>();
  int opened = 0;

  void close() {
    _sheet.complete();
    _sheet = Completer<void>();
  }

  @override
  Future<void> shareImages(
    List<ShareImage> images, {
    String? subject,
    Rect? origin,
  }) {
    opened++;
    return _sheet.future;
  }

  @override
  Future<void> shareFile(
    Uint8List bytes, {
    required String name,
    required String mimeType,
    String? subject,
    Rect? origin,
  }) {
    opened++;
    return _sheet.future;
  }
}

void main() {
  setUpAll(loadAppFonts);

  for (final bool sheet in <bool>[false, true]) {
    testWidgets(
      'the button is free once the file is with the share sheet, and a second '
      'share does not start: ${sheet ? 'one sheet' : 'detailed'}',
      (WidgetTester tester) async {
        final _OpenSheet sink = _OpenSheet();
        await pumpCollection(tester, sink);
        await tapOn(tester, byName('collection-chart'));
        if (sheet) {
          await tapOn(tester, find.text(l10n.collectionChartOneSheet));
        }
        await tester.ensureVisible(byName('collection-chart-share'));
        await tester.pumpAndSettle();
        await tester.tap(byName('collection-chart-share'));
        await tester.pump();
        await until(tester, () => sink.opened > 0);

        expect(shareButton(tester).loading, isFalse);
        expect(find.text(l10n.collectionChartPreparing), findsNothing);
        expect(find.text(l10n.collectionChartCreate), findsOneWidget);

        // The sheet is still open: a tap starts nothing.
        await tester.tap(byName('collection-chart-share'));
        await tester.pump();
        await until(tester, () => sink.opened > 1 || true);
        expect(sink.opened, 1);
        expect(shareButton(tester).loading, isFalse);

        // Closed: the next tap shares again.
        sink.close();
        await tester.pump();
        await tester.tap(byName('collection-chart-share'));
        await tester.pump();
        await until(tester, () => sink.opened > 1);
        expect(sink.opened, 2);
        sink.close();
        await tester.pump();
      },
    );
  }
}
