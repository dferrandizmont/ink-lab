import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/ideas/ideas_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_chip.dart';

import '../support/l10n.dart';
import 'ideas/ideas_test_support.dart';

Widget _row({
  required bool fadeEnds,
  int chips = 6,
  double width = 220,
  TextDirection? direction,
  bool dark = false,
  bool noAnimations = false,
  double textScale = 1,
  Key? boundaryKey,
  List<String>? labels,
  void Function(int)? onTap,
}) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: testLocalizationsDelegates,
  supportedLocales: testSupportedLocales,
  theme: dark ? AppTheme.dark() : AppTheme.light(),
  builder: (BuildContext context, Widget? child) {
    Widget app = MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: noAnimations,
        textScaler: TextScaler.linear(textScale),
      ),
      child: child!,
    );
    if (direction != null) {
      app = Directionality(textDirection: direction, child: app);
    }
    return app;
  },
  home: Scaffold(
    body: RepaintBoundary(
      key: boundaryKey,
      child: SizedBox(
        width: width,
        child: InkChipRow(
          fadeEnds: fadeEnds,
          children: <Widget>[
            for (int i = 0; i < (labels?.length ?? chips); i++)
              InkChip(
                label: labels?[i] ?? 'Chip number $i',
                selected: false,
                onSelected: (_) => onTap?.call(i),
              ),
          ],
        ),
      ),
    ),
  ),
);

Finder _fade() => find.descendant(
  of: find.byType(InkChipRow),
  matching: find.byType(ShaderMask),
);

void main() {
  setUpAll(loadAppFonts);

  testWidgets('a scrolling chip row can fade its ends to show there is more', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_row(fadeEnds: true));
    await tester.pumpAndSettle();
    expect(_fade(), findsOneWidget);

    // Scrolling to the far end and back does not throw (the fade follows).
    await tester.drag(find.byType(InkChipRow), const Offset(-2000, 0));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(InkChipRow), const Offset(2000, 0));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the fade is opt-in: a plain row has none', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_row(fadeEnds: false));
    await tester.pumpAndSettle();
    expect(_fade(), findsNothing);
  });

  testWidgets('the idea categories row fades its end on a phone', (
    WidgetTester tester,
  ) async {
    await pumpIdeas(tester, size: const Size(360, 740));
    final Finder row = find.descendant(
      of: find.byType(IdeasPage),
      matching: find.byType(InkChipRow),
    );
    expect(row, findsWidgets);
    expect(
      find.descendant(of: row.first, matching: find.byType(ShaderMask)),
      findsOneWidget,
    );
  });

  double hint(WidgetTester tester, Key key) =>
      tester.widget<AnimatedOpacity>(find.byKey(key)).opacity;

  testWidgets('a row that overflows shows the chevron at its end only', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_row(fadeEnds: true));
    await tester.pumpAndSettle();
    expect(hint(tester, chipRowHintEndKey), 1);
    expect(hint(tester, chipRowHintStartKey), 0);
  });

  testWidgets('a row that fits shows no chevron', (WidgetTester tester) async {
    await tester.pumpWidget(_row(fadeEnds: true, chips: 1, width: 360));
    await tester.pumpAndSettle();
    expect(hint(tester, chipRowHintEndKey), 0);
    expect(hint(tester, chipRowHintStartKey), 0);
  });

  testWidgets('scrolled to the end, the chevron moves to the start', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_row(fadeEnds: true));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(InkChipRow), const Offset(-2000, 0));
    await tester.pumpAndSettle();
    expect(hint(tester, chipRowHintEndKey), 0);
    expect(hint(tester, chipRowHintStartKey), 1);

    await tester.drag(find.byType(InkChipRow), const Offset(2000, 0));
    await tester.pumpAndSettle();
    expect(hint(tester, chipRowHintEndKey), 1);
    expect(hint(tester, chipRowHintStartKey), 0);
  });

  bool flipped(WidgetTester tester, Key key) {
    final Transform t = tester.widget<Transform>(
      find.descendant(of: find.byKey(key), matching: find.byType(Transform)),
    );
    return t.transform.storage[0] == -1;
  }

  testWidgets('left to right: end chevron at the right edge, pointing right', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_row(fadeEnds: true));
    await tester.pumpAndSettle();
    final Rect row = tester.getRect(find.byType(InkChipRow));
    final Rect end = tester.getRect(find.byKey(chipRowHintEndKey));
    final Rect start = tester.getRect(find.byKey(chipRowHintStartKey));
    expect(row.right - end.right, 6);
    expect(start.left - row.left, 6);
    expect(
      find.descendant(
        of: find.byKey(chipRowHintEndKey),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
    expect(flipped(tester, chipRowHintStartKey), isTrue);
  });

  testWidgets('right to left mirrors the chevrons: sides and direction', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_row(fadeEnds: true, direction: TextDirection.rtl));
    await tester.pumpAndSettle();
    final Rect row = tester.getRect(find.byType(InkChipRow));
    final Rect end = tester.getRect(find.byKey(chipRowHintEndKey));
    final Rect start = tester.getRect(find.byKey(chipRowHintStartKey));
    // The end of the row is on the left, the start on the right.
    expect(end.left - row.left, 6);
    expect(row.right - start.right, 6);
    // The end chevron points left (flipped), the start one right (not).
    expect(flipped(tester, chipRowHintEndKey), isTrue);
    expect(
      find.descendant(
        of: find.byKey(chipRowHintStartKey),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
    expect(hint(tester, chipRowHintEndKey), 1);
  });

  testWidgets('the hint takes no touches and is not announced', (
    WidgetTester tester,
  ) async {
    int? tapped;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        theme: AppTheme.light(),
        home: Scaffold(
          body: SizedBox(
            width: 220,
            child: InkChipRow(
              fadeEnds: true,
              children: <Widget>[
                for (int i = 0; i < 6; i++)
                  InkChip(
                    label: 'Chip number $i',
                    selected: false,
                    onSelected: (_) => tapped = i,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Finder hintBox = find.ancestor(
      of: find.byKey(chipRowHintEndKey),
      matching: find.byType(IgnorePointer),
    );
    expect(hintBox, findsWidgets);
    expect(
      find.ancestor(
        of: find.byKey(chipRowHintEndKey),
        matching: find.byType(ExcludeSemantics),
      ),
      findsWidgets,
    );
    // The chip under the end chevron takes no touch: the tap there reaches
    // nothing, a chip that shows still takes its tap.
    final Rect row = tester.getRect(find.byType(InkChipRow));
    await tester.tapAt(Offset(row.right - 14, row.center.dy));
    expect(tapped, isNull);
    await tester.tap(find.text('Chip number 0'));
    expect(tapped, 0);
  });

  testWidgets('a chip under a chevron takes no tap, and the row scrolls', (
    WidgetTester tester,
  ) async {
    final List<int> tapped = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        theme: AppTheme.light(),
        home: Scaffold(
          body: SizedBox(
            width: 220,
            child: InkChipRow(
              fadeEnds: true,
              children: <Widget>[
                for (int i = 0; i < 6; i++)
                  InkChip(
                    label: 'Chip number $i',
                    selected: false,
                    onSelected: (_) => tapped.add(i),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Rect row = tester.getRect(find.byType(InkChipRow));
    // A drag that starts on the dissolved chip scrolls the row.
    await tester.dragFrom(
      Offset(row.right - 14, row.center.dy),
      const Offset(-60, 0),
    );
    await tester.pumpAndSettle();
    expect(tapped, isEmpty);
    expect(hint(tester, chipRowHintStartKey), 1);
    // Under the start chevron the chip takes no tap either.
    await tester.tapAt(Offset(row.left + 14, row.center.dy));
    expect(tapped, isEmpty);
  });

  for (final bool dark in <bool>[false, true]) {
    testWidgets('the fade and chevron change no size (dark: $dark)', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(_row(fadeEnds: false, dark: dark));
      await tester.pumpAndSettle();
      final Size plain = tester.getSize(find.byType(InkChipRow));
      final Rect chip = tester.getRect(find.text('Chip number 0'));

      await tester.pumpWidget(_row(fadeEnds: true, dark: dark));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(InkChipRow)), plain);
      expect(tester.getRect(find.text('Chip number 0')), chip);

      await tester.drag(find.byType(InkChipRow), const Offset(-2000, 0));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(InkChipRow)), plain);
    });
  }

  testWidgets('a very narrow row keeps the fade but drops the chevrons', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_row(fadeEnds: true, width: 120));
    await tester.pumpAndSettle();
    expect(hint(tester, chipRowHintEndKey), 0);
    // Both edges active, scrolled to the middle.
    await tester.drag(find.byType(InkChipRow), const Offset(-60, 0));
    await tester.pumpAndSettle();
    expect(hint(tester, chipRowHintEndKey), 0);
    expect(hint(tester, chipRowHintStartKey), 0);
    expect(tester.takeException(), isNull);

    // A little wider, the clear zone holds the chevron again.
    await tester.pumpWidget(_row(fadeEnds: true, width: 140));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(InkChipRow), const Offset(-60, 0));
    await tester.pumpAndSettle();
    expect(hint(tester, chipRowHintEndKey), 1);
    expect(hint(tester, chipRowHintStartKey), 1);
  });

  testWidgets('shrinking to a narrow row hides the chevron at once', (
    WidgetTester tester,
  ) async {
    double painted(Key key) => tester
        .widget<FadeTransition>(
          find.descendant(
            of: find.byKey(key),
            matching: find.byType(FadeTransition),
          ),
        )
        .opacity
        .value;

    await tester.pumpWidget(_row(fadeEnds: true, width: 140));
    await tester.pumpAndSettle();
    expect(painted(chipRowHintEndKey), 1);

    await tester.pumpWidget(_row(fadeEnds: true, width: 90));
    await tester.pump();
    expect(painted(chipRowHintEndKey), 0);
    expect(tester.takeException(), isNull);
  });

  int nodes(SemanticsNode n) {
    int count = 1;
    n.visitChildren((SemanticsNode c) {
      count += nodes(c);
      return true;
    });
    return count;
  }

  testWidgets('the fade adds no semantics: labels, actions, nodes equal', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();

    Future<(int, List<(String, int)>)> snapshot(bool fade) async {
      await tester.pumpWidget(_row(fadeEnds: fade));
      await tester.pumpAndSettle();
      final List<(String, int)> chips = <(String, int)>[];
      for (int i = 0; i < 2; i++) {
        final SemanticsNode n = tester.getSemantics(
          find.text('Chip number $i'),
        );
        final SemanticsData d = n.getSemanticsData();
        chips.add((d.label, d.actions));
        expect(d.hasAction(SemanticsAction.tap), isTrue);
      }
      return (nodes(tester.getSemantics(find.byType(InkChipRow))), chips);
    }

    final (int, List<(String, int)>) plain = await snapshot(false);
    final (int, List<(String, int)>) faded = await snapshot(true);
    expect(faded.$1, plain.$1);
    expect(faded.$2, plain.$2);
    expect(faded.$2.first.$1, contains('Chip number 0'));
    handle.dispose();
  });

  testWidgets('content that shrinks after scrolling to the end hides both', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_row(fadeEnds: true));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(InkChipRow), const Offset(-2000, 0));
    await tester.pumpAndSettle();
    expect(hint(tester, chipRowHintStartKey), 1);

    await tester.pumpWidget(_row(fadeEnds: true, chips: 1));
    await tester.pumpAndSettle();
    expect(hint(tester, chipRowHintStartKey), 0);
    expect(hint(tester, chipRowHintEndKey), 0);
  });

  testWidgets('reduce motion switches the chevron without a fade', (
    WidgetTester tester,
  ) async {
    AnimatedOpacity end() =>
        tester.widget<AnimatedOpacity>(find.byKey(chipRowHintEndKey));

    await tester.pumpWidget(_row(fadeEnds: true));
    await tester.pumpAndSettle();
    expect(end().duration, const Duration(milliseconds: 150));

    await tester.pumpWidget(_row(fadeEnds: true, noAnimations: true));
    await tester.pumpAndSettle();
    expect(end().duration, Duration.zero);
    await tester.drag(find.byType(InkChipRow), const Offset(-2000, 0));
    await tester.pump();
    expect(end().opacity, 0);
    expect(end().duration, Duration.zero);
    expect(
      tester.widget<AnimatedOpacity>(find.byKey(chipRowHintStartKey)).opacity,
      1,
    );
  });

  testWidgets('a large text scale still shows the hint and moves nothing', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_row(fadeEnds: false, textScale: 2));
    await tester.pumpAndSettle();
    final Size plain = tester.getSize(find.byType(InkChipRow));
    final Rect chip = tester.getRect(find.text('Chip number 0'));

    await tester.pumpWidget(_row(fadeEnds: true, textScale: 2));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(InkChipRow)), plain);
    expect(tester.getRect(find.text('Chip number 0')), chip);
    expect(hint(tester, chipRowHintEndKey), 1);
    expect(tester.takeException(), isNull);
  });

  const List<String> longLabels = <String>[
    'Retos de color',
    'Défis de couleur en famille',
    'Zeichentechniken für Fortgeschrittene',
    'Idee del giorno con i pennarelli',
    'Desafios de cor com marcadores',
    'Una etiqueta tan larga que no cabe en la fila ni a un tamaño normal',
  ];

  group('a chip is never cut by the edge: it is whole or gone', () {
    for (final ({String name, double width, double scale, List<String>? labels})
        scenario
        in <({String name, double width, double scale, List<String>? labels})>[
          (name: 'short labels', width: 260, scale: 1, labels: null),
          (name: 'long labels', width: 300, scale: 1, labels: longLabels),
          (name: 'long labels, x2', width: 300, scale: 2, labels: longLabels),
          (name: 'long labels, x3', width: 360, scale: 3, labels: longLabels),
        ]) {
      for (final bool rtl in <bool>[false, true]) {
        testWidgets('${scenario.name}, at every scroll position (rtl: $rtl)', (
          WidgetTester tester,
        ) async {
          final GlobalKey boundary = GlobalKey();
          await tester.pumpWidget(
            _row(
              fadeEnds: true,
              width: scenario.width,
              textScale: scenario.scale,
              labels: scenario.labels,
              boundaryKey: boundary,
              direction: rtl ? TextDirection.rtl : null,
            ),
          );
          await tester.pumpAndSettle();
          final Rect row = tester.getRect(find.byType(InkChipRow));
          for (int step = 0; step < 22; step++) {
            final RenderRepaintBoundary box =
                boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final ui.Image image = (await tester.runAsync(
              () => box.toImage(),
            ))!;
            final ByteData data = (await tester.runAsync<ByteData?>(
              () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
            ))!;
            List<int> pixel(int x, int y) {
              final int at = (y * image.width + x) * 4;
              return <int>[
                data.getUint8(at),
                data.getUint8(at + 1),
                data.getUint8(at + 2),
              ];
            }

            final List<int> background = pixel(2, 1);
            bool inked(int x, int y) {
              final List<int> p = pixel(x, y);
              return (p[0] - background[0]).abs() > 3 ||
                  (p[1] - background[1]).abs() > 3 ||
                  (p[2] - background[2]).abs() > 3;
            }

            // The chevrons sit in the 30 dp at each end of the row: what is
            // painted there is not a chip.
            const double zone = 30;
            // Whether something is drawn in the columns [from, to] of the row,
            // on the lines of the chip's body, outside the chevron zones.
            bool drawn(double from, double to) {
              for (int x = from.floor(); x <= to.ceil(); x++) {
                if (x < zone || x >= image.width - zone) continue;
                for (int y = 4; y < image.height - 4; y += 3) {
                  if (inked(x, y)) return true;
                }
              }
              return false;
            }

            // When no chip is whole between the chevrons the one with most
            // of it showing is let through (partly dissolved), so that the
            // row is never left with nothing readable.
            final List<Rect> rects = <Rect>[
              for (final Element e in find.byType(InkChip).evaluate())
                tester.getRect(find.byWidget(e.widget)).shift(-row.topLeft),
            ];
            final bool anyWhole = rects.any(
              (Rect r) => r.left >= zone && r.right <= row.width - zone,
            );
            double shownOf(Rect r) =>
                math.min(r.right, row.width - zone) - math.max(r.left, zone);
            final Rect letThrough = rects.reduce(
              (Rect a, Rect b) => shownOf(a) >= shownOf(b) ? a : b,
            );
            for (final Element element in find.byType(InkChip).evaluate()) {
              // No chip is wider than the row between its two chevrons.
              expect(
                tester.getSize(find.byWidget(element.widget)).width,
                lessThanOrEqualTo(row.width - 2 * zone + 0.5),
                reason: 'a chip wider than the row',
              );
              final Rect chip = tester
                  .getRect(find.byWidget(element.widget))
                  .shift(-row.topLeft);
              final bool whole = chip.left >= 0 && chip.right <= row.width;
              if (whole) {
                // Its two edges are both there or both gone (judged where they
                // are clear of the chevrons).
                if (chip.left < zone || chip.right > row.width - zone) continue;
                final bool start = drawn(chip.left - 1, chip.left + 2);
                final bool end = drawn(chip.right - 3, chip.right + 1);
                expect(
                  start == end,
                  isTrue,
                  reason:
                      'step $step: a chip at ${chip.left}..${chip.right} '
                      'is half there',
                );
              } else if (anyWhole || chip != letThrough) {
                expect(
                  drawn(
                    chip.left.clamp(0, row.width),
                    chip.right.clamp(0, row.width),
                  ),
                  isFalse,
                  reason:
                      'step $step: a chip cut by the edge at '
                      '${chip.left}..${chip.right} shows',
                );
              }
            }
            await tester.drag(
              find.byType(InkChipRow),
              Offset(rtl ? 90 : -90, 0),
            );
            await tester.pumpAndSettle();
          }
          await tester.pumpWidget(const SizedBox());
        });
      }
    }
  });

  group('two chips each wider than half the row never leave it empty', () {
    // At a large text size a phone fits two chips of two lines, each wider
    // than half the row: with the gap between them near the middle, hiding
    // the cut chip at each edge would hide both.
    const List<String> wide = <String>[
      'Retos de color en familia',
      'Técnicas de dibujo para todos',
    ];

    for (final bool rtl in <bool>[false, true]) {
      for (final double scale in <double>[1.5, 2, 3]) {
        testWidgets('at every stop one chip shows (x$scale, rtl: $rtl)', (
          WidgetTester tester,
        ) async {
          final GlobalKey boundary = GlobalKey();
          await tester.pumpWidget(
            _row(
              fadeEnds: true,
              width: 360,
              textScale: scale,
              labels: wide,
              boundaryKey: boundary,
              direction: rtl ? TextDirection.rtl : null,
            ),
          );
          await tester.pumpAndSettle();
          final Rect row = tester.getRect(find.byType(InkChipRow));
          // The chips are wider than half the row, as the case needs.
          for (final Element element in find.byType(InkChip).evaluate()) {
            expect(
              tester.getSize(find.byWidget(element.widget)).width,
              greaterThan(row.width / 2),
            );
          }
          bool anyHiddenGap = false; // some stop has no whole chip
          for (int step = 0; step < 13; step++) {
            final RenderRepaintBoundary box =
                boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final ui.Image image = (await tester.runAsync(
              () => box.toImage(),
            ))!;
            final ByteData data = (await tester.runAsync<ByteData?>(
              () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
            ))!;
            List<int> pixel(int x, int y) {
              final int at = (y * image.width + x) * 4;
              return <int>[
                data.getUint8(at),
                data.getUint8(at + 1),
                data.getUint8(at + 2),
              ];
            }

            final List<int> background = pixel(2, 1);
            bool inked(int x, int y) {
              final List<int> p = pixel(x, y);
              return (p[0] - background[0]).abs() > 3 ||
                  (p[1] - background[1]).abs() > 3 ||
                  (p[2] - background[2]).abs() > 3;
            }

            // The columns in [from, to] of the row with something drawn on
            // them, outside the 30 dp of the chevrons at each end.
            const double zone = 30;
            int drawnColumns(double from, double to) {
              int count = 0;
              for (
                int x = math.max(from.floor(), zone.toInt());
                x <= math.min(to.ceil(), image.width - zone.toInt() - 1);
                x++
              ) {
                for (int y = 4; y < image.height - 4; y += 3) {
                  if (inked(x, y)) {
                    count++;
                    break;
                  }
                }
              }
              return count;
            }

            int widest = 0;
            bool whole = false;
            for (final Element element in find.byType(InkChip).evaluate()) {
              final Rect chip = tester
                  .getRect(find.byWidget(element.widget))
                  .shift(-row.topLeft);
              widest = math.max(widest, drawnColumns(chip.left, chip.right));
              whole =
                  whole ||
                  (chip.left >= zone && chip.right <= row.width - zone);
            }
            // A whole chip, or the best part of one: a label can be read.
            expect(
              widest,
              greaterThan(row.width / 4),
              reason: 'step $step: no chip shows (whole one: $whole)',
            );
            // The stop where no chip is whole (the gap near the middle) is the
            // case under test: it must come up while scrolling.
            anyHiddenGap = anyHiddenGap || !whole;
            await tester.drag(
              find.byType(InkChipRow),
              Offset(rtl ? 40 : -40, 0),
            );
            await tester.pumpAndSettle();
          }
          expect(anyHiddenGap, isTrue, reason: 'the case was never reached');
          await tester.pumpWidget(const SizedBox());
        });
      }
    }

    for (final bool rtl in <bool>[false, true]) {
      testWidgets('a chip takes a tap only where it shows (rtl: $rtl)', (
        WidgetTester tester,
      ) async {
        final GlobalKey boundary = GlobalKey();
        final List<int> tapped = <int>[];
        await tester.pumpWidget(
          _row(
            fadeEnds: true,
            width: 360,
            textScale: 2,
            labels: wide,
            boundaryKey: boundary,
            direction: rtl ? TextDirection.rtl : null,
            onTap: tapped.add,
          ),
        );
        await tester.pumpAndSettle();
        final Rect row = tester.getRect(find.byType(InkChipRow));
        bool reachedAnyway = false;
        int taps = 0;
        for (int step = 0; step < 13; step++) {
          final RenderRepaintBoundary box =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final ui.Image image = (await tester.runAsync(() => box.toImage()))!;
          final ByteData data = (await tester.runAsync<ByteData?>(
            () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
          ))!;
          List<int> pixel(int x, int y) {
            final int at = (y * image.width + x) * 4;
            return <int>[
              data.getUint8(at),
              data.getUint8(at + 1),
              data.getUint8(at + 2),
            ];
          }

          final List<int> background = pixel(2, 1);
          bool inkedColumn(int x) {
            for (int y = 0; y < image.height; y += 2) {
              final List<int> p = pixel(x, y);
              if ((p[0] - background[0]).abs() > 3 ||
                  (p[1] - background[1]).abs() > 3 ||
                  (p[2] - background[2]).abs() > 3) {
                return true;
              }
            }
            return false;
          }

          // Every column of the row: a tap reaches a chip only where
          // something of the chip is drawn.
          for (double x = 4; x < row.width; x += 8) {
            tapped.clear();
            await tester.tapAt(Offset(row.left + x, row.center.dy));
            taps++;
            if (tapped.isEmpty) continue;
            bool near = false;
            for (int d = -6; d <= 6; d++) {
              final int c = x.round() + d;
              if (c >= 0 && c < image.width && inkedColumn(c)) near = true;
            }
            if (!near) reachedAnyway = true;
          }
          await tester.drag(find.byType(InkChipRow), Offset(rtl ? 40 : -40, 0));
          await tester.pumpAndSettle();
        }
        expect(taps, greaterThan(100));
        expect(reachedAnyway, isFalse, reason: 'a tap reached a hidden chip');
        await tester.pumpWidget(const SizedBox());
      });
    }
  });
}
