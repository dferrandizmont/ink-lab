import 'package:flutter/widgets.dart';

import 'ai/ai.dart' as ai;
import 'core/error_log.dart' show ErrorLog;
import 'core/custom_marker_source.dart';
import 'core/marker_repository.dart';
import 'core/models.dart' show AppSettings;
import 'core/palette_advisor.dart' as core;
import 'core/palette_generator.dart' show PaletteGenerator;
import 'data/data.dart';

/// Composition root: the app-wide services, reachable from any page with
/// `AppScope.of(context)`. Pages stay parameterless; tests build their own scope
/// with in-memory stores.
class AppScope extends InheritedWidget {
  const AppScope({
    required this.settings,
    required this.savedPalettes,
    required this.matchHistory,
    required this.ownColors,
    required this.wishlist,
    required this.dried,
    required this.markerExtras,
    required this.artworkDiary,
    required this.blendRecipes,
    required this.aiSettings,
    required this.ideaFavorites,
    required this.secrets,
    required this.markers,
    required this.aiService,
    required super.child,
    this.errorLog,
    this.reviewPrompt,
    this.customMarkerRepository,
    this.customMarkerService,
    this.chartPrints,
    this.wishlistSync,
    this.restoreState,
    this.interruptedRestore = false,
    this.recoveryProtection,
    this.dataRecovery,
    super.key,
  });

  final AppSettingsRepository settings;
  final SavedPaletteRepository savedPalettes;
  final ColorMatchHistoryRepository matchHistory;

  /// The colours the user stored for their own markers.
  final OwnColorRepository ownColors;

  /// The markers the user wants to buy.
  final WishlistRepository wishlist;

  /// The owned markers that ran dry: Match, Palette and Ideas skip them.
  final DriedMarkerRepository dried;

  /// The ink level (full, running out, dried out), the refill note and the
  /// swatch photo of the markers.
  final MarkerExtrasRepository markerExtras;

  /// The artwork diary: entries in a private JSON file, photos in a private
  /// folder on the device.
  final ArtworkDiaryRepository artworkDiary;

  /// The user's own blending recipes: a private JSON file, the photos in the
  /// diary's private folder.
  final BlendRecipeRepository blendRecipes;
  final AiSettingsRepository aiSettings;

  /// The favourite ideas and the ideas opened last.
  final IdeaFavoritesRepository ideaFavorites;
  final SecretStore secrets;
  final MarkerRepository markers;
  final ai.AiService aiService;

  /// The local log of unhandled errors the user can share, or `null` where
  /// there is none (most tests).
  final ErrorLog? errorLog;

  /// Asks for a store review after successful work, or `null` where there is
  /// no store (most tests).
  final ReviewPrompt? reviewPrompt;

  /// The stored custom sets and markers (also the custom source of
  /// [markers]), or `null` where there is none (most tests).
  final CustomMarkerRepository? customMarkerRepository;

  /// Every change to custom markers that reaches other stores (create,
  /// colour, rename, delete and Undo), or `null` with no
  /// [customMarkerRepository].
  final CustomMarkerService? customMarkerService;

  /// The charts this phone printed, to read a photographed page back
  /// (spec §7.2), or `null` where there is none (most tests).
  final ChartPrintRepository? chartPrints;

  /// Takes a marker off the wishlist when it joins the collection. The one
  /// instance, so an Undo or a backup restore can pause it
  /// ([WishlistOwnershipSync.runSuppressed]).
  final WishlistOwnershipSync? wishlistSync;
  final RestoreState? restoreState;

  /// Whether the app opened after a restore that never finished.
  final bool interruptedRestore;

  /// What is on hold until the data is certain, or `null` where nothing is
  /// (most tests).
  final RecoveryProtection? recoveryProtection;
  final UserDataRecovery? dataRecovery;

  /// Builds a scope over in-memory stores (tests and previews).
  ///
  /// [aiSettings], [secrets], [aiService] and [settingsState] can be
  /// overridden so a test can seed a stored key, inject a fake HTTP transport
  /// or start from a fresh install; [artworkDiary] lets a test watch the
  /// photo files; [storeReviewer] turns on the review prompt over a fake
  /// store (there is none by default). [reviewClock] and [reviewAppVersion]
  /// make review eligibility deterministic. [customMarkers], when given,
  /// becomes the source of the custom markers of [markers]; when it is a
  /// [CustomMarkerRepository], the scope also gets a [CustomMarkerService]
  /// over its in-memory stores.
  static AppScope inMemory({
    required MarkerRepository markers,
    required Widget child,
    Key? key,
    AiSettingsRepository? aiSettings,
    SecretStore? secrets,
    ai.AiService? aiService,
    core.PaletteAdvisor localAdvisor = const PaletteGenerator(),
    AppSettingsState? settingsState,
    ArtworkDiaryRepository? artworkDiary,
    BlendRecipeRepository? blendRecipes,
    ErrorLog? errorLog,
    StoreReviewer? storeReviewer,
    DateTime Function()? reviewClock,
    String reviewAppVersion = '1.0.0',
    CustomMarkerSource? customMarkers,
    UserDataRecovery? dataRecovery,
    RestoreState? restoreState,
    bool interruptedRestore = false,
  }) {
    final store = InMemoryKeyValueStore();
    final resolvedAiSettings = aiSettings ?? StoredAiSettingsRepository(store);
    final resolvedSecrets = secrets ?? InMemorySecretStore();
    final settings = StoredAppSettingsRepository(
      store,
      initial: settingsState ?? previewSettings(),
    );
    final savedPalettes = StoredSavedPaletteRepository(store);
    final ownColors = StoredOwnColorRepository(store);
    final wishlist = StoredWishlistRepository(store);
    final dried = StoredDriedMarkerRepository(store);
    final matchHistory = StoredColorMatchHistoryRepository(store);
    final diary =
        artworkDiary ??
        StoredArtworkDiaryRepository(
          store,
          photos: InMemoryArtworkPhotoStore(),
          storage: InMemoryArtworkDiaryStorage(),
        );
    final markerExtras = StoredMarkerExtrasRepository(
      store,
      dried: dried,
      photos: diary.photoStore,
    );
    final recipes =
        blendRecipes ??
        StoredBlendRecipeRepository(
          storage: InMemoryArtworkDiaryStorage(),
          photos: diary.photoStore,
        );
    markers.ownColors = OwnColorOverlay(settings: settings, colors: ownColors);
    if (customMarkers != null) markers.customMarkers = customMarkers;
    final wishlistSync = WishlistOwnershipSync(
      settings: settings,
      wishlist: wishlist,
      markers: markers,
    );
    final CustomMarkerRepository? customRepository =
        customMarkers is CustomMarkerRepository ? customMarkers : null;
    final CustomMarkerService? customService = customRepository == null
        ? null
        : CustomMarkerService(
            repository: customRepository,
            settings: settings,
            wishlist: wishlist,
            dried: dried,
            extras: markerExtras,
            savedPalettes: savedPalettes,
            artworkDiary: diary,
            blendRecipes: recipes,
            matchHistory: matchHistory,
            wishlistSync: wishlistSync,
            store: store,
          );
    final bool held = RecoveryProtection.holds(
      interruptedRestore: interruptedRestore,
      recovery: dataRecovery,
    );
    if (!held) wishlistSync.start();
    return AppScope(
      key: key,
      errorLog: errorLog,
      reviewPrompt: storeReviewer == null
          ? null
          : ReviewPrompt(
              settings: settings,
              reviewer: storeReviewer,
              appVersion: reviewAppVersion,
              clock: reviewClock,
              hasOwnData: () =>
                  savedPalettes.exportByBrand().values.any(
                    (list) => list.isNotEmpty,
                  ) ||
                  diary.entries.isNotEmpty,
            ),
      settings: settings,
      savedPalettes: savedPalettes,
      matchHistory: matchHistory,
      ownColors: ownColors,
      wishlist: wishlist,
      dried: dried,
      markerExtras: markerExtras,
      artworkDiary: diary,
      blendRecipes: recipes,
      aiSettings: resolvedAiSettings,
      ideaFavorites: StoredIdeaFavoritesRepository(store),
      secrets: resolvedSecrets,
      markers: markers,
      customMarkerRepository: customRepository,
      customMarkerService: customService,
      chartPrints: StoredChartPrintRepository(store),
      wishlistSync: wishlistSync,
      dataRecovery: dataRecovery,
      restoreState: restoreState,
      interruptedRestore: interruptedRestore,
      recoveryProtection: !held
          ? null
          : RecoveryProtection(
              references: ArtworkPhotoReferences.of(diary.photoStore),
              restoreState: restoreState,
              recovery: dataRecovery,
              interruptedRestore: interruptedRestore,
              recoverCustomMarkers: customService?.recover,
              startWishlistSync: wishlistSync.start,
              retryPendingDeletes: diary.retryPendingDeletes,
            ),
      aiService:
          aiService ??
          ai.AiService(
            aiSettings: resolvedAiSettings,
            secrets: resolvedSecrets,
            localAdvisor: localAdvisor,
          ),
      child: child,
    );
  }

  /// The settings an in-memory scope starts with: the first-run setup is done
  /// and the collection is Oahu 160, so previews and tests show a populated
  /// app. Pass `settingsState` to start elsewhere (e.g. a fresh install).
  static AppSettingsState previewSettings() => AppSettingsState(
    onboardingCompleted: true,
    settings: AppSettings(ownedSetIds: const {'classic_160'}),
  );

  /// The same services around [child]: for a route pushed from a page whose
  /// scope sits below the navigator (tests, previews).
  AppScope wrap(Widget child) => AppScope(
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
    aiService: aiService,
    errorLog: errorLog,
    reviewPrompt: reviewPrompt,
    customMarkerRepository: customMarkerRepository,
    customMarkerService: customMarkerService,
    chartPrints: chartPrints,
    wishlistSync: wishlistSync,
    restoreState: restoreState,
    interruptedRestore: interruptedRestore,
    recoveryProtection: recoveryProtection,
    dataRecovery: dataRecovery,
    child: child,
  );

  /// Pushes [page] on the navigator of [context], keeping the scope of
  /// [context] above it.
  static Future<void> push(BuildContext context, Widget page) {
    final AppScope? scope = context.getInheritedWidgetOfExactType<AppScope>();
    return Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        pageBuilder: (BuildContext context, _, _) =>
            scope == null ? page : scope.wrap(page),
        transitionsBuilder: (_, Animation<double> a, _, Widget child) =>
            FadeTransition(opacity: a, child: child),
      ),
    );
  }

  static AppScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'No AppScope above this context');
    return scope!;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) => false;
}
