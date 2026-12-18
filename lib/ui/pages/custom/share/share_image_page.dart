import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../../app_scope.dart';
import '../../../../core/set_sharing/qr_image.dart';
import '../../../../core/set_sharing/set_card_plan.dart';
import '../../../../core/set_sharing/set_file_format.dart';
import '../../../../core/set_sharing/set_qr_payload.dart';
import '../../../../core/set_sharing/shared_set.dart';
import '../../../../l10n/l10n.dart';
import '../../../icons/ink_icons.dart';
import '../../../share/set_card_renderer.dart';
import '../../../share/share_sink.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/ink_adaptive.dart';
import '../../../widgets/ink_button.dart';
import '../../../widgets/ink_switch.dart';
import '../../../widgets/section_card.dart';
import '../../settings/dialogs.dart';
import '../custom_widgets.dart';
import 'set_qr_tools.dart';

/// "As an image" (spec §4.11, §8.5): the set's cards, one QR code each, in a
/// pager, and Share images with all of them. When leaving the names out saves
/// cards, a switch says how many; when only the nameless cards fit, a note
/// says the names were left out.
class ShareImagePage extends StatefulWidget {
  const ShareImagePage({
    super.key,
    required this.setId,
    this.shareSink,
    this.qrTools = const SetQrTools(),
  });

  final String setId;

  /// Where Share images goes; the system share sheet when `null`.
  final ShareSink? shareSink;
  final SetQrTools qrTools;

  /// Key of the page body.
  static const Key pageKey = Key('share-image-page');

  /// Pushes the page on the nearest navigator.
  static Future<void> open(
    BuildContext context, {
    required String setId,
    ShareSink? shareSink,
    SetQrTools qrTools = const SetQrTools(),
  }) => AppScope.push(
    context,
    ShareImagePage(setId: setId, shareSink: shareSink, qrTools: qrTools),
  );

  @override
  State<ShareImagePage> createState() => _ShareImagePageState();
}

class _ShareImagePageState extends State<ShareImagePage> {
  final PageController _pager = PageController();
  SharedSet? _set;
  SetCardPlan? _plan;
  bool _leaveOutNames = false;
  final Map<bool, List<Uint8List>> _cards = <bool, List<Uint8List>>{};
  bool _failed = false;
  bool _sharing = false;
  int _page = 0;
  int _generation = 0;
  bool _started = false;

  ShareSink get _sink => widget.shareSink ?? const SystemShareSink();

  /// The variant shown: `true` when it is the one without names.
  bool get _nameless {
    final SetCardPlan? plan = _plan;
    if (plan == null) return false;
    return identical(plan.export(leaveOutNames: _leaveOutNames), plan.nameless);
  }

  List<Uint8List>? get _shown => _cards[_nameless];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    try {
      final SharedSet set = SharedSet.fromCatalog(
        AppScope.of(context).customRepository.snapshot,
        widget.setId,
      );
      final SetCardPlan plan = SetCardPlan.of(set);
      if (!plan.fits) return;
      _set = set;
      _plan = plan;
    } catch (_) {
      // The set is gone or empty: the page says so below.
      return;
    }
    _render();
  }

  @override
  void dispose() {
    _generation++;
    _pager.dispose();
    super.dispose();
  }

  /// Draws the cards of the variant shown, once; the other variant is drawn
  /// only if the switch asks for it.
  Future<void> _render() async {
    final SharedSet? set = _set;
    final SetCardPlan? plan = _plan;
    if (set == null || plan == null) return;
    final bool nameless = _nameless;
    if (_cards.containsKey(nameless)) return;
    final int generation = ++_generation;
    // A failure of the other variant says nothing about this one.
    if (_failed) setState(() => _failed = false);
    final AppLocalizations l10n = context.l10n;
    final SetQrExport export = nameless ? plan.nameless : plan.named;
    final SetCardSpec spec = SetCardSpec(
      name: set.name,
      markers: l10n.collectionMarkers(set.markers.length),
      cardLabel: l10n.shareCard,
      footer: l10n.shareCardFooter,
      colours: <String>[
        for (final SharedMarker marker in set.markers)
          if (marker.hex case final String hex) hex,
      ].take(setCardStripColours).toList(growable: false),
    );
    try {
      final List<Uint8List> cards = <Uint8List>[];
      for (int i = 0; i < export.parts.length; i++) {
        final QrMatrix matrix = await widget.qrTools.writer.encode(
          export.parts[i],
        );
        cards.add(
          await widget.qrTools.renderCard(
            spec,
            matrix,
            card: i + 1,
            total: export.parts.length,
          ),
        );
        if (!mounted || generation != _generation) return;
      }
      setState(() => _cards[nameless] = List<Uint8List>.unmodifiable(cards));
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() => _failed = true);
    }
  }

  void _setLeaveOutNames(bool value) {
    setState(() {
      _leaveOutNames = value;
      _page = 0;
    });
    if (_pager.hasClients) _pager.jumpToPage(0);
    _render();
  }

  void _go(int page) => _pager.animateToPage(
    page,
    duration: InkMotion.accessible(context, InkMotion.crossFade),
    curve: InkMotion.crossFadeCurve,
  );

  Future<void> _share() async {
    final List<Uint8List>? cards = _shown;
    final SharedSet? set = _set;
    if (cards == null || set == null || _sharing) return;
    final AppLocalizations l10n = context.l10n;
    final NoticeTarget target = NoticeTarget(context);
    final String base = setFileName(set.name)
        .replaceFirst(RegExp(r'\.inklab-set\.json$'), '');
    setState(() => _sharing = true);
    try {
      await _sink.shareImages(<ShareImage>[
        for (int i = 0; i < cards.length; i++)
          ShareImage(
            bytes: cards[i],
            name: cards.length == 1 ? '$base.png' : '$base-${i + 1}.png',
          ),
      ], subject: set.name);
    } catch (_) {
      if (mounted && target.isCurrent) {
        showMessage(context, l10n.shareSetFailed);
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final SetCardPlan? plan = _plan;
    return Scaffold(
      appBar: AppBar(title: CustomBarTitle(l10n.shareAsImage)),
      body: InkReadableWidth(
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            return SingleChildScrollView(
              key: ShareImagePage.pageKey,
              padding: EdgeInsets.fromLTRB(
                InkSpacing.gutter,
                InkSpacing.group,
                InkSpacing.gutter,
                InkSpacing.pageBottomOf(context),
              ),
              child: plan == null
                  ? Text(
                      _set == null && _started
                          ? l10n.shareSetFailed
                          : l10n.shareTooBig,
                      key: const ValueKey<String>('share-image-gone'),
                      style: AppTypography.secondary.copyWith(color: ink.error),
                    )
                  : _body(context, plan, constraints),
            );
          },
        ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    SetCardPlan plan,
    BoxConstraints constraints,
  ) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final List<Uint8List>? cards = _shown;
    final int total = plan.export(leaveOutNames: _leaveOutNames).cardCount;
    // The whole card in view with the controls under it: on a short screen
    // (a phone on its side) the card gets narrower, never cut.
    final double height = MediaQuery.sizeOf(context).height;
    final double cardWidth = math.max(
      200.0,
      math.min(
        constraints.maxWidth - 2 * InkSpacing.gutter,
        height * 0.5 / 1.25,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          l10n.shareAsImageHint,
          style: AppTypography.secondary.copyWith(color: ink.fg2),
        ),
        const SizedBox(height: InkSpacing.block),
        Center(
          child: SizedBox(
            width: cardWidth,
            child: AspectRatio(
              aspectRatio: setCardWidth / setCardHeight,
              child: DecoratedBox(
                key: const ValueKey<String>('share-image-card'),
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: InkRadii.cardRadius,
                  border: Border.all(color: ink.line),
                ),
                child: ClipRRect(
                  borderRadius: InkRadii.cardRadius,
                  child: cards == null
                      ? _Placeholder(failed: _failed)
                      : PageView.builder(
                          key: const ValueKey<String>('share-image-pager'),
                          controller: _pager,
                          itemCount: cards.length,
                          onPageChanged: (int page) =>
                              setState(() => _page = page),
                          itemBuilder: (BuildContext context, int index) =>
                              Image.memory(
                                cards[index],
                                key: ValueKey<String>(
                                  'share-image-card-${index + 1}',
                                ),
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                                filterQuality: FilterQuality.medium,
                                semanticLabel: l10n.shareCard(
                                  index + 1,
                                  cards.length,
                                ),
                              ),
                        ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: InkSpacing.s8),
        // The pager row keeps its place with one card or several.
        _PagerBar(
          page: _page,
          total: total,
          onPrevious: cards != null && _page > 0 ? () => _go(_page - 1) : null,
          onNext: cards != null && _page < total - 1
              ? () => _go(_page + 1)
              : null,
        ),
        const SizedBox(height: InkSpacing.group),
        if (plan.canLeaveOutNames)
          InkListCard(
            children: <Widget>[
              InkListRow(
                key: const ValueKey<String>('share-image-names'),
                label: l10n.shareLeaveOutNames,
                subtitle: l10n.shareLeaveOutNamesHint(
                  plan.nameless.cardCount,
                  plan.named.cardCount,
                ),
                onTap: () => _setLeaveOutNames(!_leaveOutNames),
                trailing: InkSwitch(
                  key: const ValueKey<String>('share-image-names-switch'),
                  value: _leaveOutNames,
                  semanticLabel: l10n.shareLeaveOutNames,
                  onChanged: _setLeaveOutNames,
                ),
              ),
            ],
          )
        else if (plan.namesLeftOut)
          Text(
            l10n.shareNamesLeftOut,
            key: const ValueKey<String>('share-image-names-left-out'),
            style: AppTypography.secondary.copyWith(color: ink.fg2),
          ),
        const SizedBox(height: InkSpacing.section),
        InkButton(
          key: const ValueKey<String>('share-image-share'),
          label: l10n.shareImages,
          icon: InkIcons.share,
          expand: true,
          loading: _sharing,
          onPressed: cards == null ? null : _share,
        ),
      ],
    );
  }
}

/// Where the cards will be while they are drawn, or the failure message.
class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.failed});

  final bool failed;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    return ColoredBox(
      color: ink.surface,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(InkSpacing.block),
          child: Semantics(
            liveRegion: true,
            child: Text(
              failed ? l10n.shareSetFailed : l10n.shareCardsMaking,
              key: const ValueKey<String>('share-image-placeholder'),
              textAlign: TextAlign.center,
              style: AppTypography.secondary.copyWith(
                color: failed ? ink.error : ink.fg2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Card 1 of 3" between the previous and next buttons; empty (same height)
/// for a single card.
class _PagerBar extends StatelessWidget {
  const _PagerBar({
    required this.page,
    required this.total,
    required this.onPrevious,
    required this.onNext,
  });

  final int page;
  final int total;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final bool several = total > 1;
    return SizedBox(
      height: InkGeometry.target,
      child: several
          ? Row(
              children: <Widget>[
                Transform.flip(
                  flipX: true,
                  child: InkIconButton(
                    key: const ValueKey<String>('share-image-previous'),
                    icon: InkIcons.chevronRight,
                    tooltip: l10n.shareCardPrevious,
                    onPressed: onPrevious,
                    color: onPrevious == null
                        ? ink.fg.withValues(alpha: InkOpacity.faint)
                        : ink.fg,
                  ),
                ),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      l10n.shareCard(page + 1, total),
                      key: const ValueKey<String>('share-image-position'),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.data.copyWith(color: ink.fg),
                    ),
                  ),
                ),
                InkIconButton(
                  key: const ValueKey<String>('share-image-next'),
                  icon: InkIcons.chevronRight,
                  tooltip: l10n.shareCardNext,
                  onPressed: onNext,
                  color: onNext == null
                      ? ink.fg.withValues(alpha: InkOpacity.faint)
                      : ink.fg,
                ),
              ],
            )
          : null,
    );
  }
}
