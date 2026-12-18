import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/custom_marker_codes.dart';
import '../../../core/set_sharing/set_text_format.dart';
import '../../../l10n/l10n.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/ink_button.dart';
import 'custom_import_preview_page.dart';
import 'custom_widgets.dart';

/// "Paste a list" (spec §4.4): a multi-line field for the codes printed on a
/// box (or a set shared as text), and "Check", which parses them and opens the
/// import preview. [setId] is the set the markers join; `null` makes the
/// paste a new set ("Import a set").
class CustomPastePage extends StatefulWidget {
  const CustomPastePage({super.key, this.setId, this.pagesToClose = 2});

  final String? setId;

  /// Pages from this one to the page that opened the paste, counting the
  /// preview: how many close once the markers are in.
  final int pagesToClose;

  /// Key of the page body.
  static const Key pageKey = Key('custom-paste-page');

  /// Pushes the page on the nearest navigator.
  static Future<void> open(
    BuildContext context, {
    String? setId,
    int pagesToClose = 2,
  }) => AppScope.push(
    context,
    CustomPastePage(setId: setId, pagesToClose: pagesToClose),
  );

  @override
  State<CustomPastePage> createState() => _CustomPastePageState();
}

class _CustomPastePageState extends State<CustomPastePage> {
  final TextEditingController _text = TextEditingController();
  bool _newer = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final ParsedMarkerText parsed = parseSetText(_text.text);
    if (parsed.newerVersion != null) {
      setState(() => _newer = true);
      return;
    }
    setState(() => _newer = false);
    await pushCustomPage<void>(
      context,
      CustomImportPreviewPage(
        parsed: parsed,
        setId: widget.setId,
        pagesToClose: widget.pagesToClose,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final bool empty = _text.text.trim().isEmpty;
    return Scaffold(
      appBar: AppBar(
        title: CustomBarTitle(
          widget.setId == null ? l10n.importPasteText : l10n.customPasteList,
        ),
      ),
      // "Check" lives under the scrolling page, in the body: the body shrinks
      // above the keyboard, so the button is never under it (200 pasted
      // lines would otherwise push it there).
      body: Column(
        children: <Widget>[
          Expanded(
            child: InkReadableWidth(
              child: SingleChildScrollView(
                key: CustomPastePage.pageKey,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(
                  InkSpacing.gutter,
                  InkSpacing.group,
                  InkSpacing.gutter,
                  InkSpacing.group,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      l10n.customPasteHelp,
                      style: AppTypography.secondary.copyWith(color: ink.fg2),
                    ),
                    const SizedBox(height: InkSpacing.block),
                    TextField(
                      key: const ValueKey<String>('custom-paste-field'),
                      controller: _text,
                      minLines: 8,
                      maxLines: 14,
                      autocorrect: false,
                      enableSuggestions: false,
                      keyboardType: TextInputType.multiline,
                      style: AppTypography.code.copyWith(color: ink.fg),
                      onChanged: (_) => setState(() => _newer = false),
                      decoration: const InputDecoration(
                        alignLabelWithHint: true,
                        // Examples, not words to translate: codes as printed.
                        hintText:
                            '3572 Incarnadine Pink\n193 Red\nB.O.C Titian',
                      ),
                    ),
                    // The note has its own slot, there with or without a note.
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: 40 + InkSpacing.s8,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(top: InkSpacing.s8),
                        child: Text(
                          _newer ? l10n.importNewer : '',
                          key: const ValueKey<String>('custom-paste-note'),
                          style: AppTypography.secondary.copyWith(
                            color: ink.error,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            // Not InkReadableWidth: Align would fill the whole height.
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: InkLayout.readableWidth,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    InkSpacing.gutter,
                    InkSpacing.group,
                    InkSpacing.gutter,
                    InkSpacing.group,
                  ),
                  child: InkButton(
                    key: const ValueKey<String>('custom-paste-check'),
                    label: l10n.customPasteCheck,
                    expand: true,
                    onPressed: empty ? null : _check,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The name a pasted set starts with: the header's, made free.
String initialImportName(String? headerName) =>
    cutToScalars((headerName ?? '').trim(), customNameMaxLength).trim();
