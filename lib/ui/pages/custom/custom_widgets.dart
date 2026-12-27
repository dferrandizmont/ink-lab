import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/model/custom_marker.dart';
import '../../../data/custom_marker_repository.dart';
import '../../../data/custom_marker_service.dart';
import '../../../l10n/l10n.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/color_swatch_tile.dart';

// Pieces shared by the screens of the custom markers (spec §4): the swatch of
// a marker that may have no colour yet, the strip of a set, the undo notice
// and the sentence of what a delete reaches.

/// The custom services of the app, for the screens that only exist while
/// custom markers are offered. Without them (a scope built for a test that
/// does not need custom markers) the screens cannot be opened.
extension CustomMarkerScope on AppScope {
  CustomMarkerService get customService {
    final CustomMarkerService? service = customMarkerService;
    if (service == null) {
      throw StateError('This app scope has no custom marker service');
    }
    return service;
  }

  CustomMarkerRepository get customRepository {
    final CustomMarkerRepository? repository = customMarkerRepository;
    if (repository == null) {
      throw StateError('This app scope has no custom marker repository');
    }
    return repository;
  }
}

/// Rebuilds [builder] with the custom catalogue every time it changes.
class CustomCatalogBuilder extends StatelessWidget {
  const CustomCatalogBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, CustomCatalog catalog) builder;

  @override
  Widget build(BuildContext context) {
    final CustomMarkerRepository repository = AppScope.of(context)
        .customRepository;
    return StreamBuilder<void>(
      stream: repository.changes,
      builder: (BuildContext context, AsyncSnapshot<void> _) =>
          builder(context, repository.snapshot),
    );
  }
}

/// Pushes [page] on the navigator of [context] with the app scope above it,
/// and gives back what the page pops with.
Future<T?> pushCustomPage<T>(
  BuildContext context,
  Widget page, {
  AppScope? scope,
}) {
  scope ??= context.getInheritedWidgetOfExactType<AppScope>();
  final AppScope? app = scope;
  return Navigator.of(context).push<T>(
    MaterialPageRoute<T>(
      builder: (BuildContext context) => app == null ? page : app.wrap(page),
    ),
  );
}

/// The title of an app bar of the custom screens: scaled down, never cut.
class CustomBarTitle extends StatelessWidget {
  const CustomBarTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: text,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Text(text, maxLines: 1, softWrap: false),
    ),
  );
}

/// The swatch of a custom marker: its colour with the edge rule, or a hatched
/// tile while it has none.
class CustomSwatch extends StatelessWidget {
  const CustomSwatch({
    super.key,
    required this.hex,
    this.size = InkGeometry.target,
    this.width,
    this.radius = InkRadii.control,
    this.child,
  });

  /// `rrggbb`, or `null` for a marker without colour.
  final String? hex;
  final double size;

  /// Wider than [size] (a strip); `null` is a square.
  final double? width;
  final double radius;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final String? value = hex;
    if (value != null) {
      return SwatchBlock(
        hex: value,
        width: width ?? size,
        height: size,
        radius: radius,
        child: child,
      );
    }
    final InkColors ink = InkColors.of(context);
    return Container(
      width: width ?? size,
      height: size,
      decoration: BoxDecoration(
        color: ink.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: ink.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: CustomPaint(
        painter: HatchPainter(
          color: ink.strong.withValues(alpha: InkOpacity.hatch),
        ),
        child: child,
      ),
    );
  }
}

/// Diagonal hairlines: what stands for "no colour yet".
class HatchPainter extends CustomPainter {
  const HatchPainter({required this.color, this.gap = 6});

  final Color color;
  final double gap;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color
      ..strokeWidth = InkGeometry.border;
    for (double x = -size.height; x < size.width; x += gap) {
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x + size.height, 0),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(HatchPainter old) => old.color != color || old.gap != gap;
}

/// The first pigments of a set side by side, as a 36 high strip; hatched when
/// the set has no pigments.
class CustomSetStrip extends StatelessWidget {
  const CustomSetStrip({
    super.key,
    required this.set,
    required this.catalog,
    this.width = 56,
    this.segments = 4,
  });

  final CustomMarkerSet set;
  final CustomCatalog catalog;
  final double width;
  final int segments;

  @override
  Widget build(BuildContext context) {
    final List<String> colours = <String>[
      for (final String code in set.codes)
        if (catalog.markers[code] case final CustomMarker m when m.isPigment)
          m.hex!,
    ].take(segments).toList(growable: false);
    if (colours.isEmpty) {
      return CustomSwatch(hex: null, size: InkGeometry.swatchRow, width: width);
    }
    final InkColors ink = InkColors.of(context);
    return Container(
      width: width,
      height: InkGeometry.swatchRow,
      decoration: BoxDecoration(
        borderRadius: InkRadii.controlRadius,
        border: Border.all(color: ink.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        // The segments fill the strip's height.
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (final String hex in colours)
            Expanded(child: ColoredBox(color: swatchColor(hex))),
        ],
      ),
    );
  }
}

/// What a delete reaches, as one sentence ("In 2 palettes and 1 diary
/// entry; they keep their other markers."), or `null` when it reaches
/// nothing that history keeps.
String? customUsesText(AppLocalizations l10n, CustomUsage usage) {
  final List<String> parts = <String>[
    if (usage.palettes > 0) l10n.customUsesPalettes(usage.palettes),
    if (usage.diaryEntries > 0) l10n.customUsesEntries(usage.diaryEntries),
    if (usage.recipes > 0) l10n.customUsesRecipes(usage.recipes),
  ];
  if (parts.isEmpty) return null;
  final String list = switch (parts.length) {
    1 => parts[0],
    2 => l10n.customListTwo(parts[0], parts[1]),
    _ => l10n.customListThree(parts[0], parts[1], parts[2]),
  };
  return l10n.customUsesSentence(list);
}

/// The Undo notice on screen, if any.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _undoNotice;
ScaffoldMessengerState? _undoMessenger;

/// Closes the Undo notice on screen without undoing (the operation is let
/// go, as when its time runs out).
void hideCustomUndoNotice() {
  final ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? shown =
      _undoNotice;
  final ScaffoldMessengerState? messenger = _undoMessenger;
  _undoNotice = null;
  _undoMessenger = null;
  // A messenger that is gone took its notice with it.
  if (shown != null && (messenger?.mounted ?? false)) shown.close();
}

/// Closes the Undo notice when another page opens: the notice belongs to the
/// page that raised it, and on the next one it would sit over that page's
/// buttons (a tap meant for "Read a page" would press Undo). Sheets, menus
/// and dialogs do not count. Add it to the app's `navigatorObservers`.
class CustomUndoNoticeObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute<dynamic>) hideCustomUndoNotice();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute is PageRoute<dynamic>) hideCustomUndoNotice();
  }
}

/// Shows [message] with an Undo button on [messenger]. The Undo lasts as long
/// as the notice: it closes early when something it touched changes, and when
/// it closes without Undo the operation is let go (a detached photo is
/// deleted). Take the messenger (and the label) before awaiting: the page that
/// asked may be gone when the notice shows.
void showCustomUndoNotice(
  ScaffoldMessengerState messenger,
  CustomMarkerService service, {
  required String message,
  required String undoLabel,
  required CustomUndo undo,
  VoidCallback? onUndone,
}) {
  messenger.hideCurrentSnackBar();
  final ScaffoldFeatureController<SnackBar, SnackBarClosedReason> shown =
      messenger.showSnackBar(
        SnackBar(
          content: Text(message),
          duration: InkMotion.undoSnack,
          // A SnackBar with an action persists by default: this one must close
          // after its duration like the app's other notices.
          persist: false,
          action: SnackBarAction(label: undoLabel, onPressed: () {}),
        ),
      );
  _undoNotice = shown;
  _undoMessenger = messenger;
  final StreamSubscription<void> expiry = service.watchExpiry(undo).listen((_) {
    shown.close();
  });
  unawaited(
    shown.closed.then((SnackBarClosedReason reason) async {
      if (identical(_undoNotice, shown)) _undoNotice = null;
      await expiry.cancel();
      if (reason == SnackBarClosedReason.action) {
        if (await service.undo(undo)) onUndone?.call();
      } else {
        await service.discard(undo);
      }
    }),
  );
}

/// Two buttons of one action row: side by side while the longest label of
/// any language fits half the width, one above the other otherwise. It decides
/// from every language, so the layout never changes with the language chosen;
/// the buttons are the same size with or without what they act on.
class CustomButtonPair extends StatelessWidget {
  const CustomButtonPair({
    super.key,
    required this.first,
    required this.second,
    required this.firstLabels,
    required this.secondLabels,
  });

  final Widget first;
  final Widget second;

  /// The label of [first] in every language of the app (and likewise
  /// [secondLabels]).
  final List<String> firstLabels;
  final List<String> secondLabels;

  /// Widest label of [labels] as a button draws it, with its padding.
  static double _need(BuildContext context, List<String> labels) {
    double widest = 0;
    for (final String label in labels) {
      final TextPainter painter = TextPainter(
        text: TextSpan(text: label, style: AppTypography.button),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      widest = widest < painter.width ? painter.width : widest;
      painter.dispose();
    }
    // 16 of padding each side and the border.
    return widest + 2 * InkSpacing.gutter + 2 * InkGeometry.border;
  }

  @override
  Widget build(BuildContext context) {
    final double need = _need(context, <String>[
      ...firstLabels,
      ...secondLabels,
    ]);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool sideBySide =
            2 * need + InkSpacing.buttonGap <= constraints.maxWidth;
        if (sideBySide) {
          return Row(
            children: <Widget>[
              Expanded(child: first),
              const SizedBox(width: InkSpacing.buttonGap),
              Expanded(child: second),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            first,
            const SizedBox(height: InkSpacing.buttonGap),
            second,
          ],
        );
      },
    );
  }
}

/// [label] in every language of the app.
List<String> allLanguages(String Function(AppLocalizations) label) => <String>[
  for (final Locale locale in AppLocalizations.supportedLocales)
    label(lookupAppLocalizations(locale)),
];
