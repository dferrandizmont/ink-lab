import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app_scope.dart';
import '../../../core/custom_import_preview.dart';
import '../../../core/custom_marker_codes.dart';
import '../../../core/model/custom_marker.dart';
import '../../../core/models.dart';
import '../../../data/custom_marker_service.dart';
import '../../../l10n/l10n.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/section_card.dart';
import '../settings/settings_widgets.dart';
import 'custom_set_page.dart';
import 'custom_widgets.dart';

/// What importing a list would do, before anything is written (spec §4.12).
/// The same page serves a pasted list and a set shared as text: the counts,
/// the lines one by one, what clashes with other sets of yours, the choice
/// to keep your colours or take the shared ones, and whether the new markers
/// count as yours. Going back writes nothing.
class CustomImportPreviewPage extends StatefulWidget {
  const CustomImportPreviewPage({
    super.key,
    required this.parsed,
    this.setId,
    this.pagesToClose = 2,
  });

  final ParsedMarkerText parsed;

  /// How many pages (this one included) lead from where the import began
  /// (the paste, or the file picked from the import entry) back to the page
  /// that opened it; they all close once the markers are in.
  final int pagesToClose;

  /// The set the markers join, or `null` for a new set.
  final String? setId;

  /// Key of the page body.
  static const Key pageKey = Key('custom-import-preview-page');

  @override
  State<CustomImportPreviewPage> createState() =>
      _CustomImportPreviewPageState();
}

enum _ReuseChoice { apply, prefix }

class _CustomImportPreviewPageState extends State<CustomImportPreviewPage> {
  late final TextEditingController _name = TextEditingController(
    text: cutToScalars(
      (widget.parsed.setName ?? '').trim(),
      customNameMaxLength,
    ).trim(),
  );
  final TextEditingController _prefix = TextEditingController();
  bool _prefixOpen = false;
  bool _ownNew = true;
  bool _useShared = false;
  bool _busy = false;
  bool _confirmingReuse = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name.addListener(_refresh);
    _prefix.addListener(_refresh);
  }

  @override
  void dispose() {
    _name.dispose();
    _prefix.dispose();
    super.dispose();
  }

  void _refresh() => setState(() => _error = null);

  bool get _isNew => widget.setId == null;

  CustomImportPreview _preview(CustomCatalog catalog) {
    final CustomImportTarget target = _isNew
        ? CustomImportTarget.newSet(
            freeCustomSetName(
              catalog,
              _name.text.trim().isEmpty ? '·' : _name.text,
            ),
          )
        : CustomImportTarget.existing(widget.setId!);
    return previewCustomImport(
      catalog,
      target,
      widget.parsed.lines,
      prefix: _prefix.text.trim().isEmpty ? null : _prefix.text,
      ownNew: _ownNew,
    );
  }

  int _updateCount(CustomImportPreview preview) => preview.rows
      .where(
        (CustomImportRow row) =>
            row.updatesExisting(useSharedColors: _useShared),
      )
      .length;

  Future<void> _apply() async {
    if (_busy) return;
    final AppScope scope = AppScope.of(context);
    final AppLocalizations l10n = context.l10n;
    final NavigatorState navigator = Navigator.of(context);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final CustomImportPreview preview = _preview(
      scope.customRepository.snapshot,
    );
    if (preview.addCount == 0 && (_isNew || _updateCount(preview) == 0)) return;
    final revision = scope.customRepository.revision;
    final options = (_name.text, _prefix.text, _ownNew, _useShared);
    final route = ModalRoute.of(context);
    bool previewIsCurrent() =>
        mounted &&
        (route?.isCurrent ?? true) &&
        scope.customRepository.revision == revision &&
        options == (_name.text, _prefix.text, _ownNew, _useShared);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final codes = <String>{
        for (final row in preview.rows)
          if (row.included && row.status == CustomImportStatus.newMarker)
            row.code!,
      };
      if (codes.isNotEmpty) {
        final usage = await scope.customService.usageOf(codes);
        if (!mounted || !previewIsCurrent()) return;
        if (!usage.complete) {
          setState(() => _error = l10n.importUsageUnchecked);
          return;
        }
        if (usage.inHistory) {
          setState(() => _confirmingReuse = true);
          final choice = await showDialog<_ReuseChoice>(
            context: context,
            builder: (context) => AlertDialog(
              insetPadding: const EdgeInsets.symmetric(
                horizontal: InkSpacing.gutter,
                vertical: InkSpacing.section,
              ),
              scrollable: true,
              title: Text(l10n.importPreviewTitle),
              content: Text(l10n.importCodesReused),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.settingsCancel),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, _ReuseChoice.apply),
                  child: Text(l10n.importAnyway),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, _ReuseChoice.prefix),
                  child: Text(l10n.importPrefix),
                ),
              ],
            ),
          );
          if (!previewIsCurrent()) return;
          if (choice == _ReuseChoice.prefix) {
            setState(() => _prefixOpen = true);
          }
          if (choice != _ReuseChoice.apply) return;
        }
      }
      // The brand first: a change to the settings after the import would
      // end its Undo (spec §4.12), and a new set is about the custom brand.
      if (_isNew && scope.settings.brand != MarkerBrand.custom) {
        await scope.settings.setBrand(MarkerBrand.custom);
      }
      if (!previewIsCurrent()) return;
      final CustomImportApplied applied = await scope.customService.applyImport(
        preview,
        useSharedColors: options.$4,
      );
      if (!mounted || !(route?.isCurrent ?? true)) return;
      // Back to where the paste began; a new set opens on its own page. The
      // notice comes last: it belongs to the page that stays on top, and
      // opening a page closes the notice of the one before.
      for (int i = 0; i < widget.pagesToClose; i++) {
        navigator.pop();
      }
      final Future<void>? opened = _isNew && navigator.mounted
          ? navigator.push<void>(
              MaterialPageRoute<void>(
                builder: (BuildContext context) => scope.wrap(
                  CustomSetPage(setId: applied.result.targetSetId),
                ),
              ),
            )
          : null;
      // The same count as the button: what joined the set. A marker that also
      // changed counts once.
      final Set<String> added = applied.result.addedCodes.toSet();
      final int updated = applied.result.previous.keys
          .where((String code) => !added.contains(code))
          .length;
      showCustomUndoNotice(
        messenger,
        scope.customService,
        message: <String>[
          if (added.isNotEmpty) l10n.importAdded(added.length),
          if (updated > 0) l10n.importUpdated(updated),
        ].join('\n'),
        undoLabel: l10n.paletteUndoButton,
        undo: applied.undo,
      );
      await opened;
    } on CustomMarkerOperationException {
      if (mounted) setState(() => _error = l10n.customOperationFailed);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _confirmingReuse = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: CustomBarTitle(l10n.importPreviewTitle)),
      body: InkReadableWidth(
        child: CustomCatalogBuilder(
          builder: (BuildContext context, CustomCatalog catalog) =>
              _content(context, catalog),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, CustomCatalog catalog) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final CustomImportPreview preview = _preview(catalog);
    final bool nameOk = !_isNew || isValidCustomSetName(_name.text.trim());
    final bool nothing = preview.rows.isEmpty;
    final int updateCount = _updateCount(preview);
    // Updated without joining, as the notice counts them: a marker that joins
    // and also changes counts once, as added.
    final int alsoUpdated = preview.rows
        .where(
          (CustomImportRow row) =>
              !row.joinsTarget &&
              row.updatesExisting(useSharedColors: _useShared),
        )
        .length;
    final bool canApply =
        !_busy &&
        nameOk &&
        !preview.setLimitReached &&
        (preview.addCount > 0 || (!_isNew && updateCount > 0));
    final MapEntry<String, int>? shared = _largestShared(preview);
    final String? sharedSetName = shared == null
        ? null
        : catalog.setById(shared.key)?.name;
    final String notice =
        _error ??
        (preview.setLimitReached
            ? l10n.importSetLimit
            : preview.noFitCount > 0
            ? l10n.importLimit(preview.fitCount)
            : shared != null && sharedSetName != null && preview.prefix == null
            ? l10n.importSharedNotice(shared.value, sharedSetName)
            : '');
    return SingleChildScrollView(
      key: CustomImportPreviewPage.pageKey,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        InkSpacing.gutter,
        InkSpacing.group,
        InkSpacing.gutter,
        InkSpacing.pageBottomOf(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_isNew) ...<Widget>[
            TextField(
              key: const ValueKey<String>('import-set-name'),
              controller: _name,
              maxLength: customNameMaxLength,
              maxLengthEnforcement: MaxLengthEnforcement.enforced,
              textInputAction: TextInputAction.done,
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.deny(RegExp(r'[\n\r\t]')),
              ],
              buildCounter: (
                BuildContext _, {
                required int currentLength,
                required bool isFocused,
                required int? maxLength,
              }) => null,
              decoration: InputDecoration(labelText: l10n.customSetNameLabel),
            ),
            const SizedBox(height: InkSpacing.s4),
            Text(
              preview.targetName != _name.text.trim() &&
                      _name.text.trim().isNotEmpty
                  ? '${l10n.customSetNameTaken}: ${preview.targetName}'
                  : '',
              key: const ValueKey<String>('import-set-name-note'),
              style: AppTypography.secondary.copyWith(color: ink.fg2),
            ),
          ] else
            Text(
              l10n.importAddingTo(preview.targetName),
              key: const ValueKey<String>('import-adding-to'),
              style: AppTypography.body.copyWith(color: ink.fg),
            ),
          const SizedBox(height: InkSpacing.block),
          // The counts, in a slot of two lines.
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Text(
              nothing
                  ? l10n.importNothing
                  : l10n.importSummary(
                      preview.newCount,
                      preview.yoursCount,
                      preview.failedCount,
                    ),
              key: const ValueKey<String>('import-summary'),
              style: AppTypography.body.copyWith(color: ink.fg),
            ),
          ),
          const SizedBox(height: InkSpacing.group),
          InkListCard(
            children: <Widget>[
              InkListRow(
                key: const ValueKey<String>('import-see-all'),
                label: l10n.importSeeAll,
                value: '${preview.rows.length}',
                valueIsData: true,
                chevron: true,
                onTap: nothing ? null : () => _showAll(context, preview),
              ),
            ],
          ),
          const SizedBox(height: InkSpacing.block),
          // Conflicts and limits: a slot that is there with or without them.
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Text(
              notice,
              key: const ValueKey<String>('import-notice'),
              style: AppTypography.secondary.copyWith(
                color: _error == null ? ink.fg2 : ink.error,
              ),
            ),
          ),
          const SizedBox(height: InkSpacing.group),
          // "Add a prefix instead": offered while codes clash with other sets;
          // the button is the field's place until it is used.
          if (preview.offersPrefix || _prefixOpen)
            _prefixRow(context, preview, l10n)
          else
            const SizedBox(height: InkGeometry.target),
          const SizedBox(height: InkSpacing.block),
          InkListCard(
            children: <Widget>[
              if (preview.differentCount > 0)
                SettingsSwitchRow(
                  key: const ValueKey<String>('import-use-shared'),
                  singleLine: true,
                  label: l10n.importUseShared(preview.differentCount),
                  value: _useShared,
                  onChanged: (bool on) => setState(() => _useShared = on),
                ),
              SettingsSwitchRow(
                key: const ValueKey<String>('import-own'),
                singleLine: true,
                label: l10n.importOwn,
                value: _ownNew,
                onChanged: (bool on) => setState(() => _ownNew = on),
              ),
            ],
          ),
          const SizedBox(height: InkSpacing.s24),
          InkButton(
            key: const ValueKey<String>('import-apply'),
            label: _isNew
                ? l10n.importNewSet(preview.addCount)
                : preview.addCount == 0 && updateCount > 0
                ? l10n.importUpdate(updateCount)
                : alsoUpdated > 0
                ? l10n.importAddAndUpdate(preview.addCount, alsoUpdated)
                : l10n.importAdd(preview.addCount),
            expand: true,
            // "Add 200, update 150" may take two lines on a narrow phone.
            maxLines: 2,
            loading: _busy && !_confirmingReuse,
            onPressed: canApply ? _apply : null,
          ),
        ],
      ),
    );
  }

  Widget _prefixRow(
    BuildContext context,
    CustomImportPreview preview,
    AppLocalizations l10n,
  ) {
    if (!_prefixOpen && _prefix.text.isEmpty) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: InkButton.secondary(
          key: const ValueKey<String>('import-prefix-button'),
          label: l10n.importPrefix,
          onPressed: () => setState(() => _prefixOpen = true),
        ),
      );
    }
    return TextField(
      key: const ValueKey<String>('import-prefix-field'),
      controller: _prefix,
      autofocus: _prefixOpen && _prefix.text.isEmpty,
      autocorrect: false,
      textCapitalization: TextCapitalization.characters,
      style: AppTypography.code.copyWith(color: InkColors.of(context).fg),
      inputFormatters: <TextInputFormatter>[
        FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9._-]')),
        LengthLimitingTextInputFormatter(8),
      ],
      decoration: InputDecoration(labelText: l10n.importPrefixLabel),
    );
  }

  /// The other set that shares the most codes with the import.
  MapEntry<String, int>? _largestShared(CustomImportPreview preview) {
    MapEntry<String, int>? best;
    for (final MapEntry<String, int> entry in preview.sharedWithSets.entries) {
      if (best == null || entry.value > best.value) best = entry;
    }
    return best;
  }

  Future<void> _showAll(BuildContext context, CustomImportPreview preview) {
    return showInkDraggableSheet<void>(
      context: context,
      initial: 0.6,
      snaps: const <double>[0.6, 1.0],
      builder: (BuildContext sheetContext, ScrollController scroll) {
        final InkColors ink = InkColors.of(sheetContext);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(
                right: InkSpacing.sheetCloseClearance,
              ),
              child: Semantics(
                header: true,
                child: Text(
                  sheetContext.l10n.importSeeAll,
                  style: AppTypography.sheetTitle.copyWith(color: ink.fg),
                ),
              ),
            ),
            const SizedBox(height: InkSpacing.group),
            Expanded(
              child: ListView.separated(
                key: const ValueKey<String>('import-lines'),
                controller: scroll,
                padding: EdgeInsets.zero,
                itemCount: preview.rows.length,
                separatorBuilder: (BuildContext _, int _) => const Divider(),
                itemBuilder: (BuildContext context, int index) =>
                    _LineRow(row: preview.rows[index]),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// What one incoming line is, in words.
String importStatusText(AppLocalizations l10n, CustomImportRow row) =>
    switch (row.status) {
      CustomImportStatus.newMarker => l10n.importStatusNew,
      CustomImportStatus.getsColor => l10n.importStatusGetsColour,
      CustomImportStatus.same => l10n.importStatusSame,
      CustomImportStatus.differentColor => l10n.importStatusDifferent,
      CustomImportStatus.repeated => l10n.importStatusRepeated,
      CustomImportStatus.updatesName => l10n.importStatusRenamed,
      CustomImportStatus.noFit => l10n.importStatusNoFit,
      CustomImportStatus.notRead => switch (row.reason) {
        CustomImportReason.invalidCode => l10n.importReasonCode,
        CustomImportReason.tooClose => l10n.importReasonTooClose(
          row.clashWith ?? '',
        ),
        CustomImportReason.openQuote => l10n.importReasonQuote,
        CustomImportReason.prefixTooLong => l10n.importReasonPrefixLong,
        CustomImportReason.noColor => l10n.importReasonNoColour,
        CustomImportReason.mergedTitle => l10n.importReasonMergedTitle,
        null => l10n.importStatusFailed,
      },
    };

/// One line of the import: swatch (yours | shared when they differ), code,
/// name and its status.
class _LineRow extends StatelessWidget {
  const _LineRow({required this.row});

  final CustomImportRow row;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final String code = row.code ?? row.line.raw.trim();
    final String name = row.name;
    final bool differs = row.status == CustomImportStatus.differentColor;
    final bool bad =
        row.status == CustomImportStatus.notRead ||
        row.status == CustomImportStatus.noFit;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: InkSpacing.s8),
        child: Row(
          children: <Widget>[
            if (differs)
              _SplitSwatch(yours: row.existing?.hex, shared: row.hex)
            else
              CustomSwatch(hex: row.hex ?? row.existing?.hex),
            const SizedBox(width: InkSpacing.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Tooltip(
                    message: code,
                    child: Text(
                      code,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.code.copyWith(color: ink.fg),
                    ),
                  ),
                  if (name.isNotEmpty)
                    Tooltip(
                      message: name,
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.secondary.copyWith(color: ink.fg),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: InkSpacing.s8),
            // A slot as wide as the longest status, so lines do not shift.
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 96, maxWidth: 140),
              child: Text(
                importStatusText(l10n, row),
                textAlign: TextAlign.end,
                style: AppTypography.secondary.copyWith(
                  color: bad ? ink.error : ink.fg2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A swatch cut in two: your colour on the left, the shared one on the right.
class _SplitSwatch extends StatelessWidget {
  const _SplitSwatch({required this.yours, required this.shared});

  final String? yours;
  final String? shared;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return Container(
      width: InkGeometry.target,
      height: InkGeometry.target,
      decoration: BoxDecoration(
        borderRadius: InkRadii.controlRadius,
        border: Border.all(color: ink.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(
            child: yours == null
                ? const CustomSwatch(
                    hex: null,
                    size: InkGeometry.target,
                    radius: 0,
                  )
                : ColoredBox(color: swatchColor(yours!)),
          ),
          Expanded(
            child: shared == null
                ? const CustomSwatch(
                    hex: null,
                    size: InkGeometry.target,
                    radius: 0,
                  )
                : ColoredBox(color: swatchColor(shared!)),
          ),
        ],
      ),
    );
  }
}
