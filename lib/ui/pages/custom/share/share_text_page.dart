import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../app_scope.dart';
import '../../../../core/set_sharing/set_text_format.dart';
import '../../../../core/set_sharing/shared_set.dart';
import '../../../../l10n/l10n.dart';
import '../../../icons/ink_icons.dart';
import '../../../share/share_sink.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/ink_adaptive.dart';
import '../../../widgets/ink_button.dart';
import '../../../widgets/ink_sheet.dart';
import '../../settings/dialogs.dart';
import '../custom_widgets.dart';

/// A message of a chat can hold this many characters (Discord's 2,000 with a
/// margin); a longer text is offered in parts.
const int shareTextMessageLimit = 1900;

/// "As text" (spec §4.11): the set as the fenced block of spec §8.2 in a
/// read-only field, how long it is, and Copy, Share and, when one message
/// cannot hold it, Copy in parts. The text is made once, when the page opens.
class ShareTextPage extends StatefulWidget {
  const ShareTextPage({super.key, required this.setId, this.shareSink});

  final String setId;

  /// Where Share goes; the system share sheet when `null`.
  final ShareSink? shareSink;

  /// Key of the page body.
  static const Key pageKey = Key('share-text-page');

  /// Pushes the page on the nearest navigator.
  static Future<void> open(
    BuildContext context, {
    required String setId,
    ShareSink? shareSink,
  }) =>
      AppScope.push(context, ShareTextPage(setId: setId, shareSink: shareSink));

  @override
  State<ShareTextPage> createState() => _ShareTextPageState();
}

class _ShareTextPageState extends State<ShareTextPage> {
  SharedSet? _set;
  String _text = '';
  List<String> _parts = const <String>[];
  bool _built = false;

  ShareSink get _sink => widget.shareSink ?? const SystemShareSink();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_built) return;
    _built = true;
    try {
      final SharedSet set = SharedSet.fromCatalog(
        AppScope.of(context).customRepository.snapshot,
        widget.setId,
      );
      _set = set;
      _text = encodeSetText(set);
      _parts = encodeSetTextParts(set);
    } catch (_) {
      // The set is gone or empty: the page says so below.
      _set = null;
    }
  }

  bool get _tooLong => _text.length > shareTextMessageLimit;

  Future<void> _copy() async {
    final AppLocalizations l10n = context.l10n;
    final NoticeTarget target = NoticeTarget(context);
    await Clipboard.setData(ClipboardData(text: _text));
    if (!mounted || !target.isCurrent) return;
    showMessage(context, l10n.shareCopied);
  }

  Future<void> _share() async {
    final AppLocalizations l10n = context.l10n;
    final NoticeTarget target = NoticeTarget(context);
    try {
      await _sink.shareText(_text, subject: _set?.name);
    } catch (_) {
      if (!mounted || !target.isCurrent) return;
      showMessage(context, l10n.shareSetFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final SharedSet? set = _set;
    return Scaffold(
      appBar: AppBar(title: CustomBarTitle(l10n.shareAsText)),
      body: InkReadableWidth(
        child: SingleChildScrollView(
          key: ShareTextPage.pageKey,
          padding: EdgeInsets.fromLTRB(
            InkSpacing.gutter,
            InkSpacing.group,
            InkSpacing.gutter,
            InkSpacing.pageBottomOf(context),
          ),
          child: set == null
              ? Text(
                  l10n.shareSetFailed,
                  key: const ValueKey<String>('share-text-gone'),
                  style: AppTypography.secondary.copyWith(color: ink.error),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      // The strict format writes #none: say what it is.
                      set.markers.any((SharedMarker m) => m.hex == null)
                          ? '${l10n.shareAsTextHint} '
                                '${l10n.shareTextNoColourHint}'
                          : l10n.shareAsTextHint,
                      style: AppTypography.secondary.copyWith(color: ink.fg2),
                    ),
                    const SizedBox(height: InkSpacing.block),
                    // The text is to be read and selected, not edited.
                    Semantics(
                      label: l10n.shareAsText,
                      child: TextFormField(
                        key: const ValueKey<String>('share-text-field'),
                        initialValue: _text,
                        readOnly: true,
                        minLines: 8,
                        maxLines: 12,
                        keyboardType: TextInputType.multiline,
                        style: AppTypography.code.copyWith(color: ink.fg),
                        decoration: const InputDecoration(
                          alignLabelWithHint: true,
                        ),
                      ),
                    ),
                    const SizedBox(height: InkSpacing.s8),
                    Text(
                      l10n.shareTextSummary(set.markers.length, _text.length),
                      key: const ValueKey<String>('share-text-summary'),
                      style: AppTypography.secondary.copyWith(color: ink.fg2),
                    ),
                    // The Discord note has its slot, with or without it.
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: 40 + InkSpacing.s8,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(top: InkSpacing.s8),
                        child: Text(
                          _tooLong ? l10n.shareTextDiscordNote : '',
                          key: const ValueKey<String>('share-text-note'),
                          style: AppTypography.secondary.copyWith(
                            color: ink.fg2,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: InkSpacing.group),
                    CustomButtonPair(
                      firstLabels: allLanguages(
                        (AppLocalizations t) => t.shareCopy,
                      ),
                      secondLabels: allLanguages(
                        (AppLocalizations t) => t.customSetShare,
                      ),
                      first: InkButton(
                        key: const ValueKey<String>('share-text-copy'),
                        label: l10n.shareCopy,
                        expand: true,
                        onPressed: _copy,
                      ),
                      second: InkButton.secondary(
                        key: const ValueKey<String>('share-text-share'),
                        label: l10n.customSetShare,
                        expand: true,
                        onPressed: _share,
                      ),
                    ),
                    if (_tooLong) ...<Widget>[
                      const SizedBox(height: InkSpacing.buttonGap),
                      InkButton.secondary(
                        key: const ValueKey<String>('share-text-parts'),
                        label: l10n.shareCopyParts,
                        expand: true,
                        onPressed: () => _showParts(context),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }

  /// The parts, one row each, in a sheet: tap one to copy it. A part copied
  /// keeps its mark while the sheet is open, so the person can paste them one
  /// after the other without losing count.
  Future<void> _showParts(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final List<String> parts = _parts;
    final Set<int> copied = <int>{};
    return showInkDraggableSheet<void>(
      context: context,
      initial: 0.62,
      snaps: const <double>[0.62, 1.0],
      builder: (BuildContext sheetContext, ScrollController scroll) {
        final InkColors ink = InkColors.of(sheetContext);
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setSheet) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(
                  right: InkSpacing.sheetCloseClearance,
                ),
                child: Semantics(
                  header: true,
                  child: Text(
                    l10n.shareCopyParts,
                    style: AppTypography.sheetTitle.copyWith(color: ink.fg),
                  ),
                ),
              ),
              const SizedBox(height: InkSpacing.s4),
              Text(
                l10n.sharePartsHint,
                style: AppTypography.secondary.copyWith(color: ink.fg2),
              ),
              const SizedBox(height: InkSpacing.group),
              Expanded(
                child: ListView.separated(
                  key: const ValueKey<String>('share-parts-list'),
                  controller: scroll,
                  padding: EdgeInsets.zero,
                  itemCount: parts.length,
                  separatorBuilder: (BuildContext _, int _) => const Divider(),
                  itemBuilder: (BuildContext context, int index) => _PartRow(
                    key: ValueKey<String>('share-part-${index + 1}'),
                    number: index + 1,
                    total: parts.length,
                    text: parts[index],
                    copied: copied.contains(index),
                    onTap: () async {
                      await Clipboard.setData(
                        ClipboardData(text: parts[index]),
                      );
                      if (context.mounted) setSheet(() => copied.add(index));
                    },
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// One part of a long text: which one it is, how much it holds, and whether
/// it has been copied.
class _PartRow extends StatelessWidget {
  const _PartRow({
    super.key,
    required this.number,
    required this.total,
    required this.text,
    required this.copied,
    required this.onTap,
  });

  final int number;
  final int total;
  final String text;
  final bool copied;
  final VoidCallback onTap;

  /// The markers of a part: its lines, less the two fences, the header and the
  /// blank line after it.
  static int _markers(String text) =>
      math.max(0, '\n'.allMatches(text).length + 1 - 4);

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final String title = l10n.sharePart(number, total);
    final String meta = l10n.shareTextSummary(_markers(text), text.length);
    return Semantics(
      button: true,
      label: '$title, $meta${copied ? ', ${l10n.sharePartCopied}' : ''}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: math.max(64, InkGeometry.target + 2 * InkSpacing.s8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: InkSpacing.s8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              title,
                              style: AppTypography.body.copyWith(color: ink.fg),
                            ),
                          ),
                          // On the title's line: marking a part never moves
                          // the row.
                          if (copied) ...<Widget>[
                            const SizedBox(width: InkSpacing.s8),
                            Text(
                              l10n.sharePartCopied,
                              style: AppTypography.secondary.copyWith(
                                color: ink.fg2,
                              ),
                            ),
                          ],
                        ],
                      ),
                      Text(
                        meta,
                        style: AppTypography.secondary.copyWith(color: ink.fg2),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: InkSpacing.s8),
                // The same slot copied or not: the row never shifts.
                SizedBox(
                  width: InkGeometry.target,
                  height: InkGeometry.target,
                  child: Center(
                    child: InkIcon(
                      copied ? InkIcons.check : InkIcons.copy,
                      size: InkGeometry.mediumIcon,
                      color: copied ? ink.fg : ink.fg2,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
