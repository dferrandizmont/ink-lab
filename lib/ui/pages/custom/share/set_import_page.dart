import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../../app_scope.dart';
import '../../../../core/set_sharing/qr_image.dart';
import '../../../../core/set_sharing/set_file_format.dart';
import '../../../../core/set_sharing/set_qr_payload.dart';
import '../../../../core/set_sharing/shared_set.dart';
import '../../../../l10n/l10n.dart';
import '../../../icons/ink_icons.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/ink_adaptive.dart';
import '../../../widgets/ink_button.dart';
import '../../../widgets/section_card.dart';
import '../../match/image_picker_service.dart';
import '../custom_import_preview_page.dart';
import '../custom_paste_page.dart';
import '../custom_widgets.dart';
import 'set_file_io.dart';
import 'set_qr_tools.dart';

/// "Import a set" (spec §4.12): where a set that somebody shared comes in.
/// Paste text opens the paste page; Open a file picks a set file, reads it
/// within its limits and opens the import preview, the same one every way in
/// ends at. From images and Take a photo read the QR codes of set cards
/// (spec §8.6): the parts of one set are collected while the page is open,
/// out of order and over several picks, and the preview opens once all of
/// them are in. Nothing is written until the preview says so.
class SetImportPage extends StatefulWidget {
  const SetImportPage({
    super.key,
    this.fileIo = const SystemSetFileIo(),
    this.qrTools = const SetQrTools(),
  });

  /// The file picker; the system's in the app.
  final SetFileIo fileIo;

  /// The QR reader and the picker of original images.
  final SetQrTools qrTools;

  /// Key of the page body.
  static const Key pageKey = Key('set-import-page');

  /// Pushes the page on the nearest navigator.
  static Future<void> open(
    BuildContext context, {
    SetFileIo fileIo = const SystemSetFileIo(),
    SetQrTools qrTools = const SetQrTools(),
  }) => AppScope.push(context, SetImportPage(fileIo: fileIo, qrTools: qrTools));

  @override
  State<SetImportPage> createState() => _SetImportPageState();
}

class _SetImportPageState extends State<SetImportPage> {
  bool _busy = false;
  String _problem = '';

  /// What the slot says while images are read ("Reading image 2 of 5…").
  String _progress = '';

  /// The parts read so far; one session per visit of the page, fresh again
  /// after a set has been opened.
  SetQrImportSession _session = SetQrImportSession();

  /// The incomplete set shown, the one an image added to last.
  SetQrGroupKey? _shownGroup;

  Future<void> _paste() async {
    setState(() => _problem = '');
    // Paste, preview and this page close together once the markers are in.
    await CustomPastePage.open(context, pagesToClose: 3);
  }

  Future<void> _openFile() async {
    if (_busy) return;
    final AppLocalizations l10n = context.l10n;
    setState(() {
      _busy = true;
      _problem = '';
    });
    SetFilePick? pick;
    SharedSet? set;
    String problem = '';
    try {
      pick = await widget.fileIo.pick();
      if (pick == null) return; // Cancelled: nothing to say, nothing to do.
      final SetFilePick picked = pick;
      set = await readSetFile(picked.length, picked.read);
    } on SetSharingException catch (error) {
      problem = error.newerVersion != null
          ? l10n.importNewer
          : error.field == 'size'
          ? l10n.importFileTooBig
          : _invalid(l10n, error.field);
    } catch (_) {
      // An unreadable file (permissions, a provider that went away).
      problem = l10n.importFileInvalid;
    } finally {
      // The picker may have copied the file for the app: it goes now.
      try {
        await pick?.discard();
      } catch (_) {
        // A copy that cannot be deleted stays in the cache the system clears.
      }
      if (mounted) {
        setState(() {
          _busy = false;
          _problem = problem;
        });
      }
    }
    if (set == null || !mounted) return;
    await pushCustomPage<void>(
      context,
      CustomImportPreviewPage(
        parsed: set.toParsedMarkerText(),
        pagesToClose: 2,
      ),
    );
  }

  /// Reads the QR codes of the images picked from [source], one image after
  /// the other, into the session; opens the preview as soon as one set is
  /// whole. What went wrong, or what is still missing, goes to the slot.
  Future<void> _readImages(PhotoSource source) async {
    if (_busy) return;
    final AppLocalizations l10n = context.l10n;
    setState(() {
      _busy = true;
      _problem = '';
      _progress = '';
    });
    final _ImagesOutcome outcome = _ImagesOutcome();
    OriginalsPickResult result;
    try {
      result = await widget.qrTools.picker.pickOriginals(
        source,
        limit: setQrMaxImages,
        onImage: (OriginalImage image, int index, int count) async {
          if (!mounted || outcome.completed != null) return;
          setState(() => _progress = l10n.importReading(index + 1, count));
          await _readOne(image, outcome);
        },
      );
    } catch (error) {
      result = OriginalsFailed('$error');
    }
    if (!mounted) return;
    final SharedSet? completed = outcome.completed;
    setState(() {
      _busy = false;
      _progress = '';
      _problem = switch (result) {
        OriginalsCancelled() => '',
        OriginalsDenied(source: PhotoSource.camera) => l10n.matchCameraDenied,
        OriginalsDenied() => l10n.matchGalleryDenied,
        OriginalsFailed() => l10n.matchPickFailed,
        OriginalsRead() =>
          completed != null ? '' : _imagesProblem(l10n, outcome),
      };
      if (completed != null) {
        // The next set starts from nothing.
        _session = SetQrImportSession();
        _shownGroup = null;
      }
    });
    if (completed == null) return;
    await pushCustomPage<void>(
      context,
      CustomImportPreviewPage(
        parsed: completed.toParsedMarkerText(),
        pagesToClose: 2,
      ),
    );
  }

  Future<void> _readOne(OriginalImage image, _ImagesOutcome outcome) async {
    final List<String> texts;
    try {
      // A file over the budget is never loaded; the reader checks the
      // header of the rest before decoding anything.
      if (image.length > setQrMaxImageBytes) {
        throw QrImageTooBig('${image.length} bytes');
      }
      final Uint8List bytes = await image.read();
      texts = await widget.qrTools.reader.read(bytes);
    } on QrImageTooBig {
      outcome.tooBig = true;
      return;
    } on QrImageUnreadable {
      outcome.withoutSet++;
      return;
    }
    final SetQrImageResult result = _session.addImage(texts);
    if (result.imageLimitReached) outcome.limit = true;
    if (result.droppedGroups.isNotEmpty) outcome.dropped = true;
    bool ours = false;
    for (final SetSharingException problem in result.problems) {
      if (problem.newerVersion != null) {
        outcome.newer = true;
        ours = true;
      } else if (problem.field != 'header') {
        // A part of a set that cannot be used: damaged, or not of this set.
        outcome.broken = true;
        ours = true;
      }
    }
    final int accepted = texts.length - result.problems.length;
    if (accepted > 0) {
      ours = true;
      for (final String text in texts) {
        try {
          final SetQrGroupKey group = decodeSetQrPart(text).group;
          if (_session.pendingGroups.containsKey(group)) _shownGroup = group;
        } on SetSharingException {
          // Reported above.
        }
      }
    }
    if (!ours && !result.imageLimitReached) outcome.withoutSet++;
    if (result.completed.isNotEmpty) {
      outcome.completed = result.completed.values.first;
    }
    if (mounted) setState(() {});
  }

  /// The one thing the slot says after a pick that did not complete a set.
  String _imagesProblem(AppLocalizations l10n, _ImagesOutcome outcome) {
    final int pending = _session.pendingGroups.length;
    if (outcome.newer) return l10n.importNewer;
    if (outcome.tooBig) return l10n.importImageTooBig;
    if (outcome.broken) return l10n.importPartsBroken;
    if (outcome.dropped) return l10n.importPartsDropped;
    if (outcome.limit) return l10n.importImagesLimit(setQrMaxImages);
    if (pending > 1) return l10n.importPartsMixed;
    if (pending == 0) return l10n.importNoQr;
    return '';
  }

  /// "This file is not an Ink Lab set." and where the check failed.
  static String _invalid(AppLocalizations l10n, String field) =>
      field == 'document' || field.isEmpty
      ? l10n.importFileInvalid
      : '${l10n.importFileInvalid}\n${l10n.importFileField(field)}';

  /// The incomplete set to show: how many cards it has and which are in.
  (int, List<int>)? _shownParts() {
    final Map<SetQrGroupKey, List<int>> pending = _session.pendingGroups;
    if (pending.isEmpty) return null;
    final SetQrGroupKey group = pending.containsKey(_shownGroup)
        ? _shownGroup!
        : pending.keys.last;
    return (group.count, pending[group]!);
  }

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: CustomBarTitle(l10n.customSetImport)),
      body: InkReadableWidth(
        child: SingleChildScrollView(
          key: SetImportPage.pageKey,
          padding: EdgeInsets.fromLTRB(
            InkSpacing.gutter,
            InkSpacing.group,
            InkSpacing.gutter,
            InkSpacing.pageBottomOf(context),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                l10n.importEntryHint,
                style: AppTypography.secondary.copyWith(color: ink.fg2),
              ),
              const SizedBox(height: InkSpacing.block),
              InkListCard(
                children: <Widget>[
                  InkListRow(
                    key: const ValueKey<String>('import-paste-text'),
                    leading: InkIcons.list,
                    label: l10n.importPasteText,
                    subtitle: l10n.importPasteTextHint,
                    chevron: true,
                    onTap: _busy ? null : _paste,
                  ),
                  InkListRow(
                    key: const ValueKey<String>('import-open-file'),
                    leading: InkIcons.download,
                    label: l10n.importOpenFile,
                    subtitle: l10n.importOpenFileHint,
                    chevron: true,
                    onTap: _busy ? null : _openFile,
                  ),
                  InkListRow(
                    key: const ValueKey<String>('import-from-images'),
                    leading: InkIcons.image,
                    label: l10n.importFromImages,
                    subtitle: l10n.importFromImagesHint,
                    chevron: true,
                    onTap: _busy
                        ? null
                        : () => _readImages(PhotoSource.gallery),
                  ),
                  InkListRow(
                    key: const ValueKey<String>('import-take-photo'),
                    leading: InkIcons.camera,
                    label: l10n.importTakePhoto,
                    subtitle: l10n.importTakePhotoHint,
                    chevron: true,
                    onTap: _busy ? null : () => _readImages(PhotoSource.camera),
                  ),
                ],
              ),
              // What went wrong with the file has its slot: two lines, there
              // with or without a problem.
              ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: 40 + InkSpacing.s8,
                ),
                child: Padding(
                  padding: const EdgeInsets.only(top: InkSpacing.s8),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _progress.isNotEmpty ? _progress : _problem,
                      key: const ValueKey<String>('import-entry-problem'),
                      style: AppTypography.secondary.copyWith(
                        color: _progress.isNotEmpty ? ink.fg2 : ink.error,
                      ),
                    ),
                  ),
                ),
              ),
              if (_shownParts() case (final int total, final List<int> read))
                Padding(
                  padding: const EdgeInsets.only(top: InkSpacing.group),
                  child: _PartsPanel(
                    total: total,
                    read: read,
                    onAdd: _busy
                        ? null
                        : () => _readImages(PhotoSource.gallery),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What one pick of images came to.
final class _ImagesOutcome {
  SharedSet? completed;
  int withoutSet = 0;
  bool newer = false;
  bool broken = false;
  bool dropped = false;
  bool limit = false;
  bool tooBig = false;
}

/// The cards of a set being collected: which are in, which are still
/// missing, and a way to add the rest. A card read is a filled tile with a
/// check; a missing one is hatched, as everything not there yet in the app.
class _PartsPanel extends StatelessWidget {
  const _PartsPanel({
    required this.total,
    required this.read,
    required this.onAdd,
  });

  final int total;
  final List<int> read;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    return Container(
      key: const ValueKey<String>('import-parts'),
      padding: const EdgeInsets.all(InkSpacing.cardH),
      decoration: BoxDecoration(
        color: ink.surface,
        borderRadius: InkRadii.cardRadius,
        border: Border.all(color: ink.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Semantics(
            liveRegion: true,
            child: Text(
              l10n.importPartsRead(read.length, total),
              key: const ValueKey<String>('import-parts-read'),
              style: AppTypography.body.copyWith(color: ink.fg),
            ),
          ),
          const SizedBox(height: InkSpacing.s12),
          Wrap(
            spacing: InkSpacing.s8,
            runSpacing: InkSpacing.s8,
            children: <Widget>[
              for (int card = 1; card <= total; card++)
                _PartTile(card: card, read: read.contains(card)),
            ],
          ),
          const SizedBox(height: InkSpacing.block),
          InkButton.secondary(
            key: const ValueKey<String>('import-parts-add'),
            label: l10n.importPartsAdd,
            icon: InkIcons.plus,
            expand: true,
            onPressed: onAdd,
          ),
        ],
      ),
    );
  }
}

class _PartTile extends StatelessWidget {
  const _PartTile({required this.card, required this.read});

  final int card;
  final bool read;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final Widget number = Text(
      '$card',
      style: AppTypography.data.copyWith(color: read ? ink.onAction : ink.fg),
    );
    return Semantics(
      label: read ? l10n.importCardRead(card) : l10n.importCardMissing(card),
      excludeSemantics: true,
      child: SizedBox(
        key: ValueKey<String>('import-part-$card-${read ? 'read' : 'missing'}'),
        width: InkGeometry.target,
        height: InkGeometry.target,
        child: read
            ? DecoratedBox(
                decoration: BoxDecoration(
                  color: ink.action,
                  borderRadius: InkRadii.controlRadius,
                ),
                child: Stack(
                  children: <Widget>[
                    Center(child: number),
                    Positioned(
                      right: InkSpacing.s2,
                      top: InkSpacing.s2,
                      child: InkIcon(
                        InkIcons.check,
                        size: InkGeometry.smallIcon - 4,
                        color: ink.onAction,
                      ),
                    ),
                  ],
                ),
              )
            : CustomSwatch(hex: null, child: Center(child: number)),
      ),
    );
  }
}
