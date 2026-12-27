import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/core/white_balance.dart';
import 'package:ink_lab/ui/pages/custom/chart_tap_page.dart';
import 'package:ink_lab/ui/pages/custom/chart_tap_session.dart';
import 'package:ink_lab/ui/pages/match/color_sampling.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/l10n.dart';
import '../../support/maker_chart.dart';
import 'custom_ui_support.dart';

// Method B (spec §4.8): tap each swatch in a photo of a maker's chart. The
// colour is read where the finger lifts, one assignment per gesture, from a
// square wholly inside the photo; Save asks before replacing a colour and can
// be undone.

const List<String> _swatches = <String>[
  'e63946', // B1
  '457b9d', // B2
  '2a9d8f', // B3, already has a colour
  'f4a261', // B4
  '6d597a', // B5
  '1d3557', // B6
];

CustomCatalog _catalog() => seedCatalog(
  <CustomMarkerSet>[
    seedSet('sbox00001', 'Maker 6', <String>[
      'B1',
      'B2',
      'B3',
      'B4',
      'B5',
      'B6',
    ]),
  ],
  <CustomMarker>[
    seedMarker('B1', name: 'Red'),
    seedMarker('B2', name: 'Blue'),
    seedMarker('B3', hex: 'aaaaaa', name: 'Teal'),
    seedMarker('B4', name: 'Orange'),
    seedMarker('B5'),
    seedMarker('B6'),
  ],
);

Finder _key(String key) => find.byKey(ValueKey<String>(key));

String _shown(String hex) => '#${hex.toUpperCase()}';

class _Picker implements ImagePickerService {
  _Picker(this.bytes);

  final Uint8List bytes;
  int calls = 0;

  @override
  Future<PhotoPickResult> pick(PhotoSource source) async {
    calls++;
    return PhotoPicked(bytes);
  }
}

/// The page, opened from a button, with the photo of [chart] ready to tap.
Future<CustomHarness> _pumpTap(
  WidgetTester tester, {
  MakerChart? chart,
  CustomCatalog? catalog,
  Size size = const Size(390, 844),
  bool open = true,
}) async {
  final MakerChart made = chart ?? MakerChart.make(_swatches);
  final _Picker picker = _Picker(made.png);
  final CustomHarness h = await CustomHarness.pump(
    tester,
    Launcher(
      onOpen: (BuildContext c) =>
          ChartTapPage.open(c, 'sbox00001', imagePicker: picker),
    ),
    catalog: catalog ?? _catalog(),
    size: size,
  );
  await tester.tap(_key('launch'));
  await tester.pumpAndSettle();
  if (open) {
    await tester.tap(_key('chart-tap-gallery'));
    await tester.pump();
    await _settle(tester, () => _key('chart-tap-photo').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
  }
  return h;
}

Future<void> _settle(
  WidgetTester tester,
  bool Function() done, {
  int tries = 400,
}) async {
  for (int i = 0; i < tries && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'it did not settle in time');
}

/// The screen point of [fraction] of the 600 x 400 photo (turned by [turns]).
Offset _at(
  WidgetTester tester,
  double fx,
  double fy, {
  int turns = 0,
  double aspect = 1.5,
}) {
  final Rect bounds = tester.getRect(_key('chart-tap-photo'));
  final Rect fitted = containRect(
    bounds.size,
    turns.isOdd ? 1 / aspect : aspect,
  );
  final Offset turned = switch (turns % 4) {
    1 => Offset(1 - fy, fx),
    2 => Offset(1 - fx, 1 - fy),
    3 => Offset(fy, 1 - fx),
    _ => Offset(fx, fy),
  };
  return bounds.topLeft +
      fitted.topLeft +
      Offset(turned.dx * fitted.width, turned.dy * fitted.height);
}

Offset _swatch(WidgetTester tester, MakerChart chart, int i, {int turns = 0}) {
  final c = chart.centre(i);
  return _at(tester, c.x, c.y, turns: turns);
}

void main() {
  tearDown(tearDownCustom);

  final MakerChart chart = MakerChart.make(_swatches);

  for (final (label, pigment, hex) in [
    ('initial', '0', null),
    ('revisit', '0', 'cc2222'),
    ('blender only', null, null),
  ]) {
    testWidgets('$label chart tap leaves the blender out of its targets', (
      tester,
    ) async {
      await _pumpTap(
        tester,
        catalog: seedCatalog(
          [
            seedSet('sbox00001', 'Maker', ['OH0', ?pigment]),
          ],
          [
            seedMarker('OH0', hex: 'ffffff', blender: true),
            if (pigment != null) seedMarker(pigment, hex: hex),
          ],
        ),
      );
      if (pigment == null) {
        expect(find.text(l10n.chartTapAllDone), findsOneWidget);
        expect(
          tester.widget<InkButton>(_key('chart-tap-choose')).onPressed,
          isNull,
        );
        await tester.tapAt(_swatch(tester, chart, 0));
        await tester.pumpAndSettle();
        expect(find.text(l10n.chartReadSave(0)), findsOneWidget);
        return;
      }
      expect(find.text(l10n.chartTapNext(pigment)), findsOneWidget);
      await tester.tap(_key('chart-tap-choose'));
      await tester.pumpAndSettle();
      expect(_key('chart-tap-code-OH0'), findsNothing);
      expect(_key('chart-tap-code-$pigment'), findsOneWidget);
    });
  }

  testWidgets('a tap on a swatch gives its colour to the next marker without '
      'one, and moves on', (tester) async {
    await _pumpTap(tester);
    expect(find.text(l10n.chartTapNext('B1')), findsOneWidget);
    expect(find.text(l10n.chartReadSave(0)), findsOneWidget);

    await tester.tapAt(_swatch(tester, chart, 0));
    await tester.pump();
    await tester.pump();
    expect(
      find.text(l10n.chartTapLast('B1', _shown(_swatches[0]))),
      findsOneWidget,
    );
    // B2 is next; B3 has a colour, so after B2 comes B4.
    expect(find.text(l10n.chartTapNext('B2')), findsOneWidget);
    expect(find.text(l10n.chartReadSave(1)), findsOneWidget);

    await tester.tapAt(_swatch(tester, chart, 1));
    await tester.pump();
    expect(find.text(l10n.chartTapNext('B4')), findsOneWidget);
    expect(find.text(l10n.chartReadSave(2)), findsOneWidget);
  });

  testWidgets('a tap whose square is not inside the photo gives nothing, '
      'and says why', (tester) async {
    await _pumpTap(tester);
    // On the very edge of the photo: the square would leave it.
    await tester.tapAt(_at(tester, 0.001, 0.5));
    await tester.pump();
    await tester.pump();
    expect(find.text(l10n.chartTapOutside), findsOneWidget);
    expect(find.text(l10n.chartTapNext('B1')), findsOneWidget);
    expect(find.text(l10n.chartReadSave(0)), findsOneWidget);

    // A tap beside the photo (the dark margin around it) is not a tap on it.
    final Rect bounds = tester.getRect(_key('chart-tap-photo'));
    await tester.tapAt(bounds.topLeft + const Offset(1, 1));
    await tester.pump();
    expect(find.text(l10n.chartReadSave(0)), findsOneWidget);

    // The next good tap clears the message and assigns.
    await tester.tapAt(_swatch(tester, chart, 0));
    await tester.pump();
    expect(find.text(l10n.chartTapOutside), findsNothing);
    expect(find.text(l10n.chartReadSave(1)), findsOneWidget);
  });

  testWidgets('a drag only previews: lifting the finger assigns, once, from '
      'where it lifted', (tester) async {
    await _pumpTap(tester);
    final TestGesture g = await tester.startGesture(_swatch(tester, chart, 0));
    // Over three swatches, then back on the fifth.
    for (final int i in <int>[1, 2, 3]) {
      await g.moveTo(_swatch(tester, chart, i));
      await tester.pump();
      await tester.pump();
      expect(find.text(l10n.chartReadSave(0)), findsOneWidget);
    }
    await g.moveTo(_swatch(tester, chart, 4));
    await tester.pump();
    expect(find.text(l10n.chartReadSave(0)), findsOneWidget);
    await g.up();
    await tester.pump();
    await tester.pump();
    expect(find.text(l10n.chartReadSave(1)), findsOneWidget);
    // B1 got the colour of the fifth swatch, where the finger lifted.
    expect(
      find.text(l10n.chartTapLast('B1', _shown(_swatches[4]))),
      findsOneWidget,
    );
    expect(find.text(l10n.chartTapNext('B2')), findsOneWidget);
  });

  testWidgets('a rotated photo is read where the finger is', (tester) async {
    await _pumpTap(tester);
    await tester.tap(_key('chart-tap-turn-right'));
    await tester.pumpAndSettle();
    await tester.tapAt(_swatch(tester, chart, 3, turns: 1));
    await tester.pump();
    expect(
      find.text(l10n.chartTapLast('B1', _shown(_swatches[3]))),
      findsOneWidget,
    );
    await tester.tap(_key('chart-tap-turn-left'));
    await tester.tap(_key('chart-tap-turn-left'));
    await tester.pumpAndSettle();
    await tester.tapAt(_swatch(tester, chart, 5, turns: 3));
    await tester.pump();
    expect(
      find.text(l10n.chartTapLast('B2', _shown(_swatches[5]))),
      findsOneWidget,
    );
  });

  testWidgets('Undo takes back the last assignment and makes its marker the '
      'next one again', (tester) async {
    await _pumpTap(tester);
    await tester.tapAt(_swatch(tester, chart, 0));
    await tester.pump();
    await tester.tapAt(_swatch(tester, chart, 1));
    await tester.pump();
    expect(find.text(l10n.chartReadSave(2)), findsOneWidget);
    await tester.tap(_key('chart-tap-undo'));
    await tester.pump();
    expect(find.text(l10n.chartReadSave(1)), findsOneWidget);
    expect(find.text(l10n.chartTapNext('B2')), findsOneWidget);
    expect(
      find.text(l10n.chartTapLast('B1', _shown(_swatches[0]))),
      findsOneWidget,
    );
    await tester.tap(_key('chart-tap-undo'));
    await tester.pump();
    expect(find.text(l10n.chartReadSave(0)), findsOneWidget);
    expect(find.text(l10n.chartTapNext('B1')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('chart-tap-last')), findsNothing);
  });

  testWidgets('Skip moves to the next marker and comes back to the one left', (
    tester,
  ) async {
    await _pumpTap(tester);
    await tester.tap(_key('chart-tap-skip'));
    await tester.pump();
    expect(find.text(l10n.chartTapNext('B2')), findsOneWidget);
    await tester.tapAt(_swatch(tester, chart, 1));
    await tester.pump();
    // B3 has a colour: B4, B5, B6, and B1 last.
    for (final String code in <String>['B4', 'B5', 'B6', 'B1']) {
      expect(find.text(l10n.chartTapNext(code)), findsOneWidget);
      await tester.tapAt(_swatch(tester, chart, 0));
      await tester.pump();
    }
    expect(find.text(l10n.chartTapDone), findsWidgets);
    expect(find.text(l10n.chartReadSave(5)), findsOneWidget);
  });

  testWidgets('Choose code picks any marker, searchable by code and name', (
    tester,
  ) async {
    await _pumpTap(tester);
    await tester.tap(_key('chart-tap-choose'));
    await tester.pumpAndSettle();
    expect(_key('chart-tap-code-B5'), findsOneWidget);
    await tester.enterText(_key('chart-tap-search').first, 'orange');
    await tester.pumpAndSettle();
    expect(_key('chart-tap-code-B4'), findsOneWidget);
    expect(_key('chart-tap-code-B5'), findsNothing);
    await tester.enterText(_key('chart-tap-search').first, 'zzz');
    await tester.pumpAndSettle();
    expect(find.text(l10n.chartTapNoMatch), findsOneWidget);
    await tester.enterText(_key('chart-tap-search').first, 'b5');
    await tester.pumpAndSettle();
    await tester.tap(_key('chart-tap-code-B5'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.chartTapNext('B5')), findsOneWidget);
    await tester.tapAt(_swatch(tester, chart, 4));
    await tester.pump();
    expect(
      find.text(l10n.chartTapLast('B5', _shown(_swatches[4]))),
      findsOneWidget,
    );
  });

  testWidgets('Save writes the colours as photo readings, and Undo takes '
      'them back', (tester) async {
    final CustomHarness h = await _pumpTap(tester);
    await tester.tapAt(_swatch(tester, chart, 0));
    await tester.pump();
    await tester.tapAt(_swatch(tester, chart, 1));
    await tester.pump();
    await tester.tap(_key('chart-tap-save'));
    await tester.pump();
    await _settle(tester, () => h.catalog.markers['B2']!.hasColor);
    await tester.pumpAndSettle();
    expect(h.catalog.markers['B1']!.hex, _swatches[0]);
    expect(h.catalog.markers['B2']!.hex, _swatches[1]);
    expect(h.catalog.markers['B1']!.source, CustomColorSource.photo);
    expect(find.text(l10n.chartReadSaved(2)), findsOneWidget);
    // The visit goes on with what is left; nothing is waiting to be saved.
    expect(find.text(l10n.chartTapNext('B4')), findsOneWidget);
    expect(find.text(l10n.chartReadSave(0)), findsOneWidget);

    await tester.tap(find.text(l10n.paletteUndoButton).last);
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pumpAndSettle();
    expect(h.catalog.markers['B1']!.hasColor, isFalse);
    expect(h.catalog.markers['B2']!.hasColor, isFalse);
    expect(h.catalog.markers['B3']!.hex, 'aaaaaa');
  });

  testWidgets('after Save the notice slot says what is saved and the visit '
      'goes on', (tester) async {
    final CustomHarness h = await _pumpTap(tester);
    await tester.tapAt(_swatch(tester, chart, 0));
    await tester.pump();
    await tester.tapAt(_swatch(tester, chart, 1));
    await tester.pump();
    await tester.tap(_key('chart-tap-save'));
    await tester.pump();
    await _settle(tester, () => h.catalog.markers['B2']!.hasColor);
    await tester.pumpAndSettle();
    final String notice = tester.widget<Text>(_key('chart-tap-notice')).data!;
    expect(notice, startsWith(l10n.chartReadSaved(2)));
    expect(notice, contains(l10n.chartTapHint('B4')));
  });

  testWidgets('saving the last markers without a colour leaves for the set '
      'page', (tester) async {
    final CustomHarness h = await _pumpTap(tester);
    for (final int i in <int>[0, 1, 3, 4, 5]) {
      await tester.tapAt(_swatch(tester, chart, i));
      await tester.pump();
    }
    expect(find.text(l10n.chartReadSave(5)), findsOneWidget);
    await tester.tap(_key('chart-tap-save'));
    await tester.pump();
    await _settle(tester, () => h.catalog.markers['B6']!.hasColor);
    await tester.pumpAndSettle();
    expect(find.byType(ChartTapPage), findsNothing);
    // The notice, with its Undo, stays on the page it left for.
    expect(find.text(l10n.chartReadSaved(5)), findsOneWidget);
  });

  testWidgets('the loupe goes when the finger lifts', (tester) async {
    await _pumpTap(tester);
    final Finder loupe = _key('photo-sample-loupe');
    final TestGesture g = await tester.startGesture(_swatch(tester, chart, 0));
    await g.moveTo(_swatch(tester, chart, 1));
    await tester.pump();
    await tester.pump();
    expect(loupe, findsOneWidget);
    await g.up();
    await tester.pumpAndSettle();
    expect(loupe, findsNothing);
  });

  group('a colour the marker already has', () {
    Future<CustomHarness> assignB3(WidgetTester tester) async {
      final CustomHarness h = await _pumpTap(tester);
      await tester.tap(_key('chart-tap-choose'));
      await tester.pumpAndSettle();
      await tester.tap(_key('chart-tap-code-B3'));
      await tester.pumpAndSettle();
      // The dock says what it would replace.
      expect(find.textContaining(l10n.chartTapReplaces('#AAAAAA')), findsOne);
      await tester.tapAt(_swatch(tester, chart, 2));
      await tester.pump();
      // B3 given; the next marker without a colour is B4.
      expect(find.text(l10n.chartTapNext('B4')), findsOneWidget);
      await tester.tapAt(_swatch(tester, chart, 0));
      await tester.pump();
      return h;
    }

    testWidgets('asks first; Replace writes over it', (tester) async {
      final CustomHarness h = await assignB3(tester);
      await tester.tap(_key('chart-tap-save'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.chartReadReplaceTitle(1)), findsOneWidget);
      await tester.tap(_key('chart-replace-confirm'));
      await tester.pump();
      await _settle(tester, () => h.catalog.markers['B3']!.hex != 'aaaaaa');
      await tester.pumpAndSettle();
      expect(h.catalog.markers['B3']!.hex, _swatches[2]);
      expect(h.catalog.markers['B4']!.hex, _swatches[0]);
    });

    testWidgets('asks first; Keep mine keeps it and saves the others', (
      tester,
    ) async {
      final CustomHarness h = await assignB3(tester);
      await tester.tap(_key('chart-tap-save'));
      await tester.pumpAndSettle();
      await tester.tap(_key('chart-replace-keep'));
      await tester.pump();
      await _settle(tester, () => h.catalog.markers['B4']!.hasColor);
      await tester.pumpAndSettle();
      expect(h.catalog.markers['B3']!.hex, 'aaaaaa');
      expect(h.catalog.markers['B4']!.hex, _swatches[0]);
    });

    testWidgets('dismissing the question saves nothing', (tester) async {
      final CustomHarness h = await assignB3(tester);
      await tester.tap(_key('chart-tap-save'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(h.catalog.markers['B4']!.hasColor, isFalse);
      expect(h.catalog.markers['B3']!.hex, 'aaaaaa');
      expect(find.text(l10n.chartReadSave(2)), findsOneWidget);
    });
  });

  testWidgets('leaving with colours not saved asks, and Stay keeps them', (
    tester,
  ) async {
    final CustomHarness h = await _pumpTap(tester);
    await tester.tapAt(_swatch(tester, chart, 0));
    await tester.pump();
    final NavigatorState nav = tester.state(find.byType(Navigator).first);
    unawaited(nav.maybePop());
    await tester.pumpAndSettle();
    expect(find.text(l10n.chartReadDiscardTitle), findsOneWidget);
    await tester.tap(_key('chart-discard-stay'));
    await tester.pumpAndSettle();
    expect(find.byType(ChartTapPage), findsOneWidget);
    expect(find.text(l10n.chartReadSave(1)), findsOneWidget);

    unawaited(nav.maybePop());
    await tester.pumpAndSettle();
    await tester.tap(_key('chart-discard-confirm'));
    await tester.pumpAndSettle();
    expect(find.byType(ChartTapPage), findsNothing);
    expect(h.catalog.markers['B1']!.hasColor, isFalse);
  });

  testWidgets('leaving with nothing to save asks nothing', (tester) async {
    await _pumpTap(tester);
    final NavigatorState nav = tester.state(find.byType(Navigator).first);
    unawaited(nav.maybePop());
    await tester.pumpAndSettle();
    expect(find.text(l10n.chartReadDiscardTitle), findsNothing);
    expect(find.byType(ChartTapPage), findsNothing);
  });

  testWidgets('Another photo keeps the colours given so far', (tester) async {
    await _pumpTap(tester);
    await tester.tapAt(_swatch(tester, chart, 0));
    await tester.pump();
    await tester.tap(_key('chart-tap-other-photo'));
    await tester.pumpAndSettle();
    expect(_key('chart-tap-pick'), findsOneWidget);
    expect(find.text(l10n.chartReadSave(1)), findsOneWidget);
    await tester.tap(_key('chart-tap-gallery'));
    await tester.pump();
    await _settle(tester, () => _key('chart-tap-photo').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(find.text(l10n.chartTapNext('B2')), findsOneWidget);
    expect(find.text(l10n.chartReadSave(1)), findsOneWidget);
  });

  testWidgets('with the paper chosen as white, the colour is corrected like '
      'Match does', (tester) async {
    final MakerChart warm = MakerChart.make(_swatches, paper: 'e6dcc8');
    await _pumpTap(tester, chart: warm);
    await tester.tap(_key('chart-tap-white'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.matchWhiteBalanceHint), findsOneWidget);
    // On the paper, between two swatches.
    await tester.tapAt(_at(tester, 1 / 3, 0.05));
    await tester.pumpAndSettle();
    expect(find.text(l10n.matchWhiteBalanceHint), findsNothing);
    final WhiteBalance balance = (WhiteBalanceFit.fromReference(
      0xffe6dcc8,
    ) as WhiteBalanceApplied).balance;
    final String expected = balance
        .apply(0xff000000 | int.parse(_swatches[0], radix: 16))
        .toRadixString(16)
        .padLeft(8, '0')
        .substring(2);
    await tester.tapAt(_swatch(tester, warm, 0));
    await tester.pump();
    expect(expected, isNot(_swatches[0]));
    expect(
      find.text(l10n.chartTapLast('B1', _shown(expected))),
      findsOneWidget,
    );
  });

  test('the sampler refuses a square that would leave the photo', () {
    final Uint8List rgba = Uint8List(100 * 100 * 4)
      ..fillRange(0, 100 * 100 * 4, 200);
    final SampledImage image = SampledImage(
      width: 100,
      height: 100,
      rgba: rgba,
    );
    expect(sampleChartTap(image, const Offset(0.5, 0.5)), 'c8c8c8');
    expect(sampleChartTap(image, const Offset(0, 0.5)), isNull);
    expect(sampleChartTap(image, const Offset(1, 0.5)), isNull);
    expect(sampleChartTap(image, const Offset(0.5, 0)), isNull);
    expect(sampleChartTap(image, const Offset(0.5, 1)), isNull);
  });

  group('the session', () {
    ChartTapSession session() => ChartTapSession(
      order: <String>['A', 'B', 'C', 'D'],
      todo: <String>['A', 'C', 'D'],
    );
    bool none(String _) => false;

    test('moves through the codes to do, in set order', () {
      final ChartTapSession s = session();
      expect(s.current, 'A');
      s.assign('111111', none);
      expect(s.current, 'C');
      s.assign('222222', none);
      s.assign('333333', none);
      expect(s.current, isNull);
      expect(s.pending.keys, <String>['A', 'C', 'D']);
      expect(s.last, (code: 'D', hex: '333333'));
    });

    test('Undo walks back, also over a colour given twice', () {
      final ChartTapSession s = session();
      s.assign('111111', none);
      s.choose('A');
      s.assign('222222', none);
      expect(s.pending['A'], '222222');
      expect(s.undo(), 'A');
      expect(s.pending['A'], '111111');
      expect(s.undo(), 'A');
      expect(s.pending, isEmpty);
      expect(s.undo(), isNull);
    });

    test('after saving, only what still has no colour is left', () {
      final ChartTapSession s = session();
      s.assign('111111', none);
      s.assign('222222', none);
      s.saveDone(<String>['A', 'C'], (String c) => c == 'A' || c == 'C');
      expect(s.pending, isEmpty);
      expect(s.canUndo, isFalse);
      expect(s.current, 'D');
    });
  });
}
