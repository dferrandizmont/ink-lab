import '../../widgets/brand_label.dart';

import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/models.dart';
import '../../../data/data.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/page_header.dart';
import '../../widgets/section_card.dart';
import '../collection/collection_page.dart';
import '../collection/collection_summary.dart';
import '../onboarding/onboarding_page.dart';
import '../page_try/page_try_page.dart';
import 'about_section.dart';
import 'ai_section.dart';
import 'appearance_section.dart';
import 'backup_section.dart';
import 'favorites_section.dart';
import 'labels_section.dart';
import 'language_section.dart';
import 'own_colors_section.dart';
import 'saved_palettes_section.dart';
import 'constants.dart';
import 'settings_widgets.dart';
import '../../../l10n/l10n.dart';

/// The settings screen.
///
/// Every change is persisted through the repositories of [AppScope]: the
/// collection settings, the favorites, the saved palettes and the AI
/// settings all live in the local store.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.restoreFileOnOpen = false});

  /// Starts restoring a backup file as soon as the page is up.
  final bool restoreFileOnOpen;

  /// Key of the page body, handy for tests and for state restoration.
  static const Key pageKey = Key('settings-page');

  /// Key of the row that opens "Try on a page".
  static const Key tryPageRowKey = ValueKey<String>('settings-try-page');

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AppScope? _scope;
  Stream<AppSettingsState>? _settingsChanges;
  Stream<AiSettings>? _aiChanges;
  final Map<MarkerBrand, Stream<List<SavedPalette>>> _paletteStreams =
      <MarkerBrand, Stream<List<SavedPalette>>>{};
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // `dependOnInheritedWidgetOfExactType` (instead of `AppScope.of`) so the
    // page can also be hosted where no scope is available yet: it then shows
    // a short message instead of throwing.
    final AppScope? scope = context
        .dependOnInheritedWidgetOfExactType<AppScope>();
    if (scope != null && !identical(scope, _scope)) {
      _scope = scope;
      _paletteStreams.clear();
      // The streams are captured once: a new stream object on every build
      // would make the StreamBuilder resubscribe on every frame.
      _settingsChanges = scope.settings.changes;
      _aiChanges = scope.aiSettings.changes;
    }
  }

  /// The palettes listed for [brand]: its own and the mixed ones that hold
  /// one of its markers, as the sheet the row opens lists them.
  ///
  /// The stream is kept per brand, so the same stream object is used every
  /// time the page is rebuilt.
  Stream<List<SavedPalette>> _palettesOf(AppScope scope, MarkerBrand brand) =>
      _paletteStreams.putIfAbsent(
        brand,
        () => scope.savedPalettes.watchListed(brand),
      );

  @override
  Widget build(BuildContext context) {
    final AppScope? scope = _scope;
    if (scope == null) {
      return Center(
        key: SettingsPage.pageKey,
        child: Padding(
          padding: const EdgeInsets.all(InkSpacing.s24),
          child: Text(
            context.l10n.settingsUnavailable,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      );
    }
    return StreamBuilder<AppSettingsState>(
      stream: _settingsChanges,
      initialData: scope.settings.state,
      builder:
          (BuildContext context, AsyncSnapshot<AppSettingsState> snapshot) {
            final AppSettingsState state =
                snapshot.data ?? scope.settings.state;
            final InkColors ink = InkColors.of(context);
            return InkReadableWidth(
              child: ListView(
                key: SettingsPage.pageKey,
                padding: EdgeInsets.only(
                  bottom: InkSpacing.pageBottomOf(context),
                ),
                children: <Widget>[
                  InkPageHeader(
                    title: context.l10n.settingsTitle,
                    subtitleWidget: Text.rich(
                      TextSpan(
                        children: <InlineSpan>[
                          const TextSpan(text: '${SettingsConstants.appName} '),
                          TextSpan(
                            text: SettingsConstants.appVersion,
                            style: AppTypography.data.copyWith(color: ink.fg2),
                          ),
                        ],
                      ),
                      style: AppTypography.secondary.copyWith(color: ink.fg2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: InkSpacing.pageMargin,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        SettingsGroup(
                          title: context.l10n.settingsCollectionGroup,
                          children: <Widget>[
                            _CollectionRow(scope: scope, state: state),
                            // The way into "Try on a page" for good: the card
                            // of the Swatches tab can be closed.
                            InkListRow(
                              key: SettingsPage.tryPageRowKey,
                              label: context.l10n.pageTryTitle,
                              subtitle: context.l10n.pageTryToolsRowHint,
                              chevron: true,
                              onTap: () =>
                                  PageTryPage.open(context, ownMarkers: true),
                            ),
                            InkListRow(
                              key: const ValueKey<String>(
                                'settings-setup-again',
                              ),
                              label: context.l10n.settingsSetupAgain,
                              chevron: true,
                              onTap: () => OnboardingPage.open(context),
                            ),
                          ],
                        ),
                        const SizedBox(height: InkSpacing.section),
                        SettingsGroup(
                          title: context.l10n.settingsDisplayGroup,
                          children: <Widget>[
                            // New / old names only exist for Ohuhu.
                            if (state.brand == MarkerBrand.ohuhuOahu)
                              LabelsSection(scope: scope, state: state),
                            AppearanceSection(scope: scope, state: state),
                            LanguageSection(scope: scope, state: state),
                          ],
                        ),
                        const SizedBox(height: InkSpacing.section),
                        SettingsGroup(
                          title: context.l10n.settingsMatchingGroup,
                          children: <Widget>[
                            SettingsSwitchRow(
                              key: const ValueKey<String>(
                                'settings-match-unowned',
                              ),
                              label: context.l10n.settingsMatchSuggestUnowned,
                              subtitle: context
                                  .l10n
                                  .settingsMatchSuggestUnownedSubtitle,
                              value: state.matchSuggestUnowned,
                              onChanged: scope.settings.setMatchSuggestUnowned,
                            ),
                            SettingsSwitchRow(
                              key: const ValueKey<String>(
                                'settings-own-colors',
                              ),
                              label: context.l10n.settingsOwnColors,
                              subtitle: context.l10n.settingsOwnColorsSubtitle,
                              value: state.useOwnColors,
                              onChanged: scope.settings.setUseOwnColors,
                            ),
                            OwnColorsSection(scope: scope),
                          ],
                        ),
                        const SizedBox(height: InkSpacing.section),
                        AiSettingsSection(scope: scope, changes: _aiChanges!),
                        const SizedBox(height: InkSpacing.section),
                        SettingsGroup(
                          title: context.l10n.settingsDataGroup,
                          children: <Widget>[
                            BackupSection(
                              scope: scope,
                              restoreFileOnOpen: widget.restoreFileOnOpen,
                            ),
                            SavedPalettesSection(
                              scope: scope,
                              state: state,
                              palettes: _palettesOf(scope, state.brand),
                            ),
                            FavoritesSection(scope: scope, state: state),
                          ],
                        ),
                        const SizedBox(height: InkSpacing.section),
                        SettingsGroup(
                          title: context.l10n.settingsAboutTitle,
                          children: <Widget>[
                            AboutSection(
                              errorLog: scope.errorLog,
                              reviewPrompt: scope.reviewPrompt,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
    );
  }
}

/// The "My collection" row: the active brand and what the user owns of it;
/// opens the collection screen.
class _CollectionRow extends StatelessWidget {
  const _CollectionRow({required this.scope, required this.state});

  final AppScope scope;
  final AppSettingsState state;

  @override
  Widget build(BuildContext context) {
    // New colours (own colours, custom markers) count again; the future is
    // the same one until they change, so nothing blinks.
    return StreamBuilder<void>(
      stream: scope.markers.catalogChanges,
      builder: (BuildContext context, AsyncSnapshot<void> _) =>
          FutureBuilder<List<MarkerColor>>(
            future: scope.markers.loadColors(state.brand),
            builder:
                (BuildContext context, AsyncSnapshot<List<MarkerColor>> s) {
                  final String? detail = s.hasData
                      ? CollectionSummary.of(
                          state,
                          s.data!,
                          custom: scope.markers.customCatalog,
                        ).detail(context.l10n)
                      : null;
                  return InkListRow(
                    key: const ValueKey<String>('settings-collection-row'),
                    label: brandLabel(context.l10n, state.brand),
                    subtitle: detail,
                    tall: true,
                    chevron: true,
                    onTap: () => CollectionPage.open(context),
                  );
                },
          ),
    );
  }
}
