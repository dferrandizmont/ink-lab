import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../../app_scope.dart';
import '../../../../core/model/custom_marker.dart';
import '../../../../core/set_sharing/set_card_plan.dart';
import '../../../../core/set_sharing/set_file_format.dart';
import '../../../../core/set_sharing/shared_set.dart';
import '../../../../l10n/l10n.dart';
import '../../../icons/ink_icons.dart';
import '../../../share/share_sink.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/ink_sheet.dart';
import '../../../widgets/section_card.dart';
import '../../settings/dialogs.dart';
import '../custom_widgets.dart';
import 'set_qr_tools.dart';
import 'share_image_page.dart';
import 'share_text_page.dart';

enum _ShareWay { text, file, image }

/// "Share set" (spec §4.11): the ways a set leaves the phone, in a small
/// sheet. Text and images open their own pages; the file goes straight to the
/// system share sheet. [context] is the set page that asked: what follows the
/// sheet is done from it once the sheet has closed.
///
/// The image row is there even for a set too big for 8 cards, disabled, and
/// says so: the person learns why and what to use instead.
Future<void> showShareSetSheet(
  BuildContext context, {
  required String setId,
  ShareSink? shareSink,
  SetQrTools qrTools = const SetQrTools(),
}) async {
  final AppLocalizations l10n = context.l10n;
  final CustomCatalog catalog = AppScope.of(context).customRepository.snapshot;
  final CustomMarkerSet? set = catalog.setById(setId);
  if (set == null || set.codes.isEmpty) return;
  bool fitsImages;
  try {
    fitsImages = SetCardPlan.of(SharedSet.fromCatalog(catalog, setId)).fits;
  } catch (_) {
    fitsImages = false;
  }
  final _ShareWay? way = await showInkSheet<_ShareWay>(
    context: context,
    builder: (BuildContext sheetContext) {
      final InkColors ink = InkColors.of(sheetContext);
      return Column(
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
                l10n.customSetShare,
                style: AppTypography.sheetTitle.copyWith(color: ink.fg),
              ),
            ),
          ),
          const SizedBox(height: InkSpacing.s4),
          Tooltip(
            message: set.name,
            child: Text(
              set.name,
              key: const ValueKey<String>('share-sheet-set'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.secondary.copyWith(color: ink.fg2),
            ),
          ),
          const SizedBox(height: InkSpacing.block),
          InkListCard(
            children: <Widget>[
              InkListRow(
                key: const ValueKey<String>('share-as-text'),
                leading: InkIcons.list,
                label: l10n.shareAsText,
                subtitle: l10n.shareAsTextHint,
                chevron: true,
                onTap: () => Navigator.of(sheetContext).pop(_ShareWay.text),
              ),
              InkListRow(
                key: const ValueKey<String>('share-as-file'),
                leading: InkIcons.upload,
                label: l10n.shareAsFile,
                subtitle: l10n.shareAsFileHint,
                chevron: true,
                onTap: () => Navigator.of(sheetContext).pop(_ShareWay.file),
              ),
              // Too big: there, so the person learns why, but disabled.
              Semantics(
                enabled: fitsImages,
                child: InkListRow(
                  key: const ValueKey<String>('share-as-image'),
                  leading: InkIcons.image,
                  label: l10n.shareAsImage,
                  subtitle: fitsImages
                      ? l10n.shareAsImageHint
                      : l10n.shareTooBig,
                  chevron: fitsImages,
                  onTap: fitsImages
                      ? () => Navigator.of(sheetContext).pop(_ShareWay.image)
                      : null,
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
  if (way == null || !context.mounted) return;
  switch (way) {
    case _ShareWay.text:
      await ShareTextPage.open(context, setId: setId, shareSink: shareSink);
    case _ShareWay.image:
      await ShareImagePage.open(
        context,
        setId: setId,
        shareSink: shareSink,
        qrTools: qrTools,
      );
    case _ShareWay.file:
      await shareSetFile(
        context,
        setId: setId,
        sink: shareSink ?? const SystemShareSink(),
      );
  }
}

/// Hands the file of the set to the share sheet (spec §8.3): JSON, the set
/// name as file name, `application/json`. A failure says so and writes
/// nothing anywhere.
Future<void> shareSetFile(
  BuildContext context, {
  required String setId,
  required ShareSink sink,
}) async {
  final AppLocalizations l10n = context.l10n;
  final NoticeTarget target = NoticeTarget(context);
  final CustomCatalog catalog = AppScope.of(context).customRepository.snapshot;
  try {
    final SharedSet set = SharedSet.fromCatalog(catalog, setId);
    await sink.shareTextFile(
      utf8.decode(encodeSetFile(set)),
      name: setFileName(set.name),
      subject: set.name,
      mimeType: setFileMimeType,
    );
  } catch (_) {
    if (!context.mounted || !target.isCurrent) return;
    showMessage(context, l10n.shareSetFailed);
  }
}
