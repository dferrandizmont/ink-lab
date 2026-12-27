import 'dart:async';
import 'dart:convert';

import '../core/json_value.dart';
import '../core/models.dart';
import '../core/review_policy.dart';
import 'app_settings_state.dart';
import 'brand_scoping.dart';
import 'key_value_store.dart';
import 'onboarding_draft.dart';
import 'replay_stream.dart';
import 'user_data_recovery.dart';

/// Reads and writes the user's app settings: active brand and scope, pack
/// selection, owned markers, favourites (brand-scoped), name display mode and
/// the onboarding flag.
///
/// The Kotlin original exposed a `StateFlow`; here the equivalent is [changes]
/// (a broadcast stream that replays the current snapshot to every new
/// listener) plus [settingsChanges] for the pure-Dart collection settings.
abstract class AppSettingsRepository {
  /// The complete snapshot.
  AppSettingsState get state;

  /// Collection settings only ([AppSettings]).
  AppSettings get settings;

  MarkerBrand get brand;
  BrandScope get scope;

  /// Brand-scoped favourites (`brandId:CODE`).
  Set<String> get favorites;
  NameDisplayMode get nameDisplayMode;
  bool get onboardingCompleted;

  /// Review history for this installation, outside [state] and backups.
  ReviewState get reviewState;

  /// The first-run setup left half-way (step and choices), or null. Not part
  /// of [state] or of backups: it is cleared when the setup ends.
  OnboardingDraft? get onboardingDraft;

  /// Light / dark / system appearance.
  AppThemeMode get themeMode;

  /// App language (system / Spanish / English).
  AppLanguage get language;

  /// Whether the navigation rail of a wide screen shows its labels beside the
  /// icons (default: folded).
  bool get railExpanded;

  /// Whether the user closed the "Try your markers" card of the Swatches tab.
  bool get pageTryEntryHidden;

  /// Emits the current snapshot immediately, then every change.
  Stream<AppSettingsState> get changes;

  /// [changes] projected onto the collection settings.
  Stream<AppSettings> get settingsChanges;

  /// Reads every stored value into the snapshot (idempotent).
  Future<void> load();

  Future<void> setBrand(MarkerBrand brand);
  Future<void> setScope(BrandScope scope);

  /// The Ohuhu sets the user owns.
  Future<void> setOwnedSetIds(Set<String> ids);

  /// The single markers the user added by hand (brand-scoped ids).
  Future<void> setExtraMarkerIds(Set<String> ids);

  /// Adds [ids] to the single markers the user owns, keeping the ones they
  /// already have.
  ///
  /// The ids are added to the collection the repository holds when the write
  /// runs: a marker the user added elsewhere in between is never lost. Two
  /// calls that overlap are applied one after the other, never on the same
  /// state.
  /// Returns the canonical IDs actually inserted by this write.
  Future<Set<String>> addExtraMarkerIds(Set<String> ids);

  /// Removes [ids] from the single markers the user owns.
  ///
  /// The ids are taken from the collection the repository holds when the
  /// write runs: a marker the user added elsewhere in between is never lost.
  /// Two calls that overlap are applied one after the other, never on the
  /// same state. Returns the ids actually removed. The collection is written
  /// even when nothing changes, so a rollback also repairs what is on disk.
  Future<Set<String>> removeExtraMarkerIds(Set<String> ids);

  /// Same as [setExtraMarkerIds] (the name older call sites use).
  Future<void> setOwnedMarkerCodes(Set<String> codes);

  /// Replaces the whole collection in one change.
  Future<void> setCollection(AppSettings settings);

  /// Applies [change] to the latest collection when its write runs.
  Future<void> updateCollection(AppSettings Function(AppSettings) change);
  Future<void> setMatchSuggestUnowned(bool value);

  /// Whether the colours the user stored for their markers are used.
  Future<void> setUseOwnColors(bool value);
  Future<void> setFavorites(Set<String> colorIds);

  /// Adds [add] to the favourites and takes out [remove] in one write,
  /// applied to the favourites as they are when the write runs (in the same
  /// queue as every other favourite and collection write), and answers what
  /// really changed. Written even when nothing changes.
  Future<({Set<String> added, Set<String> removed})> updateFavorites({
    Set<String> add = const <String>{},
    Set<String> remove = const <String>{},
  });
  Future<void> setNameDisplayMode(NameDisplayMode mode);
  Future<void> setOnboardingCompleted(bool value);

  /// Saves the half-done setup, or forgets it when [draft] is null.
  Future<void> setOnboardingDraft(OnboardingDraft? draft);
  Future<void> setThemeMode(AppThemeMode mode);
  Future<void> setLanguage(AppLanguage language);

  /// Unfolds (true) or folds (false) the navigation rail of a wide screen.
  Future<void> setRailExpanded(bool value);

  /// Hides (true) or shows (false) the "Try your markers" card of the
  /// Swatches tab.
  Future<void> setPageTryEntryHidden(bool value);

  /// When a backup file was last saved or shared on this device, or `null`.
  DateTime? get lastBackupAt;

  /// Stores [time] as the moment of the last backup file.
  Future<void> setLastBackupAt(DateTime time);

  /// Persists the local review history as one JSON string.
  Future<void> setReviewState(ReviewState state);

  /// Replaces the whole snapshot, as a backup restore does. The date of the
  /// last backup is kept: it describes this device, not the backup.
  Future<void> restore(AppSettingsState state);

  /// Whether [colorId] is a favourite (the id is scoped first).
  bool isFavorite(String colorId);

  /// Adds [colorId] to favourites, or removes it when already present.
  Future<void> toggleFavorite(String colorId);
}

/// [AppSettingsRepository] on top of a [KeyValueStore].
///
/// Storage keys (stable, descriptive names; the legacy shapes the earlier
/// Kotlin app is known to have written — bare, unscoped favourite codes — are
/// still read):
///
/// * `active_brand`, `brand_scope`
/// * `owned_set_ids`, `extra_marker_ids` (the collection). Older versions
///   wrote `pack_selection_mode`, `selected_core_set_ids`,
///   `selected_addon_set_ids` and `owned_marker_codes`: [load] migrates them
///   once (see [AppSettings.fromLegacy]) and writes the new keys.
/// * `match_suggest_unowned`, `use_own_colors`, `rail_expanded` (the
///   navigation rail of a wide screen is unfolded)
/// * `favorite_marker_ids` (brand-scoped) with legacy fallback
///   `favorite_marker_codes`
/// * `name_display_mode`, `onboarding_completed`, `theme_mode`, `language`
/// * `onboarding_draft`: the half-done first-run setup as one JSON string
///   (removed when the setup ends; not part of the snapshot or of backups)
/// * `last_backup_at` (epoch milliseconds; never part of a backup)
/// * `review_state`: review history as one JSON string (never part of the
///   snapshot or backups); [load] migrates and removes `review_prompt_asked`
///   and `review_prompt_unavailable` once.
final class StoredAppSettingsRepository implements AppSettingsRepository {
  StoredAppSettingsRepository(
    this._store, {
    AppSettingsState? initial,
    DateTime Function()? clock,
  }) : _state = initial ?? AppSettingsState(),
       _clock = clock ?? DateTime.now;

  /// Convenience: open the platform store and load it.
  static Future<StoredAppSettingsRepository> open() async {
    final repository = StoredAppSettingsRepository(
      await SharedPreferencesStore.open(),
    );
    await repository.load();
    return repository;
  }

  static const String keyBrand = 'active_brand';
  static const String keyScope = 'brand_scope';
  static const String keyPackSelectionMode = 'pack_selection_mode';
  static const String keySelectedCoreSetIds = 'selected_core_set_ids';
  static const String keySelectedAddonSetIds = 'selected_addon_set_ids';
  static const String keyOwnedMarkerCodes = 'owned_marker_codes';
  static const String keyOwnedSetIds = 'owned_set_ids';
  static const String keyExtraMarkerIds = 'extra_marker_ids';
  static const String keyChosenSeriesIds = 'chosen_series_ids';
  static const String keyMatchSuggestUnowned = 'match_suggest_unowned';
  static const String keyUseOwnColors = 'use_own_colors';
  static const String keyRailExpanded = 'rail_expanded';
  static const String keyPageTryEntryHidden = 'page_try_entry_hidden';
  static const String keyFavorites = 'favorite_marker_ids';
  static const String keyLegacyFavorites = 'favorite_marker_codes';
  static const String keyNameDisplayMode = 'name_display_mode';
  static const String keyOnboardingCompleted = 'onboarding_completed';
  static const String keyThemeMode = 'theme_mode';
  static const String keyLanguage = 'language';
  static const String keyOnboardingDraft = 'onboarding_draft';
  static const String keyLastBackupAt = 'last_backup_at';

  /// Local review history, excluded from settings snapshots and backups.
  static const String keyReviewState = 'review_state';
  static const String keyReviewPromptAsked = 'review_prompt_asked';
  static const String keyReviewPromptUnavailable = 'review_prompt_unavailable';

  final KeyValueStore _store;
  final DateTime Function() _clock;
  final StreamController<AppSettingsState> _controller =
      StreamController<AppSettingsState>.broadcast();

  AppSettingsState _state;
  OnboardingDraft? _draft;
  ReviewState _reviewState = ReviewState();

  /// The stored review history could not be read at [load]: it is left alone.
  bool _reviewStateUnreadable = false;

  @override
  AppSettingsState get state => _state;

  @override
  AppSettings get settings => _state.settings;

  @override
  MarkerBrand get brand => _state.brand;

  @override
  BrandScope get scope => _state.scope;

  @override
  Set<String> get favorites => _state.favorites;

  @override
  NameDisplayMode get nameDisplayMode => _state.nameDisplayMode;

  @override
  bool get onboardingCompleted => _state.onboardingCompleted;

  @override
  OnboardingDraft? get onboardingDraft => _draft;

  @override
  ReviewState get reviewState => _reviewState;

  @override
  AppThemeMode get themeMode => _state.themeMode;

  @override
  AppLanguage get language => _state.language;

  @override
  bool get railExpanded => _state.railExpanded;

  @override
  bool get pageTryEntryHidden => _state.pageTryEntryHidden;

  @override
  DateTime? get lastBackupAt {
    final int? millis = _state.lastBackupAtEpochMs;
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }

  @override
  Stream<AppSettingsState> get changes =>
      replayStream<AppSettingsState>(() => _state, _controller.stream);

  @override
  Stream<AppSettings> get settingsChanges =>
      changes.map((state) => state.settings);

  @override
  Future<void> load() => _enqueue(_load);

  Future<void> _load() async {
    final lists = Future.wait([
      _store.getStringList(keyOwnedSetIds),
      _store.getStringList(keyExtraMarkerIds),
      _store.getStringList(keyChosenSeriesIds),
      _store.getStringList(keyFavorites),
    ]);
    final strings = Future.wait([
      _store.getString(keyOnboardingDraft),
      _store.getString(keyScope),
      _store.getString(keyNameDisplayMode),
      _store.getString(keyThemeMode),
      _store.getString(keyLanguage),
      _store.getString(keyBrand),
    ]);
    final flags = Future.wait([
      _store.getBool(keyOnboardingCompleted),
      _store.getBool(keyMatchSuggestUnowned),
      _store.getBool(keyUseOwnColors),
      _store.getBool(keyRailExpanded),
      _store.getBool(keyPageTryEntryHidden),
    ]);
    final backupTime = _store.getInt(keyLastBackupAt);
    await Future.wait<void>([lists, strings, flags, backupTime]);
    final [rawSets, rawExtras, rawSeries, rawFavorites] = await lists;
    final [draft, rawScope, rawNameMode, rawTheme, rawLanguage, rawBrand] =
        await strings;
    final [onboarded, matchUnowned, useOwnColors, railExpanded, pageTryHidden] =
        await flags;
    final bool migrate =
        rawSets == null &&
        rawExtras == null &&
        !_store.preferenceDamaged(keyOwnedSetIds) &&
        !_store.preferenceDamaged(keyExtraMarkerIds);
    AppSettings collection;
    var legacyConfigured = false;
    if (migrate) {
      final legacyLists = Future.wait([
        _store.getStringList(keySelectedCoreSetIds),
        _store.getStringList(keySelectedAddonSetIds),
        _store.getStringList(keyOwnedMarkerCodes),
      ]);
      final legacyMode = _store.getString(keyPackSelectionMode);
      await Future.wait<void>([legacyLists, legacyMode]);
      final [rawCore, rawAddon, rawOwned] = await legacyLists;
      legacyConfigured =
          rawCore != null ||
          rawAddon != null ||
          (rawOwned != null && rawOwned.isNotEmpty);
      final legacy = AppSettings.fromLegacy(
        singlePackMode: (await legacyMode)?.toLowerCase() != 'compare',
        selectedCoreSetIds: rawCore?.toSet(),
        selectedAddonSetIds: rawAddon?.toSet() ?? const {},
        ownedMarkerCodes: rawOwned?.toSet() ?? const {},
      );
      collection = legacy.copyWith(
        extraMarkerIds: scopedColorIds(legacy.extraMarkerIds),
      );
    } else {
      collection = AppSettings(
        ownedSetIds: rawSets?.toSet() ?? const {},
        extraMarkerIds: scopedColorIds(rawExtras ?? const []),
        chosenSeriesIds: rawSeries?.toSet() ?? const {},
      );
    }
    final legacyFavorites = rawFavorites == null
        ? await _store.getStringList(keyLegacyFavorites)
        : null;

    _draft = OnboardingDraft.decode(draft);
    if (_draft == null && draft != null && draft.trim().isNotEmpty) {
      await _store.preservePreference(keyOnboardingDraft, draft);
    }
    final scope = await _decodeOption(
      keyScope,
      rawScope,
      BrandScope.values,
      BrandScope.singleBrand,
    );
    final nameDisplayMode = await _decodeOption(
      keyNameDisplayMode,
      rawNameMode,
      NameDisplayMode.values,
      NameDisplayMode.newOnly,
    );
    final theme = await _decodeOption(
      keyThemeMode,
      rawTheme,
      AppThemeMode.values,
      AppThemeMode.system,
    );
    final language = AppLanguage.fromJson(rawLanguage);
    if (rawLanguage != null &&
        language == AppLanguage.system &&
        rawLanguage.trim().toLowerCase() != 'system') {
      await _store.preservePreference(keyLanguage, rawLanguage);
    }
    if (rawBrand != null && !MarkerBrand.byId.containsKey(rawBrand.trim())) {
      await _store.preservePreference(keyBrand, rawBrand);
    }
    _state = AppSettingsState(
      brand: MarkerBrand.fromAvailableId(rawBrand),
      scope: scope,
      settings: collection,
      favorites: scopedColorIds(rawFavorites ?? legacyFavorites ?? const []),
      nameDisplayMode: nameDisplayMode,
      // Users of older versions who had set up a collection are not asked
      // for the first-run setup again.
      onboardingCompleted: (onboarded ?? false) || legacyConfigured,
      themeMode: theme,
      language: language,
      matchSuggestUnowned: matchUnowned ?? true,
      useOwnColors: useOwnColors ?? true,
      railExpanded: railExpanded ?? false,
      pageTryEntryHidden: pageTryHidden ?? false,
      lastBackupAtEpochMs: await backupTime,
    );
    if (migrate &&
        ![
          keyChosenSeriesIds,
          keySelectedCoreSetIds,
          keySelectedAddonSetIds,
          keyOwnedMarkerCodes,
          keyPackSelectionMode,
          keyOnboardingCompleted,
          keyOnboardingDraft,
        ].any(_store.preferenceDamaged)) {
      await _store.afterStartupReads(() async {
        await _store.setStringList(
          keyOwnedSetIds,
          sortedStrings(collection.ownedSetIds),
        );
        await _store.setStringList(
          keyExtraMarkerIds,
          sortedStrings(collection.extraMarkerIds),
        );
        if (legacyConfigured) {
          await _store.setBool(keyOnboardingCompleted, true);
        }
      });
    }
    await _store.afterStartupReads(_loadReviewState);
    _controller.add(_state);
  }

  Future<T> _decodeOption<T extends Enum>(
    String key,
    String? raw,
    List<T> values,
    T fallback,
  ) async {
    if (raw != null &&
        !values.any(
          (value) => value.name.toLowerCase() == raw.trim().toLowerCase(),
        )) {
      await _store.preservePreference(key, raw);
    }
    return _decode(values, raw, fallback);
  }

  /// Reads the review history, migrating the old keys once. Review tracking
  /// must never stop the app from starting. When the stored history cannot be
  /// read, it is kept as it is on disk: [setReviewState] writes nothing until
  /// a later load reads it, so the empty history in memory (which never
  /// allows a request) cannot overwrite the counts and the cooldowns.
  Future<void> _loadReviewState() async {
    ReviewState migrated;
    // A load that reads the history again lifts an earlier failure.
    _reviewStateUnreadable = false;
    try {
      final reviewJson = await _store.getString(keyReviewState);
      if (reviewJson != null) {
        _reviewState = ReviewState.fromJson(reviewJson);
        return;
      }
      final int unavailable =
          (await _store.getInt(keyReviewPromptUnavailable) ?? 0).clamp(
            0,
            ReviewPolicy.maxUnavailable,
          );
      final asked = await _store.getBool(keyReviewPromptAsked) ?? false;
      // An ask that was only the give-up after too many unavailable stores
      // is not a request.
      migrated = asked && unavailable < ReviewPolicy.maxUnavailable
          ? ReviewState(
              requestCount: 1,
              lastRequestDay: _clock().toLocal(),
              unavailableCount: unavailable,
            )
          : ReviewState(unavailableCount: unavailable);
    } catch (_) {
      _reviewState = ReviewState();
      _reviewStateUnreadable = true;
      return;
    }
    try {
      await _writeReviewState(migrated);
    } catch (_) {
      // Not written: the old keys stay and the migration runs again next time.
      _reviewState = migrated;
      return;
    }
    try {
      await _store.remove(keyReviewPromptAsked);
      await _store.remove(keyReviewPromptUnavailable);
    } catch (_) {
      // Harmless: `review_state` exists now, so the old keys are never read.
    }
  }

  @override
  Future<void> setBrand(MarkerBrand brand) => _enqueue(
    () => _apply(_state.copyWith(brand: brand), keys: {keyBrand: brand.id}),
  );

  @override
  Future<void> setScope(BrandScope scope) => _enqueue(
    () =>
        _apply(_state.copyWith(scope: scope), keys: {keyScope: scope.toJson()}),
  );

  @override
  Future<void> setOwnedSetIds(Set<String> ids) =>
      updateCollection((settings) => settings.copyWith(ownedSetIds: ids));

  @override
  Future<void> setExtraMarkerIds(Set<String> ids) =>
      updateCollection((settings) => settings.copyWith(extraMarkerIds: ids));

  @override
  Future<Set<String>> addExtraMarkerIds(Set<String> ids) {
    final Set<String> requested = scopedColorIds(ids);
    return _enqueue(() async {
      final Set<String> inserted = requested.difference(
        _state.settings.extraMarkerIds,
      );
      await _writeCollection(
        _state.settings.copyWith(
          extraMarkerIds: <String>{
            ..._state.settings.extraMarkerIds,
            ...inserted,
          },
        ),
      );
      return inserted;
    });
  }

  @override
  Future<Set<String>> removeExtraMarkerIds(Set<String> ids) =>
      _enqueue(() async {
        final Set<String> before = _state.settings.extraMarkerIds;
        final Set<String> next = <String>{...before}..removeAll(ids);
        await _writeCollection(_state.settings.copyWith(extraMarkerIds: next));
        return before.difference(_state.settings.extraMarkerIds);
      });

  @override
  Future<void> setOwnedMarkerCodes(Set<String> codes) =>
      setExtraMarkerIds(codes);

  @override
  Future<void> setCollection(AppSettings settings) =>
      _enqueue(() => _writeCollection(settings));

  /// Low-level write of a collection snapshot: normalises it and persists it.
  /// Not queued on its own; callers are expected to run it inside the queue.
  Future<void> _writeCollection(AppSettings settings) {
    final next = AppSettings(
      ownedSetIds: {
        for (final id in settings.ownedSetIds)
          if (id.trim().isNotEmpty) id.trim(),
      },
      extraMarkerIds: scopedColorIds(settings.extraMarkerIds),
      chosenSeriesIds: {
        for (final id in settings.chosenSeriesIds)
          if (MarkerLine.fromId(id) != null) id.trim(),
      },
    );
    return _apply(
      _state.copyWith(settings: next),
      stringListKeys: {
        keyOwnedSetIds: sortedStrings(next.ownedSetIds),
        keyExtraMarkerIds: sortedStrings(next.extraMarkerIds),
        keyChosenSeriesIds: sortedStrings(next.chosenSeriesIds),
      },
    );
  }

  @override
  Future<void> setMatchSuggestUnowned(bool value) => _enqueue(
    () => _apply(
      _state.copyWith(matchSuggestUnowned: value),
      boolKeys: {keyMatchSuggestUnowned: value},
    ),
  );

  @override
  Future<void> setUseOwnColors(bool value) => _enqueue(
    () => _apply(
      _state.copyWith(useOwnColors: value),
      boolKeys: {keyUseOwnColors: value},
    ),
  );

  @override
  Future<void> setFavorites(Set<String> colorIds) =>
      _enqueue(() => _writeFavorites(colorIds));

  @override
  Future<({Set<String> added, Set<String> removed})> updateFavorites({
    Set<String> add = const <String>{},
    Set<String> remove = const <String>{},
  }) => _enqueue(() async {
    final Set<String> before = _state.favorites;
    await _writeFavorites(
      <String>{...before, ...scopedColorIds(add)}
        ..removeAll(scopedColorIds(remove)),
    );
    return (
      added: _state.favorites.difference(before),
      removed: before.difference(_state.favorites),
    );
  });

  /// Writes the favourites; run it inside the queue.
  Future<void> _writeFavorites(Set<String> colorIds) {
    final scoped = scopedColorIds(colorIds);
    return _apply(
      _state.copyWith(favorites: scoped),
      stringListKeys: {keyFavorites: sortedStrings(scoped)},
    );
  }

  @override
  Future<void> setNameDisplayMode(NameDisplayMode mode) => _enqueue(
    () => _apply(
      _state.copyWith(nameDisplayMode: mode),
      keys: {keyNameDisplayMode: mode.toJson()},
    ),
  );

  @override
  Future<void> setOnboardingCompleted(bool value) => _enqueue(
    () => _apply(
      _state.copyWith(onboardingCompleted: value),
      boolKeys: {keyOnboardingCompleted: value},
    ),
  );

  @override
  Future<void> setOnboardingDraft(OnboardingDraft? draft) => _enqueue(() async {
    if (draft == null) {
      await _store.remove(keyOnboardingDraft);
    } else {
      await _store.setString(keyOnboardingDraft, draft.encode());
    }
    _draft = draft;
  });

  @override
  Future<void> setReviewState(ReviewState state) =>
      _enqueue(() => _writeReviewState(state));

  Future<void> _writeReviewState(ReviewState state) async {
    if (_reviewStateUnreadable) return;
    await _store.setString(keyReviewState, jsonEncode(state.toJson()));
    _reviewState = state;
  }

  @override
  Future<void> setThemeMode(AppThemeMode mode) => _enqueue(
    () => _apply(
      _state.copyWith(themeMode: mode),
      keys: {keyThemeMode: mode.toJson()},
    ),
  );

  @override
  Future<void> setRailExpanded(bool value) => _enqueue(
    () => _apply(
      _state.copyWith(railExpanded: value),
      boolKeys: {keyRailExpanded: value},
    ),
  );

  @override
  Future<void> setPageTryEntryHidden(bool value) => _enqueue(
    () => _apply(
      _state.copyWith(pageTryEntryHidden: value),
      boolKeys: {keyPageTryEntryHidden: value},
    ),
  );

  @override
  Future<void> setLanguage(AppLanguage language) => _enqueue(
    () => _apply(
      _state.copyWith(language: language),
      keys: {keyLanguage: language.toJson()},
    ),
  );

  @override
  Future<void> setLastBackupAt(DateTime time) => _enqueue(() {
    final int millis = time.millisecondsSinceEpoch;
    return _apply(
      _state.copyWith(lastBackupAtEpochMs: millis),
      intKeys: {keyLastBackupAt: millis},
    );
  });

  @override
  Future<void> restore(AppSettingsState state) =>
      _enqueue(() => _restore(state));

  Future<void> _restore(AppSettingsState state) => _apply(
    state.copyWith(lastBackupAtEpochMs: _state.lastBackupAtEpochMs),
    keys: {
      keyBrand: state.brand.id,
      keyScope: state.scope.toJson(),
      keyNameDisplayMode: state.nameDisplayMode.toJson(),
      keyThemeMode: state.themeMode.toJson(),
      keyLanguage: state.language.toJson(),
    },
    boolKeys: {
      keyOnboardingCompleted: state.onboardingCompleted,
      keyMatchSuggestUnowned: state.matchSuggestUnowned,
      keyUseOwnColors: state.useOwnColors,
      keyRailExpanded: state.railExpanded,
      keyPageTryEntryHidden: state.pageTryEntryHidden,
    },
    stringListKeys: {
      keyOwnedSetIds: sortedStrings(state.settings.ownedSetIds),
      keyExtraMarkerIds: sortedStrings(state.settings.extraMarkerIds),
      keyChosenSeriesIds: sortedStrings(state.settings.chosenSeriesIds),
      keyFavorites: sortedStrings(state.favorites),
    },
  );

  @override
  bool isFavorite(String colorId) {
    final scoped = scopedColorId(colorId);
    return scoped != null && _state.favorites.contains(scoped);
  }

  @override
  Future<void> toggleFavorite(String colorId) {
    final scoped = scopedColorId(colorId);
    if (scoped == null) return Future<void>.value();
    // Decided when the write runs, on the favourites as they are then.
    return _enqueue(() {
      final next = {..._state.favorites};
      if (next.contains(scoped)) {
        next.remove(scoped);
      } else {
        next.add(scoped);
      }
      return _writeFavorites(next);
    });
  }

  /// The settings writes, one after the other.
  ///
  /// Two changes that overlap (the user ticks two markers before the first
  /// write lands) must not read the same state: the second one would write
  /// the collection of before the first one and the marker of the first one
  /// would be lost.
  Future<void> _writes = Future<void>.value();

  /// Each settings job waits for the previous one to finish. A failure goes
  /// back to its caller, and the next job still runs from the stored state.
  Future<T> _enqueue<T>(Future<T> Function() action) {
    final Future<T> run = _writes.then((_) => action());
    _writes = run.then<void>((_) {}, onError: (Object _, StackTrace stack) {});
    return run;
  }

  @override
  Future<void> updateCollection(AppSettings Function(AppSettings) change) =>
      _enqueue(() => _writeCollection(change(_state.settings)));

  Future<void> _apply(
    AppSettingsState next, {
    Map<String, String> keys = const {},
    Map<String, bool> boolKeys = const {},
    Map<String, int> intKeys = const {},
    Map<String, List<String>> stringListKeys = const {},
  }) async {
    if (_store case final RecoveringKeyValueStore store) {
      store.checkWritable([
        ...keys.keys,
        ...boolKeys.keys,
        ...intKeys.keys,
        ...stringListKeys.keys,
      ]);
    }
    for (final entry in stringListKeys.entries) {
      await _store.setStringList(entry.key, entry.value);
    }
    for (final entry in keys.entries) {
      await _store.setString(entry.key, entry.value);
    }
    for (final entry in boolKeys.entries) {
      await _store.setBool(entry.key, entry.value);
    }
    for (final entry in intKeys.entries) {
      await _store.setInt(entry.key, entry.value);
    }
    _state = next;
    _controller.add(_state);
  }
}

T _decode<T extends Enum>(List<T> values, String? json, T fallback) {
  try {
    return decodeEnum(values, json);
  } on FormatException {
    return fallback;
  }
}
