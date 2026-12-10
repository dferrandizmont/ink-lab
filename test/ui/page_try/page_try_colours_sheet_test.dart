import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart' show MarkerColor;
import 'package:ink_lab/data/data.dart' show AppSettingsState;
import 'package:ink_lab/ui/pages/page_try/page_try_marker_grid.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_session.dart';
import 'package:ink_lab/ui/theme/app_typography.dart';
import 'package:ink_lab/ui/theme/tokens.dart' show InkGeometry;
import 'package:ink_lab/ui/widgets/ink_sheet.dart';

import '../../support/l10n.dart';
import '../../support/truncation.dart';
import '../tools/tools_test_support.dart' show emptySettings, mixOnSettings;
import 'page_try_test_support.dart';

/// The "Colours" sheet of "Try on a page" at every text size: the code of a
/// marker is never split in the middle, nothing overflows and every cell can
/// be reached by scrolling, on a phone held upright and on its side. At the
/// usual text size nothing is different from what the sheet always was.

/// A scaler that grows small text more than large text, like iOS Dynamic
/// Type does, reaching [factor] on body text.
class _DynamicTypeScaler extends TextScaler {
  const _DynamicTypeScaler(this.factor);

  final double factor;

  @override
  double scale(double fontSize) =>
      fontSize *
      (1 + (factor - 1) * math.pow(14 / math.max(fontSize, 14), 0.3));

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => factor;

  @override
  bool operator ==(Object other) =>
      other is _DynamicTypeScaler && other.factor == factor;

  @override
  int get hashCode => factor.hashCode;
}

typedef _Env = ({
  String name,
  Size size,
  Locale locale,
  double scale,
  TextScaler? scaler,
});

final List<_Env> _envs = <_Env>[
  for (final Locale locale in const <Locale>[
    Locale('en'),
    Locale('es'),
    Locale('de'),
  ])
    for (final double scale in <double>[1.0, 1.94, 3.12]) ...<_Env>[
      (
        name: '390x844 ${locale.languageCode} x$scale',
        size: const Size(390, 844),
        locale: locale,
        scale: scale,
        scaler: null,
      ),
      (
        name: '414x896 ${locale.languageCode} x$scale',
        size: const Size(414, 896),
        locale: locale,
        scale: scale,
        scaler: null,
      ),
    ],
  for (final double scale in <double>[1.0, 1.94, 3.12])
    (
      name: '844x390 landscape x$scale',
      size: const Size(844, 390),
      locale: const Locale('en'),
      scale: scale,
      scaler: null,
    ),
  for (final Locale locale in const <Locale>[
    Locale('en'),
    Locale('de'),
  ]) ...<_Env>[
    (
      name: '390x844 ${locale.languageCode} Dynamic Type AX5',
      size: const Size(390, 844),
      locale: locale,
      scale: 3.12,
      scaler: const _DynamicTypeScaler(3.12),
    ),
    (
      name: '844x390 landscape ${locale.languageCode} Dynamic Type AX5',
      size: const Size(844, 390),
      locale: locale,
      scale: 3.12,
      scaler: const _DynamicTypeScaler(3.12),
    ),
  ],
];

/// The marker cells of the sheet that are on the tree, by the id of the
/// marker.
Map<String, RenderBox> _cells() => <String, RenderBox>{
  for (final Element e
      in find
          .byWidgetPredicate(
            (Widget w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'page-try-marker-',
                ),
          )
          .evaluate())
    (e.widget.key! as ValueKey<String>).value.substring(
      'page-try-marker-'.length,
    ): e.renderObject! as RenderBox,
};

/// The words of the sheet laid out in a box narrower than themselves.
List<String> _brokenWords(WidgetTester tester) {
  final List<String> broken = <String>[];
  final Finder inSheet = find.descendant(
    of: find.byType(InkSheet),
    matching: find.byType(RichText),
  );
  for (final Element element in inSheet.evaluate()) {
    final RenderObject? render = element.renderObject;
    if (render is! RenderParagraph || !render.hasSize) continue;
    if (!isShown(element)) continue;
    final InlineSpan root = render.text;
    if (root is! TextSpan || root.text == null) continue;
    for (final String word in root.text!.split(RegExp(r'\s+'))) {
      if (word.isEmpty) continue;
      final TextPainter painter = TextPainter(
        text: TextSpan(text: word, style: root.style),
        textDirection: render.textDirection,
        textScaler: render.textScaler,
      )..layout();
      final bool wider = painter.width > render.size.width + 0.5;
      painter.dispose();
      if (wider) broken.add(word);
    }
  }
  return broken;
}

Future<PageTrySession> _open(
  WidgetTester tester,
  _Env env, {
  AppSettingsState? settings,
}) async {
  final PageTrySession session = fakeSession();
  addTearDown(session.dispose);
  await pumpPageTry(
    tester,
    session,
    size: env.size,
    locale: env.locale,
    textScale: env.scale,
    textScaler: env.scaler,
    settingsState: settings ?? mixOnSettings(),
  );
  await settle(tester, () => session.collection != null);
  await openPaintStage(tester, session);
  await tester.pumpAndSettle();
  // The dock button can sit under the dock at a large size: bring it in.
  await tester.ensureVisible(key('page-try-open-colours'));
  await tester.tap(key('page-try-open-colours'));
  await tester.pumpAndSettle();
  return session;
}

MarkerGridText _text(TextScaler scaler, {double? lineHeight}) => MarkerGridText(
  style: lineHeight == null
      ? AppTypography.data
      : AppTypography.data.copyWith(height: lineHeight),
  scaler: scaler,
  direction: TextDirection.ltr,
  locale: const Locale('en'),
  heightBehavior: null,
  widthBasis: TextWidthBasis.parent,
);

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => PageTrySession.shared = null);

  for (final _Env env in _envs) {
    testWidgets(
      'colours sheet, ${env.name}: whole codes, no overflow, every marker '
      'reachable',
      (WidgetTester tester) async {
        final PageTrySession session = await _open(tester, env);
        expect(key('page-try-source'), findsOneWidget);
        final bool large = env.scale > 1.15;
        final bool short = env.size.height < 500;

        // The sheet opens at three quarters of the screen (all of it on a
        // short one with large text), checked before anything is dragged.
        final double opened = tester.getRect(find.byType(InkSheet)).height;
        expect(
          opened,
          closeTo(env.size.height * (large && short ? 1.0 : 0.75), 2),
          reason: 'height of the sheet when it opens',
        );

        final Set<String> broken = <String>{};
        final Set<String> cut = <String>{};
        final List<String> errors = <String>[];
        final Finder scrollable = find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first;
        final Set<String> expected = <String>{
          for (final MarkerColor c in session.sourceColors) c.colorId,
        };
        expect(expected, isNotEmpty);
        // The markers that were on the visible part of the list, not only
        // built in the cache around it.
        final Set<String> seen = <String>{};
        void check(int step) {
          final Object? error = tester.takeException();
          if (error != null) {
            errors.add(error.toString().split(String.fromCharCode(10)).first);
          }
          broken.addAll(_brokenWords(tester));
          cut.addAll(truncatedTexts(tester));
          final Rect view = tester.getRect(scrollable);
          _cells().forEach((String id, RenderBox box) {
            final Rect rect = box.localToGlobal(Offset.zero) & box.size;
            expect(rect.left, greaterThanOrEqualTo(-0.5));
            expect(rect.right, lessThanOrEqualTo(env.size.width + 0.5));
            final Rect shown = rect.intersect(view);
            if (shown.width > 0 && shown.height > 0) seen.add(id);
          });
        }

        // The first screen, as it opens.
        var step = 0;
        check(step);
        // Then, with the finger only, the sheet to its full height and the
        // list from top to end: every drag must move something.
        final ScrollableState state = tester.state<ScrollableState>(scrollable);
        final double stride = math.max(
          40,
          tester.getRect(scrollable).height * 0.8,
        );
        var drags = 0;
        while (state.position.pixels < state.position.maxScrollExtent - 0.5) {
          final double before = state.position.pixels;
          final double sheetBefore = tester
              .getRect(find.byType(InkSheet))
              .height;
          await tester.drag(scrollable, Offset(0, -stride));
          await tester.pumpAndSettle();
          final bool scrolled = state.position.pixels > before + 0.5;
          final bool grew =
              tester.getRect(find.byType(InkSheet)).height > sheetBefore + 0.5;
          expect(
            scrolled || grew,
            isTrue,
            reason: 'drag ${drags + 1} moved neither the list nor the sheet',
          );
          check(++step);
          expect(++drags, lessThan(1500), reason: 'the list never ends');
        }
        expect(state.position.maxScrollExtent, greaterThan(0));
        expect(errors, isEmpty, reason: 'layout errors');
        expect(broken, isEmpty, reason: 'words broken in the middle');
        expect(cut, isEmpty, reason: 'texts cut');
        // Every marker of the list was on the screen at some point.
        expect(
          expected.difference(seen),
          isEmpty,
          reason: 'markers never seen',
        );

        // At the end the last row is whole inside the sheet, and the last
        // marker answers a touch.
        final Rect view = tester.getRect(scrollable);
        final double lowest = _cells().values
            .map(
              (RenderBox b) => b.localToGlobal(Offset.zero).dy + b.size.height,
            )
            .reduce(math.max);
        expect(
          lowest,
          lessThanOrEqualTo(view.bottom + 0.5),
          reason: 'last row',
        );
        final String last = session.sourceColors.last.colorId;
        await tester.tap(
          find.byKey(ValueKey<String>('page-try-marker-$last')),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        expect(session.selected?.colorId, last, reason: 'the last marker');
      },
    );
  }

  // At the usual text size the sheet is the one it always was: the same
  // columns and cells, the fields side by side, the sources in a row, in any
  // language and on a narrow phone.
  for (final Locale locale in const <Locale>[
    Locale('en'),
    Locale('es'),
    Locale('de'),
  ]) {
    for (final Size size in const <Size>[
      Size(320, 640),
      Size(360, 780),
      Size(390, 844),
      Size(414, 896),
    ]) {
      for (final bool mixed in <bool>[true, false]) {
        testWidgets('colours sheet at the usual size keeps its layout, '
            '${locale.languageCode} ${size.width.round()} '
            '${mixed ? 'mixed' : 'one brand'}', (WidgetTester tester) async {
          await _open(tester, (
            name: '',
            size: size,
            locale: locale,
            scale: 1.0,
            scaler: null,
          ), settings: mixed ? mixOnSettings() : emptySettings());
          expect(tester.takeException(), isNull);
          // Cells as the max-extent grid of 96 dp made them: the sheet is
          // 24 dp in from each side, the gap is 8 and a cell is 84 dp
          // tall (100 with the brand above the code).
          final double row = size.width - 48;
          final int columns = (row / (96 + 8)).ceil();
          final double width = (row - 8 * (columns - 1)) / columns;
          final RenderBox cell = _cells().values.first;
          expect(cell.size.width, closeTo(width, 0.01));
          expect(cell.size.height, closeTo(mixed ? 100 : 84, 0.01));
          // The fields side by side, the sources in one row, the hint.
          expect(
            tester.getTopLeft(key('page-try-brand-field')).dy,
            tester.getTopLeft(key('page-try-group-field')).dy,
          );
          // A row (a label may wrap in it, as it always did), not a stack.
          expect(
            tester.getSize(key('page-try-source')).height,
            lessThan(2 * InkGeometry.segmentedHeight),
          );
          final AppLocalizations t = lookupAppLocalizations(locale);
          expect(find.text(t.pageTrySearch), findsOneWidget);
          // Three quarters of the screen, as always.
          expect(
            tester.getRect(find.byType(InkSheet)).height,
            closeTo(size.height * 0.75, 2),
          );
        });
      }
    }
  }

  testWidgets(
    'landscape at the usual size opens at three quarters, as always',
    (WidgetTester tester) async {
      await _open(tester, (
        name: '',
        size: const Size(844, 390),
        locale: const Locale('en'),
        scale: 1.0,
        scaler: null,
      ));
      expect(
        tester.getRect(find.byType(InkSheet)).height,
        closeTo(390 * 0.75, 2),
      );
    },
  );

  // What the sheet shows in one language is laid out as in any other: the
  // fields and the sources are stacked, or not, for all of them.
  for (final double scale in <double>[1.0, 1.94, 3.12]) {
    testWidgets('colours sheet fields do not move with the language, 414 dp '
        'x$scale', (WidgetTester tester) async {
      final Map<String, (Rect, Rect, bool)> byLanguage =
          <String, (Rect, Rect, bool)>{};
      for (final Locale locale in const <Locale>[
        Locale('en'),
        Locale('es'),
        Locale('de'),
        Locale('fr'),
        Locale('it'),
        Locale('pt'),
      ]) {
        await _open(tester, (
          name: '',
          size: const Size(414, 896),
          locale: locale,
          scale: scale,
          scaler: null,
        ));
        final Rect first = tester.getRect(key('page-try-brand-field'));
        final Rect second = tester.getRect(key('page-try-group-field'));
        // Stacked: the sources take more than a row.
        final bool stacked =
            tester.getSize(key('page-try-source')).height >
            3 * InkGeometry.segmentedHeight - 1;
        byLanguage[locale.languageCode] = (first, second, stacked);
        await tester.pumpWidget(const SizedBox());
      }
      final (Rect, Rect, bool) en = byLanguage['en']!;
      byLanguage.forEach((String language, (Rect, Rect, bool) found) {
        // At AX5 a heading may take another number of lines in another
        // language and push everything down: then only the sizes and the
        // places across must agree.
        Rect shape(Rect r) =>
            scale > 2 ? Rect.fromLTWH(r.left, 0, r.width, r.height) : r;
        expect(shape(found.$1), shape(en.$1), reason: 'first field, $language');
        expect(
          shape(found.$2),
          shape(en.$2),
          reason: 'second field, $language',
        );
        expect(
          (found.$2.top - found.$1.top).abs(),
          (en.$2.top - en.$1.top).abs(),
          reason: 'the fields side by side or stacked, $language',
        );
        expect(found.$3, en.$3, reason: 'sources stacked, $language');
      });
    });
  }

  // Scrolling moves the cells that are built; it does not build them again.
  for (final double scale in <double>[1.0, 3.12]) {
    testWidgets('colours sheet scrolling does not rebuild the cells, x$scale', (
      WidgetTester tester,
    ) async {
      await _open(tester, (
        name: '',
        size: const Size(390, 844),
        locale: const Locale('en'),
        scale: scale,
        scaler: null,
      ));
      final Finder scrollable = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      // To the full height first: only then does a drag scroll.
      await tester.drag(scrollable, const Offset(0, -600));
      await tester.pumpAndSettle();
      var rebuilt = 0;
      var built = 0;
      debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
        if (element.widget.runtimeType.toString() != '_MarkerCell') return;
        builtOnce ? rebuilt++ : built++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      final double before = tester
          .state<ScrollableState>(scrollable)
          .position
          .pixels;
      for (var i = 0; i < 5; i++) {
        await tester.drag(scrollable, const Offset(0, -40));
        await tester.pump();
      }
      debugOnRebuildDirtyWidget = null;
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        greaterThan(before),
        reason: 'it scrolled',
      );
      expect(rebuilt, 0, reason: 'cells built again ($built new ones)');
    });
  }

  group('marker grid layout', () {
    // The grid of a real mixed collection at 390 dp: "Prismacolor" (the
    // first word of the brand "Prismacolor Premier") is wider than the 75.5
    // dp a cell of the old grid leaves for text.
    const MarkerGridInputs mixed = MarkerGridInputs(
      mixed: true,
      widest: 'PM131',
      longestOfBrand: <String, String>{'prismacolor': 'PM131', 'copic': 'B00'},
    );
    const double row = 390 - 48;

    test('at the usual size it is the old grid, whatever the brand names', () {
      final TextPainter word = _text(
        TextScaler.noScaling,
      ).paragraph('Prismacolor')..layout();
      expect(
        word.width + 2 * 2 + 1,
        greaterThan((row - 8 * 3) / 4),
        reason: 'the case this guards: the word is too wide for a cell',
      );
      word.dispose();
      for (final double scale in <double>[1.0, 1.1, 1.15]) {
        final MarkerGridLayout layout = markerGridLayout(
          crossAxisExtent: row,
          inputs: mixed,
          text: _text(TextScaler.linear(scale)),
        );
        expect(layout.adaptive, isFalse, reason: 'x$scale');
        expect(layout.columns, 4, reason: 'x$scale');
        final SliverGridDelegateWithMaxCrossAxisExtent delegate =
            layout.delegate as SliverGridDelegateWithMaxCrossAxisExtent;
        expect(delegate.maxCrossAxisExtent, 96);
        expect(delegate.crossAxisSpacing, 8);
        expect(delegate.mainAxisSpacing, 8);
        expect(
          delegate.mainAxisExtent,
          closeTo(48 + 4 + 8 + 8 + 16 * scale * 2, 0.01),
          reason: 'x$scale',
        );
      }
    });

    test('with large text the brand name fits whole and the cell is as tall as '
        'its paragraph', () {
      for (final double scale in <double>[1.94, 3.12]) {
        final MarkerGridText text = _text(TextScaler.linear(scale));
        final MarkerGridLayout layout = markerGridLayout(
          crossAxisExtent: row,
          inputs: mixed,
          text: text,
        );
        expect(layout.adaptive, isTrue);
        expect(layout.columns, lessThan(4), reason: 'x$scale');
        final TextPainter word = text.paragraph('Prismacolor')..layout();
        final double cell = (row - 8 * (layout.columns - 1)) / layout.columns;
        expect(word.width, lessThanOrEqualTo(cell - 4), reason: 'x$scale');
        word.dispose();
      }
    });

    test('with large text the height is that of the real line height', () {
      final MarkerGridLayout normal = markerGridLayout(
        crossAxisExtent: row,
        inputs: mixed,
        text: _text(const TextScaler.linear(3.12)),
      );
      final MarkerGridLayout tall = markerGridLayout(
        crossAxisExtent: row,
        inputs: mixed,
        text: _text(const TextScaler.linear(3.12), lineHeight: 1.55),
      );
      // Two lines or more, each 1.55/1.33 taller.
      expect(
        tall.cellHeight - normal.cellHeight,
        greaterThan(2 * 12 * 3.12 * (1.55 - 16 / 12) - 1),
      );
    });

    test('scrolling does not measure again: the layout is remembered', () {
      final MarkerGridCache cache = MarkerGridCache();
      final MarkerGridText text = _text(const TextScaler.linear(3.12));
      final MarkerGridLayout first = cache.of(
        crossAxisExtent: row,
        inputs: mixed,
        text: text,
      );
      final MarkerGridLayout again = cache.of(
        crossAxisExtent: row,
        inputs: const MarkerGridInputs(
          mixed: true,
          widest: 'PM131',
          longestOfBrand: <String, String>{
            'copic': 'B00',
            'prismacolor': 'PM131',
          },
        ),
        text: _text(const TextScaler.linear(3.12)),
      );
      expect(identical(first, again), isTrue);
      expect(
        identical(
          first,
          cache.of(crossAxisExtent: row + 10, inputs: mixed, text: text),
        ),
        isFalse,
      );
    });
  });

  for (final _Env env in _envs.where((_Env e) => e.scale > 1.15)) {
    testWidgets('the search field keeps its placeholder, whole, ${env.name}', (
      WidgetTester tester,
    ) async {
      await _open(tester, env);
      final AppLocalizations t = lookupAppLocalizations(env.locale);
      final Finder hint = find.descendant(
        of: key('page-try-search'),
        matching: find.text(t.pageTrySearch),
      );
      expect(hint, findsOneWidget, reason: 'the placeholder is shown');
      final Rect field = tester.getRect(key('page-try-search'));
      final Rect text = tester.getRect(hint);
      expect(text.right, lessThanOrEqualTo(field.right + 0.5));
      expect(truncatedTexts(tester), isNot(contains(t.pageTrySearch)));
      expect(tester.takeException(), isNull);
    });
  }
}
