part of 'palette_page.dart';

/// Saving, sharing and loading palettes.
extension _PaletteSaveShare on _PalettePageState {
  Future<void> _save() async {
    final scope = _scope;
    if (scope == null || _savingPalette || _suggestions.isEmpty) return;
    final colors = _displayedColors();
    final brand = _brand;
    final mode = _mode;
    final scene = _photoMode
        ? PhotoScene.savedName
        : _useScenario
        ? _scenario.id
        : null;
    final baseIndex = _shownChain?.baseIndex ?? 0;
    final base = colors[baseIndex];
    final codes = _storedCodes(colors, brand);
    final snapshot = _PaletteSnapshot.of(this);
    final NoticeTarget target = NoticeTarget(context);
    final suggestion = _stripBase == null && _shownChain == null
        ? _draftTitle ?? _shareTitle
        : '${_baseValue(base)} $_shareTitle';
    final String name;
    _savingPalette = true;
    try {
      final entered = await _askName(suggestion);
      if (entered == null || entered.isEmpty) return;
      name = entered;
      final now = DateTime.now();
      await scope.savedPalettes.save(
        SavedPalette(
          id: now.microsecondsSinceEpoch.toString(),
          brandId: brand.id,
          name: name,
          baseCode: codes[baseIndex],
          baseName: base.newName,
          mode: mode,
          paletteSize: colors.length,
          createdAtEpochMs: now.millisecondsSinceEpoch,
          colorCodes: codes,
          isCustom: mode == PaletteMode.customPalette,
          scenarioName: scene,
        ),
      );
    } catch (error) {
      if (mounted && target.isCurrent) {
        ++_snackGeneration;
        final l10n = context.l10n;
        showMessage(
          context,
          error is SavedPaletteLimitException
              ? l10n.paletteSaveLimit
              : l10n.blendChartSaveFailed,
        );
      }
      return;
    } finally {
      _savingPalette = false;
    }
    unawaited(scope.reviewPrompt?.onSuccess());
    if (!mounted) return;
    // The confirmation is where the finger is: the Save button turns into
    // "Saved" (see [_isSaved]) and a snack bar names the palette. A banner at
    // the top of the page would be out of view, and would outlive the palette.
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    // A notice still waiting for its frame must not replace this one.
    ++_snackGeneration;
    if (target.isCurrent) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            key: const ValueKey<String>('palette-saved-snack'),
            content: Text(context.l10n.paletteSavedNotice(name)),
          ),
        );
    }
    if (!snapshot.differsFrom(this)) {
      _setState(() {
        _workedPalette = true;
        _paletteEdited = false;
      });
    }
  }

  /// The markers of the palette on screen in saved order: a chain in painting
  /// order, or the optional base followed by the companions.
  List<MarkerColor> _displayedColors() =>
      _shownChain?.colors ??
      <MarkerColor>[
        ?_stripBase,
        for (final PaletteSuggestion suggestion in _suggestions)
          suggestion.color,
      ];

  /// [colors] as a saved palette stores them. A palette of the active brand
  /// alone is stored as it always was, by bare codes that belong to the
  /// palette's `brandId`; as soon as the palette on screen holds a marker of
  /// another brand, every marker is stored with its brand (`decotime:91`).
  List<String> _storedCodes(List<MarkerColor> colors, MarkerBrand brand) {
    final bool branded = colors.any((c) => c.brandId != brand.id);
    return <String>[
      for (final MarkerColor c in colors) branded ? c.colorId : c.newCode,
    ];
  }

  /// Whether the palette on screen is already among the saved ones (the same
  /// markers in the same order), under any brand: a palette that mixes
  /// brands is stored under the brand in use when it was saved, and must not
  /// be saved again under another. Deleting the saved palette makes it
  /// saveable again; changing the palette does too.
  bool get _isSaved {
    final AppScope? scope = _scope;
    if (scope == null || _suggestions.isEmpty) return false;
    final List<String> codes = <String>[
      for (final MarkerColor c in _displayedColors()) c.colorId.toUpperCase(),
    ];
    return scope.savedPalettes.all.any((SavedPalette saved) {
      if (saved.colorCodes.length != codes.length) return false;
      final savedIds = saved.colorIds;
      for (int i = 0; i < codes.length; i++) {
        if (savedIds[i].toUpperCase() != codes[i]) return false;
      }
      return true;
    });
  }

  /// The type or scene name that titles the palette on screen.
  String get _shareTitle => _photoMode
      ? context.l10n.paletteFromPhotoTitle
      : _useScenario
      ? context.l10n.scenarioLabel(_scenario)
      : context.l10n.modeLabel(_mode);

  /// Renders the palette on screen (AI and scene palettes included) as an
  /// image and opens the share sheet.
  Future<void> _sharePalette() async {
    if (_sharing || _suggestions.isEmpty) return;
    final PaletteCardData data = paletteCardData(
      title: _shareTitle,
      brand: _brand,
      colors: _sharedColors(),
      brandLabel: (brand) => brandLabel(context.l10n, brand),
    );
    await _runShare(() => sharePaletteCard(_share, data));
  }

  /// The markers of the palette on screen, in strip order, each with its
  /// localised role: a chain in painting order, or the base plus the
  /// companions. What the image, the text and Easel mode all show.
  List<SharedPaletteColor> _sharedColors() {
    final MarkerColor? base = _stripBase;
    final BlendingChain? chain = _shownChain;
    final colors = _displayedColors();
    final l10n = context.l10n;
    final roles = chain != null
        ? blendingChainRoles(chain).map(l10n.roleLabel).toList()
        : <String>[
            if (base != null)
              _photoMode ? _photoRole(base) : l10n.roleLabel(PaletteRoles.base),
            for (final suggestion in _suggestions)
              l10n.roleLabel(_roleFor(suggestion)),
          ];
    return <SharedPaletteColor>[
      for (final (i, color) in colors.indexed) (color: color, role: roles[i]),
    ];
  }

  /// Shares a saved palette as an image. Its markers may be of other brands
  /// than the ones in use: their catalogues are read first.
  Future<void> _shareSaved(
    BuildContext sheetContext,
    SavedPalette palette,
  ) async {
    if (_sharing) return;
    final AppLocalizations l10n = context.l10n;
    final String baseRole = l10n.roleLabel(PaletteRoles.base);
    await _runShare(() async {
      final List<MarkerColor> catalog = await _withBrands(
        _catalog,
        palette.brandIds,
      );
      final PaletteCardData data = savedPaletteCardData(
        palette: palette,
        catalog: catalog,
        baseRole: baseRole,
        brandLabel: (brand) => brandLabel(l10n, brand),
      );
      // None of its codes are in the catalogue any more: nothing to draw.
      if (data.entries.isEmpty) throw StateError('empty palette');
      await sharePaletteCard(_share, data);
    }, noticeContext: sheetContext);
  }

  Future<void> _runShare(
    Future<void> Function() share, {
    BuildContext? noticeContext,
  }) async {
    final NoticeTarget target = NoticeTarget(
      noticeContext ?? context,
      owner: context,
    );
    // A share started from the saved palettes sheet shows its failure in the
    // sheet's own messenger: the page's Scaffold is under the sheet's scrim.
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      noticeContext ?? context,
    );
    final String failed = context.l10n.shareFailed;
    _setState(() => _sharing = true);
    try {
      await share();
    } catch (_) {
      if (target.isCurrent) {
        messenger
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              key: const ValueKey<String>('palette-share-failed'),
              content: Text(failed),
            ),
          );
      }
    } finally {
      if (mounted) _setState(() => _sharing = false);
    }
  }

  Future<String?> _askName(String initial) => showDialog<String>(
    context: context,
    builder: (BuildContext context) => PaletteSaveNameDialog(initial: initial),
  );

  /// Puts [palette] on screen and returns whether it did (the user may refuse
  /// to replace a palette they worked on; [approved] when they were already
  /// asked).
  ///
  /// The markers of a mixed palette keep their brands whatever brand is in
  /// use; a palette saved before brands could mix holds bare codes of its
  /// own brand and loads as it always did.
  Future<bool> _loadSaved(SavedPalette palette, {bool approved = false}) async {
    // The sheet that hands the palette over closes right after this call: a
    // question must not open under it and be closed in its place.
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return false;
    final int catalogVersion = _catalogVersion;
    final List<MarkerColor> catalog = await _withBrands(_catalog, <String>{
      ...palette.brandIds,
      palette.brandOf(palette.baseCode).id,
    });
    if (!mounted || catalogVersion != _catalogVersion) return false;
    final byId = <String, MarkerColor>{
      for (final color in catalog)
        if (!isColourlessBlender(color)) color.colorId.toUpperCase(): color,
    };
    final List<String> storedIds = palette.colorIds;
    final List<MarkerColor> colors = [
      for (final id in storedIds)
        if (byId[id.toUpperCase()] case final MarkerColor color) color,
    ];
    final String baseId = palette.baseColorId.toUpperCase();
    final MarkerColor? storedBase = byId[baseId];
    // Older saves can hold the companions only. If the original base
    // cannot be used, let the first surviving pigment head a Custom result.
    final MarkerColor? base = storedBase ?? colors.firstOrNull;
    final List<PaletteSuggestion> suggestions = [
      for (final color in colors)
        if (color.colorId != base?.colorId)
          PaletteSuggestion(color: color, reason: PaletteReasons.loaded),
    ];
    final bool onlyBase =
        storedBase != null &&
        palette.mode == PaletteMode.customPalette &&
        storedIds.length == 1 &&
        storedIds.single.toUpperCase() == baseId;
    if (base == null || (suggestions.isEmpty && !onlyBase)) {
      if (!approved) showMessage(context, context.l10n.errNoAvailableColors);
      return false;
    }
    if (onlyBase) {
      suggestions.add(
        PaletteSuggestion(color: base, reason: PaletteReasons.loaded),
      );
    }
    if (!approved &&
        (await _approveReplacement(dropsLocks: true) == _Approval.refused ||
            !mounted ||
            catalogVersion != _catalogVersion)) {
      return false;
    }
    final _PaletteSnapshot? previous = _snapshot();
    final PaletteMode mode = storedBase == null
        ? PaletteMode.customPalette
        : palette.mode;
    // Saved chains include their base in painting order.
    final BlendingChain? chain =
        mode == PaletteMode.blendingChain &&
            colors.length >= 2 &&
            colors.any((c) => c.colorId == base.colorId)
        ? BlendingChain(colors: colors, base: base)
        : null;
    // The base field names the brand when the palette (or the collection)
    // holds more than the active one.
    final bool branded =
        _scopeMixed || palette.brandIds.any((String id) => id != _brand.id);
    _cancelAi();
    _setState(() {
      _catalog = catalog;
      _baseInput = onlyBase
          ? ''
          : markerCodeLabel(
              base,
              mixed: branded || base.brandId != _brand.id,
              brandLabel: (brand) => brandLabel(context.l10n, brand),
            );
      _mode = mode;
      _paletteSize = (suggestions.length + 1).clamp(3, 5);
      _useScenario = false;
      _dropPhoto();
      _dropChain();
      _failure = null;
      _unknownInput = false;
      _lockedCodes = const <String>[];
      _lockedSuggestions.clear();
      _suggestions = suggestions;
      if (chain != null) {
        _paletteSize = chain.colors.length.clamp(3, 5);
        _showChain(chain);
      }
      _aiUsed = false;
      _aiError = null;
      // A palette of "My palettes" is one the user keeps; a pasted one is a
      // fresh result.
      _workedPalette = palette.id != _importedPaletteId;
      _paletteEdited = false;
      _draftTitle = null;
      _notice = _PaletteNotice(_PaletteNoticeKind.loaded, name: palette.name);
    });
    if (previous != null && previous.differsFrom(this)) _offerUndo(previous);
    return true;
  }

  /// Records the displayed markers in order in a new diary entry.
  Future<void> _addResultToDiary() async {
    if (!mounted || _openingDiary || _suggestions.isEmpty) return;
    final markerIds = <String>{
      for (final item in _sharedColors()) item.color.colorId,
    }.toList();
    _openingDiary = true;
    try {
      final bool saved = await ArtworkEntryPage.open(
        context,
        initialMarkerIds: markerIds,
        picker: widget.picker,
      );
      if (saved && mounted) {
        _setState(
          () => _notice = const _PaletteNotice(_PaletteNoticeKind.diary),
        );
      }
    } finally {
      _openingDiary = false;
    }
  }

  /// Starts a diary entry linked to [palette], with its markers.
  ///
  /// [rowContext] is a row of the saved palettes sheet. The sheet stays open
  /// under the diary page and covers this page's toast, so while it is open
  /// the confirmation shows in the sheet's own messenger; once it is closed,
  /// as a toast of the page.
  Future<void> _addSavedToDiary(
    BuildContext rowContext,
    SavedPalette palette,
  ) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      rowContext,
    );
    final String notice = context.l10n.diaryAddedNotice;
    final NoticeTarget target = NoticeTarget(rowContext, owner: context);
    final bool saved = await ArtworkEntryPage.open(
      context,
      palette: palette,
      picker: widget.picker,
    );
    if (!saved || !mounted) return;
    if (rowContext.mounted) {
      if (!target.isCurrent) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(notice)));
      return;
    }
    _setState(() => _notice = const _PaletteNotice(_PaletteNoticeKind.diary));
  }

  /// Opens the brand's saved palettes as a draggable selector (spec §2.2):
  /// loading, sharing, adding to the diary and deleting all happen there.
  Future<void> _openSavedPalettes(AppScope scope) => SavedPalettesSheet.show(
    context,
    scope: scope,
    brand: _brand,
    onLoad: _loadSaved,
    onShare: _shareSaved,
    onAddToDiary: _addSavedToDiary,
    onImport: _openImport,
  );
}
