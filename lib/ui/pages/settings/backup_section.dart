import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app_scope.dart';
import '../../../core/backup_reminder.dart';
import '../../../data/data.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/global_rect.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_disclosure.dart';
import 'backup_file_io.dart';
import 'dialogs.dart';
import '../../../l10n/l10n.dart';

/// The export and the import of the user data.
///
/// Renders the block of the "Your data" card; the page owns the group. The
/// backup file is the primary action of the card; the copy by text, without
/// the photos, is folded in a block of its own.
class BackupSection extends StatefulWidget {
  const BackupSection({
    super.key,
    required this.scope,
    this.fileIo = const SystemBackupFileIo(),
    this.now = DateTime.now,
    this.restoreFileOnOpen = false,
  });

  /// The app services.
  final AppScope scope;

  /// The share sheet and the file picker of the backup file (tests inject a
  /// fake).
  final BackupFileIo fileIo;

  /// The clock (tests inject a fixed one): it stamps a saved backup and
  /// decides whether the last one is old.
  final DateTime Function() now;

  /// Starts restoring a backup file as soon as the section is up.
  final bool restoreFileOnOpen;

  @override
  State<BackupSection> createState() => _BackupSectionState();
}

/// What the backup file is busy with. [picking] is the system file picker:
/// nothing is being restored yet.
enum _FileWork { saving, picking, restoring }

class _BackupSectionState extends State<BackupSection> {
  AppScope get scope => widget.scope;

  bool get _incomplete => scope.dataRecovery?.unrecovered.isNotEmpty ?? false;

  @override
  void initState() {
    super.initState();
    if (widget.restoreFileOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _restoreFile();
      });
    }
  }

  /// The backup file work in progress, or `null`. While it runs the two file
  /// buttons are off, so a second tap cannot start a second backup.
  _FileWork? _work;

  /// The save button, for the share popover to point at.
  final GlobalKey _saveButton = GlobalKey();

  /// Whether the copy by text is open. It starts folded: the file is the
  /// backup the app offers first.
  bool _textOpen = false;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final _FileWork? work = _work;
    return Padding(
      padding: InkSpacing.card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Status and explanation first, so the buttons are read as the
          // answer to them: when the last backup was made (and a gentle hint
          // when it is time), then what the file holds and that the key is
          // never in it.
          _lastBackupStatus(l10n, ink),
          const SizedBox(height: InkSpacing.group),
          Text(
            l10n.settingsBackupFileCaption,
            key: const ValueKey<String>('settings-backup-file-caption'),
            style: AppTypography.secondary.copyWith(color: ink.fg2),
          ),
          const SizedBox(height: InkSpacing.block),
          // The same data in a ZIP file, with every photo (diary, swatches,
          // recipes), handed to the share sheet: the primary action of the card.
          KeyedSubtree(
            key: _saveButton,
            child: InkButton(
              key: const ValueKey<String>('settings-backup-file-save'),
              label: l10n.settingsSaveBackupFile,
              expand: true,
              loading: work == _FileWork.saving,
              onPressed: work == null ? _saveFile : null,
            ),
          ),
          const SizedBox(height: InkSpacing.buttonGap),
          InkButton.secondary(
            key: const ValueKey<String>('settings-backup-file-restore'),
            label: l10n.settingsRestoreBackupFile,
            expand: true,
            loading: work == _FileWork.restoring,
            onPressed: work == null ? _restoreFile : null,
          ),
          if (work != null && work != _FileWork.picking) ...<Widget>[
            const SizedBox(height: InkSpacing.group),
            Semantics(
              liveRegion: true,
              child: Text(
                work == _FileWork.saving
                    ? l10n.settingsBackupFileSaving
                    : l10n.settingsBackupFileRestoring,
                key: const ValueKey<String>('settings-backup-file-progress'),
                style: AppTypography.secondary.copyWith(color: ink.fg2),
              ),
            ),
          ],
          // The copy by text: a second way to back up, without the photos.
          InkDisclosure(
            key: const ValueKey<String>('settings-backup-text'),
            title: l10n.settingsBackupTextTitle,
            expanded: _textOpen,
            onToggle: () => setState(() => _textOpen = !_textOpen),
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const SizedBox(height: InkSpacing.group),
                // What the copy holds, and that photos are not part of it.
                Text(
                  l10n.settingsBackupSubtitle,
                  key: const ValueKey<String>('settings-backup-caption'),
                  style: AppTypography.secondary.copyWith(color: ink.fg2),
                ),
                const SizedBox(height: InkSpacing.buttonGap),
                InkButton.secondary(
                  key: const ValueKey<String>('settings-backup-export'),
                  label: l10n.settingsExportBackup,
                  expand: true,
                  onPressed: () => _export(context),
                ),
                const SizedBox(height: InkSpacing.buttonGap),
                InkButton.secondary(
                  key: const ValueKey<String>('settings-backup-import'),
                  label: l10n.settingsImportBackup,
                  expand: true,
                  onPressed: () => _import(context),
                ),
                const SizedBox(height: InkSpacing.group),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// "Last backup: DATE" or "No backup yet", and the hint when the user has
  /// data and the last backup is missing or more than 30 days old.
  Widget _lastBackupStatus(AppLocalizations l10n, InkColors ink) {
    final DateTime? last = scope.settings.lastBackupAt;
    final BackupReminder reminder = BackupReminders.of(
      lastBackup: last,
      now: widget.now(),
      hasData: _hasData,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          last == null
              ? l10n.settingsNoBackupYet
              : l10n.settingsLastBackup(last),
          key: const ValueKey<String>('settings-backup-last'),
          style: AppTypography.secondary.copyWith(color: ink.fg),
        ),
        if (reminder != BackupReminder.none) ...<Widget>[
          const SizedBox(height: InkSpacing.s4),
          Text(
            reminder == BackupReminder.never
                ? l10n.settingsBackupReminderNever
                : l10n.settingsBackupReminderOld,
            key: const ValueKey<String>('settings-backup-reminder'),
            style: AppTypography.secondary.copyWith(color: ink.fg2),
          ),
        ],
      ],
    );
  }

  /// Whether there is something worth a backup: diary entries, saved
  /// palettes, the notes and photos of the user's markers, or custom sets.
  bool get _hasData =>
      scope.artworkDiary.entries.isNotEmpty ||
      scope.blendRecipes.recipes.isNotEmpty ||
      scope.savedPalettes.exportByBrand().isNotEmpty ||
      scope.markerExtras.photoNames.isNotEmpty ||
      scope.markerExtras.notes.isNotEmpty ||
      _hasCustomSets;

  /// Whether the user has custom sets on this device.
  bool get _hasCustomSets =>
      !(scope.customMarkerRepository?.snapshot.isEmpty ?? true);

  /// The question before a restore: [body], and for a backup made before
  /// custom markers, that the user's own stay (spec §5.7.5): their sets,
  /// and what still refers to them when no set is left.
  static String _confirmBody(
    AppLocalizations l10n,
    String body,
    BackupSummary summary,
  ) => summary.legacy ? '$body\n\n${l10n.backupKeepsCustom}' : body;

  /// What an incomplete backup lacks: [photos] photos, and [pages].
  static String _missing(AppLocalizations l10n, int photos, String? pages) =>
      <String>[
        if (photos > 0) l10n.settingsBackupMissingPhotos(photos),
        ?pages,
      ].join(' ');

  /// Asks whether to share a backup that would not give everything back.
  Future<bool> _confirmPartial(AppLocalizations l10n, BackupExport backup) =>
      confirmAction(
        context,
        title: l10n.settingsBackupPartialTitle,
        body: _missing(
          l10n,
          backup.missingPhotos + backup.unreadablePhotos,
          backup.lostPages == 0
              ? null
              : l10n.settingsBackupMissingPages(backup.lostPages),
        ),
        confirmLabel: l10n.settingsBackupPartialShare,
      );

  /// What [archive] lacks and what restoring it takes from this device, or
  /// `null`. The pages lost here matter more than the ones it never had.
  static String? _restoreWarning(
    AppLocalizations l10n,
    BackupInspection archive,
  ) {
    final String text = _missing(
      l10n,
      archive.missingPhotos,
      archive.lostLocalPages > 0
          ? l10n.settingsRestoreLosesPages(archive.lostLocalPages)
          : archive.missingPages > 0
          ? l10n.settingsBackupMissingPages(archive.missingPages)
          : null,
    );
    return text.isEmpty ? null : text;
  }

  /// [done], and how many references to deleted custom markers the restore
  /// left out.
  static String _withDropped(
    AppLocalizations l10n,
    String done,
    BackupSummary summary,
  ) => summary.droppedReferences == 0
      ? done
      : '$done${done.endsWith('.') ? '' : '.'} '
            '${l10n.backupDroppedRefs(summary.droppedReferences)}';

  BackupArchiveService get _archiveService => BackupArchiveService(
    backup: _service,
    photos: scope.artworkDiary.photoStore,
  );

  /// Builds the ZIP with the data and the diary photos and hands it to the
  /// system share sheet.
  Future<void> _saveFile() async {
    final NoticeTarget target = NoticeTarget(context);
    final AppLocalizations l10n = context.l10n;
    setState(() => _work = _FileWork.saving);
    String? message;
    try {
      final BackupExport backup = await _archiveService
          .exportArchiveWithReport();
      if (backup.partial) {
        // Nobody left to ask: an incomplete backup is not shared unasked.
        if (!mounted) return;
        setState(() => _work = null);
        if (!await _confirmPartial(l10n, backup) || !mounted) return;
        setState(() => _work = _FileWork.saving);
      }
      final DateTime stamp = widget.now();
      final bool saved = await widget.fileIo.shareBackup(
        backup.bytes,
        backupFileName(stamp),
        origin: mounted ? globalRectOf(_saveButton.currentContext) : null,
      );
      if (saved) {
        if (_incomplete) {
          message = l10n.settingsBackupDamagedData;
        } else {
          // Partial too, once accepted: what it lacks is not on the device.
          await _rememberBackup(stamp);
        }
      }
    } on BackupArchiveException catch (error) {
      message = backupArchiveMessage(l10n, error);
    } on BackupExportException {
      message = l10n.backupExportFailed;
    } catch (_) {
      message = l10n.settingsBackupFileSaveFailed;
    }
    if (!mounted) return;
    setState(() => _work = null);
    if (message != null && target.isCurrent) showMessage(context, message);
  }

  /// Stores when the backup was made. A store that fails must not turn a
  /// backup that was saved into an error message.
  Future<void> _rememberBackup(DateTime stamp) async {
    try {
      await scope.settings.setLastBackupAt(stamp);
    } catch (_) {
      // The date is a convenience; the file is already safe.
    }
  }

  /// Lets the user pick a backup ZIP, asks to replace the data and restores
  /// it, photos included.
  Future<void> _restoreFile() async {
    final NoticeTarget target = NoticeTarget(context);
    final AppLocalizations l10n = context.l10n;
    setState(() => _work = _FileWork.picking);
    String? problem;
    String? done;
    BackupFilePick? pick;
    BackupInspection? archive;
    bool restoring = false;
    try {
      pick = await widget.fileIo.pickBackup();
      if (pick == null) {
        if (mounted) setState(() => _work = null);
        return;
      }
      if (mounted) setState(() => _work = _FileWork.restoring);
      if (pick.length > BackupArchiveService.defaultMaxArchiveBytes) {
        throw const BackupArchiveException(
          'the file is bigger than a backup may be',
          reason: BackupArchiveReason.tooLarge,
        );
      }
      // The whole archive is read and checked before the question, so the
      // question can say what the restore does and a refused archive is
      // refused before it is asked. What was unpacked is kept for the restore.
      archive = await _archiveService.inspectArchive(await pick.read());
      if (!mounted) return;
      setState(() => _work = null);
      final bool confirmed = await confirmAction(
        context,
        title: l10n.settingsImportConfirmTitle,
        body: <String>[
          _confirmBody(l10n, l10n.settingsRestoreConfirmBody, archive.summary),
          ?_restoreWarning(l10n, archive),
        ].join('\n\n'),
        confirmLabel: l10n.settingsImportConfirm,
      );
      if (!confirmed || !mounted) return;
      scope.reviewPrompt?.markQuiet();
      restoring = true;
      setState(() => _work = _FileWork.restoring);
      final (:omittedPhotos, summary: restored) = await _archiveService
          .importInspected(archive);
      done = _withDropped(
        l10n,
        omittedPhotos == 0
            ? l10n.settingsBackupFileRestored
            : '${l10n.settingsBackupImported}. '
                  '${l10n.settingsBackupPhotosOmitted(omittedPhotos)}',
        restored,
      );
    } on BackupArchiveException catch (error) {
      problem = backupArchiveMessage(l10n, error);
    } on BackupFormatException catch (error) {
      problem = _formatProblem(l10n, error);
    } catch (_) {
      problem = l10n.settingsBackupFileReadFailed;
    } finally {
      archive?.release();
      await pick?.discard();
    }
    if (restoring && problem != null && await _restoreStillPending()) {
      problem = l10n.startupRestoreInterrupted;
    }
    if (!mounted) return;
    setState(() => _work = null);
    if (target.isCurrent) showMessage(context, problem ?? done ?? '');
  }

  Future<bool> _restoreStillPending() async {
    try {
      return await scope.restoreState?.isPending() ?? false;
    } catch (_) {
      return false;
    }
  }

  BackupService get _service => BackupService(
    appSettings: scope.settings,
    savedPalettes: scope.savedPalettes,
    history: scope.matchHistory,
    aiSettings: scope.aiSettings,
    ownColors: scope.ownColors,
    wishlist: scope.wishlist,
    dried: scope.dried,
    artworkDiary: scope.artworkDiary,
    ideaFavorites: scope.ideaFavorites,
    recipes: scope.blendRecipes,
    markerExtras: scope.markerExtras,
    customMarkers: scope.customMarkerRepository,
    customService: scope.customMarkerService,
    wishlistSync: scope.wishlistSync,
    restoreState: scope.restoreState,
    recoveryProtection: scope.recoveryProtection,
  );

  /// The message for a backup document that was refused.
  static String _formatProblem(
    AppLocalizations l10n,
    BackupFormatException error,
  ) => error is BackupInconsistentException
      ? l10n.backupInconsistent
      : l10n.settingsImportFailed(
          error.field == null
              ? error.message
              : '${error.message} (${error.field})',
        );

  Future<void> _export(BuildContext context) async {
    final NoticeTarget target = NoticeTarget(context);
    final String json;
    try {
      json = _service.exportJson(pretty: true);
    } on BackupExportException {
      showMessage(context, context.l10n.backupExportFailed);
      return;
    }
    await Clipboard.setData(ClipboardData(text: json));
    if (!context.mounted || !target.isCurrent) return;
    final l10n = context.l10n;
    showMessage(
      context,
      _incomplete
          ? l10n.settingsBackupDamagedData
          : l10n.settingsBackupExported,
    );
  }

  Future<void> _import(BuildContext context) async {
    final NoticeTarget target = NoticeTarget(context);
    final String? text = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => const _ImportDialog(),
    );
    if (text == null || text.trim().isEmpty) return;
    if (!context.mounted) return;

    final String? problem = _validate(context, text);
    if (problem != null) {
      showMessage(context, problem);
      return;
    }

    // The whole document is read and checked before the question.
    final BackupSummary summary;
    try {
      summary = _service.validateJson(text);
    } on BackupFormatException catch (error) {
      showMessage(context, _formatProblem(context.l10n, error));
      return;
    }

    final bool confirmed = await confirmAction(
      context,
      title: context.l10n.settingsImportConfirmTitle,
      body: _confirmBody(
        context.l10n,
        context.l10n.settingsImportConfirmBody,
        summary,
      ),
      confirmLabel: context.l10n.settingsImportConfirm,
    );
    if (!confirmed || !context.mounted) return;
    scope.reviewPrompt?.markQuiet();

    final BackupSummary restored;
    try {
      restored = await _service.importJson(text);
    } on BackupFormatException catch (error) {
      if (!context.mounted || !target.isCurrent) return;
      showMessage(context, _formatProblem(context.l10n, error));
      return;
    } catch (error) {
      final interrupted = await _restoreStillPending();
      if (!context.mounted || !target.isCurrent) return;
      final l10n = context.l10n;
      showMessage(
        context,
        interrupted
            ? l10n.startupRestoreInterrupted
            : l10n.settingsImportFailed('$error'),
      );
      return;
    }
    if (!context.mounted || !target.isCurrent) return;
    showMessage(
      context,
      _withDropped(context.l10n, context.l10n.settingsBackupImported, restored),
    );
  }

  /// Checks the pasted document before anything is replaced.
  ///
  /// Returns the message to show, or `null` when the document looks like a
  /// backup this build can read.
  String? _validate(BuildContext context, String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      return context.l10n.settingsImportInvalidJson;
    }
    if (decoded is! Map) return context.l10n.settingsImportInvalidDocument;
    // A document without a version is a version 1 document.
    final Object? version =
        decoded[BackupService.versionField] ?? BackupService.legacyVersion;
    if (version is! int) return context.l10n.settingsImportInvalidDocument;
    if (version < 1 || version > BackupService.readableVersion) {
      return context.l10n.settingsImportUnsupportedVersion(version);
    }
    return null;
  }
}

/// The dialog that asks for the backup to import.
class _ImportDialog extends StatefulWidget {
  const _ImportDialog();

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.l10n.settingsImportTitle),
      content: SizedBox(
        width: double.maxFinite,
        child: TextField(
          controller: _controller,
          minLines: 4,
          maxLines: 8,
          decoration: InputDecoration(
            hintText: context.l10n.settingsImportHint,
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.settingsCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(context.l10n.settingsImportConfirm),
        ),
      ],
    );
  }
}

/// The short message for a backup archive that was refused.
///
/// Every [BackupArchiveReason] has its own text; an exception without a
/// reason (the document inside was refused) shows the reason it carries.
String backupArchiveMessage(
  AppLocalizations l10n,
  BackupArchiveException error,
) {
  return switch (error.reason) {
    BackupArchiveReason.notAnArchive => l10n.settingsBackupFileNotZip,
    BackupArchiveReason.tooLarge => l10n.settingsBackupFileTooLarge,
    BackupArchiveReason.entryTooLarge => l10n.settingsBackupFileEntryTooLarge,
    BackupArchiveReason.tooManyEntries ||
    BackupArchiveReason.badEntryName ||
    BackupArchiveReason.duplicateEntry => l10n.settingsBackupFileDamaged,
    BackupArchiveReason.unsupportedFormat => l10n.settingsBackupFileUnsupported,
    BackupArchiveReason.notAPhoto => l10n.settingsBackupFileNotAPhoto,
    BackupArchiveReason.writeFailed => l10n.settingsBackupFileWriteFailed,
    BackupArchiveReason.inconsistent => l10n.backupInconsistent,
    null => l10n.settingsImportFailed(
      error.field == null ? error.message : '${error.message} (${error.field})',
    ),
  };
}
