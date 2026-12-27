import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/models.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_search_field.dart';
import '../../widgets/ink_segmented.dart';
import '../match/image_picker_service.dart';
import '../page_try/page_try_page.dart';
import 'artwork_entry_page.dart';
import 'artwork_photo_viewer.dart';
import 'diary_summary_card.dart';
import 'diary_widgets.dart';

/// The artwork diary list, newest first. It lives in the Ideas tab, next to
/// the ideas, and is a sliver: the Ideas page puts it in its scroll view,
/// under the header that holds [ArtworkDiaryAddSlot].
///
/// Each entry is a card with its date and status, title, what it was painted
/// on, photo thumbnails (tap for full screen), the markers as small swatches
/// and the linked palette. Tapping the card opens the entry to edit or delete
/// it. With entries, a summary card at the top (counts and the markers used
/// most) opens the diary numbers. An empty diary explains itself in one
/// sentence.
class ArtworkDiaryView extends StatefulWidget {
  const ArtworkDiaryView({super.key, this.picker});

  /// Key of the view, handy for tests.
  static const Key viewKey = Key('diary-view');

  /// Photo picker handed to the entry form (tests inject a fake).
  final ImagePickerService? picker;

  @override
  State<ArtworkDiaryView> createState() => _ArtworkDiaryViewState();
}

enum _DiaryFilter { all, inProgress }

class _ArtworkDiaryViewState extends State<ArtworkDiaryView> {
  AppScope? _scope;
  final List<StreamSubscription<List<SavedPalette>>> _palettes =
      <StreamSubscription<List<SavedPalette>>>[];
  _DiaryFilter _filter = _DiaryFilter.all;
  bool _openingPainting = false;

  ImagePickerService? get picker => widget.picker;

  Future<void> _continuePainting(String id) async {
    if (_openingPainting) return;
    setState(() => _openingPainting = true);
    try {
      await PageTryPage.openDiary(context, id);
    } finally {
      if (mounted) setState(() => _openingPainting = false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppScope scope = AppScope.of(context);
    if (identical(scope, _scope)) return;
    _scope = scope;
    // A palette an entry links to may be saved or deleted in the meantime.
    for (final StreamSubscription<List<SavedPalette>> s in _palettes) {
      s.cancel();
    }
    _palettes.clear();
    for (final MarkerBrand brand in MarkerBrand.values) {
      _palettes.add(
        scope.savedPalettes.watch(brand).skip(1).listen((_) => setState(() {})),
      );
    }
  }

  @override
  void dispose() {
    for (final StreamSubscription<List<SavedPalette>> s in _palettes) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppScope scope = AppScope.of(context);
    final AppLocalizations l10n = context.l10n;
    return StreamBuilder<List<ArtworkEntry>>(
      key: ArtworkDiaryView.viewKey,
      stream: scope.artworkDiary.changes,
      initialData: scope.artworkDiary.entries,
      builder: (BuildContext context, AsyncSnapshot<List<ArtworkEntry>> s) {
        final List<ArtworkEntry> entries = s.data ?? const <ArtworkEntry>[];
        final List<ArtworkEntry> visible = _filter == _DiaryFilter.all
            ? entries
            : entries
                  .where((entry) => entry.status == ArtworkStatus.inProgress)
                  .toList();
        return SliverPadding(
          padding: EdgeInsets.only(
            top: InkSpacing.block,
            bottom: InkSpacing.pageBottomOf(context),
          ),
          sliver: SliverMainAxisGroup(
            slivers: <Widget>[
              SliverList.list(
                children: <Widget>[
                  if (entries.isEmpty)
                    EmptyState(
                      icon: InkIcons.edit3,
                      title: l10n.diaryEmptyTitle,
                      message: l10n.diaryEmptyMessage,
                    )
                  else ...<Widget>[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: InkSpacing.gutter,
                      ),
                      child: DiarySummaryCard(
                        key: const ValueKey<String>('diary-stats-card'),
                        entries: entries,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        InkSpacing.gutter,
                        InkSpacing.block,
                        InkSpacing.gutter,
                        0,
                      ),
                      child: InkSegmented<_DiaryFilter>(
                        key: const ValueKey<String>('diary-status-filter'),
                        expand: true,
                        stackIfCramped: true,
                        stackAlsoFor: [
                          for (final locale
                              in AppLocalizations.supportedLocales)
                            [
                              lookupAppLocalizations(locale).ideasCategoryAll,
                              lookupAppLocalizations(locale)
                                  .diaryStatusInProgress,
                            ],
                        ],
                        semanticLabel: l10n.diaryStatusLabel,
                        selected: _filter,
                        onChanged: (filter) => setState(() => _filter = filter),
                        segments: [
                          InkSegment(
                            value: _DiaryFilter.all,
                            label: l10n.ideasCategoryAll,
                          ),
                          InkSegment(
                            value: _DiaryFilter.inProgress,
                            label: l10n.diaryStatusInProgress,
                          ),
                        ],
                      ),
                    ),
                    if (visible.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          InkSpacing.gutter,
                          InkSpacing.block,
                          InkSpacing.gutter,
                          0,
                        ),
                        child: EmptyState(
                          icon: InkIcons.edit3,
                          title: l10n.diaryNothingInProgress,
                        ),
                      ),
                  ],
                ],
              ),
              if (visible.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    InkSpacing.gutter,
                    InkSpacing.block,
                    InkSpacing.gutter,
                    0,
                  ),
                  sliver: _DiaryEntryRows(
                    entries: visible,
                    picker: picker,
                    onContinue: _openingPainting ? null : _continuePainting,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _DiaryEntryRows extends StatelessWidget {
  const _DiaryEntryRows({
    required this.entries,
    required this.picker,
    required this.onContinue,
  });

  final List<ArtworkEntry> entries;
  final ImagePickerService? picker;
  final void Function(String)? onContinue;

  @override
  Widget build(BuildContext context) {
    final indexes = <String, int>{
      for (var index = 0; index < entries.length; index++)
        entries[index].id: index,
    };
    ({int columns, SliverList rows})? layout;
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final columns = InkLayout.columns(
          constraints.crossAxisExtent,
          minExtent: InkLayout.cardColumnMinWidth,
          spacing: InkSpacing.block,
          max: 3,
        );
        // Scrolling changes sliver constraints even at the same width.
        // Reuse the delegate until the column count or entries change.
        final current = layout;
        if (current != null && current.columns == columns) return current.rows;
        final rows = SliverList.builder(
          addAutomaticKeepAlives: false,
          itemCount: (entries.length + columns - 1) ~/ columns,
          findChildIndexCallback: (key) {
            if (key is! ValueKey<String>) return null;
            final index = indexes[key.value];
            // Reuse a row only when its first entry still starts a row.
            return index == null || index % columns != 0
                ? null
                : index ~/ columns;
          },
          itemBuilder: (context, row) {
            final start = row * columns;
            final end = math.min(start + columns, entries.length);
            return Padding(
              key: ValueKey<String>(entries[start].id),
              padding: EdgeInsets.only(
                bottom: end == entries.length ? 0 : InkSpacing.block,
              ),
              child: InkColumns(
                columns: columns,
                children: [
                  for (final entry in entries.getRange(start, end))
                    _EntryCard(
                      key: ValueKey<String>('diary-entry-${entry.id}'),
                      entry: entry,
                      picker: picker,
                      onContinue: onContinue == null
                          ? null
                          : () => onContinue!(entry.id),
                    ),
                ],
              ),
            );
          },
        );
        layout = (columns: columns, rows: rows);
        return rows;
      },
    );
  }
}

/// "Add to diary", the primary of the diary segment. It shares the search
/// field's height (at least 48 dp), so switching segments never
/// moves anything; the Ideas page puts it in its header.
class ArtworkDiaryAddSlot extends StatelessWidget {
  const ArtworkDiaryAddSlot({super.key, this.picker});

  /// Photo picker handed to the entry form (tests inject a fake).
  final ImagePickerService? picker;

  Future<void> _add(BuildContext context) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final String notice = context.l10n.diaryAddedNotice;
    final bool saved = await ArtworkEntryPage.open(context, picker: picker);
    if (!saved) return;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const ValueKey<String>('diary-added'),
          content: Text(notice),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        InkSpacing.pageMargin,
        0,
        InkSpacing.pageMargin,
        InkSpacing.group,
      ),
      child: SizedBox(
        key: const ValueKey<String>('diary-add-slot'),
        height: InkSearchField.heightFor(context),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            InkButton(
              key: const ValueKey<String>('diary-add'),
              label: context.l10n.diaryAdd,
              icon: InkIcons.plus,
              expand: true,
              onPressed: () => _add(context),
            ),
          ],
        ),
      ),
    );
  }
}

/// One entry of the diary.
class _EntryCard extends StatelessWidget {
  const _EntryCard({
    super.key,
    required this.entry,
    required this.onContinue,
    this.picker,
  });

  final ArtworkEntry entry;
  final ImagePickerService? picker;
  final VoidCallback? onContinue;

  /// Opens the photos of the entry at full screen, starting at [name].
  Future<void> _openPhoto(BuildContext context, String name) {
    final diary = AppScope.of(context).artworkDiary;
    return ArtworkPhotoViewer.openStored(
      context,
      names: entry.photos,
      selectedName: name,
      store: diary.photoStore,
      readBytes: diary.photoBytes,
    );
  }

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final AppScope scope = AppScope.of(context);
    final String? linked = entry.paletteId;
    final SavedPalette? palette = linked == null
        ? null
        : findSavedPalette(scope, linked);
    final String status = entry.status == ArtworkStatus.inProgress
        ? l10n.diaryStatusInProgress
        : l10n.diaryStatusFinished;
    final String date = MaterialLocalizations.of(context)
        .formatMediumDate(entry.date);
    final bool canContinue =
        entry.status == ArtworkStatus.inProgress &&
        entry.photos.contains(entry.paintedPhoto);
    return Card(
      child: InkWell(
        onTap: () =>
            ArtworkEntryPage.open(context, entry: entry, picker: picker),
        borderRadius: InkRadii.cardRadius,
        child: Padding(
          padding: InkSpacing.card,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppTypography.caps('$date · $status'),
                          style: AppTypography.capsStyle.copyWith(
                            color: entry.status == ArtworkStatus.inProgress
                                ? ink.action
                                : ink.fg2,
                          ),
                        ),
                        const SizedBox(height: InkSpacing.s4),
                        Semantics(
                          header: true,
                          child: Text(
                            entry.title,
                            style: AppTypography.section.copyWith(
                              color: ink.fg,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (canContinue) ...<Widget>[
                    const SizedBox(width: InkSpacing.s8),
                    InkIconButton(
                      icon: InkIcons.image,
                      tooltip: l10n.diaryContinuePainting,
                      onPressed: onContinue,
                    ),
                  ],
                ],
              ),
              if (entry.onWhat.isNotEmpty) ...<Widget>[
                const SizedBox(height: InkSpacing.s2),
                Text(
                  entry.onWhat,
                  style: AppTypography.secondary.copyWith(color: ink.fg2),
                ),
              ],
              if (entry.photos.isNotEmpty) ...<Widget>[
                const SizedBox(height: InkSpacing.buttonGap),
                Wrap(
                  spacing: InkSpacing.s8,
                  runSpacing: InkSpacing.s8,
                  children: <Widget>[
                    for (final String name in entry.photos)
                      ArtworkPhoto(
                        key: ValueKey<String>('diary-thumb-$name'),
                        name: name,
                        size: InkGeometry.thumbLarge,
                        onTap: () => _openPhoto(context, name),
                      ),
                  ],
                ),
              ],
              if (entry.markerIds.isNotEmpty) ...<Widget>[
                const SizedBox(height: InkSpacing.buttonGap),
                DiaryMarkerDots(ids: entry.markerIds),
              ],
              if (palette != null) ...<Widget>[
                const SizedBox(height: InkSpacing.buttonGap),
                Row(
                  children: <Widget>[
                    SizedBox(
                      width: 72,
                      child: DiaryPaletteStrip(palette: palette),
                    ),
                    const SizedBox(width: InkSpacing.s12),
                    Expanded(
                      child: Text(
                        palette.name,
                        style: AppTypography.secondary.copyWith(color: ink.fg2),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
