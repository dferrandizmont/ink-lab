import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/settings/dialogs.dart';

void main() {
  for (final String scenario in <String>['tab', 'pop', 'current']) {
    testWidgets('pending notice: $scenario', (WidgetTester tester) async {
      final Completer<void> pending = Completer<void>();
      int selected = 0;
      late StateSetter update;
      Widget action(BuildContext context) => TextButton(
        onPressed: () async {
          final NoticeTarget target = NoticeTarget(context);
          await pending.future;
          if (target.isCurrent) showMessage(context, 'completed');
        },
        child: const Text('start'),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              update = setState;
              return Scaffold(
                body: IndexedStack(
                  index: selected,
                  children: <Widget>[
                    NoticeTab(
                      isVisible: () => selected == 0,
                      child: Builder(builder: action),
                    ),
                    const Text('other tab'),
                  ],
                ),
                floatingActionButton: Builder(
                  builder: (BuildContext context) => FloatingActionButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (BuildContext context) =>
                            Scaffold(body: Builder(builder: action)),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
      if (scenario == 'pop') {
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('start').last);
      if (scenario == 'tab') {
        update(() => selected = 1);
        await tester.pump();
      } else if (scenario == 'pop') {
        await tester.binding.handlePopRoute();
        await tester.pump();
      }
      pending.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text('completed'),
        scenario == 'current' ? findsOneWidget : findsNothing,
      );
    });
  }
}
