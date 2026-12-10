import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/review_policy.dart';
import 'package:ink_lab/data/data.dart';

import '../../support/l10n.dart';
import 'diary_test_support.dart';

/// A store that always has a review dialog and counts how often it is asked.
class _FakeStore implements StoreReviewer {
  int requests = 0;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<void> requestReview() async => requests++;

  @override
  Future<void> openStoreListing() async {}
}

Future<void> _saveNewEntry(WidgetTester tester, String title) async {
  await tester.tap(find.text(l10n.diaryAdd));
  await tester.pumpAndSettle();
  await tester.enterText(key('diary-title'), title);
  await tester.pumpAndSettle();
  await tester.ensureVisible(key('diary-save'));
  await tester.pumpAndSettle();
  await tester.tap(key('diary-save'));
  await tester.pumpAndSettle();
}

final _today = DateTime(2026, 11, 13);
Future<void> _seedReview(AppScope scope) => scope.settings.setReviewState(
  ReviewState(firstLaunch: DateTime(2026, 11, 3), openDays: 5),
);

void main() {
  testWidgets('app records startup and foreground days once', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var now = _today;
    final store = _FakeStore();
    void resume() {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    final scope = AppScope.inMemory(
      markers: diskMarkerRepository(),
      settingsState: AppSettingsState(onboardingCompleted: false),
      storeReviewer: store,
      reviewClock: () => now,
      child: const InkLabApp(),
    );
    await tester.pumpWidget(scope);
    await tester.pumpAndSettle();
    expect(scope.settings.reviewState.openDays, 1);
    expect(scope.settings.reviewState.firstLaunch, DateTime.utc(2026, 11, 13));
    resume();
    await tester.pumpAndSettle();
    expect(scope.settings.reviewState.openDays, 1);
    now = DateTime(2026, 11, 14);
    resume();
    await tester.pumpAndSettle();
    expect(scope.settings.reviewState.openDays, 2);
    expect(store.requests, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    now = DateTime(2026, 11, 15);
    resume();
    await tester.pump();
    expect(scope.settings.reviewState.openDays, 2);
  });

  group('Diary: review prompt policy', () {
    testWidgets('the first entry asks for a review, the next ones do not', (
      WidgetTester tester,
    ) async {
      final _FakeStore store = _FakeStore();
      final AppScope scope = await pumpDiary(
        tester,
        storeReviewer: store,
        reviewClock: () => _today,
        setup: _seedReview,
      );
      expect(store.requests, 0, reason: 'nothing is asked on arrival');

      await _saveNewEntry(tester, 'Forest page');
      expect(scope.artworkDiary.entries, hasLength(1));
      expect(store.requests, 1);
      expect(scope.settings.reviewState.requestCount, 1);

      await _saveNewEntry(tester, 'Autumn leaves');
      expect(scope.artworkDiary.entries, hasLength(2));
      expect(store.requests, 1, reason: 'never twice');
    });

    testWidgets('editing an entry is not a milestone', (
      WidgetTester tester,
    ) async {
      final _FakeStore store = _FakeStore();
      await pumpDiary(
        tester,
        storeReviewer: store,
        reviewClock: () => _today,
        setup: (AppScope s) async {
          await _seedReview(s);
          await s.artworkDiary.save(entry());
        },
      );
      await tester.tapAt(
        tester.getTopLeft(key('diary-entry-e1')) + const Offset(8, 8),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('diary-save'));
      await tester.pumpAndSettle();
      await tester.tap(key('diary-save'));
      await tester.pumpAndSettle();

      expect(store.requests, 0);
    });

    testWidgets('a fresh installation does not ask after a save', (
      tester,
    ) async {
      final store = _FakeStore();
      final scope = await pumpDiary(
        tester,
        storeReviewer: store,
        reviewClock: () => _today,
      );
      await _saveNewEntry(tester, 'Forest page');
      expect(scope.artworkDiary.entries, hasLength(1));
      expect(store.requests, 0);
      expect(scope.settings.reviewState.requestCount, 0);
    });

    testWidgets('a scope without a store saves as usual', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await pumpDiary(tester);
      await _saveNewEntry(tester, 'Forest page');
      expect(scope.artworkDiary.entries, hasLength(1));
      expect(scope.settings.reviewState.requestCount, 0);
    });
  });
}
