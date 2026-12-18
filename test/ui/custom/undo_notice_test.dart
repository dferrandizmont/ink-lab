import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/data/custom_marker_service.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/custom/custom_widgets.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/l10n.dart';
import 'custom_ui_support.dart';

void main() {
  tearDown(tearDownCustom);

  testWidgets('the Undo notice closes when another page opens, and its '
      'button is not pressed from there', (tester) async {
    int pressed = 0;
    final CustomHarness h = await CustomHarness.pump(
      tester,
      Builder(
        builder: (BuildContext context) => Column(
          children: <Widget>[
            InkButton(
              key: const ValueKey<String>('delete'),
              label: 'delete',
              onPressed: () async {
                final ScaffoldMessengerState messenger = ScaffoldMessenger.of(
                  context,
                );
                final AppScope scope = AppScope.of(context);
                final CustomDeleteResult result = await scope.customService
                    .deleteMarkers(<String>{'A1'});
                showCustomUndoNotice(
                  messenger,
                  scope.customService,
                  message: 'A1 deleted',
                  undoLabel: l10n.paletteUndoButton,
                  undo: result.undo,
                );
              },
            ),
            InkButton(
              key: const ValueKey<String>('next'),
              label: 'next',
              onPressed: () => pushCustomPage<void>(
                context,
                Scaffold(
                  body: Align(
                    alignment: Alignment.bottomCenter,
                    child: InkButton(
                      key: const ValueKey<String>('read'),
                      label: 'read',
                      expand: true,
                      onPressed: () => pressed++,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      catalog: seedCatalog(
        <CustomMarkerSet>[
          seedSet('sone00001', 'Set one', <String>['A1', 'A2']),
        ],
        <CustomMarker>[
          seedMarker('A1', hex: 'aa0000'),
          seedMarker('A2', hex: '00aa00'),
        ],
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('delete')));
    await tester.pumpAndSettle();
    expect(find.text('A1 deleted'), findsOneWidget);
    expect(h.catalog.markers.containsKey('A1'), isFalse);

    await tester.tap(find.byKey(const ValueKey<String>('next')));
    await tester.pumpAndSettle();
    // The notice stayed with the page it came from.
    expect(find.text('A1 deleted'), findsNothing);
    expect(find.text(l10n.paletteUndoButton), findsNothing);
    await tester.tap(find.byKey(const ValueKey<String>('read')));
    await tester.pumpAndSettle();
    expect(pressed, 1);
    // Nothing was undone from the other page.
    expect(h.catalog.markers.containsKey('A1'), isFalse);
  });
}
