import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_search_field.dart';

import '../support/l10n.dart';

/// The placeholder of the search field shrinks to stay on one line, but never
/// below about 11 lp as drawn: past that it is cut with an ellipsis.

const String _hint = 'Code, name, hex or the old code of a marker';

Future<RenderParagraph> _hintOf(
  WidgetTester tester, {
  required double width,
  required double scale,
}) async {
  tester.view.physicalSize = const Size(600, 400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: const InkSearchField(hintText: _hint),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.renderObject<RenderParagraph>(find.text(_hint));
}

void main() {
  setUpAll(loadAppFonts);

  for (final double scale in <double>[1.0, 1.5, 3.12]) {
    for (final double width in <double>[120, 180, 260]) {
      testWidgets('the placeholder never draws below 11 lp (field $width, '
          'x$scale)', (WidgetTester tester) async {
        final RenderParagraph hint = await _hintOf(
          tester,
          width: width,
          scale: scale,
        );
        final double drawn = hint.textScaler.scale(hint.text.style!.fontSize!);
        expect(drawn, greaterThanOrEqualTo(11 - 0.01));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('a placeholder that fits keeps the field size', (
    WidgetTester tester,
  ) async {
    final RenderParagraph hint = await _hintOf(tester, width: 560, scale: 1);
    expect(hint.text.style!.fontSize, 16);
  });
}
