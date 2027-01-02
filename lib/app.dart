import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app_scope.dart';
import 'data/data.dart';
import 'l10n/l10n.dart';
import 'ui/pages/custom/custom_widgets.dart' show CustomUndoNoticeObserver;
import 'ui/pages/onboarding/onboarding_page.dart';
import 'ui/pages/settings/settings_page.dart';
import 'ui/shell/app_shell.dart';
import 'ui/shell/app_shortcuts.dart';
import 'ui/theme/app_theme.dart';

/// The root widget of Ink Lab.
///
/// It follows the appearance stored in the app settings (System / Light /
/// Dark). Without an [AppScope] above it (previews) it follows the system.
class InkLabApp extends StatefulWidget {
  const InkLabApp({super.key, this.shortcutsService, this.ideasToday});

  /// Overrides the featured idea's date, for deterministic previews and tests.
  final DateTime? ideasToday;

  /// The home-screen shortcuts (long-press menu of the app icon). Tests inject
  /// one over a fake plugin; by default it only works on Android and iOS.
  final AppShortcutsService? shortcutsService;

  /// The first of the device's preferred languages that the app has
  /// (English, Spanish, German, French, Portuguese or Italian, whatever the
  /// region: es-MX, pt-BR...), English when none is. A Catalan phone with
  /// Spanish as its second language gets Spanish.
  static Locale resolveLocales(
    List<Locale>? locales,
    Iterable<Locale> supportedLocales,
  ) {
    for (final Locale locale in locales ?? const <Locale>[]) {
      final String code = locale.languageCode;
      if (supportedLocales.any((l) => l.languageCode == code)) {
        return Locale(code);
      }
    }
    return const Locale('en');
  }

  @override
  State<InkLabApp> createState() => _InkLabAppState();
}

class _InkLabAppState extends State<InkLabApp> {
  final RouteObserver<ModalRoute<dynamic>> _routeObserver = RouteObserver();
  AppScope? _scope;
  Stream<AppSettingsState>? _changes;
  late final AppLifecycleListener _lifecycle;

  /// Whether the app opened with data to recover. It stays for the session,
  /// so solving it does not put the welcome setup over the page in use.
  bool? _needsRecovery;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _recordOpen);
  }

  void _recordOpen() => unawaited(_scope?.reviewPrompt?.recordOpen());

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppScope? scope = context
        .dependOnInheritedWidgetOfExactType<AppScope>();
    if (!identical(scope, _scope)) {
      _scope = scope;
      // Captured once so the StreamBuilder does not resubscribe every build.
      _changes = scope?.settings.changes.distinct(
        (AppSettingsState a, AppSettingsState b) =>
            a.themeMode == b.themeMode &&
            a.language == b.language &&
            a.onboardingCompleted == b.onboardingCompleted,
      );
      _recordOpen();
    }
  }

  /// Maps the stored appearance to the framework's [ThemeMode].
  static ThemeMode themeModeOf(AppThemeMode mode) => switch (mode) {
    AppThemeMode.system => ThemeMode.system,
    AppThemeMode.light => ThemeMode.light,
    AppThemeMode.dark => ThemeMode.dark,
  };

  @override
  Widget build(BuildContext context) {
    final AppScope? scope = _scope;
    if (scope == null) {
      return _app(
        ThemeMode.system,
        null,
        AppShell(routeObserver: _routeObserver, ideasToday: widget.ideasToday),
      );
    }
    return StreamBuilder<AppSettingsState>(
      stream: _changes,
      initialData: scope.settings.state,
      builder:
          (BuildContext context, AsyncSnapshot<AppSettingsState> snapshot) {
            final AppSettingsState state =
                snapshot.data ?? scope.settings.state;
            final needsRecovery = _needsRecovery ??=
                scope.interruptedRestore ||
                (scope.dataRecovery?.unrecovered.isNotEmpty ?? false);
            final onboarded = state.onboardingCompleted || needsRecovery;
            return _app(
              themeModeOf(state.themeMode),
              localeOf(state.language),
              _StartupNotices(
                child: AppShortcutsHost(
                  service: widget.shortcutsService,
                  onboardingCompleted: onboarded,
                  child: onboarded
                      ? AppShell(
                          routeObserver: _routeObserver,
                          ideasToday: widget.ideasToday,
                        )
                      : const OnboardingPage(),
                ),
              ),
            );
          },
    );
  }

  /// The forced locale, or `null` to follow the device. A device in a
  /// supported language resolves to it ([resolveLocales]); every other device
  /// gets English.
  static Locale? localeOf(AppLanguage language) {
    final String? code = language.languageCode;
    return code == null ? null : Locale(code);
  }

  Widget _app(ThemeMode mode, Locale? locale, Widget home) => MaterialApp(
    onGenerateTitle: (BuildContext context) => context.l10n.appTitle,
    locale: locale,
    localizationsDelegates: const <LocalizationsDelegate<Object?>>[
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    localeListResolutionCallback: InkLabApp.resolveLocales,
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    themeMode: mode,
    navigatorObservers: <NavigatorObserver>[
      _routeObserver,
      CustomUndoNoticeObserver(),
    ],
    home: home,
  );
}

class _StartupNotices extends StatefulWidget {
  const _StartupNotices({required this.child});
  final Widget child;

  @override
  State<_StartupNotices> createState() => _StartupNoticesState();
}

class _StartupNoticesState extends State<_StartupNotices> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _show());
  }

  Future<void> _show() async {
    if (!mounted) return;
    final scope = AppScope.of(context);
    final recovery = scope.dataRecovery;
    if (recovery == null && !scope.interruptedRestore) return;
    final custom = scope.customMarkerRepository;
    final damaged = <UserData>{
      if (!(recovery?.noticeSeen ?? false)) ...?recovery?.unrecovered,
      if (custom?.damagedNotice ?? false) UserData.customMarkers,
    };
    if (damaged.isEmpty && !scope.interruptedRestore) return;
    final l10n = context.l10n;
    final names = damaged
        .map(
          (data) => switch (data) {
            UserData.settings => l10n.settingsTitle,
            UserData.palettes => l10n.settingsPalettesTitle,
            UserData.matchHistory => l10n.recoveryMatchHistory,
            UserData.ownColors => l10n.recoveryOwnColors,
            UserData.wishlist => l10n.wishlistTitle,
            UserData.dried => l10n.inkLevelTitle,
            UserData.markerExtras => l10n.refillNoteTitle,
            UserData.swatchPhotos => l10n.swatchPhotoTitle,
            UserData.diary => l10n.ideasDiarySegment,
            UserData.recipes => l10n.toolsBlendsTitle,
            UserData.aiSettings => l10n.settingsAiGroup,
            UserData.ideas => l10n.ideasTitle,
            UserData.customMarkers => l10n.customSetsTitle,
            UserData.chartPrints => l10n.recoveryPrintedCharts,
          },
        )
        .toSet()
        .join(', ');
    final restore = await showDialog<bool>(
      context: context,
      barrierDismissible: !scope.interruptedRestore,
      builder: (context) => PopScope(
        canPop: !scope.interruptedRestore,
        child: AlertDialog(
          scrollable: true,
          title: Text(l10n.settingsDataGroup),
          content: Text(
            [
              if (damaged.isNotEmpty)
                recovery?.allCopiesKept == false
                    ? l10n.startupDataDamagedCopiesFailed(names)
                    : l10n.startupDataDamaged(names),
              if (scope.interruptedRestore) l10n.startupRestoreInterrupted,
            ].join('\n\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(
                scope.interruptedRestore
                    ? l10n.pageTryContinue
                    : l10n.commonClose,
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.settingsRestoreBackupFile),
            ),
          ],
        ),
      ),
    );
    // Going to restore is not the end of it: the restore may be cancelled, and
    // the one that finishes settles the notice.
    if (restore != true) {
      try {
        await recovery?.markNoticeSeen();
      } catch (_) {
        // The notice may be shown again if this cannot be stored.
      }
      if (custom?.damagedNotice ?? false) {
        try {
          await custom!.dismissDamagedNotice();
        } catch (_) {
          // The notice may be shown again if the flag cannot be cleared.
        }
      }
    }
    // "Continue": the data on the device is the good one.
    if (restore == false) await scope.recoveryProtection?.acceptDeviceData();
    if (restore == true && mounted) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          // Settings is a tab: on its own it needs a page around it, for the
          // way back and the messages of the restore.
          builder: (context) => scope.wrap(
            Scaffold(
              appBar: AppBar(),
              body: const SettingsPage(restoreFileOnOpen: true),
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
