import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/ink_button.dart';
import 'page_try_metrics.dart';
import 'page_try_session.dart';

/// Asks what to do with the colours a page already has: keep them (each
/// coloured zone takes the most similar marker of the user) or start from the
/// lines alone.
///
/// The question cannot be left unanswered by accident: the barrier does not
/// close it and neither does going back. It closes when the session has a
/// decision, which is also what keeps it from coming back: the decision is
/// saved with the page.
Future<void> showPageTryPrefillDialog(
  BuildContext context,
  PageTrySession session,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (BuildContext context) => PopScope<void>(
    canPop: false,
    child: PageTryPrefillDialog(session: session),
  ),
);

enum _Working { keep, blank }

class PageTryPrefillDialog extends StatefulWidget {
  const PageTryPrefillDialog({super.key, required this.session});

  final PageTrySession session;

  @override
  State<PageTryPrefillDialog> createState() => _PageTryPrefillDialogState();
}

class _PageTryPrefillDialogState extends State<PageTryPrefillDialog> {
  _Working? _working;
  PageTryColorResult? _result;
  bool _closing = false;

  PageTrySession get _session => widget.session;

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  Future<void> _decide(_Working choice) async {
    if (_working != null || _session.colorEditsBusy) return;
    setState(() {
      _working = choice;
      _result = null;
    });
    PageTryColorResult? result;
    if (choice == _Working.keep) {
      result = await _session.keepColors();
    } else {
      await _session.startBlank();
    }
    if (!mounted) return;
    if (!_session.prefillDecisionPending) {
      _close();
      return;
    }
    setState(() {
      _working = null;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final InkColors ink = InkColors.of(context);
    // The room of the worst case, so that the note turning into the notice
    // that nothing could be matched moves nothing.
    final double keepNoteHeight = pageTryLinesHeight(
      context,
      AppTypography.secondary,
      lines: 3,
    );
    return ListenableBuilder(
      listenable: _session,
      builder: (BuildContext context, _) {
        if (!_session.prefillDecisionPending) {
          // Decided from elsewhere (the page was discarded, for one).
          WidgetsBinding.instance.addPostFrameCallback((_) => _close());
        }
        final bool busy = _working != null || _session.colorEditsBusy;
        final result = _result;
        final (note, noteKey) = switch (result) {
          PageTryColorResult.noMarkers => (
            t.pageTryPrefillNoMatch,
            'page-try-prefill-no-match',
          ),
          PageTryColorResult.busy || PageTryColorResult.stale => (
            t.pageTryPrefillUnavailable,
            'page-try-prefill-unavailable',
          ),
          PageTryColorResult.failed => (
            t.pageTryPrefillFailed,
            'page-try-prefill-failed',
          ),
          _ => (t.pageTryPrefillKeepNote, 'page-try-prefill-keep-note'),
        };
        return AlertDialog(
          key: const ValueKey<String>('page-try-prefill'),
          title: Text(t.pageTryPrefillTitle),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  t.pageTryPrefillBody(_session.prefilledZoneCount),
                  key: const ValueKey<String>('page-try-prefill-body'),
                  style: AppTypography.secondary.copyWith(color: ink.fg2),
                ),
                const SizedBox(height: InkSpacing.block),
                InkButton(
                  key: const ValueKey<String>('page-try-prefill-keep'),
                  label: t.pageTryPrefillKeep,
                  // As many lines as the words need: cut, the question would
                  // lose half its answer at a large text size.
                  maxLines: null,
                  expand: true,
                  loading: _working == _Working.keep,
                  onPressed: busy ? null : () => _decide(_Working.keep),
                ),
                const SizedBox(height: InkSpacing.group),
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: keepNoteHeight),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      note,
                      key: ValueKey<String>(noteKey),
                      style: AppTypography.secondary.copyWith(
                        color: result == null ? ink.fg2 : ink.error,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: InkSpacing.block),
                InkButton.secondary(
                  key: const ValueKey<String>('page-try-prefill-blank'),
                  label: t.pageTryPrefillBlank,
                  maxLines: null,
                  expand: true,
                  loading: _working == _Working.blank,
                  onPressed: busy ? null : () => _decide(_Working.blank),
                ),
                const SizedBox(height: InkSpacing.group),
                Text(
                  t.pageTryPrefillBlankNote,
                  style: AppTypography.secondary.copyWith(color: ink.fg2),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
