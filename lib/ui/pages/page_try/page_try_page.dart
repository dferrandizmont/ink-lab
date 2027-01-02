import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/models.dart';
import '../../../data/page_try_draft.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_overflow_menu.dart';
import '../../widgets/ink_segmented.dart';
import '../diary/artwork_entry_page.dart';
import '../diary/diary_widgets.dart' show loadMarkerColors;
import '../match/image_picker_service.dart';
import '../palette/palette_vision.dart' show colorVisionLabel;
import '../settings/dialogs.dart';
import '../tools/collection_snapshot.dart';
import 'crop_rotate_bar.dart';
import 'page_try_canvas.dart';
import 'page_try_colors.dart';
import 'page_try_crop.dart';
import 'page_try_crop_view.dart';
import 'page_try_export.dart';
import 'page_try_highlight.dart';
import 'page_try_metrics.dart';
import 'page_try_picker.dart';
import 'page_try_prefill.dart';
import 'page_try_reveal.dart';
import 'page_try_session.dart';
import 'page_try_sheets.dart';
import 'page_try_view.dart';
import 'page_try_zone_marker.dart';

/// "Try on a page": the user photographs a blank coloring page of their own,
/// cuts it, checks the zones and then paints it with the markers they have,
/// or any brand's, to see colours together before painting on paper.
///
/// The page is a window on [PageTrySession]: one session for the app, so the
/// page can be left and opened again with the painted page still in it.
class PageTryPage extends StatefulWidget {
  const PageTryPage({super.key, this.session, this.askToResume = false});

  /// The session to show; the app's shared one by default.
  final PageTrySession? session;

  /// Whether to ask, before showing a page the session kept from an earlier
  /// visit, if the user wants to continue with it or discard it: the same
  /// question as for a draft found in storage after the app was closed, so
  /// coming back to a page asks the same thing in both cases.
  final bool askToResume;

  /// Key of the page body.
  static const Key pageKey = Key('page-try-page');

  /// Says [message] the way the page does while it paints, for tests of where
  /// its snackbars go; [inside] is any context under the page.
  @visibleForTesting
  static void debugSay(BuildContext inside, String message) {
    final _PageTryPageState? page = inside
        .findAncestorStateOfType<_PageTryPageState>();
    page?._say(message);
  }

  /// Says "Painting saved" the way the page does, see [debugSay].
  @visibleForTesting
  static void debugSaySaved(BuildContext inside) {
    final _PageTryPageState? page = inside
        .findAncestorStateOfType<_PageTryPageState>();
    page?._saySaved();
  }

  /// Opens the page. With a [palette] the markers to paint with start as that
  /// palette; a page already open keeps its photo and paint and just takes
  /// the palette.
  static Future<void> open(
    BuildContext context, {
    PageTryPalette? palette,
    bool ownMarkers = false,
    PageTrySession? session,
    bool askToResume = true,
  }) async {
    final PageTrySession target = session ?? PageTrySession.shared;
    final route = ModalRoute.of(context);
    // A page the session still holds from an earlier visit is asked about
    // when the page opens, unless the diary revision check below already
    // asked or replaced it.
    bool ask = askToResume && target.stage != PageTryStage.capture;
    if (target.entryId case final String id) {
      final diary = AppScope.of(context).artworkDiary;
      final String? revision = diary.byId(id)?.paintedPhoto;
      try {
        final PageTryDraft? page = revision == null
            ? null
            : await diary.editablePage(id);
        if (!context.mounted || route?.isCurrent == false) return;
        if (page == null || target.basePaintedPhoto != revision) {
          ask = false;
          bool resolved = false;
          await target.withPaintEditsBlocked(() async {
            if (!context.mounted || route?.isCurrent == false) return;
            resolved = await _resolveDiaryRevision(
              context,
              target,
              id,
              revision,
              page,
            );
          });
          if (!resolved) return;
        }
      } catch (_) {
        if (context.mounted && route?.isCurrent != false) {
          showMessage(context, context.l10n.pageTryDraftDeleteFailed);
        }
        return;
      }
      if (!context.mounted || route?.isCurrent == false) return;
    }
    if (palette != null) {
      target.loadPalette(palette);
    } else if (ownMarkers) {
      target.chooseOwnMarkers();
      await target.loadCollection(AppScope.of(context));
      if (!context.mounted || route?.isCurrent == false) return;
    }
    return AppScope.push(
      context,
      PageTryPage(session: target, askToResume: ask),
    );
  }

  /// Opens the page with a saved palette, reading its markers first.
  static Future<void> openSaved(
    BuildContext context,
    SavedPalette palette, {
    PageTrySession? session,
  }) async {
    final AppScope scope = AppScope.of(context);
    final PageTryPalette resolved = await resolveSavedPalette(scope, palette);
    if (!context.mounted) return;
    await open(context, palette: resolved, session: session);
  }

  static Future<void> openDiary(BuildContext context, String id) async {
    final PageTrySession session = PageTrySession.shared;
    final route = ModalRoute.of(context);
    bool canReplace() => context.mounted && route?.isCurrent != false;
    if (session.hasPage && session.entryId == id) {
      // The entry was just chosen: that is the answer to the question.
      await open(context, session: session, askToResume: false);
      return;
    }
    try {
      final diary = AppScope.of(context).artworkDiary;
      final String? revision = diary.byId(id)?.paintedPhoto;
      final PageTryDraft? page = revision == null
          ? null
          : await diary.editablePage(id);
      if (!context.mounted || route?.isCurrent == false) return;
      if (revision == null || page == null) {
        showMessage(context, context.l10n.pageTryDiaryPageUnavailable);
        await open(context, session: session, askToResume: false);
        return;
      }
      bool opened = false;
      await session.withPaintEditsBlocked(() async {
        if (!canReplace()) return;
        final PageTryDraft? draft = await session.readDraft();
        if (!context.mounted || route?.isCurrent == false) return;
        if (draft != null && draft.entryId == id) {
          if (draft.basePaintedPhoto == revision) {
            await session.restoreDraft(draft, canReplace: canReplace);
          } else if (!await _resolveDiaryRevision(
            context,
            session,
            id,
            revision,
            page,
            draft: draft,
          )) {
            return;
          }
        } else {
          final bool unfinishedPhoto =
              !session.hasPage && session.stage != PageTryStage.capture;
          final bool draftHasWork = draft?.hasWorkToLose ?? false;
          final bool losing =
              draftHasWork ||
              unfinishedPhoto ||
              await session.checkWorkToLose();
          if (!context.mounted || route?.isCurrent == false) return;
          if (losing && !await _confirmAnotherPage(context)) return;
          if (!canReplace()) return;
          await session.openDiaryPage(
            id,
            revision,
            page,
            draftCleanup: draftHasWork
                ? PageTryDraftCleanup.confirmed
                : PageTryDraftCleanup.owned,
            retryPendingDeletes: diary.retryPendingDeletes,
            canReplace: canReplace,
          );
        }
        opened = true;
      });
      if (opened && context.mounted && route?.isCurrent != false) {
        await AppScope.push(context, PageTryPage(session: session));
      }
    } catch (_) {
      if (context.mounted && route?.isCurrent != false) {
        showMessage(context, context.l10n.pageTryDraftDeleteFailed);
      }
    }
  }

  @override
  State<PageTryPage> createState() => _PageTryPageState();
}

/// A snackbar can be removed once the messenger builds it at the head of
/// the queue. A dismissal requested earlier waits for its content to mount.
final class _PageTrySnack {
  _PageTrySnack(this.messenger);

  final ScaffoldMessengerState messenger;
  late final ScaffoldFeatureController<SnackBar, SnackBarClosedReason>
  controller;
  int visibleScaffolds = 0;
  bool dismissed = false;
  bool closed = false;

  void dismiss() {
    dismissed = true;
    if (!closed && visibleScaffolds > 0 && messenger.mounted) {
      closed = true;
      messenger.removeCurrentSnackBar();
    }
  }
}

_PageTrySnack? _paintingSaved;

class _PageTrySnackText extends StatefulWidget {
  const _PageTrySnackText(this.owner, this.text);

  final _PageTrySnack owner;
  final String text;

  @override
  State<_PageTrySnackText> createState() => _PageTrySnackTextState();
}

class _PageTrySnackTextState extends State<_PageTrySnackText> {
  @override
  void initState() {
    super.initState();
    widget.owner.visibleScaffolds++;
    if (widget.owner.dismissed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.owner.dismiss();
      });
    }
  }

  @override
  void dispose() {
    widget.owner.visibleScaffolds--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(widget.text);
}

/// Says "Painting saved" over the page. It belongs to the paint route:
/// [dismissPageTryPaintingSaved] takes it down, and only it, when the user
/// leaves for a form whose Save button it would cover.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason>
showPageTryPaintingSaved(BuildContext context, {GlobalKey? dockKey}) =>
    _showPaintingSaved(context, dockKey).controller;

_PageTrySnack _showPaintingSaved(BuildContext context, GlobalKey? dockKey) =>
    _paintingSaved = _showPageTryMessage(
      context,
      context.l10n.diaryPaintingSaved,
      dockKey,
    );

/// Takes the "Painting saved" snackbar down if it is up or waiting, and
/// nothing else: another message (an error, say) stays, whether it is on
/// screen, leaving, or coming.
void dismissPageTryPaintingSaved(ScaffoldMessengerState? messenger) {
  final _PageTrySnack? saved = _paintingSaved;
  if (saved != null && identical(saved.messenger, messenger)) {
    _paintingSaved = null;
    saved.dismiss();
  }
}

/// Says something short over the page, like [showMessage], but clear of the
/// controls of the paint step: see [_pageTrySnackMargin].
_PageTrySnack _showPageTryMessage(
  BuildContext context,
  String message,
  GlobalKey? dockKey,
) {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar();
  final owner = _PageTrySnack(messenger);
  owner.controller = messenger.showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      margin: _pageTrySnackMargin(dockKey),
      content: _PageTrySnackText(owner, message),
    ),
  );
  unawaited(owner.controller.closed.whenComplete(() => owner.closed = true));
  return owner;
}

/// Where a snackbar of the paint step goes so that it covers no control: over
/// the foot of the page (the canvas), above the tools and the colour dock, or,
/// when the tools are in a column beside the page, beside that column. Under
/// the other steps, and with no dock on screen, it is where any snackbar is.
EdgeInsetsGeometry? _pageTrySnackMargin(GlobalKey? dockKey) {
  final BuildContext? dockContext = dockKey?.currentContext;
  if (dockContext == null) return null;
  final RenderObject? dock = dockContext.findRenderObject();
  final RenderObject? scaffold = Scaffold.maybeOf(dockContext)?.context
      .findRenderObject();
  if (dock is! RenderBox ||
      scaffold is! RenderBox ||
      !dock.attached ||
      !scaffold.attached ||
      !dock.hasSize ||
      !scaffold.hasSize) {
    return null;
  }
  final Rect area =
      dock.localToGlobal(Offset.zero, ancestor: scaffold) & dock.size;
  if (area.isEmpty || !area.isFinite) return null;
  final Size size = scaffold.size;
  final MediaQueryData media = MediaQuery.of(dockContext);
  // The Scaffold sets a floating snackbar above the bottom inset.
  final double anchor =
      size.height - math.max(media.viewPadding.bottom, media.viewInsets.bottom);
  if (_sideBySide(dockContext)) {
    // The column of tools is the last in the row: at the end of the line,
    // whichever way it runs.
    final double beside = Directionality.of(dockContext) == TextDirection.ltr
        ? size.width - area.left
        : area.right;
    return EdgeInsetsDirectional.only(
      start: InkSpacing.pageMargin,
      end: beside + InkSpacing.s8,
      bottom: InkSpacing.pageMargin,
    );
  }
  return EdgeInsets.fromLTRB(
    InkSpacing.pageMargin,
    0,
    InkSpacing.pageMargin,
    math.max(InkSpacing.pageMargin, anchor - area.top + InkSpacing.s8),
  );
}

Future<bool> _resolveDiaryRevision(
  BuildContext context,
  PageTrySession session,
  String id,
  String? revision,
  PageTryDraft? page, {
  PageTryDraft? draft,
}) async {
  final route = ModalRoute.of(context);
  bool canReplace() => context.mounted && route?.isCurrent != false;
  if (!canReplace()) return false;
  final bool dirty = draft == null
      ? session.hasUnsavedPage || await session.checkWorkToLose()
      : draft.hasUnsavedChanges || draft.hasWorkToLose;
  if (!context.mounted || route?.isCurrent == false) return false;
  final bool? keepDraft = dirty ? await showPageTryDraftPrompt(context) : false;
  if (!context.mounted || route?.isCurrent == false || keepDraft == null) {
    return false;
  }

  final bool unreadable = revision != null && page == null;
  final draftCleanup = draft != null && dirty
      ? PageTryDraftCleanup.confirmed
      : PageTryDraftCleanup.owned;
  if (keepDraft || (unreadable && draft == null && !dirty)) {
    if (draft != null) {
      await session.restoreDraft(
        // As in memory (see rebaseDiaryDraft and detachDiaryDraft): the draft
        // chosen over the page now in the Diary is a change to that page, and
        // one whose page is gone is a new page from blank. What it started
        // from belongs to the revision it was made on, not to this one.
        page == null
            ? draft.forEntry(
                null,
                baseline: <int, String>{},
                baselineColors: <int, int>{},
              )
            : draft.forEntry(
                id,
                basePaintedPhoto: revision,
                dropBaseline: true,
              ),
        persist: true,
        canReplace: canReplace,
      );
    } else if (session.hasPage) {
      if (revision != null && page != null) {
        await session.rebaseDiaryDraft(revision, canReplace: canReplace);
      } else {
        await session.detachDiaryDraft(canReplace: canReplace);
      }
    }
  } else if (revision != null && page != null) {
    final diary = AppScope.of(context).artworkDiary;
    await session.openDiaryPage(
      id,
      revision,
      page,
      draftCleanup: draft != null && !dirty
          ? PageTryDraftCleanup.superseded
          : draftCleanup,
      retryPendingDeletes: diary.retryPendingDeletes,
      canReplace: canReplace,
    );
  } else {
    final diary = AppScope.of(context).artworkDiary;
    await session.discard(
      draftCleanup: draftCleanup,
      retryPendingDeletes: diary.retryPendingDeletes,
      canReplace: canReplace,
    );
  }
  if (context.mounted && route?.isCurrent != false && unreadable) {
    showMessage(context, context.l10n.pageTryDiaryPageUnavailable);
  }
  return true;
}

Future<bool> _confirmAnotherPage(BuildContext context) {
  final AppLocalizations t = context.l10n;
  return confirmAction(
    context,
    title: t.pageTryNewTitle,
    body: t.pageTryNewBody,
    confirmLabel: t.pageTryNewConfirm,
  );
}

class _PageTryPageState extends State<PageTryPage> with WidgetsBindingObserver {
  late final PageTrySession _session = widget.session ?? PageTrySession.shared;
  final PageTryCanvasController _canvas = PageTryCanvasController();
  bool _started = false;
  late bool _checkingDraft = _session.canOfferDraft || widget.askToResume;
  bool _exporting = false;
  bool _saving = false;
  bool _askingPrefill = false;
  bool _leaving = false;

  /// The tools and the colour dock of the paint step: where the snackbars of
  /// the page keep clear of.
  final GlobalKey _dockKey = GlobalKey(debugLabel: 'page-try-dock');

  final Set<_PageTrySnack> _snacks = <_PageTrySnack>{};
  (Size, TextScaler)? _snackLayout;

  void _track(_PageTrySnack snack) {
    _snacks.add(snack);
    unawaited(
      snack.controller.closed.whenComplete(() => _snacks.remove(snack)),
    );
  }

  /// Says [message] over the page, clear of its controls.
  void _say(String message) =>
      _track(_showPageTryMessage(context, message, _dockKey));

  /// Says "Painting saved", clear of the controls.
  void _saySaved() => _track(_showPaintingSaved(context, _dockKey));

  /// Bumped by any touch on the page: it ends the reveal of the lines.
  final ValueNotifier<int> _touches = ValueNotifier<int>(0);

  bool get _readyToExport =>
      !_checkingDraft &&
      !_exporting &&
      !_session.loadingTiles &&
      !_session.suspended &&
      _session.hasPage;

  bool get _canShare => _readyToExport && _session.hasPaint;
  bool get _canSave =>
      _readyToExport &&
      (_session.hasPaint ||
          _session.entryId != null ||
          _session.hasUnsavedPage);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session.addListener(_askAboutColours);
    unawaited(_session.resume());
    unawaited(removeExpiredPageTryShares());
    if (_checkingDraft) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_session.canOfferDraft ? _offerDraft() : _askToResume());
      });
    } else {
      // A page left with its question open asks it again on coming back.
      WidgetsBinding.instance.addPostFrameCallback((_) => _askAboutColours());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final layout = (
      MediaQuery.sizeOf(context),
      MediaQuery.textScalerOf(context),
    );
    if (_snacks.isNotEmpty && layout != _snackLayout) {
      final stale = _snacks.toList();
      _snacks.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final snack in stale) {
          snack.dismiss();
        }
      });
    }
    _snackLayout = layout;
    if (_started) return;
    _started = true;
    unawaited(_session.loadCollection(AppScope.of(context)));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        unawaited(_session.suspend());
      case AppLifecycleState.resumed:
        unawaited(_session.resume());
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_askAboutColours);
    // The photo and the textures go; the page stays as a snapshot.
    unawaited(_session.suspend(leaving: true));
    _touches.dispose();
    super.dispose();
  }

  /// A new page that came with colours asks, once the page is on screen, what
  /// to do with them. The answer is saved with the page, so a page opened
  /// again (or continued from the Diary) is not asked again.
  void _askAboutColours() {
    if (_askingPrefill ||
        !mounted ||
        _checkingDraft ||
        _exporting ||
        _session.stage != PageTryStage.paint ||
        _session.loadingTiles ||
        _session.suspended ||
        !_session.prefillDecisionPending) {
      return;
    }
    _askingPrefill = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted && _session.prefillDecisionPending) {
        await showPageTryPrefillDialog(context, _session);
      }
      _askingPrefill = false;
      // Left undecided (the page was discarded and another opened meanwhile).
      if (mounted) _askAboutColours();
    });
  }

  _Notice? _noticeOf(
    AppLocalizations t,
    PageTryNotice? notice,
  ) => switch (notice) {
    null => null,
    PageTryNotice.cameraDenied => (text: t.matchCameraDenied, error: true),
    PageTryNotice.galleryDenied => (text: t.matchGalleryDenied, error: true),
    PageTryNotice.pickFailed => (text: t.matchPickFailed, error: true),
    PageTryNotice.decodeFailed => (text: t.matchDecodeFailed, error: true),
    PageTryNotice.previewFailed => (text: t.pageTryPreviewFailed, error: true),
    PageTryNotice.paintFailed => (text: t.pageTryPaintFailed, error: true),
    PageTryNotice.markerReplacementUnavailable => (
      text: t.pageTryReplacementUnavailable,
      error: true,
    ),
    PageTryNotice.markerReplacementStale => (
      text: t.pageTryReplacementStale,
      error: true,
    ),
    // Informs, does not warn: nothing went wrong.
    PageTryNotice.photoDiscarded => (
      text: t.pageTryPhotoDiscarded,
      error: false,
    ),
    PageTryNotice.draftDeleteFailed => (
      text: t.pageTryDraftDeleteFailed,
      error: true,
    ),
  };

  Future<void> _offerDraft() async {
    final route = ModalRoute.of(context);
    bool canReplace() => mounted && route?.isCurrent != false;
    bool leaving = false;
    try {
      final PageTryDraft? draft = await _session.readDraft();
      if (!mounted ||
          route?.isCurrent == false ||
          draft == null ||
          !_session.canOfferDraft) {
        return;
      }
      if (draft.entryId case final String id) {
        final diary = AppScope.of(context).artworkDiary;
        final String? revision = diary.byId(id)?.paintedPhoto;
        final PageTryDraft? page = revision == null
            ? null
            : await diary.editablePage(id);
        if (!mounted || route?.isCurrent == false) return;
        if (page == null || draft.basePaintedPhoto != revision) {
          leaving = !await _resolveDiaryRevision(
            context,
            _session,
            id,
            revision,
            page,
            draft: draft,
          );
          if (leaving && mounted && route?.isCurrent != false) {
            unawaited(Navigator.of(context).maybePop());
          }
          return;
        }
      }
      final bool? resume = await showPageTryDraftPrompt(context);
      if (!canReplace()) return;
      if (resume == null) {
        // Back out of the question: leave, the draft stays in the store.
        leaving = true;
        if (mounted) unawaited(Navigator.of(context).maybePop());
        return;
      }
      if (resume) {
        await _session.restoreDraft(draft, canReplace: canReplace);
      } else {
        await _discardPage(canReplace, PageTryDraftCleanup.confirmed);
      }
    } catch (_) {
      // The page can still be used when draft storage is unavailable.
    } finally {
      if (mounted && !leaving) {
        setState(() => _checkingDraft = false);
        _askAboutColours();
      }
    }
  }

  /// Asks what to do with the page the session kept from the last visit:
  /// continue with it or discard it. Back out of the question leaves the page
  /// and keeps everything as it was.
  Future<void> _askToResume() async {
    final route = ModalRoute.of(context);
    bool canReplace() => mounted && route?.isCurrent != false;
    bool leaving = false;
    try {
      final bool? resume = await showPageTryDraftPrompt(context);
      if (!canReplace()) return;
      if (resume == null) {
        leaving = true;
        if (mounted) unawaited(Navigator.of(context).maybePop());
        return;
      }
      if (resume == false) {
        await _discardPage(canReplace, PageTryDraftCleanup.owned);
      }
    } catch (_) {
      // The page can still be used when draft storage is unavailable.
    } finally {
      if (mounted && !leaving) {
        setState(() => _checkingDraft = false);
        _askAboutColours();
      }
    }
  }

  Future<void> _anotherPhoto() async {
    final route = ModalRoute.of(context);
    bool canReplace() => mounted && route?.isCurrent != false;
    await _session.withPaintEditsBlocked(() async {
      if (!canReplace()) return;
      final bool losing = await _session.checkWorkToLose();
      if (!mounted || route?.isCurrent == false) return;
      if (losing && !await _confirmAnotherPage(context)) return;
      if (canReplace()) {
        await _discardPage(canReplace, PageTryDraftCleanup.owned);
      }
    });
  }

  Future<void> _discardPage(
    bool Function() canReplace,
    PageTryDraftCleanup draftCleanup,
  ) async {
    try {
      final diary = AppScope.of(context).artworkDiary;
      await _session.discard(
        draftCleanup: draftCleanup,
        retryPendingDeletes: diary.retryPendingDeletes,
        canReplace: canReplace,
      );
    } catch (_) {
      if (mounted && canReplace()) {
        _say(context.l10n.pageTryDraftDeleteFailed);
      }
    }
  }

  Future<void> _export({required bool share}) async {
    if (share ? !_canShare : !_canSave) return;
    final NoticeTarget target = NoticeTarget(context);
    final pageIsCurrent = _session.pageExportGuard();
    bool wanted() => target.isCurrent && pageIsCurrent();
    setState(() {
      _exporting = true;
      _saving = !share;
    });
    try {
      if (share) {
        final AppLocalizations t = context.l10n;
        final bool confirmed = await confirmAction(
          context,
          title: t.pageTryShare,
          body: t.pageTryShareNotice,
          confirmLabel: t.pageTryShare,
        );
        if (!confirmed) return;
      }
      if (!wanted()) return;
      final result = await _session.exportPage(
        includeSnapshot: !share,
        requirePaint: share,
        wanted: wanted,
      );
      if (result == null || !wanted()) return;
      if (share) {
        await sharePageTryPng(result.png, wanted: wanted);
      } else {
        await _saveInDiary(result.png, result.draft!, wanted: wanted);
      }
    } catch (_) {
      if (mounted && wanted()) {
        final AppLocalizations t = context.l10n;
        _say(share ? t.shareFailed : t.pageTryExportFailed);
      }
    } finally {
      if (mounted) {
        setState(() {
          _exporting = false;
          _saving = false;
        });
      }
    }
  }

  Future<void> _saveInDiary(
    Uint8List png,
    PageTryDraft page, {
    required bool Function() wanted,
  }) async {
    final AppScope scope = AppScope.of(context);
    final retryPendingDeletes = scope.artworkDiary.retryPendingDeletes;
    final List<String> markerIds = page.markerIds;
    final String? id = page.entryId;
    List<String> wishlistIds = markerIds;
    if (id == null) {
      final Map<String, MarkerColor> known = await loadMarkerColors(
        scope,
        markerIds,
        requireCatalogues: true,
      );
      if (!mounted || !wanted()) return;
      wishlistIds = markerIds.where(known.containsKey).toList();
      final bool saved = await ArtworkEntryPage.open(
        context,
        initialPhoto: png,
        initialMarkerIds: wishlistIds,
        initialEditablePage: page,
        onSaved: (id, revision) =>
            _markDiarySaved(id, revision, retryPendingDeletes),
      );
      if (!saved) return;
    } else {
      final String revision = await _session.updateDiaryPage(
        scope.artworkDiary,
        page,
        png,
        markerIds,
      );
      await _markDiarySaved(id, revision, retryPendingDeletes);
      if (mounted) _saySaved();
    }
    if (!mounted) return;
    setState(() => _saving = false);
    void showFirstSave() {
      if (id == null && mounted) {
        _say(context.l10n.pageTrySavedInDiary);
      }
    }

    if (wishlistIds.isEmpty) {
      showFirstSave();
      return;
    }
    final CollectionSnapshot collection = await CollectionSnapshot.load(scope);
    if (!mounted) return;
    final Set<String> missing = wishlistIds.toSet()
      ..removeAll(collection.ownedIds)
      ..removeAll(scope.wishlist.ids);
    final List<MarkerColor> markers = <MarkerColor>[
      for (final List<MarkerColor> colors in collection.catalogues.values)
        for (final MarkerColor color in colors)
          if (missing.remove(color.colorId)) color,
    ];
    if (markers.isEmpty) {
      showFirstSave();
      return;
    }
    final List<String>? chosen = await showPageTryWishlistSheet(
      context,
      markers,
    );
    if (chosen == null) {
      showFirstSave();
      return;
    }
    try {
      for (final String id in chosen) {
        await scope.wishlist.add(id);
      }
      showFirstSave();
    } catch (_) {
      if (mounted) {
        _say(context.l10n.pageTryWishlistFailed);
      }
    }
  }

  Future<void> _markDiarySaved(
    String id,
    String revision,
    Future<void> Function() retryPendingDeletes,
  ) async {
    try {
      await _session.markDiarySaved(
        id,
        revision,
        retryPendingDeletes: retryPendingDeletes,
      );
    } catch (_) {
      if (mounted) {
        _say(context.l10n.pageTryDraftDeleteFailed);
      }
    }
  }

  /// Back, with changes that are only in memory: they are written first, and
  /// the user is asked only when that is not possible.
  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    bool canLeave() => mounted && route?.isCurrent != false && !_saving;
    try {
      final bool written = await _session.flushDraft();
      if (!mounted || !canLeave()) return;
      if (!written) {
        final AppLocalizations t = context.l10n;
        final bool leave = await confirmAction(
          context,
          title: t.pageTryLeaveTitle,
          body: t.pageTryLeaveBody,
          confirmLabel: t.pageTryLeaveConfirm,
          cancelLabel: t.pageTryResumeDraft,
        );
        if (!leave || !canLeave()) return;
      }
      // `pop` does not ask the PopScope again.
      navigator.pop();
    } finally {
      _leaving = false;
    }
  }

  List<InkMenuItem> _menu(AppLocalizations t) => <InkMenuItem>[
    InkMenuItem(
      key: const ValueKey<String>('page-try-save'),
      label: t.pageTrySave,
      icon: InkIcons.download,
      enabled: _canSave,
      onSelected: () => unawaited(_export(share: false)),
    ),
    InkMenuItem(
      key: const ValueKey<String>('page-try-share'),
      label: t.pageTryShare,
      icon: InkIcons.share,
      enabled: _canShare,
      onSelected: () => unawaited(_export(share: true)),
    ),
    InkMenuItem(
      key: const ValueKey<String>('page-try-fit'),
      label: t.pageTryFit,
      icon: InkIcons.crosshair,
      onSelected: _canvas.fit,
    ),
    InkMenuItem(
      key: const ValueKey<String>('page-try-help'),
      label: t.pageTryHelp,
      icon: InkIcons.info,
      onSelected: () => unawaited(showPageTryHelpSheet(context)),
    ),
    InkMenuItem(
      key: const ValueKey<String>('page-try-new'),
      label: t.pageTryOtherPhoto,
      icon: InkIcons.camera,
      enabled: !_exporting,
      onSelected: () => unawaited(_anotherPhoto()),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    return ListenableBuilder(
      listenable: _session,
      builder: (BuildContext context, _) {
        final bool painting =
            _session.stage == PageTryStage.paint && !_checkingDraft;
        final Widget page = Scaffold(
          appBar: AppBar(
            bottom: _saving
                ? const PreferredSize(
                    preferredSize: Size.fromHeight(2),
                    child: LinearProgressIndicator(minHeight: 2),
                  )
                : null,
            // The title shrinks, never cuts, when text is large.
            title: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(t.pageTryTitle, maxLines: 1, softWrap: false),
            ),
            actions: <Widget>[
              if (painting) ...<Widget>[
                InkIconButton(
                  key: const ValueKey<String>('page-try-view-open'),
                  icon: InkIcons.eye,
                  tooltip: t.pageTryViewTitle,
                  selected:
                      _session.view.active ||
                      _session.highlightedMarkerId != null,
                  filledWhenSelected: false,
                  paleWhenSelected: true,
                  onPressed: () =>
                      unawaited(showPageTryViewSheet(context, _session)),
                ),
                InkOverflowMenu(
                  key: const ValueKey<String>('page-try-overflow'),
                  items: _menu(t),
                ),
                const SizedBox(width: InkSpacing.s4),
              ],
            ],
          ),
          body: SafeArea(
            top: false,
            child: AbsorbPointer(
              absorbing: _exporting || _checkingDraft,
              child: KeyedSubtree(
                key: PageTryPage.pageKey,
                child: switch (_session.stage) {
                  PageTryStage.capture => _CaptureStage(
                    session: _session,
                    notice: _noticeOf(t, _session.notice),
                    checkingDraft: _checkingDraft,
                  ),
                  PageTryStage.crop => _CropStage(
                    session: _session,
                    notice: _noticeOf(t, _session.notice),
                    onAnother: _anotherPhoto,
                  ),
                  PageTryStage.preview => _PreviewStage(
                    session: _session,
                    touches: _touches,
                    notice: _noticeOf(t, _session.notice),
                  ),
                  PageTryStage.paint => _PaintStage(
                    session: _session,
                    controller: _canvas,
                    notice:
                        _noticeOf(t, _session.notice) ??
                        (_session.draftWarning
                            ? (text: t.pageTryDraftSaveFailed, error: true)
                            : null),
                    noticeLive: _session.notice == null,
                    dockKey: _dockKey,
                  ),
                },
              ),
            ),
          ),
        );
        return PopScope<void>(
          // While the page is still asking whether to go on with it, nothing
          // has changed since it was left: Back just leaves.
          canPop: !_saving && (_checkingDraft || !_session.hasUnwrittenChanges),
          onPopInvokedWithResult: (bool didPop, _) {
            if (didPop || _saving) return;
            unawaited(_leave());
          },
          // Above the Scaffold so touches on the app bar end the reveal too.
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _touches.value++,
            child: page,
          ),
        );
      },
    );
  }
}

/// Whether the page is wider than tall: the controls go beside the page
/// instead of under it.
bool _sideBySide(BuildContext context) {
  final Size size = MediaQuery.sizeOf(context);
  return size.width > size.height * 1.15;
}

/// The lines the strip over the canvas has room for. Three, not two: the hint
/// takes three in Spanish at a large text size, and a cut hint is worse than
/// 20 dp of strip.
const int _stripLines = 3;

/// Something to tell the user: its words and whether something went wrong
/// (the error colour) or it only informs (the quiet one).
typedef _Notice = ({String text, bool error});

/// The width a notice has for its words beside its 20 dp icon and the 8 dp
/// after it.
const double _noticeIndent = 28;

/// A line that says what went wrong, in the error colour, never as a fill. It
/// keeps all its words, on as many lines as they need: a notice with its
/// last half cut is worse than one that takes a line more.
class _NoticeLine extends StatelessWidget {
  const _NoticeLine(this.notice, {super.key, this.live = false});

  final _Notice notice;

  /// Whether a screen reader announces the line when it appears: for a notice
  /// that can show up while the user is busy with something else.
  final bool live;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final Color color = notice.error ? ink.error : ink.fg2;
    final Widget line = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        InkIcon(
          notice.error ? InkIcons.alertCircle : InkIcons.info,
          size: 20,
          color: color,
        ),
        const SizedBox(width: InkSpacing.s8),
        Expanded(
          child: Text(
            notice.text,
            style: AppTypography.secondary.copyWith(color: color),
          ),
        ),
      ],
    );
    return live
        ? Semantics(container: true, liveRegion: true, child: line)
        : line;
  }
}

/// The room of a notice, always there: two lines of the notice style, empty
/// while there is nothing to say, so a notice that comes and goes moves
/// nothing under it. A notice that needs more lines gets them.
class _NoticeSlot extends StatelessWidget {
  const _NoticeSlot(this.notice, {this.lineKey, this.live = false});

  final _Notice? notice;

  /// See [_NoticeLine.live].
  final bool live;

  /// Key of the line, for the notices that have one.
  final Key? lineKey;

  @override
  Widget build(BuildContext context) {
    final _Notice? shown = notice;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        final int lines = shown == null
            ? 2
            : math.max(
                2,
                pageTryLineCount(
                  context,
                  shown.text,
                  AppTypography.secondary,
                  box.maxWidth - _noticeIndent,
                ),
              );
        return SizedBox(
          height: pageTryLinesHeight(
            context,
            AppTypography.secondary,
            lines: lines,
          ),
          child: shown == null
              ? null
              : Align(
                  alignment: AlignmentDirectional.topStart,
                  child: _NoticeLine(shown, key: lineKey, live: live),
                ),
        );
      },
    );
  }
}

/// The width of the column of controls beside the page (a page wider than
/// tall). It grows with the text size, up to half the screen, so that what is
/// in it never has to be broken in the middle of a word.
double _sidePanelWidth(BuildContext context) {
  final double scale = pageTryTextScale(context);
  return math.min(
    MediaQuery.sizeOf(context).width / 2,
    InkGeometry.sidePanel * math.max(1, scale / 1.3),
  );
}

/// The two buttons that take the user to the next step: side by side while
/// each label fits its half without breaking a word (on two lines at the
/// most), otherwise one under the other, the main one first, each across the
/// whole width.
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.secondary,
    required this.primary,
    required this.secondaryLabel,
    required this.primaryLabel,
  });

  final Widget secondary;
  final Widget primary;

  /// The words of the buttons, to see whether they fit.
  final String secondaryLabel;
  final String primaryLabel;

  /// The room a button takes besides its words: 16 dp of padding on each
  /// side and the border.
  static const double _chrome = 34;

  /// What the main button takes more while it works: the spinner and its gap.
  /// Counted always, so pressing it moves nothing and splits no word.
  static const double _spinner = InkGeometry.smallIcon + 8;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    // The words are set as the buttons of the theme set them.
    final TextStyle secondaryStyle =
        theme.outlinedButtonTheme.style?.textStyle?.resolve(<WidgetState>{}) ??
        AppTypography.button;
    final TextStyle primaryStyle =
        theme.filledButtonTheme.style?.textStyle?.resolve(<WidgetState>{}) ??
        AppTypography.button;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        final double half = (box.maxWidth - InkSpacing.buttonGap) / 2;
        bool fits(String label, TextStyle style, double extra) {
          final double room = half - _chrome - extra;
          return pageTryLongestWord(context, label, style) <= room &&
              pageTryLineCount(context, label, style, room) <= 2;
        }

        // The height a button needs for its words in the narrowest state it
        // takes (the main one with its spinner), and so in both: working
        // moves nothing.
        double heightFor(
          String label,
          TextStyle style,
          double width,
          double extra,
        ) => math.max(
          InkGeometry.buttonHeight,
          pageTryLineCount(context, label, style, width - _chrome - extra) *
              pageTryLinesHeight(context, style),
        );
        Widget sized(Widget button, double height) => ConstrainedBox(
          constraints: BoxConstraints(minHeight: height),
          child: button,
        );

        if (fits(secondaryLabel, secondaryStyle, 0) &&
            fits(primaryLabel, primaryStyle, _spinner)) {
          final double height = math.max(
            heightFor(secondaryLabel, secondaryStyle, half, 0),
            heightFor(primaryLabel, primaryStyle, half, _spinner),
          );
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(child: sized(secondary, height)),
                const SizedBox(width: InkSpacing.buttonGap),
                Expanded(child: sized(primary, height)),
              ],
            ),
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            sized(
              primary,
              heightFor(primaryLabel, primaryStyle, box.maxWidth, _spinner),
            ),
            const SizedBox(height: InkSpacing.buttonGap),
            sized(
              secondary,
              heightFor(secondaryLabel, secondaryStyle, box.maxWidth, 0),
            ),
          ],
        );
      },
    );
  }
}

/// How much of the height under the app bar the page keeps, at the least,
/// when the controls are under it (the rest goes to the controls, which scroll
/// if they still do not fit).
const double _stackedMinMainShare = 0.30;

/// ...and never less than this (dp), where the screen is short.
const double _stackedMinMain = 240;

/// The widest the controls and the buttons grow when they are under the page
/// (a tablet held upright): longer sliders are harder, not easier, to use.
const double _stackedMaxWidth = 560;

/// The page and, beside it or under it, its controls. The [controls] scroll
/// when there is not room for them; the [actions] (the buttons that take the
/// user to the next step) are pinned under them, so they are always in view.
///
/// Under the page, the three are laid out together: the buttons take their
/// natural height, the controls take theirs (up to what leaves the page its
/// minimum) and the page gets everything left. The controls hug the buttons,
/// so no hole opens between them on a tall phone, and the page never sits
/// over the controls.
class _Split extends StatelessWidget {
  const _Split({
    required this.main,
    required this.controls,
    required this.actions,
  });

  final Widget main;
  final Widget controls;
  final Widget actions;

  @override
  Widget build(BuildContext context) {
    final Widget pinned = Padding(
      padding: const EdgeInsets.fromLTRB(
        InkSpacing.gutter,
        InkSpacing.s8,
        InkSpacing.gutter,
        InkSpacing.s16,
      ),
      child: actions,
    );
    if (_sideBySide(context)) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(child: main),
          SizedBox(
            width: _sidePanelWidth(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // The buttons follow the controls, whatever the height.
                Flexible(
                  child: _ControlsScroll(
                    padding: const EdgeInsets.fromLTRB(
                      InkSpacing.gutter,
                      InkSpacing.gutter,
                      InkSpacing.gutter,
                      0,
                    ),
                    child: controls,
                  ),
                ),
                pinned,
              ],
            ),
          ),
        ],
      );
    }
    Widget narrow(Widget child) => Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _stackedMaxWidth),
        child: child,
      ),
    );
    return CustomMultiChildLayout(
      delegate: _StackedSplitLayout(),
      children: <Widget>[
        LayoutId(id: _SplitSlot.actions, child: narrow(pinned)),
        LayoutId(
          id: _SplitSlot.controls,
          child: narrow(
            _ControlsScroll(
              padding: const EdgeInsets.fromLTRB(
                InkSpacing.gutter,
                InkSpacing.s12,
                InkSpacing.gutter,
                0,
              ),
              child: controls,
            ),
          ),
        ),
        LayoutId(id: _SplitSlot.main, child: main),
      ],
    );
  }
}

enum _SplitSlot { main, controls, actions }

/// Buttons at the bottom, the controls right above them, the page in the rest.
class _StackedSplitLayout extends MultiChildLayoutDelegate {
  _StackedSplitLayout();

  @override
  void performLayout(Size size) {
    final double width = size.width;
    final double actions = layoutChild(
      _SplitSlot.actions,
      BoxConstraints(minWidth: width, maxWidth: width, maxHeight: size.height),
    ).height;
    final double minMain = math.min(
      size.height * 0.5,
      math.max(size.height * _stackedMinMainShare, _stackedMinMain),
    );
    final double room = math.max(0, size.height - actions - minMain);
    final double controls = layoutChild(
      _SplitSlot.controls,
      BoxConstraints(minWidth: width, maxWidth: width, maxHeight: room),
    ).height;
    final double main = math.max(0, size.height - actions - controls);
    layoutChild(_SplitSlot.main, BoxConstraints.tight(Size(width, main)));
    positionChild(_SplitSlot.main, Offset.zero);
    positionChild(_SplitSlot.controls, Offset(0, main));
    positionChild(_SplitSlot.actions, Offset(0, main + controls));
  }

  @override
  bool shouldRelayout(_StackedSplitLayout oldDelegate) => false;
}

/// The controls of a step, scrolling when they do not fit. A hairline marks
/// each edge that has more behind it, so a line cut by the edge reads as
/// "scroll", not as something covering it.
class _ControlsScroll extends StatefulWidget {
  const _ControlsScroll({required this.padding, required this.child});

  final EdgeInsets padding;
  final Widget child;

  @override
  State<_ControlsScroll> createState() => _ControlsScrollState();
}

class _ControlsScrollState extends State<_ControlsScroll> {
  bool _above = false;
  bool _below = false;

  bool _measure(ScrollMetrics m) {
    final bool above = m.extentBefore > 0.5;
    final bool below = m.extentAfter > 0.5;
    if (above != _above || below != _below) {
      setState(() {
        _above = above;
        _below = below;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final Widget edge = ColoredBox(
      color: ink.line,
      child: const SizedBox(height: 1),
    );
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (ScrollMetricsNotification n) => _measure(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (ScrollNotification n) => _measure(n.metrics),
        child: Stack(
          children: <Widget>[
            SingleChildScrollView(
              key: const ValueKey<String>('page-try-controls-scroll'),
              padding: widget.padding,
              child: widget.child,
            ),
            if (_above) Positioned(top: 0, left: 0, right: 0, child: edge),
            if (_below) Positioned(bottom: 0, left: 0, right: 0, child: edge),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 1. Capture
// -----------------------------------------------------------------------------

class _CaptureStage extends StatelessWidget {
  const _CaptureStage({
    required this.session,
    required this.notice,
    required this.checkingDraft,
  });

  final PageTrySession session;
  final _Notice? notice;
  final bool checkingDraft;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final bool busy = session.busy;
    final diary = AppScope.of(context).artworkDiary;
    void pick(PhotoSource source) => unawaited(
      session.pick(source, retryPendingDeletes: diary.retryPendingDeletes),
    );

    // One column: on a tablet the title, the buttons, the notice, the tips and
    // the notes share the width of the column of the buttons, instead of the
    // tips and notes running wide under a narrow title. A phone keeps the
    // width of its screen. The column is 300 dp and grows with the text, so
    // the title does not break one word per line at a large size.
    final bool tablet = MediaQuery.sizeOf(context).width >= _tabletWidth;
    final double column = math.max(
      300,
      math.min(560, 300 * pageTryTextScale(context) / 1.15),
    );
    Widget inColumn(Widget child) => tablet
        ? Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: column),
              child: child,
            ),
          )
        : child;
    return InkReadableWidth(
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          InkSpacing.gutter,
          InkSpacing.group,
          InkSpacing.gutter,
          InkSpacing.pageBottomOf(context),
        ),
        children: <Widget>[
          EmptyState(
            key: const ValueKey<String>('page-try-capture'),
            icon: InkIcons.image,
            title: t.pageTryCaptureTitle,
            message: busy ? t.matchLoadingPhoto : t.pageTryCaptureMessage,
            maxWidth: tablet ? column : 300,
            actions: <Widget>[
              InkButton(
                key: const ValueKey<String>('page-try-camera'),
                label: t.matchCameraButton,
                icon: InkIcons.camera,
                expand: true,
                loading: busy,
                onPressed: busy || checkingDraft
                    ? null
                    : () => pick(PhotoSource.camera),
              ),
              InkButton.secondary(
                key: const ValueKey<String>('page-try-gallery'),
                label: t.matchGalleryButton,
                icon: InkIcons.image,
                expand: true,
                onPressed: busy || checkingDraft
                    ? null
                    : () => pick(PhotoSource.gallery),
              ),
            ],
          ),
          const SizedBox(height: InkSpacing.block),
          inColumn(
            _NoticeSlot(
              notice,
              lineKey: const ValueKey<String>('page-try-notice'),
            ),
          ),
          const SizedBox(height: InkSpacing.block),
          inColumn(const PageTryTips()),
          const SizedBox(height: InkSpacing.block),
          inColumn(const PageTryBrightnessNote()),
        ],
      ),
    );
  }
}

/// The width from which the entry page is a tablet's: its text keeps to the
/// column of its buttons.
const double _tabletWidth = 600;

// -----------------------------------------------------------------------------
// 2. Crop and turn
// -----------------------------------------------------------------------------

class _CropStage extends StatelessWidget {
  const _CropStage({
    required this.session,
    required this.notice,
    required this.onAnother,
  });

  final PageTrySession session;
  final _Notice? notice;
  final Future<void> Function() onAnother;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final InkColors ink = InkColors.of(context);
    final PageTryCrop crop = session.crop;
    final photo = session.photo;
    return _Split(
      main: photo == null
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.all(InkSpacing.s12),
              child: PageTryCropView(
                photo: photo,
                crop: crop,
                semanticLabel: t.pageTryCropSemantics,
                onDragStarted: session.beginCropEdit,
                onChanged: session.setCrop,
              ),
            ),
      controls: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Room for the longest hint, so swapping it moves nothing: as many
          // lines as the longer of the two takes at this width and text size.
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints box) => SizedBox(
              height: pageTryLinesHeight(
                context,
                AppTypography.secondary,
                // Two lines at least, as it always was; more only when the
                // longer hint needs them.
                lines: math.max(
                  2,
                  math.max(
                    pageTryLineCount(
                      context,
                      t.pageTryCropHint,
                      AppTypography.secondary,
                      box.maxWidth,
                    ),
                    pageTryLineCount(
                      context,
                      t.pageTryCropHintFound,
                      AppTypography.secondary,
                      box.maxWidth,
                    ),
                  ),
                ),
              ),
              child: Text(
                session.cornersDetected
                    ? t.pageTryCropHintFound
                    : t.pageTryCropHint,
                key: const ValueKey<String>('page-try-crop-hint'),
                style: AppTypography.secondary.copyWith(color: ink.fg),
              ),
            ),
          ),
          const SizedBox(height: InkSpacing.s8),
          // Wraps, rather than squeezing the label, at large text.
          CropRotateBar(
            leftKey: const ValueKey<String>('page-try-turn-left'),
            rightKey: const ValueKey<String>('page-try-turn-right'),
            onTurnLeft: () => session.setCrop(session.crop.turned(-1)),
            onTurnRight: () => session.setCrop(session.crop.turned(1)),
            trailing: <Widget>[
              InkButton.secondary(
                key: const ValueKey<String>('page-try-crop-reset'),
                label: t.pageTryCropReset,
                icon: InkIcons.undo,
                onPressed: !session.canEditCrop || !session.cropChanged
                    ? null
                    : session.resetCrop,
              ),
            ],
          ),
          const SizedBox(height: InkSpacing.s8),
          _NoticeSlot(notice),
        ],
      ),
      actions: _ActionRow(
        secondaryLabel: t.pageTryOtherPhoto,
        primaryLabel: t.pageTryContinue,
        secondary: InkButton.secondary(
          key: const ValueKey<String>('page-try-other-photo'),
          label: t.pageTryOtherPhoto,
          expand: true,
          maxLines: null,
          onPressed: session.busy ? null : () => unawaited(onAnother()),
        ),
        primary: InkButton(
          key: const ValueKey<String>('page-try-continue'),
          label: t.pageTryContinue,
          expand: true,
          maxLines: null,
          loading: session.busy,
          onPressed: () => unawaited(session.processCrop()),
        ),
      ),
    );
  }
}

/// A slider with its name and value above.
class _SliderBlock extends StatelessWidget {
  const _SliderBlock({
    super.key,
    required this.label,
    required this.value,
    required this.slider,
    this.hint,
  });

  final String label;
  final String value;
  final Widget slider;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                style: AppTypography.button.copyWith(color: ink.fg),
              ),
            ),
            Text(value, style: AppTypography.data.copyWith(color: ink.fg2)),
          ],
        ),
        slider,
        if (hint != null)
          Text(hint!, style: AppTypography.secondary.copyWith(color: ink.fg2)),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 3. Preview of the zones
// -----------------------------------------------------------------------------

class _PreviewStage extends StatefulWidget {
  const _PreviewStage({
    required this.session,
    required this.touches,
    required this.notice,
  });

  final PageTrySession session;

  /// Changes with every touch on the page; one while the lines draw ends it.
  final Listenable touches;
  final _Notice? notice;

  @override
  State<_PreviewStage> createState() => _PreviewStageState();
}

class _PreviewStageState extends State<_PreviewStage>
    with SingleTickerProviderStateMixin {
  double? _intensity;
  double? _closing;

  /// Runs once, when the preview comes from a processing just made: the
  /// photo turns to paper while the lines draw themselves.
  late final AnimationController _reveal;
  bool _revealChecked = false;

  PageTrySession get session => widget.session;

  @override
  void initState() {
    super.initState();
    _reveal = AnimationController(vsync: this, duration: pageTryRevealDuration)
      ..addStatusListener(_revealStatus);
    widget.touches.addListener(_skipReveal);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!_revealChecked) {
      _revealChecked = true;
      if (session.revealPhoto == null) return;
      if (!still) {
        unawaited(_reveal.forward());
        return;
      }
    }
    // No motion asked, now or while it plays: the page just sits framed.
    if (still && session.revealPhoto != null) {
      _reveal.stop();
      session.releaseRevealPhoto();
    }
  }

  void _revealStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    // The photo goes first, the widget forgets it on the next build.
    session.releaseRevealPhoto();
    setState(() {});
  }

  /// Any touch while it plays ends it at once (the touch itself still
  /// reaches its target).
  void _skipReveal() {
    if (_reveal.isAnimating) _reveal.value = 1;
  }

  @override
  void dispose() {
    widget.touches.removeListener(_skipReveal);
    _reveal.dispose();
    session.releaseRevealPhoto();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final InkColors ink = InkColors.of(context);
    final image = session.previewImage;
    final photo = session.revealPhoto;
    final bool playing = photo != null && image != null && _reveal.isAnimating;
    final bool empty = session.zoneCount == 0;
    final bool cutOff = session.drawingCutOff && !empty;
    const Key previewKey = ValueKey<String>('page-try-preview');
    return _Split(
      main: Stack(
        children: <Widget>[
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(InkSpacing.s12),
              child: Semantics(
                label: t.pageTryPreviewSemantics,
                image: true,
                child: image == null
                    ? const SizedBox.shrink()
                    : playing
                    ? PageTryReveal(
                        photo: photo,
                        preview: image,
                        progress: _reveal,
                        previewKey: previewKey,
                      )
                    : RawImage(
                        key: previewKey,
                        image: image,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.medium,
                      ),
              ),
            ),
          ),
          // Always on the image itself (not on the room around it), so the
          // colours never pass for a painting. On a very narrow picture it
          // shrinks to fit instead of hanging off it.
          if (image != null)
            Positioned.fill(
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints box) {
                  const double pad = InkSpacing.s12;
                  final Size area = Size(
                    math.max(0, box.maxWidth - 2 * pad),
                    math.max(0, box.maxHeight - 2 * pad),
                  );
                  final Size shown = applyBoxFit(
                    BoxFit.contain,
                    Size(image.width.toDouble(), image.height.toDouble()),
                    area,
                  ).destination;
                  return Stack(
                    children: <Widget>[
                      PositionedDirectional(
                        start:
                            pad +
                            (area.width - shown.width) / 2 +
                            InkSpacing.s8,
                        top:
                            pad +
                            (area.height - shown.height) / 2 +
                            InkSpacing.s8,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: math.max(
                              0,
                              shown.width - 2 * InkSpacing.s8,
                            ),
                          ),
                          child: IgnorePointer(
                            child: ExcludeSemantics(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: AlignmentDirectional.centerStart,
                                child: _PreviewChip(
                                  key: const ValueKey<String>(
                                    'page-try-preview-chip',
                                  ),
                                  label: t.pageTryZonesChip,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          if (session.previewBusy)
            const Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
      controls: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _ZonesHeading(
            title: t.pageTryPreviewTitle,
            count: t.pageTryZones(session.zoneCount),
            infoTooltip: t.pageTryZonesInfo,
            onInfo: () => unawaited(showPageTryZonesInfoSheet(context)),
          ),
          Text(
            t.pageTryZonesIntro(t.pageTryClosing),
            key: const ValueKey<String>('page-try-zones-intro'),
            style: AppTypography.secondary.copyWith(color: ink.fg2),
          ),
          const SizedBox(height: InkSpacing.block),
          _SliderBlock(
            key: const ValueKey<String>('page-try-intensity'),
            label: t.pageTryIntensity,
            value: '${(_intensity ?? session.intensity.toDouble()).round()}',
            hint: t.pageTryIntensityHint,
            slider: Slider(
              value: _intensity ?? session.intensity.toDouble(),
              min: 0,
              max: 3,
              divisions: 3,
              onChanged: (double v) => setState(() => _intensity = v),
              onChangeEnd: (double v) {
                setState(() => _intensity = null);
                unawaited(session.setPreview(intensity: v.round()));
              },
            ),
          ),
          const SizedBox(height: InkSpacing.s8),
          _SliderBlock(
            key: const ValueKey<String>('page-try-closing'),
            label: t.pageTryClosing,
            value: '${(_closing ?? session.closing.toDouble()).round()}',
            hint: t.pageTryClosingHint,
            slider: Slider(
              value: _closing ?? session.closing.toDouble(),
              min: 0,
              max: 3,
              divisions: 3,
              onChanged: (double v) => setState(() => _closing = v),
              onChangeEnd: (double v) {
                setState(() => _closing = null);
                unawaited(session.setPreview(closing: v.round()));
              },
            ),
          ),
          const SizedBox(height: InkSpacing.s8),
          // Said right under the slider it is about.
          Text(
            t.pageTryClosingFixed,
            key: const ValueKey<String>('page-try-closing-fixed'),
            style: AppTypography.secondary.copyWith(color: ink.fg2),
          ),
          const SizedBox(height: InkSpacing.s8),
          // One room for what went wrong, always there: a notice that comes
          // and goes moves nothing. An error wins over "no zones", and both
          // over the quiet hint that the photo cuts the drawing: that one is
          // advice, it never stops the user from painting.
          _NoticeSlot(
            widget.notice ??
                (empty
                    ? (text: t.pageTryNoZones, error: true)
                    : cutOff
                    ? (text: t.pageTryCutOff, error: false)
                    : null),
            lineKey: widget.notice != null
                ? null
                : empty
                ? const ValueKey<String>('page-try-no-zones')
                : cutOff
                ? const ValueKey<String>('page-try-cut-off')
                : null,
            live: widget.notice == null && cutOff,
          ),
        ],
      ),
      actions: _ActionRow(
        secondaryLabel: t.pageTryBackToCrop,
        primaryLabel: t.pageTryStartPainting,
        secondary: InkButton.secondary(
          key: const ValueKey<String>('page-try-back-to-crop'),
          label: t.pageTryBackToCrop,
          expand: true,
          maxLines: null,
          onPressed: session.busy ? null : session.backToCrop,
        ),
        primary: InkButton(
          key: const ValueKey<String>('page-try-start'),
          label: t.pageTryStartPainting,
          expand: true,
          maxLines: null,
          loading: session.busy,
          onPressed: empty || session.previewBusy
              ? null
              : () => unawaited(session.startPainting()),
        ),
      ),
    );
  }
}

/// The title of the zone preview, its "what is this" button and the number of
/// zones. The number sits at the end of the line while it fits; at a large
/// text size it takes a line of its own under the title, so the title keeps
/// its width and breaks only between words.
class _ZonesHeading extends StatelessWidget {
  const _ZonesHeading({
    required this.title,
    required this.count,
    required this.infoTooltip,
    required this.onInfo,
  });

  final String title;
  final String count;
  final String infoTooltip;
  final VoidCallback onInfo;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final Widget heading = Semantics(
      header: true,
      child: Text(title, style: AppTypography.section.copyWith(color: ink.fg)),
    );
    final Widget info = InkIconButton(
      key: const ValueKey<String>('page-try-zones-info'),
      icon: InkIcons.info,
      tooltip: infoTooltip,
      color: ink.fg2,
      scale: pageTryControlScale(context),
      onPressed: onInfo,
    );
    final Widget counter = Text(
      key: const ValueKey<String>('page-try-zone-count'),
      count,
      style: AppTypography.data.copyWith(color: ink.fg2),
    );
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        final double inline =
            pageTryTextWidth(context, title, AppTypography.section) +
            InkGeometry.target * pageTryControlScale(context) +
            InkSpacing.s8 +
            pageTryTextWidth(context, count, AppTypography.data);
        if (inline <= box.maxWidth) {
          return Row(
            children: <Widget>[
              Expanded(
                child: Row(
                  children: <Widget>[
                    Flexible(child: heading),
                    info,
                  ],
                ),
              ),
              counter,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(child: heading),
                info,
              ],
            ),
            counter,
          ],
        );
      },
    );
  }
}

/// The small label on the zone preview: what the image is, so the pastel
/// colours are not taken for paint already put on the page.
class _PreviewChip extends StatelessWidget {
  const _PreviewChip({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ink.raised,
        border: Border.all(color: ink.line),
        borderRadius: InkRadii.controlRadius,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: InkSpacing.s8,
          vertical: InkSpacing.s4,
        ),
        child: Text(
          label,
          style: AppTypography.caption.copyWith(color: ink.fg),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 4. Paint
// -----------------------------------------------------------------------------

class _PaintStage extends StatelessWidget {
  const _PaintStage({
    required this.session,
    required this.controller,
    required this.notice,
    required this.noticeLive,
    required this.dockKey,
  });

  final PageTrySession session;
  final PageTryCanvasController controller;
  final _Notice? notice;

  /// See [_NoticeLine.live].
  final bool noticeLive;

  /// Key of the area the tools take: the page's snackbars keep clear of it.
  final GlobalKey dockKey;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final InkColors ink = InkColors.of(context);
    final NameDisplayMode names = AppScope.of(context).settings.nameDisplayMode;
    final PageTryView view = session.view;
    final String badge = view.values
        ? t.pageTryBadgeValues
        : view.vision != null
        ? t.pageTryBadgeVision(colorVisionLabel(context, view.vision))
        : '';
    final Widget canvas = DecoratedBox(
      decoration: BoxDecoration(
        border: Border.symmetric(horizontal: BorderSide(color: ink.line)),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          PageTryCanvas(
            session: session,
            controller: controller,
            onInspectZone: (int x, int y) =>
                unawaited(inspectPageTryZone(context, session, x, y)),
            semanticLabel: t.pageTryCanvasSemantics(session.zoneCount),
            semanticHint: t.pageTryHelpGestures,
            nameDisplay: names,
          ),
          // The view says it is on, over the corner of the canvas: it takes
          // no room, so turning it on moves nothing. Only while a view is on,
          // when the colours are not the markers' anyway.
          if (view.active)
            PositionedDirectional(
              top: InkSpacing.s8,
              start: InkSpacing.s8,
              // Held on the far side too, so a long name of a view ("Ansicht:
              // Achromatopsie") wraps instead of running off the canvas.
              end: InkSpacing.s8,
              child: Align(
                alignment: AlignmentDirectional.topStart,
                child: IgnorePointer(
                  child: Semantics(
                    liveRegion: true,
                    child: DecoratedBox(
                      key: const ValueKey<String>('page-try-view-badge'),
                      decoration: BoxDecoration(
                        color: ink.pale,
                        borderRadius: InkRadii.controlRadius,
                        border: Border.all(color: ink.line),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: InkSpacing.s10,
                          vertical: InkSpacing.s4,
                        ),
                        child: Text(
                          badge,
                          style: AppTypography.capsStyle.copyWith(
                            color: ink.action,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final Widget main = _PaintMain(
      hint: t.pageTryHint,
      notice: notice,
      noticeLive: noticeLive,
      highlight: session.highlightedMarkerId == null
          ? null
          : PageTryHighlightBar(session: session),
      canvas: canvas,
    );
    final Widget tools = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _PaintTools(session: session),
        const SizedBox(height: InkSpacing.s12),
        PageTryColorDock(
          session: session,
          nameDisplay: names,
          onOpen: () => unawaited(showPageTryColorSheet(context, session)),
        ),
      ],
    );
    final Widget dock = Padding(
      padding: const EdgeInsets.fromLTRB(
        InkSpacing.gutter,
        InkSpacing.s12,
        InkSpacing.gutter,
        InkSpacing.s12,
      ),
      child: tools,
    );
    if (_sideBySide(context)) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(child: main),
          SizedBox(
            key: dockKey,
            width: _sidePanelWidth(context),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: BorderDirectional(start: BorderSide(color: ink.line)),
              ),
              child: SingleChildScrollView(child: dock),
            ),
          ),
        ],
      );
    }
    // Under the page, the tools take their height, but never so much that the
    // page is left less than its minimum: what does not fit scrolls (a long
    // marker label at a large text size).
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        final double minMain = math.min(
          box.maxHeight * 0.5,
          math.max(box.maxHeight * _stackedMinMainShare, _stackedMinMain),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(child: main),
            ConstrainedBox(
              key: dockKey,
              constraints: BoxConstraints(
                maxHeight: math.max(0, box.maxHeight - minMain),
              ),
              child: SingleChildScrollView(
                key: const ValueKey<String>('page-try-dock-scroll'),
                child: dock,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The canvas with the line of words over it: the hint or the notice, on at
/// most [_stripLines] lines in a strip of that height, so the canvas under it
/// never changes size. While a marker is highlighted its bar takes the strip,
/// at the same height, and a notice goes over the foot of the canvas.
///
/// When the hint needs more lines than that (a large text size, a narrow
/// column) the strip is not there at all: a hint cut in the middle is worse
/// than a page that is all canvas, and the hint is in the help of the page.
/// A notice that does not fit the strip is shown over the foot of the canvas
/// instead, whole. Without a strip the bar of the highlight is over the foot
/// of the canvas too.
class _PaintMain extends StatefulWidget {
  const _PaintMain({
    required this.hint,
    required this.notice,
    required this.noticeLive,
    required this.highlight,
    required this.canvas,
  });

  final String hint;
  final _Notice? notice;
  final bool noticeLive;

  /// The bar of the highlighted marker, or `null` while none is.
  final Widget? highlight;
  final Widget canvas;

  @override
  State<_PaintMain> createState() => _PaintMainState();
}

class _PaintMainState extends State<_PaintMain> {
  /// Whether a highlight was turned off here (by the user or because its
  /// last zone went): a screen reader is told so.
  bool _highlightRemoved = false;

  @override
  void didUpdateWidget(_PaintMain oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.highlight != null) {
      _highlightRemoved = false;
    } else if (oldWidget.highlight != null) {
      _highlightRemoved = true;
    }
  }

  Widget _hint(BuildContext context) {
    final Widget text = Text(
      widget.hint,
      key: const ValueKey<String>('page-try-hint'),
      style: AppTypography.secondary.copyWith(color: InkColors.of(context).fg2),
    );
    if (!_highlightRemoved) return text;
    return Semantics(
      container: true,
      liveRegion: true,
      label: context.l10n.pageTryHighlightRemoved,
      child: text,
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget? highlight = widget.highlight;
    final Widget canvas = widget.canvas;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        const double sides = 2 * InkSpacing.gutter;
        final bool strip =
            pageTryLineCount(
              context,
              widget.hint,
              AppTypography.secondary,
              box.maxWidth - sides,
            ) <=
            _stripLines;
        final _Notice? said = widget.notice;
        final bool noticeInStrip =
            strip &&
            highlight == null &&
            said != null &&
            pageTryLineCount(
                  context,
                  said.text,
                  AppTypography.secondary,
                  box.maxWidth - sides - _noticeIndent,
                ) <=
                _stripLines;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              height: strip
                  ? pageTryLinesHeight(
                          context,
                          AppTypography.secondary,
                          lines: _stripLines,
                        ) +
                        2 * InkSpacing.s8
                  : 0,
              child: !strip
                  ? null
                  : highlight != null
                  // Less room above and below than the words: the bar has a
                  // button and two lines of text in the same height.
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: InkSpacing.gutter,
                        vertical: InkSpacing.s4,
                      ),
                      child: highlight,
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: InkSpacing.gutter,
                        vertical: InkSpacing.s8,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: noticeInStrip
                            ? _NoticeLine(
                                said,
                                key: const ValueKey<String>('page-try-notice'),
                                live: widget.noticeLive,
                              )
                            : _hint(context),
                      ),
                    ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints canvasBox) =>
                    Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        canvas,
                        if ((said != null && !noticeInStrip) ||
                            (highlight != null && !strip))
                          Positioned(
                            left: InkSpacing.s8,
                            right: InkSpacing.s8,
                            bottom: InkSpacing.s8,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                if (said != null && !noticeInStrip)
                                  // At most 45% of the canvas, and it scrolls
                                  // inside that: a long notice never covers
                                  // the page it is about.
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxHeight: canvasBox.maxHeight * 0.45,
                                    ),
                                    child: _OverCanvas(
                                      scrollKey: const ValueKey<String>(
                                        'page-try-notice-scroll',
                                      ),
                                      child: _NoticeLine(
                                        said,
                                        key: const ValueKey<String>(
                                          'page-try-notice',
                                        ),
                                        live: widget.noticeLive,
                                      ),
                                    ),
                                  ),
                                if (highlight != null && !strip) ...<Widget>[
                                  const SizedBox(height: InkSpacing.s8),
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxHeight: canvasBox.maxHeight * 0.45,
                                    ),
                                    child: _OverCanvas(child: highlight),
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                    ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A card over the foot of the canvas, which scrolls inside its height.
class _OverCanvas extends StatelessWidget {
  const _OverCanvas({this.scrollKey, required this.child});

  final Key? scrollKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ink.surface,
        borderRadius: InkRadii.controlRadius,
        border: Border.all(color: ink.line),
      ),
      child: SingleChildScrollView(
        key: scrollKey,
        padding: const EdgeInsets.all(InkSpacing.s8),
        child: child,
      ),
    );
  }
}

/// Paint or erase, and undo and redo. The two icons sit at the end of the
/// same line while the words of the two tools fit beside them; at a large text
/// size they drop under the tools, so that no word is broken.
class _PaintTools extends StatelessWidget {
  const _PaintTools({required this.session});

  final PageTrySession session;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final double scale = pageTryControlScale(context);
    final Widget segmented = InkSegmented<PageTryTool>(
      key: const ValueKey<String>('page-try-tool'),
      expand: true,
      semanticLabel: t.pageTryToolsLabel,
      segments: <InkSegment<PageTryTool>>[
        InkSegment<PageTryTool>(
          value: PageTryTool.paint,
          label: t.pageTryToolPaint,
        ),
        InkSegment<PageTryTool>(
          value: PageTryTool.erase,
          label: t.pageTryToolErase,
        ),
      ],
      selected: session.tool,
      onChanged: session.setTool,
    );
    final Widget undo = InkIconButton(
      key: const ValueKey<String>('page-try-undo'),
      icon: InkIcons.undo,
      tooltip: t.pageTryUndo,
      scale: scale,
      onPressed: session.canUndo ? () => unawaited(session.undo()) : null,
    );
    final Widget redo = InkIconButton(
      key: const ValueKey<String>('page-try-redo'),
      icon: InkIcons.redo,
      tooltip: t.pageTryRedo,
      scale: scale,
      onPressed: session.canRedo ? () => unawaited(session.redo()) : null,
    );
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        // Each segment: its words, 20 dp of padding; and the control's own
        // 6 dp of padding and 2 dp between them.
        final double segments =
            pageTryTextWidth(
              context,
              t.pageTryToolPaint,
              AppTypography.button,
            ) +
            pageTryTextWidth(
              context,
              t.pageTryToolErase,
              AppTypography.button,
            ) +
            2 * 20 +
            8;
        final double icons = 2 * InkGeometry.target * scale + InkSpacing.s4;
        if (segments + icons <= box.maxWidth) {
          return Row(
            children: <Widget>[
              Expanded(child: segmented),
              const SizedBox(width: InkSpacing.s4),
              undo,
              redo,
            ],
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            segmented,
            const SizedBox(height: InkSpacing.s4),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[undo, redo],
            ),
          ],
        );
      },
    );
  }
}
