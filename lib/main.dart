import 'dart:async' show unawaited;
import 'dart:io' show Directory, Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart'
    show getApplicationSupportDirectory;

import 'ai/ai.dart';
import 'app.dart';
import 'app_licenses.dart';
import 'app_scope.dart';
import 'core/app_version.dart' as app_version;
import 'core/error_log.dart';
import 'core/marker_repository.dart';
import 'core/palette_generator.dart' show PaletteGenerator;
import 'core/platform_info.dart';
import 'data/data.dart';
import 'data/idea_widget_sync.dart';
import 'data/page_try_draft.dart';
import 'data/preferences_file_recovery.dart';
import 'core/models.dart' show MarkerBrand;
import 'l10n/l10n.dart';
import 'ui/pages/ideas/idea_deep_link.dart';
import 'ui/pages/match/image_picker_service.dart';
import 'ui/pages/page_try/page_try_export.dart';
import 'ui/theme/app_theme.dart';
import 'ui/theme/tokens.dart';
import 'ui/widgets/ink_button.dart';

void main() {
  // The log of unhandled errors lives in the app support folder. Nothing here
  // waits for the disk: the folder is resolved when the first error is
  // written, and no handler can throw.
  final errorLog = ErrorLog(
    storage: FileErrorLogStorage(() async {
      final support = await getApplicationSupportDirectory();
      return Directory('${support.path}/error_log');
    }),
    appVersion: app_version.appVersion,
    platform: PlatformInfo.summary,
  );
  // One zone for the binding and the app, so the errors nobody caught land in
  // the log (and are still printed in debug).
  runGuardedByErrorLog(errorLog, () => _start(errorLog));
}

Future<void> _start(ErrorLog errorLog) async {
  WidgetsFlutterBinding.ensureInitialized();
  installErrorHandlers(errorLog);
  unawaited(errorLog.refresh());
  registerBundledLicences();
  await _launch(errorLog);
}

Future<void> _launch(ErrorLog errorLog) async {
  try {
    try {
      await _openApp(errorLog);
    } catch (error, stack) {
      if (!await setAsideDamagedPreferences(error)) rethrow;
      unawaited(errorLog.record(error, stack, source: 'startup'));
      await _openApp(errorLog, preferencesDamaged: true);
    }
  } catch (error, stack) {
    unawaited(errorLog.record(error, stack, source: 'startup'));
    runApp(_StartupRetry(retry: () => _launch(errorLog)));
  }
}

Future<void> _openApp(
  ErrorLog errorLog, {
  bool preferencesDamaged = false,
}) async {
  final preferences = SharedPreferencesAsyncStore();
  // Everything below starts at once: the preferences, the private files and
  // the scenes do not wait for each other.
  unawaited(
    preferences.readAhead(<String>{
      ..._startupKeys.keys,
      RestoreState.key,
      UserDataRecovery.noticeKey,
      UserDataRecovery.setAsideKey,
      CustomMarkerService.journalKey,
      CustomMarkerService.journalStepsKey,
      CustomMarkerService.supersededJournalKey,
      StoredCustomMarkerRepository.damagedNoticeKey,
    }),
  );
  final markers = MarkerRepository(loadAsset: rootBundle.loadString);
  // Awaited, with its errors, by loadStartupScenes below.
  markers.loadScenes().ignore();
  final restoreState = RestoreState(preferences);
  final recovery = UserDataRecovery(deferStartupWrites: true);
  if (preferencesDamaged) recovery.markSetAside(preferencesFileSections);
  final store = RecoveringKeyValueStore(preferences, recovery, _startupKeys);
  final settings = StoredAppSettingsRepository(store);
  final savedPalettes = StoredSavedPaletteRepository(store);
  final matchHistory = StoredColorMatchHistoryRepository(store);
  final ownColors = StoredOwnColorRepository(store);
  final wishlist = StoredWishlistRepository(store);
  final dried = StoredDriedMarkerRepository(store);
  // The diary's photos live in the app's private documents folder.
  final photoStore = DirectoryArtworkPhotoStore(() async {
    final documents = await artworkDocumentsDirectory();
    return Directory('${documents.path}/$artworkPhotosFolder');
  });
  // The saved Try on a page draft (its files and the markers it names).
  final draftStore = PageTryDraftStore();
  final artworkDiary = StoredArtworkDiaryRepository(
    store,
    photos: photoStore,
    // Files the saved page draft is based on are never deleted.
    draftStore: draftStore,
  );
  // The photos of the real paper swatches share the diary's private folder.
  final markerExtras = StoredMarkerExtrasRepository(
    store,
    dried: dried,
    photos: photoStore,
  );
  // The blending recipes: their own JSON file next to the diary's, and their
  // photos in the same private folder.
  final blendRecipes = StoredBlendRecipeRepository(
    storage: FileArtworkDiaryStorage(
      name: StoredBlendRecipeRepository.fileName,
    ),
    photos: artworkDiary.photoStore,
    recovery: recovery,
  );
  final aiSettings = StoredAiSettingsRepository(store);
  final ideaFavorites = StoredIdeaFavoritesRepository(store);
  // The user's own sets and markers live in a private JSON file.
  final customMarkers = StoredCustomMarkerRepository.files(store);
  // The charts printed for custom sets (never backed up).
  final chartPrints = StoredChartPrintRepository(store);
  await Future.wait([
    settings.load(),
    savedPalettes.load(),
    matchHistory.load(),
    ownColors.load(),
    wishlist.load(),
    dried.load(),
    markerExtras.load(),
    artworkDiary.load(),
    blendRecipes.load(),
    aiSettings.load(),
    ideaFavorites.load(),
    customMarkers.load(),
    chartPrints.load(),
  ]);
  bool settingsLost = preferencesDamaged;
  bool settingsCopied = true;
  if (!settingsLost && preferences.aheadIsEmpty) {
    final keys = await preferences.keys();
    settingsLost = await setAsideUnreadPreferences(keys);
    if (!settingsLost) {
      settingsLost = await preferencesEmptiedAfterUse(keys);
      // A file without bytes leaves nothing to keep.
      settingsCopied = !settingsLost;
    }
    settingsLost = settingsLost || await iosPreferencesSetAside();
  }
  if (settingsLost) {
    await recovery.rememberSetAside(
      preferences,
      preferencesFileSections,
      copied: settingsCopied,
    );
  } else {
    settingsLost = await recovery.loadSetAside(preferences);
  }
  final interruptedRestore = await restoreState.isPending();
  final hasCustomJournal =
      MarkerBrand.offersCustom &&
      await preferences.containsKey(CustomMarkerService.journalKey);
  markers
    ..ownColors = OwnColorOverlay(settings: settings, colors: ownColors)
    ..customMarkers = customMarkers;
  // Saved palettes and AI requests name their scene: have the catalogue ready.
  await loadStartupScenes(markers, settings.brand);
  final secrets = SecureSecretStore();
  // The iOS Keychain outlives the app: drop a key a deleted copy left.
  if (Platform.isIOS) {
    await clearSecretsLeftByEarlierInstall(
      store: store,
      secrets: secrets,
      newInstall: !settingsLost,
    );
  }
  await recovery.finishStartup();
  try {
    await recovery.loadNotice(preferences);
  } catch (_) {
    // The notice is shown again.
  }
  final suspendCleanup = RecoveryProtection.holds(
    interruptedRestore: interruptedRestore,
    recovery: recovery,
  );
  if (!suspendCleanup) {
    unawaited(PhotoPickerCache.platform.removeCopies());
    unawaited(removeExpiredPageTryShares());
  }
  // A marker leaves the wishlist when it joins the collection. One instance,
  // held on the scope, so an Undo or a restore can pause it.
  final wishlistSync = WishlistOwnershipSync(
    settings: settings,
    wishlist: wishlist,
    markers: markers,
  );
  final customMarkerService = CustomMarkerService(
    repository: customMarkers,
    settings: settings,
    wishlist: wishlist,
    dried: dried,
    extras: markerExtras,
    savedPalettes: savedPalettes,
    artworkDiary: artworkDiary,
    blendRecipes: blendRecipes,
    matchHistory: matchHistory,
    wishlistSync: wishlistSync,
    store: store,
    draftMarkerIds: draftStore.markerIdsInUse,
    journalPending: suspendCleanup && hasCustomJournal,
  );
  // Unless something is uncertain, an operation the app was killed in the
  // middle of is rolled back, and photos kept for an Undo that can no longer
  // happen are let go, before the wishlist sync takes its first baseline and
  // before the UI opens.
  final recoveryProtection = RecoveryProtection(
    references: ArtworkPhotoReferences.of(photoStore),
    restoreState: restoreState,
    recovery: recovery,
    interruptedRestore: interruptedRestore,
    recoverCustomMarkers: () => recoverStartupCustomMarkers(
      markers,
      settings,
      customMarkerService.recover,
    ),
    startWishlistSync: wishlistSync.start,
    retryPendingDeletes: artworkDiary.retryPendingDeletes,
  );
  await recoveryProtection.lift();
  // The "Idea of the day" home-screen widget (Android): keep its data current
  // and open the idea it was tapped on. Both do nothing elsewhere.
  IdeaWidgetSync(settings: settings, markers: markers, dried: dried).start();
  unawaited(listenToIdeaWidgetLinks());
  preferences.endReadAhead();
  runApp(
    AppScope(
      settings: settings,
      savedPalettes: savedPalettes,
      matchHistory: matchHistory,
      ownColors: ownColors,
      wishlist: wishlist,
      dried: dried,
      markerExtras: markerExtras,
      artworkDiary: artworkDiary,
      blendRecipes: blendRecipes,
      aiSettings: aiSettings,
      ideaFavorites: ideaFavorites,
      secrets: secrets,
      markers: markers,
      customMarkerRepository: customMarkers,
      customMarkerService: customMarkerService,
      chartPrints: chartPrints,
      wishlistSync: wishlistSync,
      restoreState: restoreState,
      interruptedRestore: interruptedRestore,
      recoveryProtection: recoveryProtection,
      dataRecovery: recovery,
      errorLog: errorLog,
      reviewPrompt: ReviewPrompt(
        settings: settings,
        appVersion: app_version.appVersion,
        hasOwnData: () =>
            savedPalettes.exportByBrand().values.any(
              (list) => list.isNotEmpty,
            ) ||
            artworkDiary.entries.isNotEmpty,
      ),
      aiService: AiService(
        aiSettings: aiSettings,
        secrets: secrets,
        localAdvisor: const PaletteGenerator(),
      ),
      child: const InkLabApp(),
    ),
  );
}

@visibleForTesting
Future<void> loadStartupScenes(MarkerRepository markers, MarkerBrand brand) {
  if (!brand.isCustom) _warmCatalogue(markers, brand);
  return markers.loadScenes();
}

@visibleForTesting
Future<void> recoverStartupCustomMarkers(
  MarkerRepository markers,
  AppSettingsRepository settings,
  Future<void> Function() recover,
) async {
  await recover();
  final brand = settings.brand;
  if (brand.isCustom) _warmCatalogue(markers, brand);
}

void _warmCatalogue(MarkerRepository markers, MarkerBrand brand) {
  // The normal catalogue loader can retry a failed warm-up.
  unawaited(
    Future.sync(() => markers.loadColors(brand))
        .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
  );
}

final _startupKeys = <String, UserData>{
  for (final key in [
    StoredAppSettingsRepository.keyBrand,
    StoredAppSettingsRepository.keyScope,
    StoredAppSettingsRepository.keyPackSelectionMode,
    StoredAppSettingsRepository.keySelectedCoreSetIds,
    StoredAppSettingsRepository.keySelectedAddonSetIds,
    StoredAppSettingsRepository.keyOwnedMarkerCodes,
    StoredAppSettingsRepository.keyOwnedSetIds,
    StoredAppSettingsRepository.keyExtraMarkerIds,
    StoredAppSettingsRepository.keyChosenSeriesIds,
    StoredAppSettingsRepository.keyMatchSuggestUnowned,
    StoredAppSettingsRepository.keyUseOwnColors,
    StoredAppSettingsRepository.keyRailExpanded,
    StoredAppSettingsRepository.keyPageTryEntryHidden,
    StoredAppSettingsRepository.keyFavorites,
    StoredAppSettingsRepository.keyLegacyFavorites,
    StoredAppSettingsRepository.keyNameDisplayMode,
    StoredAppSettingsRepository.keyOnboardingCompleted,
    StoredAppSettingsRepository.keyThemeMode,
    StoredAppSettingsRepository.keyLanguage,
    StoredAppSettingsRepository.keyOnboardingDraft,
    StoredAppSettingsRepository.keyLastBackupAt,
  ])
    key: UserData.settings,
  for (final brand in MarkerBrand.values)
    StoredSavedPaletteRepository.keyFor(brand): UserData.palettes,
  StoredColorMatchHistoryRepository.key: UserData.matchHistory,
  StoredOwnColorRepository.key: UserData.ownColors,
  StoredWishlistRepository.storageKey: UserData.wishlist,
  StoredDriedMarkerRepository.storageKey: UserData.dried,
  StoredMarkerExtrasRepository.runningOutKey: UserData.markerExtras,
  StoredMarkerExtrasRepository.notesKey: UserData.markerExtras,
  StoredMarkerExtrasRepository.photosKey: UserData.swatchPhotos,
  StoredMarkerExtrasRepository.pendingPhotoDeletesKey: UserData.swatchPhotos,
  StoredArtworkDiaryRepository.storageKey: UserData.diary,
  StoredAiSettingsRepository.key: UserData.aiSettings,
  StoredIdeaFavoritesRepository.favoritesKey: UserData.ideas,
  StoredIdeaFavoritesRepository.recentKey: UserData.ideas,
  StoredChartPrintRepository.key: UserData.chartPrints,
};

class _StartupRetry extends StatefulWidget {
  const _StartupRetry({required this.retry});
  final Future<void> Function() retry;

  @override
  State<_StartupRetry> createState() => _StartupRetryState();
}

class _StartupRetryState extends State<_StartupRetry> {
  bool _busy = false;

  Future<void> _retry() async {
    setState(() => _busy = true);
    try {
      await widget.retry();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    localeListResolutionCallback: InkLabApp.resolveLocales,
    home: Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(InkSpacing.s24),
            child: Builder(
              builder: (context) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(context.l10n.startupReadFailed),
                  const SizedBox(height: InkSpacing.s12),
                  InkButton(
                    label: context.l10n.commonTryAgain,
                    loading: _busy,
                    onPressed: _retry,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
