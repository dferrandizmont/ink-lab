import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app_scope.dart';
import '../../../core/custom_marker_codes.dart';
import '../../../core/model/custom_marker.dart';
import '../../../data/custom_marker_service.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_overflow_menu.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/section_card.dart';
import '../match/image_picker_service.dart';
import '../match/color_sampling.dart' show PhotoDecoder;
import '../settings/dialogs.dart';
import '../settings/settings_widgets.dart';
import '../swatches/own_color_page.dart';
import 'custom_delete.dart';
import 'custom_widgets.dart';

/// The editor of one custom marker (spec §4.5): code, name, colour (a typed
/// hex or a photo of the swatch, method C), the colourless-blender switch and
/// the sets it is in. It creates a marker ([code] is `null`, [setId] is the
/// set it joins) or edits one.
///
/// A code is editable while nothing keeps it (palettes, diary, favourites…);
/// then it is read-only with a note (Q2). A code that exists already, or is
/// too close to one, says so, and for an exact match offers the marker that
/// exists. Changes are written when "Save" is pressed.
class CustomMarkerPage extends StatefulWidget {
  const CustomMarkerPage({
    super.key,
    this.code,
    this.setId,
    this.picker,
    this.decoder,
  });

  /// The marker being edited, or `null` to create one.
  final String? code;

  /// The set the page was opened from: where a new marker goes, and the set
  /// "Remove from this set" leaves.
  final String? setId;

  /// Photo picker of the colour page. Tests inject a fake.
  final ImagePickerService? picker;

  /// Photo decoder of the colour page. Tests inject a fake.
  final PhotoDecoder? decoder;

  /// Key of the page body.
  static const Key pageKey = Key('custom-marker-page');

  /// Pushes the editor on the nearest navigator.
  static Future<void> open(
    BuildContext context, {
    String? code,
    String? setId,
    ImagePickerService? picker,
    PhotoDecoder? decoder,
    AppScope? scope,
  }) => pushCustomPage<void>(
    context,
    CustomMarkerPage(
      code: code,
      setId: setId,
      picker: picker,
      decoder: decoder,
    ),
    scope: scope,
  );

  @override
  State<CustomMarkerPage> createState() => _CustomMarkerPageState();
}

class _CustomMarkerPageState extends State<CustomMarkerPage> {
  late final TextEditingController _code = TextEditingController(
    text: widget.code ?? '',
  );
  late final TextEditingController _name = TextEditingController();

  String? _hex;
  CustomColorSource? _source;
  bool _blender = false;
  bool _blenderTouched = false;
  Set<String> _sets = <String>{};
  late final CustomMarker? _initialMarker;
  late final Set<String> _initialSets;

  /// Whether the code is held by history or favourites (Q2); known for an
  /// existing marker once the inventory has been read.
  bool _locked = true;

  /// Whether the inventory could not be read in full: the code stays locked,
  /// and the note says it could not be checked.
  bool _unchecked = false;
  bool _loaded = false;

  /// The code the "was deleted before" warning is about, once it is shown.
  String? _reuseWarned;
  bool _busy = false;
  bool _gone = false;
  String? _error;

  bool get _creating => widget.code == null;

  @override
  void initState() {
    super.initState();
    _code.addListener(_changed);
    _name.addListener(_changed);
  }

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  /// Whether the code was typed in (or emptied): an empty field of a form
  /// just opened shows no complaint, one that was emptied does.
  bool _codeEdited = false;
  String _lastCode = '';

  void _changed() => setState(() {
    _error = null;
    if (_code.text != _lastCode) {
      _lastCode = _code.text;
      _codeEdited = true;
    }
  });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    final AppScope scope = AppScope.of(context);
    final CustomCatalog catalog = scope.customRepository.snapshot;
    final String? code = widget.code;
    final CustomMarker? marker = _initialMarker = catalog.markers[code];
    _initialSets = _sets = code == null
        ? <String>{?widget.setId ?? catalog.sets.firstOrNull?.id}
        : <String>{
            for (final CustomMarkerSet s in catalog.setsHolding(code)) s.id,
          };
    if (code == null || marker == null) return;
    _name.text = marker.name;
    _hex = marker.hex;
    _source = marker.source;
    _blender = marker.blender;
    _blenderTouched = true;
    scope.customService.usageOf(<String>[code]).then((CustomUsage usage) {
      if (!mounted) return;
      setState(() {
        _locked = usage.locksCode;
        _unchecked = !usage.complete;
      });
    });
  }

  String get _rawCode => _code.text.trim();

  bool _blenderNow() => _blenderTouched
      ? _blender
      : defaultCustomBlender(
          code: canonicalCustomCode(_rawCode) ?? _rawCode.toUpperCase(),
          name: _name.text.trim(),
          hex: _hex,
        );

  bool get _hasUnsavedChanges {
    final CustomMarker? marker = _initialMarker;
    final bool blender = _blenderNow();
    final String? hex = blender ? 'ffffff' : _hex;
    return _rawCode.toUpperCase() != (widget.code ?? '') ||
        _name.text.trim() != (marker?.name ?? '') ||
        blender != (marker?.blender ?? false) ||
        hex != marker?.hex ||
        (!blender && _source != marker?.source) ||
        !setEquals(_sets, _initialSets);
  }

  Future<void> _confirmDiscard(BuildContext context) async {
    final NavigatorState navigator = Navigator.of(context);
    final AppLocalizations l10n = context.l10n;
    final bool discard = await confirmAction(
      context,
      title: l10n.diaryDiscardTitle,
      body: l10n.diaryDiscardBody,
      confirmLabel: l10n.diaryDiscardConfirm,
      cancelLabel: l10n.diaryKeepEditing,
    );
    if (discard && mounted && !_busy) navigator.pop();
  }

  /// What is wrong with the code in the field, if anything.
  _CodeIssue _issue(CustomCatalog catalog) {
    final String raw = _rawCode;
    if (raw.isEmpty) return const _CodeIssue.empty();
    final String? canonical = canonicalCustomCode(raw);
    if (canonical == null) return const _CodeIssue.invalid();
    if (!_creating && canonical == widget.code) return const _CodeIssue.ok();
    final CustomCodeIndex others = CustomCodeIndex(<String>[
      for (final String c in catalog.markers.keys)
        if (c != widget.code) c,
    ]);
    final String? clash = others.clash(canonical);
    if (clash == null) return _CodeIssue.fine(canonical);
    final String setName = catalog.setsHolding(clash).firstOrNull?.name ?? '';
    return clash == canonical
        ? _CodeIssue.exists(canonical, setName)
        : _CodeIssue.tooClose(clash, setName);
  }

  Future<void> _pickColour() async {
    final OwnColorResult? result = await OwnColorPage.openCustom(
      context,
      code: _rawCode.isEmpty ? (widget.code ?? '') : _rawCode.toUpperCase(),
      initialHex: _hex,
      picker: widget.picker,
      decoder: widget.decoder,
    );
    if (result == null || !mounted) return;
    setState(() {
      _hex = result.hex;
      _source = result.source;
      // A real colour is not the colourless blender.
      if (_blenderTouched && _blender && result.hex != 'ffffff') {
        _blender = false;
      }
      if (!_blenderTouched) {
        _blender = defaultCustomBlender(
          code: canonicalCustomCode(_rawCode) ?? _rawCode.toUpperCase(),
          name: _name.text.trim(),
          hex: result.hex,
        );
      }
    });
  }

  Future<void> _pickSets(CustomCatalog catalog) async {
    await showInkDraggableSheet<void>(
      context: context,
      initial: 0.6,
      snaps: const <double>[0.6, 1.0],
      builder: (BuildContext sheetContext, ScrollController scroll) =>
          _SetsPicker(
            catalog: catalog,
            selected: _sets,
            scrollController: scroll,
            onChanged: (Set<String> next) => setState(() => _sets = next),
          ),
    );
  }

  Future<void> _useExisting(String code) async {
    final AppScope scope = AppScope.of(context);
    final String? setId = _sets.firstOrNull;
    if (setId == null) return;
    final NavigatorState navigator = Navigator.of(context);
    try {
      await scope.customService.addToSet(setId, code);
      if (navigator.mounted) navigator.pop();
    } on CustomMarkerOperationException {
      if (mounted) setState(() => _error = context.l10n.customOperationFailed);
    }
  }

  Future<void> _save(
    CustomCatalog catalog, {
    bool confirmedReuse = false,
  }) async {
    if (_busy) return;
    final AppScope scope = AppScope.of(context);
    final CustomMarkerService service = scope.customService;
    final NavigatorState navigator = Navigator.of(context);
    final _CodeIssue issue = _issue(catalog);
    final String? canonical = issue.canonical ?? canonicalCustomCode(_rawCode);
    if (canonical == null || !issue.saveable || _sets.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_creating) {
        if (!confirmedReuse && _reuseWarned != canonical) {
          final CustomUsage usage = await service.usageOf(<String>[canonical]);
          if (usage.inHistory) {
            if (!mounted) return;
            setState(() {
              _busy = false;
              _reuseWarned = canonical;
            });
            return;
          }
        }
        await _create(service, canonical);
      } else {
        await _update(service, canonical);
      }
      if (navigator.mounted) navigator.pop();
    } on CustomMarkerOperationException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = switch (e.failure) {
          CustomMarkerFailure.limitReached => context.l10n.importLimit(
            customMaxMarkers,
          ),
          CustomMarkerFailure.lastSet => context.l10n.customErrorLastSet,
          _ => context.l10n.customOperationFailed,
        };
      });
    } on ArgumentError {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = context.l10n.customOperationFailed;
      });
    }
  }

  Future<void> _create(CustomMarkerService service, String code) async {
    final List<String> order = <String>[
      if (widget.setId != null && _sets.contains(widget.setId)) widget.setId!,
      for (final String id in _sets)
        if (id != widget.setId) id,
    ];
    final bool blender = _blenderNow();
    await service.addMarker(
      order.first,
      code: code,
      name: _name.text.trim(),
      hex: blender ? 'ffffff' : _hex,
      source: blender ? CustomColorSource.typed : _source,
      blender: blender,
    );
    for (final String id in order.skip(1)) {
      await service.addToSet(id, code);
    }
  }

  Future<void> _update(CustomMarkerService service, String newCode) async {
    final String old = widget.code!;
    final CustomMarker before = service.repository.snapshot.markers[old]!;
    String code = old;
    if (newCode != old && !_locked) {
      await service.renameCode(old, newCode);
      code = newCode;
    }
    final String name = _name.text.trim();
    final bool nameChanged = name != before.name;
    final bool blenderChanged = _blender != before.blender;
    if (nameChanged || blenderChanged) {
      await service.updateMarker(
        code,
        name: nameChanged ? name : null,
        blender: blenderChanged ? _blender : null,
      );
    }
    final String? hex = _blender ? null : _hex;
    if (hex == null && before.hasColor && !_blender) {
      final CustomUndo undo = await service.clearColor(code);
      await service.discard(undo);
    } else if (hex != null && (hex != before.hex || _source != before.source)) {
      await service.setColor(code, hex, _source ?? CustomColorSource.typed);
    }
    final CustomCatalog now = service.repository.snapshot;
    final Set<String> had = <String>{
      for (final CustomMarkerSet s in now.setsHolding(code)) s.id,
    };
    for (final String id in _sets.difference(had)) {
      await service.addToSet(id, code);
    }
    for (final String id in had.difference(_sets)) {
      final CustomDeleteResult result = await service.removeFromSet(
        id,
        <String>{code},
      );
      await service.discard(result.undo);
    }
  }

  @override
  Widget build(BuildContext context) {
    return CustomCatalogBuilder(
      builder: (BuildContext context, CustomCatalog catalog) {
        if (!_creating && catalog.markers[widget.code] == null) {
          // The marker was deleted (here or by an Undo elsewhere).
          if (!_gone) {
            _gone = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) Navigator.of(context).maybePop();
            });
          }
          return const Scaffold(body: SizedBox.shrink());
        }
        return PopScope<Object?>(
          canPop: !_busy && !_hasUnsavedChanges,
          onPopInvokedWithResult: (bool didPop, Object? result) async {
            if (!didPop && !_busy) await _confirmDiscard(context);
          },
          child: _scaffold(context, catalog),
        );
      },
    );
  }

  Widget _scaffold(BuildContext context, CustomCatalog catalog) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final AppScope scope = AppScope.of(context);
    final _CodeIssue issue = _issue(catalog);
    final bool blender = _blenderNow();
    if (!_blenderTouched) _blender = blender;
    final String? hex = blender ? 'ffffff' : _hex;
    final List<CustomMarkerSet> chosen = <CustomMarkerSet>[
      for (final CustomMarkerSet s in catalog.sets)
        if (_sets.contains(s.id)) s,
    ];
    final CustomMarker? existing = widget.code == null
        ? null
        : catalog.markers[widget.code];
    final bool inSeveral =
        existing != null && catalog.setsHolding(existing.code).length > 1;
    final String? fromSet =
        widget.setId != null &&
            catalog.setById(widget.setId!)?.codes.contains(widget.code) == true
        ? widget.setId
        : null;
    final bool reuseNotice =
        _creating && _reuseWarned != null && _reuseWarned == issue.canonical;
    final String noticeText =
        _error ??
        switch (issue.kind) {
          _IssueKind.exists => l10n.customCodeExists(
            issue.code!,
            issue.setName!,
          ),
          _IssueKind.tooClose => l10n.customCodeTooClose(
            issue.code!,
            issue.setName!,
          ),
          _ when reuseNotice => l10n.customCodeReused(_reuseWarned!),
          _ => '',
        };
    final Widget? noticeAction = _error != null
        ? null
        : issue.kind == _IssueKind.exists && _creating
        ? InkButton.text(
            key: const ValueKey<String>('custom-use-existing'),
            label: l10n.customUseExisting,
            onPressed: () => _useExisting(issue.code!),
          )
        : reuseNotice && issue.kind == _IssueKind.fine
        ? InkButton.text(
            key: const ValueKey<String>('custom-create-anyway'),
            label: l10n.customCreateAnyway,
            onPressed: () => _save(catalog, confirmedReuse: true),
          )
        : null;
    final bool canSave =
        !_busy &&
        issue.saveable &&
        _sets.isNotEmpty &&
        (_creating ? issue.kind == _IssueKind.fine : true);
    return Scaffold(
      appBar: AppBar(
        title: CustomBarTitle(
          _creating ? l10n.customMarkerNew : l10n.customEditMarker,
        ),
        actions: <Widget>[
          if (!_creating)
            InkOverflowMenu(
              key: const ValueKey<String>('custom-marker-overflow'),
              items: <InkMenuItem>[
                if (fromSet != null && inSeveral)
                  InkMenuItem(
                    key: const ValueKey<String>('custom-remove-from-set'),
                    label: l10n.customRemoveFromSet,
                    icon: InkIcons.minus,
                    onSelected: () async {
                      final NavigatorState navigator = Navigator.of(context);
                      final bool done = await removeCustomMarkerFromSet(
                        context,
                        scope,
                        setId: fromSet,
                        code: existing.code,
                      );
                      if (done && navigator.mounted) navigator.pop();
                    },
                  ),
                if (_hex != null && !_blender)
                  InkMenuItem(
                    key: const ValueKey<String>('custom-clear-colour'),
                    label: l10n.customClearColour,
                    icon: InkIcons.rotateCcw,
                    onSelected: () => setState(() {
                      _hex = null;
                      _source = null;
                    }),
                  ),
                InkMenuItem(
                  key: const ValueKey<String>('custom-delete-marker'),
                  label: l10n.customDeleteMarker,
                  icon: InkIcons.trash2,
                  destructive: true,
                  // The page closes by itself when its marker is gone.
                  onSelected: () =>
                      deleteCustomMarker(context, scope, existing!.code),
                ),
              ],
            ),
          const SizedBox(width: InkSpacing.s4),
        ],
      ),
      body: InkReadableWidth(
        child: SingleChildScrollView(
          key: CustomMarkerPage.pageKey,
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
              TextField(
                key: const ValueKey<String>('custom-code-field'),
                controller: _code,
                readOnly: !_creating && _locked,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                keyboardType: TextInputType.visiblePassword,
                textInputAction: TextInputAction.next,
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9._-]')),
                  LengthLimitingTextInputFormatter(customCodeMaxLength),
                ],
                style: AppTypography.code.copyWith(color: ink.fg),
                decoration: InputDecoration(
                  labelText: l10n.customCodeLabel,
                  errorText:
                      issue.kind == _IssueKind.invalid ||
                          (issue.kind == _IssueKind.empty && _codeEdited)
                      ? l10n.customCodeInvalid
                      : null,
                  errorMaxLines: 3,
                ),
              ),
              if (!_creating && _locked && _loadedLock) ...<Widget>[
                const SizedBox(height: InkSpacing.s4),
                Text(
                  _unchecked ? l10n.customCodeUnchecked : l10n.customCodeLocked,
                  key: const ValueKey<String>('custom-code-locked'),
                  style: AppTypography.secondary.copyWith(color: ink.fg2),
                ),
              ],
              const SizedBox(height: InkSpacing.s12),
              TextField(
                key: const ValueKey<String>('custom-name-field'),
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
                decoration: InputDecoration(labelText: l10n.customNameLabel),
              ),
              // The notice slot: a line or two of text and, sometimes, a
              // button; there with or without a notice, so nothing moves.
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 64),
                child: Padding(
                  padding: const EdgeInsets.only(top: InkSpacing.s8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          noticeText,
                          key: const ValueKey<String>('custom-marker-notice'),
                          style: AppTypography.secondary.copyWith(
                            color: _error == null ? ink.fg2 : ink.error,
                          ),
                        ),
                      ),
                      ?noticeAction,
                    ],
                  ),
                ),
              ),
              const SizedBox(height: InkSpacing.group),
              InkListCard(
                children: <Widget>[
                  _FieldRow(
                    key: const ValueKey<String>('custom-colour-row'),
                    leading: CustomSwatch(
                      hex: hex,
                      size: InkGeometry.swatchRow,
                    ),
                    label: l10n.customColourLabel,
                    value: hex == null ? l10n.customNoColour : displayHex(hex),
                    valueIsData: hex != null,
                    onTap: blender ? null : _pickColour,
                  ),
                  SettingsSwitchRow(
                    key: const ValueKey<String>('custom-blender-switch'),
                    singleLine: true,
                    label: l10n.customBlenderLabel,
                    value: blender,
                    onChanged: (bool on) => setState(() {
                      _blenderTouched = true;
                      _blender = on;
                    }),
                  ),
                  _FieldRow(
                    key: const ValueKey<String>('custom-sets-row'),
                    label: l10n.customSetsLabel,
                    value: chosen.isEmpty
                        ? l10n.customSetsNeedOne
                        : chosen.map((CustomMarkerSet s) => s.name).join(', '),
                    onTap: () => _pickSets(catalog),
                  ),
                ],
              ),
              const SizedBox(height: InkSpacing.s24),
              InkButton(
                key: const ValueKey<String>('custom-marker-save'),
                label: l10n.customMarkerSave,
                expand: true,
                loading: _busy,
                onPressed: canSave ? () => _save(catalog) : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool get _loadedLock => _loaded;
}

enum _IssueKind { empty, invalid, ok, fine, exists, tooClose }

/// What the code in the field is: the rules of the code and the codes the
/// catalogue already has.
class _CodeIssue {
  const _CodeIssue.empty()
    : kind = _IssueKind.empty,
      code = null,
      setName = null,
      canonical = null;
  const _CodeIssue.invalid()
    : kind = _IssueKind.invalid,
      code = null,
      setName = null,
      canonical = null;
  const _CodeIssue.ok()
    : kind = _IssueKind.ok,
      code = null,
      setName = null,
      canonical = null;
  const _CodeIssue.fine(String this.canonical)
    : kind = _IssueKind.fine,
      code = null,
      setName = null;
  const _CodeIssue.exists(String this.code, String this.setName)
    : kind = _IssueKind.exists,
      canonical = code;
  const _CodeIssue.tooClose(String this.code, String this.setName)
    : kind = _IssueKind.tooClose,
      canonical = null;

  final _IssueKind kind;

  /// For exists / too close: the code of the marker that is in the way.
  final String? code;
  final String? setName;

  /// The canonical form of the code, when the code is usable or exists.
  final String? canonical;

  /// Whether the code can be saved: unchanged (an edit) or free.
  bool get saveable => kind == _IssueKind.ok || kind == _IssueKind.fine;
}

/// One row of the card: an optional swatch, a label, a value and a chevron.
class _FieldRow extends StatelessWidget {
  const _FieldRow({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.leading,
    this.valueIsData = false,
  });

  final String label;
  final String value;
  final bool valueIsData;
  final Widget? leading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return Semantics(
      button: onTap != null,
      label: '$label, $value',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: InkGeometry.rowTall),
          child: Padding(
            padding: InkSpacing.card,
            child: Row(
              children: <Widget>[
                if (leading != null) ...<Widget>[
                  leading!,
                  const SizedBox(width: InkSpacing.s12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        label,
                        style: AppTypography.body.copyWith(color: ink.fg),
                      ),
                      Text(
                        value,
                        style:
                            (valueIsData
                                    ? AppTypography.data
                                    : AppTypography.secondary)
                                .copyWith(color: ink.fg2),
                      ),
                    ],
                  ),
                ),
                if (onTap != null) ...<Widget>[
                  const SizedBox(width: InkSpacing.s8),
                  InkIcon(
                    InkIcons.chevronRight,
                    size: InkGeometry.smallIcon,
                    color: ink.fg2,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The sets a marker can be in, as ticks: opened from the "Sets" row, so the
/// list of sets (up to 50) never lives in the page.
class _SetsPicker extends StatefulWidget {
  const _SetsPicker({
    required this.catalog,
    required this.selected,
    required this.scrollController,
    required this.onChanged,
  });

  final CustomCatalog catalog;
  final Set<String> selected;
  final ScrollController scrollController;
  final ValueChanged<Set<String>> onChanged;

  @override
  State<_SetsPicker> createState() => _SetsPickerState();
}

class _SetsPickerState extends State<_SetsPicker> {
  late Set<String> _selected = <String>{...widget.selected};

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(right: InkSpacing.sheetCloseClearance),
          child: Semantics(
            header: true,
            child: Text(
              l10n.customSetsLabel,
              style: AppTypography.sheetTitle.copyWith(color: ink.fg),
            ),
          ),
        ),
        const SizedBox(height: InkSpacing.group),
        Expanded(
          child: ListView.separated(
            controller: widget.scrollController,
            padding: EdgeInsets.zero,
            itemCount: widget.catalog.sets.length,
            separatorBuilder: (BuildContext _, int _) => const Divider(),
            itemBuilder: (BuildContext context, int index) {
              final CustomMarkerSet set = widget.catalog.sets[index];
              final bool on = _selected.contains(set.id);
              return MergeSemantics(
                child: InkWell(
                  key: ValueKey<String>('custom-pick-set-${set.id}'),
                  onTap: () => _toggle(set.id, !on),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: InkGeometry.rowTall,
                    ),
                    child: Row(
                      children: <Widget>[
                        Checkbox(
                          value: on,
                          onChanged: (bool? v) => _toggle(set.id, v ?? false),
                        ),
                        const SizedBox(width: InkSpacing.s8),
                        Expanded(
                          child: Tooltip(
                            message: set.name,
                            child: Text(
                              set.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.body.copyWith(color: ink.fg),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  void _toggle(String id, bool on) {
    setState(() {
      _selected = <String>{
        ..._selected.where((String s) => s != id),
        if (on) id,
      };
    });
    widget.onChanged(_selected);
  }
}
