import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/review_policy.dart';
import 'package:ink_lab/data/data.dart';

import 'fixtures.dart';

final _today = DateTime(2026, 11, 13, 12);
ReviewState _eligible() => ReviewState(
  firstLaunch: DateTime(2026, 11, 3),
  lastOpenDay: DateTime(2026, 11, 12),
  openDays: 5,
);

class _FakeReviewer implements StoreReviewer {
  bool available = true;
  bool availableThrows = false;
  bool requestThrows = false;
  bool listingThrows = false;
  int availabilityChecks = 0;
  int requests = 0;
  int listings = 0;
  Completer<bool>? availability;
  Completer<void>? dialog;
  final checking = Completer<void>();
  void Function()? onRequest;

  @override
  Future<bool> isAvailable() async {
    availabilityChecks++;
    if (!checking.isCompleted) checking.complete();
    if (availableThrows) throw StateError('no store');
    return availability == null ? available : await availability!.future;
  }

  @override
  Future<void> requestReview() async {
    requests++;
    onRequest?.call();
    if (requestThrows) throw StateError('dialog failed');
    await dialog?.future;
  }

  @override
  Future<void> openStoreListing() async {
    listings++;
    if (listingThrows) throw StateError('listing failed');
  }
}

/// Only review writes are used by these tests; they can fail and recover.
class _FailingStore implements KeyValueStore {
  bool fail = true;
  final memory = InMemoryKeyValueStore();

  @override
  Future<void> setString(String key, String value) async {
    if (fail) throw StateError('disk failed');
    await memory.setString(key, value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// An in-memory store whose `review_state` read can throw and whose
/// `review_state` write can be held until a test lets it go.
class _ControlledStore implements KeyValueStore {
  _ControlledStore([Map<String, Object>? initial])
    : memory = InMemoryKeyValueStore(initial);

  final InMemoryKeyValueStore memory;
  bool reviewReadThrows = false;
  Completer<void>? reviewWriteGate;
  int reviewWrites = 0;

  @override
  Future<String?> getString(String key) {
    if (key == 'review_state' && reviewReadThrows) {
      throw StateError('unreadable');
    }
    return memory.getString(key);
  }

  @override
  Future<void> setString(String key, String value) async {
    if (key == 'review_state') {
      reviewWrites++;
      await reviewWriteGate?.future;
    }
    await memory.setString(key, value);
  }

  @override
  Future<bool?> getBool(String key) => memory.getBool(key);
  @override
  Future<void> setBool(String key, bool value) => memory.setBool(key, value);
  @override
  Future<int?> getInt(String key) => memory.getInt(key);
  @override
  Future<void> setInt(String key, int value) => memory.setInt(key, value);
  @override
  Future<double?> getDouble(String key) => memory.getDouble(key);
  @override
  Future<void> setDouble(String key, double value) =>
      memory.setDouble(key, value);
  @override
  Future<List<String>?> getStringList(String key) => memory.getStringList(key);
  @override
  Future<void> setStringList(String key, List<String> value) =>
      memory.setStringList(key, value);
  @override
  Future<bool> containsKey(String key) => memory.containsKey(key);
  @override
  Future<void> remove(String key) => memory.remove(key);
  @override
  Future<Set<String>> keys() => memory.keys();
}

ReviewPrompt _prompt(
  AppSettingsRepository settings,
  _FakeReviewer reviewer, {
  DateTime Function()? clock,
  bool Function()? hasOwnData,
  String version = '2.0.0',
}) => ReviewPrompt(
  settings: settings,
  reviewer: reviewer,
  appVersion: version,
  clock: clock ?? () => _today,
  hasOwnData: hasOwnData ?? () => true,
);

Future<StoredAppSettingsRepository> _settings() async {
  final settings = StoredAppSettingsRepository(
    InMemoryKeyValueStore(),
    initial: AppSettingsState(onboardingCompleted: true),
  );
  await settings.setReviewState(_eligible());
  return settings;
}

void main() {
  test(
    'eligible success persists before asking and only once per version',
    () async {
      final settings = await _settings();
      final reviewer = _FakeReviewer();
      reviewer.onRequest = () {
        expect(settings.reviewState.requestCount, 1);
        expect(settings.reviewState.lastRequestVersion, '2.0.0');
      };
      var now = _today;
      final prompt = _prompt(settings, reviewer, clock: () => now);
      await prompt.onSuccess();
      expect(reviewer.requests, 1);
      expect(settings.reviewState.lastRequestDay, DateTime.utc(2026, 11, 13));
      now = DateTime(2027, 11, 13);
      await _prompt(settings, reviewer, clock: () => now).onSuccess();
      expect(reviewer.requests, 1);
      reviewer.onRequest = null;
      await _prompt(
        settings,
        reviewer,
        clock: () => now,
        version: '3.0.0',
      ).onSuccess();
      expect(reviewer.requests, 2);
    },
  );

  test('fresh state, first run and no own work skip the store', () async {
    final settings = await _settings();
    final reviewer = _FakeReviewer();
    await _prompt(settings, reviewer, hasOwnData: () => false).onSuccess();
    await settings.setOnboardingCompleted(false);
    await _prompt(settings, reviewer).onSuccess();
    await settings.setOnboardingCompleted(true);
    await settings.setReviewState(ReviewState());
    await _prompt(settings, reviewer).onSuccess();
    expect(reviewer.availabilityChecks, 0);
  });

  test('simultaneous triggers ask once', () async {
    final settings = await _settings();
    final reviewer = _FakeReviewer()..availability = Completer<bool>();
    final prompt = _prompt(settings, reviewer);
    final first = prompt.onSuccess();
    final second = prompt.onSuccess();
    await reviewer.checking.future;
    reviewer.availability!.complete(true);
    await Future.wait([first, second]);
    expect(reviewer.requests, 1);
    expect(reviewer.availabilityChecks, 1);
    expect(settings.reviewState.requestCount, 1);
  });

  test('recordOpen and simultaneous successes preserve all counters', () async {
    final settings = await _settings();
    await settings.setReviewState(
      ReviewState(
        firstLaunch: DateTime(2026, 11, 3),
        lastOpenDay: DateTime(2026, 11, 12),
        openDays: 4,
      ),
    );
    final reviewer = _FakeReviewer();
    final prompt = _prompt(settings, reviewer);
    await Future.wait([
      prompt.recordOpen(),
      prompt.onSuccess(),
      prompt.onSuccess(),
    ]);
    expect(settings.reviewState.openDays, 5);
    expect(settings.reviewState.requestCount, 1);
    expect(reviewer.requests, 1);
  });

  test('a pending store dialog does not hold the counter queue', () async {
    final settings = await _settings();
    final reviewer = _FakeReviewer()..dialog = Completer<void>();
    final requested = Completer<void>();
    reviewer.onRequest = requested.complete;
    final prompt = _prompt(settings, reviewer);
    final pending = prompt.onSuccess();
    await requested.future;
    await prompt.recordOpen();
    expect(settings.reviewState.openDays, 6);
    expect(settings.reviewState.requestCount, 1);
    reviewer.dialog!.complete();
    await pending;
  });

  test('recordOpen uses local civil days from the injected clock', () async {
    final settings = await _settings();
    await settings.setReviewState(ReviewState());
    var now = DateTime(2026, 3, 28, 23);
    final prompt = _prompt(settings, _FakeReviewer(), clock: () => now);
    await prompt.recordOpen();
    await prompt.recordOpen();
    now = DateTime(2026, 3, 29, 1);
    await prompt.recordOpen();
    now = DateTime(2026, 3, 28);
    await prompt.recordOpen();
    expect(settings.reviewState.firstLaunch, DateTime.utc(2026, 3, 28));
    expect(settings.reviewState.openDays, 2);
    expect(settings.reviewState.lastOpenDay, DateTime.utc(2026, 3, 29));
    now = DateTime.utc(2026, 4, 2, 23, 30);
    await prompt.recordOpen();
    final local = now.toLocal();
    expect(
      settings.reviewState.lastOpenDay,
      DateTime.utc(local.year, local.month, local.day),
    );
  });

  test('markQuiet before success lasts for the session', () async {
    final settings = await _settings();
    final reviewer = _FakeReviewer();
    final prompt = _prompt(settings, reviewer)..markQuiet();
    await prompt.onSuccess();
    await prompt.onSuccess();
    expect(reviewer.availabilityChecks, 0);
    expect(settings.reviewState.requestCount, 0);
    await _prompt(settings, reviewer).onSuccess();
    expect(reviewer.requests, 1);
  });

  for (final change in ['quiet', 'first run', 'own data']) {
    test(
      '$change during isAvailable prevents request and history write',
      () async {
        final settings = await _settings();
        final before = settings.reviewState.toJson();
        final reviewer = _FakeReviewer()..availability = Completer<bool>();
        var own = true;
        final prompt = _prompt(settings, reviewer, hasOwnData: () => own);
        final pending = prompt.onSuccess();
        await reviewer.checking.future;
        if (change == 'quiet') prompt.markQuiet();
        if (change == 'first run') await settings.setOnboardingCompleted(false);
        if (change == 'own data') own = false;
        reviewer.availability!.complete(true);
        await pending;
        expect(reviewer.requests, 0);
        expect(settings.reviewState.toJson(), before);
      },
    );
  }

  test(
    'quiet while the request is being written: kept, but not asked',
    () async {
      final store = _ControlledStore();
      final settings = StoredAppSettingsRepository(
        store,
        initial: AppSettingsState(onboardingCompleted: true),
      );
      await settings.setReviewState(_eligible());
      final reviewer = _FakeReviewer();
      final prompt = _prompt(settings, reviewer);
      store.reviewWriteGate = Completer<void>();
      final pending = prompt.onSuccess();
      // The eligibility write was the first; wait for the request's one.
      while (store.reviewWrites < 2) {
        await Future<void>.delayed(Duration.zero);
      }
      prompt.markQuiet();
      store.reviewWriteGate!.complete();
      await pending;
      expect(reviewer.requests, 0);
      expect(settings.reviewState.requestCount, 1);
    },
  );

  for (final throws in [false, true]) {
    test('unavailable (throws: $throws) counts and stops at three', () async {
      final settings = await _settings();
      final reviewer = _FakeReviewer()
        ..available = false
        ..availableThrows = throws;
      final prompt = _prompt(settings, reviewer);
      for (var i = 1; i <= 3; i++) {
        await prompt.onSuccess();
        expect(settings.reviewState.unavailableCount, i);
      }
      await prompt.onSuccess();
      expect(reviewer.availabilityChecks, 3);
      expect(reviewer.requests, 0);
      expect(settings.reviewState.requestCount, 0);
    });
  }

  test(
    'request and listing exceptions are swallowed; request remains recorded',
    () async {
      final settings = await _settings();
      final reviewer = _FakeReviewer()
        ..requestThrows = true
        ..listingThrows = true;
      final prompt = _prompt(settings, reviewer);
      await expectLater(prompt.onSuccess(), completes);
      await prompt.onSuccess();
      expect(reviewer.requests, 1);
      expect(settings.reviewState.requestCount, 1);
      await expectLater(prompt.openStoreListing(), completes);
      expect(reviewer.listings, 1);
    },
  );

  test(
    'explicit listing bypasses eligibility without recording a request',
    () async {
      final settings = await _settings();
      final reviewer = _FakeReviewer();
      final prompt = _prompt(settings, reviewer, hasOwnData: () => false)
        ..markQuiet();
      await prompt.openStoreListing();
      expect(reviewer.listings, 1);
      expect(reviewer.availabilityChecks, 0);
      expect(settings.reviewState.requestCount, 0);
    },
  );

  test(
    'storage exceptions are swallowed and the serial queue recovers',
    () async {
      final store = _FailingStore();
      final settings = StoredAppSettingsRepository(
        store,
        initial: AppSettingsState(onboardingCompleted: true),
      );
      final reviewer = _FakeReviewer();
      final prompt = _prompt(settings, reviewer);
      await expectLater(prompt.recordOpen(), completes);
      store.fail = false;
      await settings.setReviewState(_eligible());
      store.fail = true;
      await expectLater(prompt.onSuccess(), completes);
      expect(reviewer.requests, 0);
      reviewer.available = false;
      await expectLater(prompt.onSuccess(), completes);
      expect(settings.reviewState.unavailableCount, 0);
      store.fail = false;
      reviewer.available = true;
      await prompt.recordOpen();
      await prompt.onSuccess();
      expect(reviewer.requests, 1);
      expect(settings.reviewState.openDays, 6);
    },
  );

  group('review state persistence and migration', () {
    test('round trip survives load', () async {
      final h = await harness();
      final state = _eligible()
          .withRequestOn(_today, '2.0.0')
          .withUnavailable();
      await h.appSettings.setReviewState(state);
      final reopened = StoredAppSettingsRepository(h.store);
      await reopened.load();
      expect(reopened.reviewState.toJson(), state.toJson());
    });

    for (final scenario in ['unavailable', 'asked', 'empty']) {
      test('migrates $scenario once and removes both old keys', () async {
        final store = InMemoryKeyValueStore({
          'review_prompt_asked': scenario != 'empty',
          'review_prompt_unavailable': scenario == 'unavailable' ? 8 : 2,
        });
        var now = _today;
        final settings = StoredAppSettingsRepository(store, clock: () => now);
        await settings.load();
        final state = settings.reviewState;
        expect(state.requestCount, scenario == 'asked' ? 1 : 0);
        // Counts below the limit are kept, the limit is the cap.
        expect(state.unavailableCount, scenario == 'unavailable' ? 3 : 2);
        expect(state.lastRequestVersion, isNull);
        expect(
          state.lastRequestDay,
          scenario == 'asked' ? DateTime.utc(2026, 11, 13) : null,
        );
        expect(await store.containsKey('review_state'), isTrue);
        expect(await store.containsKey('review_prompt_asked'), isFalse);
        expect(await store.containsKey('review_prompt_unavailable'), isFalse);
        now = DateTime(2027, 1, 1);
        await settings.load();
        expect(settings.reviewState.toJson(), state.toJson());
      });
    }

    test('an unreadable history is left as it is on disk', () async {
      final stored = jsonEncode(
        _eligible().withRequestOn(_today, '2.0.0').toJson(),
      );
      final store = _ControlledStore({'review_state': stored})
        ..reviewReadThrows = true;
      final settings = StoredAppSettingsRepository(
        store,
        initial: AppSettingsState(onboardingCompleted: true),
      );
      await expectLater(settings.load(), completes);
      expect(settings.reviewState.toJson(), ReviewState().toJson());
      final reviewer = _FakeReviewer();
      final prompt = _prompt(settings, reviewer);
      await prompt.recordOpen();
      await prompt.onSuccess();
      expect(reviewer.requests, 0);
      expect(store.reviewWrites, 0);
      expect(await store.memory.getString('review_state'), stored);

      // Readable again: a new load takes the stored history and writes resume.
      store.reviewReadThrows = false;
      await settings.load();
      expect(settings.reviewState.requestCount, 1);
      await prompt.recordOpen();
      expect(store.reviewWrites, 1);
    });

    test(
      'an unreadable history then a migration persists the migration',
      () async {
        final store = _ControlledStore({'review_prompt_asked': true})
          ..reviewReadThrows = true;
        final settings = StoredAppSettingsRepository(
          store,
          clock: () => _today,
        );
        await settings.load();
        store.reviewReadThrows = false;
        await settings.load();
        expect(settings.reviewState.requestCount, 1);
        expect(await store.memory.containsKey('review_state'), isTrue);
        expect(await store.memory.containsKey('review_prompt_asked'), isFalse);
      },
    );

    test(
      'malformed existing JSON is empty and does not rerun migration',
      () async {
        final store = InMemoryKeyValueStore({
          'review_state': '{',
          'review_prompt_asked': true,
        });
        final settings = StoredAppSettingsRepository(store);
        await settings.load();
        expect(settings.reviewState.toJson(), ReviewState().toJson());
      },
    );

    test(
      'JSON and ZIP exclude review state; all restore paths preserve it',
      () async {
        final h = await harness();
        final state = _eligible()
            .withRequestOn(_today, '2.0.0')
            .withUnavailable();
        await h.appSettings.setReviewState(state);
        final backup = h.backup();
        final json = backup.exportJson();
        expect(json, isNot(contains('review')));
        expect(
          jsonEncode(h.appSettings.state.toJson()),
          isNot(contains('review')),
        );
        final archive = BackupArchiveService(backup: backup, photos: h.photos);
        final zip = await archive.exportArchive();
        final document = ZipDecoder().decodeBytes(zip).findFile('backup.json')!;
        expect(utf8.decode(document.content), isNot(contains('review')));
        // Even unknown fields from an external backup cannot replace local history.
        final payload = jsonDecode(json) as Map<String, dynamic>;
        payload['review_state'] = ReviewState().toJson();
        (payload['appSettings'] as Map<String, dynamic>)['review_state'] =
            ReviewState().toJson();
        await backup.importJson(jsonEncode(payload));
        expect(h.appSettings.reviewState.toJson(), state.toJson());
        await archive.importArchive(zip);
        await h.appSettings.restore(AppSettingsState());
        expect(h.appSettings.reviewState.toJson(), state.toJson());
        final reopened = StoredAppSettingsRepository(h.store);
        await reopened.load();
        expect(reopened.reviewState.toJson(), state.toJson());
      },
    );
  });
}
