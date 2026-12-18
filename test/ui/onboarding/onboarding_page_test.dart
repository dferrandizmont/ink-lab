import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/collection/loose_markers_page.dart';
import 'package:ink_lab/ui/pages/onboarding/markers_preview_card.dart';
import 'package:ink_lab/ui/pages/onboarding/onboarding_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/theme/tokens.dart';
import 'package:ink_lab/ui/widgets/brand_list.dart' show brandSearchFieldKey;

import '../../support/l10n.dart';
import '../../support/layout_stability.dart';

/// The ids of the first [n] Copic markers.
List<String> _copicIds(int n) => <String>[
  for (final Object? row in (jsonDecode(
    File('assets/data/copic_colors.json').readAsStringSync(),
  ) as List<dynamic>).take(n))
    'copic:${(row! as Map<String, dynamic>)['code']}',
];

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// The onboarding page inside an in-memory scope. [show] mounts and unmounts
/// the page without losing the scope, which is how a restart looks to the
/// page: new State, same stored settings.
class _Harness {
  _Harness._(this.scope, this.show);

  final AppScope scope;
  final ValueNotifier<bool> show;

  AppSettingsRepository get settings => scope.settings;

  static Future<_Harness> pump(
    WidgetTester tester, {
    double width = 412,
    double height = 900,
    double scale = 1.0,
    OnboardingDraft? draft,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final ValueNotifier<bool> show = ValueNotifier<bool>(true);
    addTearDown(show.dispose);
    final AppScope scope = AppScope.inMemory(
      settingsState: AppScope.previewSettings().copyWith(
        onboardingCompleted: false,
      ),
      markers: MarkerRepository(
        loadAsset: (String path) => File(path).readAsStringSync(),
      ),
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        theme: AppTheme.light(),
        builder: (BuildContext context, Widget? child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: ValueListenableBuilder<bool>(
          valueListenable: show,
          builder: (BuildContext context, bool visible, Widget? _) =>
              visible ? const OnboardingPage() : const SizedBox.shrink(),
        ),
      ),
    );
    if (draft != null) await scope.settings.setOnboardingDraft(draft);
    await tester.pumpWidget(scope);
    await tester.pumpAndSettle();
    return _Harness._(scope, show);
  }

  /// Closes the page and opens a new one, as after the app is killed.
  Future<void> reopen(WidgetTester tester) async {
    show.value = false;
    await tester.pumpAndSettle();
    show.value = true;
    await tester.pumpAndSettle();
  }
}

void main() {
  setUpAll(loadAppFonts);

  group('the primary button', () {
    for (final double width in <double>[360, 412]) {
      for (final double scale in <double>[1.0, 1.3]) {
        testWidgets('is full width and standard height at $width dp x$scale', (
          tester,
        ) async {
          await _Harness.pump(tester, width: width, scale: scale);
          final Finder next = _key('onboarding-next');
          // Brand step, then on to the last step ("Start").
          for (int i = 0; i < 4; i++) {
            final Rect rect = tester.getRect(next);
            expect(rect.left, InkSpacing.gutter);
            expect(rect.right, width - InkSpacing.gutter);
            expect(rect.height, greaterThanOrEqualTo(InkGeometry.buttonHeight));
            if (i < 3) await _tap(tester, next);
          }
          expect(find.text(l10n.onboardingFinish), findsOneWidget);
        });
      }
    }
  });

  group('a phone in landscape', () {
    // The content gets the room: the note scrolls with it and the two
    // buttons share a row, instead of three stacked pieces squeezing the
    // list of series to a single row.
    testWidgets('the list keeps most of the screen; the buttons stay '
        'reachable', (tester) async {
      await _Harness.pump(tester, width: 780, height: 360);
      await _tap(tester, _key('onboarding-next'));
      expect(find.text(l10n.onboardingSeriesTitle), findsOneWidget);

      final Rect list = tester.getRect(_key('onboarding-scroll'));
      expect(list.height, greaterThan(360 / 2));
      // The primary action is pinned below the list, with Back beside it.
      final Rect next = tester.getRect(_key('onboarding-next'));
      final Rect back = tester.getRect(_key('onboarding-back'));
      expect(next.top, greaterThanOrEqualTo(list.bottom));
      expect(next.bottom, lessThanOrEqualTo(360));
      expect(back.right, lessThan(next.left));
      expect(back.top, next.top);
      // The note is part of the scrolling content: it is reached by scrolling.
      final Finder note = find.text(l10n.onboardingLaterNote);
      await tester.scrollUntilVisible(
        note,
        100,
        scrollable: find.descendant(
          of: _key('onboarding-scroll'),
          matching: find.byType(Scrollable),
        ),
      );
      expect(
        find.descendant(of: _key('onboarding-scroll'), matching: note),
        findsOneWidget,
      );
      await tester.tap(_key('onboarding-next'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.onboardingSetsTitle), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a tall phone keeps the stacked buttons under the list', (
      tester,
    ) async {
      await _Harness.pump(tester, width: 412, height: 900);
      await _tap(tester, _key('onboarding-next'));
      expect(
        find.descendant(
          of: _key('onboarding-scroll'),
          matching: _key('onboarding-next'),
        ),
        findsNothing,
      );
      expect(tester.getRect(_key('onboarding-next')).bottom, lessThan(900));
      // Note, then the full-width buttons one under the other.
      expect(
        tester.getRect(_key('onboarding-back')).top,
        greaterThan(tester.getRect(_key('onboarding-next')).bottom),
      );
    });
  });

  stabilityTest('the buttons never move between steps', (
    WidgetTester tester,
    StabilityEnv env,
  ) async {
    await pumpStability(tester, env, const OnboardingPage());
    final Map<String, Finder> anchors = <String, Finder>{
      'next': _key('onboarding-next'),
      'back': _key('onboarding-back'),
      'skip': _key('onboarding-skip'),
      'later note': find.text(env.t.onboardingLaterNote),
    };
    final Finder next = _key('onboarding-next');
    final Finder back = _key('onboarding-back');

    // Series and sets (Oahu), then the summary, then all the way back.
    await expectStableAcrossSegments(
      tester,
      env: env,
      where: 'retail brand',
      anchors: anchors,
      segments: <StabilitySegment>[
        (name: 'brand', activate: () async {}),
        (name: 'series', activate: () => _tap(tester, next)),
        (name: 'sets', activate: () => _tap(tester, next)),
        (name: 'done', activate: () => _tap(tester, next)),
        (name: 'sets again', activate: () => _tap(tester, back)),
        (name: 'series again', activate: () => _tap(tester, back)),
        (name: 'brand again', activate: () => _tap(tester, back)),
      ],
    );

    // Individual markers (Copic): brand, markers, summary.
    await _tap(tester, _key('onboarding-brand-copic'));
    await expectStableAcrossSegments(
      tester,
      env: env,
      where: 'individual markers',
      anchors: anchors,
      segments: <StabilitySegment>[
        (name: 'brand', activate: () async {}),
        (name: 'markers', activate: () => _tap(tester, next)),
        (name: 'done', activate: () => _tap(tester, next)),
        (name: 'markers again', activate: () => _tap(tester, back)),
        (name: 'brand again', activate: () => _tap(tester, back)),
      ],
    );
  });

  group('the step counter', () {
    testWidgets('the first step shows no total; the next ones do', (
      tester,
    ) async {
      await _Harness.pump(tester);
      // Ohuhu is preselected (4 steps) but the brand may change the total.
      expect(find.text(l10n.onboardingStepFirst), findsOneWidget);
      expect(find.text(l10n.onboardingStep(1, 4)), findsNothing);

      await _tap(tester, _key('onboarding-brand-copic'));
      expect(find.text(l10n.onboardingStepFirst), findsOneWidget);
      await _tap(tester, _key('onboarding-next'));
      expect(find.text(l10n.onboardingStep(2, 3)), findsOneWidget);
      await _tap(tester, _key('onboarding-next'));
      expect(find.text(l10n.onboardingStep(3, 3)), findsOneWidget);
    });
  });

  group('the markers preview', () {
    final Finder preview = _key('onboarding-markers-preview');
    final Finder count = find.byKey(MarkersPreviewCard.countKey);

    Future<_Harness> markersStep(
      WidgetTester tester, {
      Set<String> ticked = const <String>{},
      double width = 412,
      double height = 900,
      double scale = 1.0,
    }) => _Harness.pump(
      tester,
      width: width,
      height: height,
      scale: scale,
      draft: OnboardingDraft(
        step: 'markers',
        brandId: 'copic',
        extraMarkerIds: ticked,
      ),
    );

    testWidgets('shows a sample of the range and its size before any tick', (
      tester,
    ) async {
      await markersStep(tester);
      expect(preview, findsOneWidget);
      expect(
        tester.widget<Text>(count).data,
        l10n.onboardingMarkersNoneTicked(l10n.commonColorCount(358)),
      );
      expect(tester.widget<Text>(count).data, 'None ticked yet · 358 colours');
      // The strip is full of colours (no empty slot) from across the range.
      final Finder strip = find.byKey(MarkersPreviewCard.stripKey);
      final Iterable<DecoratedBox> cells = tester.widgetList<DecoratedBox>(
        find.descendant(of: strip, matching: find.byType(DecoratedBox)),
      );
      expect(cells.length, greaterThan(8));
      // Each slot fills the strip's height (it once collapsed to hairlines).
      final double stripHeight = tester.getSize(strip).height;
      for (final Element slot
          in find
              .descendant(of: strip, matching: find.byType(DecoratedBox))
              .evaluate()) {
        expect(slot.size!.height, moreOrLessEquals(stripHeight));
      }
      final Set<Color?> colours = <Color?>{
        for (final DecoratedBox b in cells)
          (b.decoration as BoxDecoration).color,
      };
      expect(colours.length, greaterThan(4));
      expect(
        tester.getSemantics(preview).label,
        contains(l10n.commonColorCount(358)),
      );
    });

    testWidgets('says how many are ticked and shows their colours', (
      tester,
    ) async {
      await markersStep(
        tester,
        // One of another brand: it does not count.
        ticked: <String>{'copic:100', 'copic:BV04', 'decotime:01'},
      );
      expect(tester.widget<Text>(count).data, l10n.onboardingMarkersTicked(2));
      expect(find.text('2 ticked'), findsOneWidget);
      final Finder strip = find.byKey(MarkersPreviewCard.stripKey);
      final List<DecoratedBox> cells = tester
          .widgetList<DecoratedBox>(
            find.descendant(of: strip, matching: find.byType(DecoratedBox)),
          )
          .toList();
      final int filled = cells.where((DecoratedBox b) {
        final BoxDecoration d = b.decoration as BoxDecoration;
        return d.color != InkColors.light.bg;
      }).length;
      expect(filled, 2);
      expect(
        tester.getSemantics(preview).label,
        contains(l10n.onboardingMarkersTicked(2)),
      );
    });

    testWidgets('reads +K when the ticked ones do not all fit', (tester) async {
      final Set<String> many = _copicIds(40).toSet();
      await markersStep(tester, ticked: many);
      expect(tester.widget<Text>(count).data, l10n.onboardingMarkersTicked(40));
      expect(find.textContaining('+'), findsOneWidget);
    });

    testWidgets('keeps its height with 0, 1 and many ticked', (tester) async {
      final List<double> heights = <double>[];
      for (final Set<String> ticked in <Set<String>>[
        const <String>{},
        const <String>{'copic:100'},
        _copicIds(60).toSet(),
      ]) {
        await markersStep(tester, ticked: ticked);
        heights.add(tester.getSize(preview).height);
        expect(tester.takeException(), isNull);
      }
      expect(heights.toSet(), hasLength(1));
    });

    testWidgets('tapping it opens the list of markers', (tester) async {
      await markersStep(tester);
      await _tap(tester, preview);
      expect(find.byKey(LooseMarkersPage.pageKey), findsOneWidget);
    });

    testWidgets('is the only control: no separate button above it, and its '
        'title is the action', (tester) async {
      await markersStep(tester);
      // The step used to repeat the action in a button over the card.
      expect(find.text(l10n.collectionDecoMarkersButton), findsOneWidget);
      expect(
        find.descendant(
          of: preview,
          matching: find.text(l10n.collectionDecoMarkersButton),
        ),
        findsOneWidget,
      );
      // The old key now names the card's tappable area.
      expect(
        find.descendant(of: preview, matching: _key('onboarding-pick-markers')),
        findsOneWidget,
      );
      await _tap(tester, _key('onboarding-pick-markers'));
      expect(find.byKey(LooseMarkersPage.pageKey), findsOneWidget);
    });

    testWidgets('the status line never reads as "you have them all"', (
      tester,
    ) async {
      await markersStep(tester);
      final String none = tester.widget<Text>(count).data!;
      expect(none, startsWith('None ticked yet'));
      expect(none, contains('358 colours'));
      expect(none, isNot(equals('358 colours')));
    });

    testWidgets('with some ticked it says how many, without the range', (
      tester,
    ) async {
      await markersStep(tester, ticked: _copicIds(12).toSet());
      expect(tester.widget<Text>(count).data, '12 ticked');
      expect(tester.widget<Text>(count).data, isNot(contains('358')));
    });

    testWidgets('the status line is translated in every language', (
      tester,
    ) async {
      for (final Locale locale in testSupportedLocales) {
        final AppLocalizations t = lookupAppLocalizations(locale);
        final String line = t.onboardingMarkersNoneTicked(
          t.commonColorCount(358),
        );
        expect(line, contains('358'), reason: locale.languageCode);
        expect(line.contains('{'), isFalse, reason: locale.languageCode);
        if (locale.languageCode != 'en') {
          expect(
            line,
            isNot(
              lookupAppLocalizations(const Locale('en'))
                  .onboardingMarkersNoneTicked('358 colours'),
            ),
            reason: locale.languageCode,
          );
        }
      }
    });

    testWidgets('tapping a marker there is reflected in the preview', (
      tester,
    ) async {
      await markersStep(tester);
      await _tap(tester, preview);
      await tester.enterText(find.byType(TextField), '100');
      await tester.pumpAndSettle();
      await _tap(tester, _key('collection-marker-100'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(count).data, l10n.onboardingMarkersTicked(1));
    });

    for (final (double, double, double) env in <(double, double, double)>[
      (360, 640, 1.5),
      (412, 900, 1.5),
      (1376, 1032, 1.0),
      (780, 360, 1.0),
      (780, 360, 1.5),
    ]) {
      testWidgets('does not overflow at ${env.$1}x${env.$2} x${env.$3}', (
        tester,
      ) async {
        await markersStep(
          tester,
          ticked: _copicIds(30).toSet(),
          width: env.$1,
          height: env.$2,
          scale: env.$3,
        );
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(preview);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('the first step', () {
    testWidgets('the list fades into the footer and leaves room under its '
        'last row', (tester) async {
      await _Harness.pump(tester, width: 360, height: 640);
      final Finder fade = _key('onboarding-fade');
      expect(fade, findsOneWidget);
      final double fadeHeight = tester.getSize(fade).height;
      expect(fadeHeight, greaterThan(0));
      // The fade sits on the foot of the scrolling area, over the list.
      expect(
        tester.getBottomLeft(fade).dy,
        moreOrLessEquals(tester.getBottomLeft(_key('onboarding-scroll')).dy),
      );
      // At the end of the scroll the last row clears the fade.
      final ListView list = tester.widget<ListView>(_key('onboarding-scroll'));
      expect(
        list.padding!.resolve(TextDirection.ltr).bottom,
        greaterThanOrEqualTo(InkSpacing.gutter + fadeHeight),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('searching with the keyboard open', () {
    testWidgets('"My brand isn\'t here" is shown whole without scrolling', (
      tester,
    ) async {
      await _Harness.pump(tester, width: 1180, height: 820);
      // An iPad keyboard in landscape.
      tester.view.viewInsets = const FakeViewPadding(bottom: 420);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(brandSearchFieldKey), 'zzqx');
      await tester.pumpAndSettle();
      final Finder row = find.byKey(
        const ValueKey<String>('onboarding-brand-custom'),
      );
      expect(row, findsOneWidget);
      final Rect list = tester.getRect(_key('onboarding-scroll'));
      final Rect rect = tester.getRect(row);
      // Whole row inside the list, above the fade over its foot.
      expect(rect.top, greaterThanOrEqualTo(list.top));
      expect(rect.bottom, lessThanOrEqualTo(list.bottom - InkSpacing.s24));
      expect(row.hitTestable(), findsOneWidget);
    });
  });

  group('the draft', () {
    testWidgets(
      'repeat setup discards a stale draft and starts from the current collection on every visit',
      (tester) async {
        final _Harness h = await _Harness.pump(tester);
        await h.settings.setOnboardingCompleted(true);
        await h.settings.setOnboardingDraft(
          OnboardingDraft(
            step: 'markers',
            brandId: MarkerBrand.copic.id,
            extraMarkerIds: {'copic:E08'},
          ),
        );
        final AppSettings current = h.settings.settings;
        await h.reopen(tester);
        expect(h.settings.onboardingDraft, isNull);
        expect(find.text(l10n.onboardingStepFirst), findsOneWidget);
        await _tap(tester, _key('onboarding-next'));
        expect(find.text(l10n.onboardingSeriesTitle), findsOneWidget);
        expect(h.settings.onboardingDraft!.brandId, MarkerBrand.ohuhuOahu.id);
        expect(h.settings.onboardingDraft!.setIds, current.ownedSetIds);
        // Abandon another draft; a second Settings visit starts fresh again.
        await _tap(tester, _key('onboarding-back'));
        await _tap(tester, _key('onboarding-brand-copic'));
        await _tap(tester, _key('onboarding-next'));
        await h.reopen(tester);
        expect(find.text(l10n.onboardingStepFirst), findsOneWidget);
        expect(h.settings.onboardingDraft, isNull);
        expect(h.settings.settings, same(current));
        expect(h.settings.brand, MarkerBrand.ohuhuOahu);
      },
    );

    testWidgets('is restored when the page is created again', (tester) async {
      final _Harness h = await _Harness.pump(tester);
      expect(h.settings.onboardingDraft, isNull);

      // Retail brand: series and sets.
      await _tap(tester, _key('onboarding-brand-ohuhu'));
      await _tap(tester, _key('onboarding-next'));
      await _tap(tester, _key('collection-series-honolulu'));
      await _tap(tester, _key('onboarding-next'));
      expect(find.text(l10n.onboardingStep(3, 4)), findsOneWidget);
      expect(h.settings.onboardingDraft, isNotNull);
      expect(h.settings.onboardingDraft!.step, 'sets');
      expect(h.settings.onboardingDraft!.brandId, 'ohuhu_oahu');
      expect(h.settings.onboardingDraft!.seriesIds, contains('honolulu'));
      expect(h.settings.onboardingDraft!.setIds, contains('classic_160'));

      await h.reopen(tester);
      expect(find.text(l10n.onboardingStep(3, 4)), findsOneWidget);
      // The choices come back too: moving on saves the restored ones again.
      await _tap(tester, _key('onboarding-next'));
      expect(_key('onboarding-summary'), findsOneWidget);
      expect(h.settings.onboardingDraft!.step, 'done');
      expect(h.settings.onboardingDraft!.seriesIds, contains('honolulu'));
      expect(h.settings.onboardingDraft!.setIds, contains('classic_160'));

      // Nothing reached the real settings (still the preview ones).
      expect(h.settings.brand, MarkerBrand.ohuhuOahu);
      expect(h.settings.settings.chosenSeriesIds, isNot(contains('honolulu')));
    });

    testWidgets('keeps an individual-markers brand and its step', (
      tester,
    ) async {
      final _Harness h = await _Harness.pump(tester);
      await _tap(tester, _key('onboarding-brand-copic'));
      await _tap(tester, _key('onboarding-next'));
      expect(h.settings.onboardingDraft!.step, 'markers');

      await h.reopen(tester);
      expect(find.text(l10n.onboardingStep(2, 3)), findsOneWidget);
      expect(
        find.text(l10n.onboardingMarkersTitle(MarkerBrand.copic.label)),
        findsOneWidget,
      );
      expect(h.settings.brand, MarkerBrand.ohuhuOahu);
    });

    testWidgets('is cleared by Start and nothing is left to restore', (
      tester,
    ) async {
      final _Harness h = await _Harness.pump(tester);
      await _tap(tester, _key('onboarding-brand-copic'));
      await _tap(tester, _key('onboarding-next'));
      await _tap(tester, _key('onboarding-next'));
      expect(h.settings.onboardingDraft, isNotNull);

      await _tap(tester, _key('onboarding-next'));
      // The setup asks before it replaces the collection the user has.
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(
        find.widgetWithText(FilledButton, l10n.collectionReplaceConfirm),
      );
      await tester.pumpAndSettle();
      expect(h.settings.onboardingDraft, isNull);
      expect(h.settings.brand, MarkerBrand.copic);
      expect(h.settings.onboardingCompleted, isTrue);

      await h.reopen(tester);
      // Copic is the brand now, so the setup has its three steps.
      expect(find.text(l10n.onboardingStepFirst), findsOneWidget);
    });

    testWidgets('is cleared by Skip', (tester) async {
      final _Harness h = await _Harness.pump(tester);
      await _tap(tester, _key('onboarding-brand-finecolour'));
      await _tap(tester, _key('onboarding-next'));
      expect(h.settings.onboardingDraft, isNotNull);

      await _tap(tester, _key('onboarding-skip'));
      expect(h.settings.onboardingDraft, isNull);
      // Skipping applies nothing.
      expect(h.settings.brand, MarkerBrand.ohuhuOahu);
      expect(h.settings.onboardingCompleted, isTrue);

      await h.reopen(tester);
      expect(find.text(l10n.onboardingStepFirst), findsOneWidget);
    });

    for (final (String, OnboardingDraft) bad in <(String, OnboardingDraft)>[
      (
        'an unknown brand',
        OnboardingDraft(step: 'series', brandId: 'gone_brand'),
      ),
      (
        'an unknown series',
        OnboardingDraft(
          step: 'sets',
          brandId: 'ohuhu_oahu',
          seriesIds: const <String>{'oahu', 'gone_series'},
        ),
      ),
      (
        'an unknown set',
        OnboardingDraft(
          step: 'sets',
          brandId: 'ohuhu_oahu',
          seriesIds: const <String>{'oahu'},
          setIds: const <String>{'gone_set'},
        ),
      ),
      (
        'an unknown step',
        OnboardingDraft(step: 'gone_step', brandId: 'ohuhu_oahu'),
      ),
      (
        'the custom brand while custom markers are off',
        OnboardingDraft(step: 'markers', brandId: 'custom'),
      ),
      (
        'a step the brand does not have',
        OnboardingDraft(step: 'markers', brandId: 'ohuhu_oahu'),
      ),
    ]) {
      testWidgets('is ignored and forgotten with ${bad.$1}', (tester) async {
        final _Harness h = await _Harness.pump(tester, draft: bad.$2);
        expect(find.text(l10n.onboardingStepFirst), findsOneWidget);
        expect(find.text(l10n.onboardingWelcomeTitle), findsOneWidget);
        expect(h.settings.onboardingDraft, isNull);
      });
    }
  });
}
