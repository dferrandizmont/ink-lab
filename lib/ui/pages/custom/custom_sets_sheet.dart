import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MaxLengthEnforcement;

import '../../../app_scope.dart';
import '../../../core/custom_marker_codes.dart';
import '../../../core/model/custom_marker.dart';
import '../../../core/models.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../share/share_sink.dart';
import '../../theme/tokens.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_sheet.dart';
import 'custom_set_page.dart';
import 'custom_widgets.dart';
import 'share/set_file_io.dart';
import 'share/set_import_page.dart';
import 'share/set_qr_tools.dart';

/// Set to `true` to ask the mounted app shell for "New set": the name sheet,
/// and the set's page once it is made. The first-run setup and "Run the setup
/// again" use it from "My brand isn't here" (spec Q4); the shell consumes the
/// request by setting it back to `false`. Module-level like
/// `appShortcutRequest`: the shell may not exist yet when it is set.
final ValueNotifier<bool> newCustomSetRequest = ValueNotifier<bool>(false);

/// "New set" from anywhere: asks for the name, then opens the set's page.
Future<void> openNewCustomSet(BuildContext context) async {
  final String? id = await showCustomSetNameSheet(context);
  if (id != null && context.mounted) await CustomSetPage.open(context, id);
}

/// "My sets": every set of the custom brand in a draggable sheet (spec §4.2),
/// one row each, with "New set" and "Import a set" always at the bottom.
/// Tapping a set opens its page.
///
/// [context] stays the one that opened the sheet: the set page it opens is
/// pushed from it once the sheet has closed. [fileIo], [shareSink] and
/// [qrTools] are the system's unless a test gives others; they go on to the
/// pages it opens.
Future<void> showCustomSetsSheet(
  BuildContext context, {
  SetFileIo fileIo = const SystemSetFileIo(),
  ShareSink? shareSink,
  SetQrTools qrTools = const SetQrTools(),
}) {
  final AppScope scope = AppScope.of(context);
  // The damaged-storage notice shows once: this sheet is where it is seen.
  final bool damaged = scope.customRepository.damagedNotice;
  return showInkDraggableSheet<void>(
    context: context,
    initial: 0.62,
    snaps: const <double>[0.62, 1.0],
    // The sheet sits in the navigator's overlay: bring the app scope along.
    builder: (BuildContext sheetContext, ScrollController scroll) => scope.wrap(
      CustomSetsSheet(
        scrollController: scroll,
        damagedNotice: damaged,
        onOpen: (String setId) async {
          Navigator.of(sheetContext).pop();
          if (context.mounted) {
            await CustomSetPage.open(
              context,
              setId,
              shareSink: shareSink,
              qrTools: qrTools,
            );
          }
        },
        onCreated: (String setId) async {
          Navigator.of(sheetContext).pop();
          if (context.mounted) {
            await CustomSetPage.open(
              context,
              setId,
              shareSink: shareSink,
              qrTools: qrTools,
            );
          }
        },
        onImport: () async {
          Navigator.of(sheetContext).pop();
          if (context.mounted) {
            await SetImportPage.open(context, fileIo: fileIo, qrTools: qrTools);
          }
        },
      ),
    ),
  ).whenComplete(() {
    if (damaged) unawaited(scope.customRepository.dismissDamagedNotice());
  });
}

/// The content of [showCustomSetsSheet].
class CustomSetsSheet extends StatelessWidget {
  const CustomSetsSheet({
    super.key,
    required this.scrollController,
    required this.onOpen,
    required this.onCreated,
    required this.onImport,
    this.damagedNotice = false,
  });

  final ScrollController scrollController;

  /// A set row was tapped.
  final ValueChanged<String> onOpen;

  /// A set was created from the footer.
  final ValueChanged<String> onCreated;

  /// "Import a set" was pressed.
  final VoidCallback onImport;

  /// Whether the "could not be read" line shows (once).
  final bool damagedNotice;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    return CustomCatalogBuilder(
      builder: (BuildContext context, CustomCatalog catalog) {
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
                  l10n.customSetsTitle,
                  style: AppTypography.sheetTitle.copyWith(color: ink.fg),
                ),
              ),
            ),
            if (catalog.sets.isNotEmpty) ...<Widget>[
              const SizedBox(height: InkSpacing.s4),
              Text(
                l10n.customBrandSummary(
                  l10n.customSetsCount(catalog.sets.length),
                  l10n.collectionMarkers(catalog.markers.length),
                ),
                key: const ValueKey<String>('custom-sets-summary'),
                style: AppTypography.secondary.copyWith(color: ink.fg2),
              ),
            ],
            if (damagedNotice) ...<Widget>[
              const SizedBox(height: InkSpacing.group),
              Text(
                l10n.customSetsDamaged,
                key: const ValueKey<String>('custom-sets-damaged'),
                style: AppTypography.secondary.copyWith(color: ink.fg),
              ),
            ],
            const SizedBox(height: InkSpacing.group),
            Expanded(
              child: catalog.sets.isEmpty
                  ? ListView(
                      controller: scrollController,
                      padding: EdgeInsets.zero,
                      children: <Widget>[
                        const _SetsEmpty(
                          key: ValueKey<String>('custom-sets-empty'),
                        ),
                      ],
                    )
                  : ListView.separated(
                      key: const ValueKey<String>('custom-sets-list'),
                      controller: scrollController,
                      padding: EdgeInsets.zero,
                      itemCount: catalog.sets.length,
                      separatorBuilder: (BuildContext _, int _) =>
                          const Divider(),
                      itemBuilder: (BuildContext context, int index) {
                        final CustomMarkerSet set = catalog.sets[index];
                        return _SetRow(
                          key: ValueKey<String>('custom-set-${set.id}'),
                          set: set,
                          catalog: catalog,
                          onTap: () => onOpen(set.id),
                        );
                      },
                    ),
            ),
            const SizedBox(height: InkSpacing.group),
            // Always there, with or without sets.
            InkButton(
              key: const ValueKey<String>('custom-set-new'),
              label: l10n.customSetNew,
              icon: InkIcons.plus,
              expand: true,
              onPressed: () async {
                final String? id = await showCustomSetNameSheet(context);
                if (id != null) onCreated(id);
              },
            ),
            const SizedBox(height: InkSpacing.buttonGap),
            InkButton.secondary(
              key: const ValueKey<String>('custom-set-import'),
              label: l10n.customSetImport,
              icon: InkIcons.download,
              expand: true,
              onPressed: onImport,
            ),
          ],
        );
      },
    );
  }
}

class _SetsEmpty extends StatelessWidget {
  const _SetsEmpty({super.key});

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: InkSpacing.s16),
      child: Column(
        children: <Widget>[
          InkIcon(InkIcons.list, size: InkGeometry.iconSize, color: ink.fg2),
          const SizedBox(height: InkSpacing.group),
          Text(
            l10n.customSetsEmptyTitle,
            textAlign: TextAlign.center,
            style: AppTypography.section.copyWith(color: ink.fg),
          ),
          const SizedBox(height: InkSpacing.s4),
          Text(
            l10n.customSetsEmptyBody,
            textAlign: TextAlign.center,
            style: AppTypography.secondary.copyWith(color: ink.fg2),
          ),
        ],
      ),
    );
  }
}

/// One set: the strip of its first colours, its name and how many markers it
/// has and how many of them have a colour.
class _SetRow extends StatelessWidget {
  const _SetRow({
    super.key,
    required this.set,
    required this.catalog,
    required this.onTap,
  });

  final CustomMarkerSet set;
  final CustomCatalog catalog;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final int coloured = set.codes
        .where((String code) => catalog.markers[code]?.isPigment ?? false)
        .length;
    final String meta = l10n.customSetMeta(set.codes.length, coloured);
    return Semantics(
      button: true,
      label: '${set.name}, $meta',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: InkSpacing.s8),
            child: Row(
              children: <Widget>[
                CustomSetStrip(set: set, catalog: catalog),
                const SizedBox(width: InkSpacing.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Tooltip(
                        message: set.name,
                        child: Text(
                          set.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.body.copyWith(color: ink.fg),
                        ),
                      ),
                      Text(
                        meta,
                        style: AppTypography.secondary.copyWith(color: ink.fg2),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: InkSpacing.s8),
                InkIcon(
                  InkIcons.chevronRight,
                  size: InkGeometry.smallIcon,
                  color: ink.fg2,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The small sheet that asks for a set name: to create a set, or (with
/// [renameSetId]) to rename one. Gives back the id of the set it made or
/// renamed, or `null` when it was closed.
Future<String?> showCustomSetNameSheet(
  BuildContext context, {
  String? renameSetId,
}) {
  final AppScope scope = AppScope.of(context);
  return showInkSheet<String>(
    context: context,
    builder: (BuildContext sheetContext) =>
        scope.wrap(_SetNameSheet(renameSetId: renameSetId)),
  );
}

class _SetNameSheet extends StatefulWidget {
  const _SetNameSheet({this.renameSetId});

  final String? renameSetId;

  @override
  State<_SetNameSheet> createState() => _SetNameSheetState();
}

class _SetNameSheetState extends State<_SetNameSheet> {
  late final TextEditingController _name = TextEditingController(
    text: _current?.name ?? '',
  );
  bool _busy = false;
  String? _error;
  String? _createdId;

  CustomMarkerSet? get _current {
    final String? id = widget.renameSetId;
    if (id == null) return null;
    return AppScope.of(context).customRepository.snapshot.setById(id);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String get _clean => _name.text.trim();

  bool get _valid => isValidCustomSetName(_clean);

  /// Whether another set already has this name (allowed, with a note).
  bool _taken(CustomCatalog catalog) => catalog.sets.any(
    (CustomMarkerSet s) =>
        s.name == _clean && s.id != (widget.renameSetId ?? _createdId),
  );

  Future<void> _submit() async {
    if (!_valid || _busy) return;
    final AppScope scope = AppScope.of(context);
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    final String name = _clean;
    setState(() {
      _busy = true;
      _error = null;
    });
    final String id;
    try {
      final String? existing = widget.renameSetId ?? _createdId;
      if (existing == null) {
        id = await scope.customService.createSet(name);
        _createdId = id;
      } else {
        id = existing;
        if (widget.renameSetId != null ||
            scope.customRepository.snapshot.setById(id)?.name != name) {
          await scope.customService.renameSet(id, name);
        }
      }
      if (widget.renameSetId == null) {
        await scope.settings.setBrand(MarkerBrand.custom);
      }
    } catch (_) {
      if (mounted) _error = context.l10n.customOperationFailed;
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted && route?.isCurrent == true) navigator.pop(id);
  }

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final CustomCatalog catalog = AppScope.of(context)
        .customRepository
        .snapshot;
    final bool renaming = widget.renameSetId != null;
    final String? note =
        _error ?? (_taken(catalog) ? l10n.customSetNameTaken : null);
    // The keyboard lifts the sheet: the field stays in view.
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(
              right: InkSpacing.sheetCloseClearance,
            ),
            child: Semantics(
              header: true,
              child: Text(
                renaming ? l10n.customSetRename : l10n.customSetNew,
                style: AppTypography.sheetTitle.copyWith(color: ink.fg),
              ),
            ),
          ),
          const SizedBox(height: InkSpacing.block),
          TextField(
            key: const ValueKey<String>('custom-set-name'),
            controller: _name,
            autofocus: true,
            maxLength: customNameMaxLength,
            maxLengthEnforcement: MaxLengthEnforcement.enforced,
            textInputAction: TextInputAction.done,
            buildCounter: (
              BuildContext _, {
              required int currentLength,
              required bool isFocused,
              required int? maxLength,
            }) => null,
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(labelText: l10n.customSetNameLabel),
          ),
          // The note has its own two-line slot, there with or without a note.
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40 + InkSpacing.s4),
            child: Padding(
              padding: const EdgeInsets.only(top: InkSpacing.s4),
              child: Text(
                note ?? '',
                key: const ValueKey<String>('custom-set-name-note'),
                style: AppTypography.secondary.copyWith(
                  color: _error == null ? ink.fg2 : ink.error,
                ),
              ),
            ),
          ),
          const SizedBox(height: InkSpacing.group),
          InkButton(
            key: const ValueKey<String>('custom-set-name-save'),
            label: renaming ? l10n.customSetRename : l10n.customSetCreate,
            expand: true,
            loading: _busy,
            onPressed: _valid ? _submit : null,
          ),
        ],
      ),
    );
  }
}
