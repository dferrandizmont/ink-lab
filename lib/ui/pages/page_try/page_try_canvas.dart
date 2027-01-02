import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../core/line_art/line_art_engine.dart'
    show PageZone, TileCoordinates, tileSize;
import '../../../core/models.dart';
import '../../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../match/photo_sample_loupe.dart' show photoLoupeRect;
import 'page_try_session.dart';

/// The white the canvas is drawn on, in the light and the dark theme alike.
/// Paper is white, and the colours of the markers are measured on it.
const Color pageTryCanvasWhite = Color(0xFFFFFFFF);

/// The hairline around the page on the canvas, so the white shows on the
/// dark theme too. The `line` colour of the light theme, kept fixed: the
/// canvas does not change with the theme.
const Color pageTryCanvasBorder = Color(0xFFD5D7D1);

/// What the crop dims outside the cut, the dark and the light frame of the
/// cut (a light frame over a dark one reads on any photo). They do not follow
/// the theme: they sit on the photo, not on the app.
const Color pageTryCropScrim = Color(0x99000000);
const Color pageTryCropFrameDark = Color(0xFF000000);
const Color pageTryCropFrameLight = Color(0xFFFFFFFF);

/// The zoom, in logical pixels per pixel of the page, from which pixels are
/// drawn as they are (no filtering); below it the tiles are smoothed.
const double pageTryCrispZoom = 1;

/// The most the page can be zoomed, in logical pixels per pixel of the page.
const double pageTryMaxZoom = 10;

/// Lets the page ask its canvas to fit the whole page again.
final class PageTryCanvasController {
  VoidCallback? _fit;

  /// Zooms out until the whole page is in view.
  void fit() => _fit?.call();
}

/// The page being painted: its tiles at a zoom, moved and zoomed with the
/// fingers. A clean tap paints the zone under it. A long press opens a
/// magnifier: lifted without having moved, it asks [onInspectZone] about the
/// zone under the finger; if the finger slid to aim, the magnifier only
/// closes and nothing is painted or asked.
///
/// A screen reader has one node for the whole page, an adjustable one: it moves
/// from zone to zone in reading order, taps the zone it is on with the tool in
/// use and asks about its marker. The zone it is on is brought into view and
/// outlined.
///
/// Gestures are read straight from the pointers, not through the gesture
/// arena: one finger either taps, drags the page or (held still) opens the
/// magnifier, two fingers pinch and move it. Nothing is drawn over the tiles
/// while the page is at rest, and the tiles are never filtered by colour,
/// blend or opacity: what is on the canvas is the colour of the marker.
class PageTryCanvas extends StatefulWidget {
  const PageTryCanvas({
    super.key,
    required this.session,
    this.controller,
    this.onInspectZone,
    this.semanticLabel,
    this.semanticHint,
    this.nameDisplay = NameDisplayMode.newOnly,
  });

  final PageTrySession session;
  final PageTryCanvasController? controller;

  /// Called with the pixel of the page where a long press was lifted without
  /// the finger having slid (the page decides if the zone has a marker).
  final void Function(int x, int y)? onInspectZone;
  final String? semanticLabel;

  /// The hint while the zones of the page are not ready to be walked.
  final String? semanticHint;

  /// How a screen reader is told the code and name of a marker.
  final NameDisplayMode nameDisplay;

  @override
  State<PageTryCanvas> createState() => PageTryCanvasState();
}

class PageTryCanvasState extends State<PageTryCanvas> {
  final Map<int, Offset> _pointers = <int, Offset>{};
  Size _viewport = Size.zero;
  double _scale = 1;
  Offset _offset = Offset.zero;
  bool _fitted = true;
  int _fittedPageWidth = 0, _fittedPageHeight = 0;

  // One finger.
  int? _primary;
  Offset _downAt = Offset.zero;
  bool _moved = false;
  Timer? _hold;
  bool _loupe = false;

  /// Whether the finger slid, with the magnifier open, farther than a hand
  /// shakes: the long press was for aiming, not for asking.
  bool _aimed = false;
  Offset _finger = Offset.zero;

  // Two fingers.
  double _pinchDistance = 1;
  double _pinchScale = 1;
  Offset _pinchAnchor = Offset.zero;

  // Screen reader.
  List<PageZone>? _zonesRead;
  int _zone = 0;
  bool _outlined = false;

  /// The zoom now, in logical pixels per pixel of the page.
  double get zoom => _scale;

  /// Where the top-left of the page is, in the canvas.
  Offset get offset => _offset;

  double get _pageWidth => widget.session.pageWidth.toDouble();
  double get _pageHeight => widget.session.pageHeight.toDouble();

  double get _fitScale {
    if (_pageWidth <= 0 || _pageHeight <= 0 || _viewport.isEmpty) return 1;
    return math.min(
      _viewport.width / _pageWidth,
      _viewport.height / _pageHeight,
    );
  }

  @override
  void initState() {
    super.initState();
    widget.controller?._fit = fit;
    SemanticsBinding.instance.addSemanticsEnabledListener(_semanticsChanged);
  }

  @override
  void didUpdateWidget(PageTryCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._fit = null;
      widget.controller?._fit = fit;
    }
  }

  @override
  void dispose() {
    widget.controller?._fit = null;
    SemanticsBinding.instance.removeSemanticsEnabledListener(_semanticsChanged);
    _hold?.cancel();
    super.dispose();
  }

  /// Zooms out until the whole page is in view.
  void fit() {
    setState(() {
      _fitted = true;
      _applyFit();
    });
  }

  void _applyFit() {
    _scale = _fitScale;
    _offset = _clamp(Offset.zero, _scale);
    _fittedPageWidth = widget.session.pageWidth;
    _fittedPageHeight = widget.session.pageHeight;
  }

  Offset _clamp(Offset offset, double scale) {
    final double w = _pageWidth * scale, h = _pageHeight * scale;
    final double x = w <= _viewport.width
        ? (_viewport.width - w) / 2
        : offset.dx.clamp(_viewport.width - w, 0.0);
    final double y = h <= _viewport.height
        ? (_viewport.height - h) / 2
        : offset.dy.clamp(_viewport.height - h, 0.0);
    return Offset(x, y);
  }

  double _clampScale(double scale) =>
      scale.clamp(_fitScale, math.max(_fitScale, pageTryMaxZoom)).toDouble();

  /// Zooms by [ratio] keeping the point [focal] (in the canvas) still.
  void _zoomAbout(Offset focal, double ratio) {
    final double next = _clampScale(_scale * ratio);
    final Offset anchor = (focal - _offset) / _scale;
    setState(() {
      _fitted = false;
      _scale = next;
      _offset = _clamp(focal - anchor * next, next);
    });
  }

  // ---------------------------------------------------------------------------
  // Screen reader
  // ---------------------------------------------------------------------------

  void _semanticsChanged() {
    if (!mounted) return;
    setState(() {
      if (!SemanticsBinding.instance.semanticsEnabled) _outlined = false;
    });
  }

  /// Goes to the zone [index] of the reading order, held within its ends.
  void _readZone(int index) {
    final List<PageZone>? zones = widget.session.zones;
    if (zones == null || zones.isEmpty) return;
    setState(() {
      _zone = index.clamp(0, zones.length - 1);
      _outlined = true;
      _reveal(zones[_zone]);
    });
  }

  /// Moves the page so the point of [zone] is in view, if it is not.
  void _reveal(PageZone zone) {
    final Offset point = Offset(zone.x + 0.5, zone.y + 0.5) * _scale;
    if ((Offset.zero & _viewport).contains(_offset + point)) return;
    _fitted = false;
    _offset = _clamp(_viewport.center(Offset.zero) - point, _scale);
  }

  /// Does to [zone] what a tap on it does.
  void _tapZone(PageZone zone) {
    _readZone(_zone);
    final PageTrySession session = widget.session;
    if (session.tool != PageTryTool.erase && session.selected == null) {
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          context.l10n.pageTryNoColor,
          Directionality.of(context),
        ),
      );
      return;
    }
    unawaited(session.tapAt(zone.x, zone.y));
  }

  /// Where the zone [index] of [zones] is and what colour it has, in words.
  String _describe(List<PageZone> zones, int index) {
    const List<String> places = <String>[
      'topLeft',
      'topCentre',
      'topRight',
      'middleLeft',
      'middleCentre',
      'middleRight',
      'bottomLeft',
      'bottomCentre',
      'bottomRight',
    ];
    final AppLocalizations t = context.l10n;
    final PageZone zone = zones[index];
    final int column = zone.x * 3 ~/ widget.session.pageWidth;
    final int row = zone.y * 3 ~/ widget.session.pageHeight;
    final ({MarkerColor? marker})? paint = widget.session.paintOfZone(
      zone.zone,
    );
    final MarkerColor? marker = paint?.marker;
    final String colour = paint == null
        ? t.pageTryZoneUnpainted
        : marker == null
        ? t.pageTryZoneMarkerUnknown
        : '${marker.displayCode(widget.nameDisplay)}, '
              '${marker.displayName(widget.nameDisplay)}';
    return t.pageTryZoneValue(
      index + 1,
      zones.length,
      t.pageTryZonePlace(places[row * 3 + column]),
      colour,
    );
  }

  /// The one node of the page; [zones] is `null` while there is nothing to walk.
  Widget _semantics(List<PageZone>? zones, {required Widget child}) {
    if (zones == null) {
      return Semantics(
        container: true,
        label: widget.semanticLabel,
        hint: widget.semanticHint,
        image: true,
        child: child,
      );
    }
    final AppLocalizations t = context.l10n;
    final PageZone zone = zones[_zone];
    final void Function(int x, int y)? inspect = widget.onInspectZone;
    final bool next = _zone + 1 < zones.length;
    final bool previous = _zone > 0;
    return Semantics(
      container: true,
      label: widget.semanticLabel,
      hint: t.pageTryCanvasZonesHint,
      image: true,
      value: _describe(zones, _zone),
      increasedValue: next ? _describe(zones, _zone + 1) : null,
      decreasedValue: previous ? _describe(zones, _zone - 1) : null,
      onIncrease: next ? () => _readZone(_zone + 1) : null,
      onDecrease: previous ? () => _readZone(_zone - 1) : null,
      onTap: () => _tapZone(zone),
      customSemanticsActions: <CustomSemanticsAction, VoidCallback>{
        if (inspect != null && widget.session.paintOfZone(zone.zone) != null)
          CustomSemanticsAction(label: t.pageTryZoneMarkerTitle): () =>
              inspect(zone.x, zone.y),
        if (zones.length > 10 && next)
          CustomSemanticsAction(label: t.pageTryZonesForwardTen): () =>
              _readZone(_zone + 10),
        if (zones.length > 10 && previous)
          CustomSemanticsAction(label: t.pageTryZonesBackTen): () =>
              _readZone(_zone - 10),
      },
      child: child,
    );
  }

  // ---------------------------------------------------------------------------
  // Pointers
  // ---------------------------------------------------------------------------

  void _down(PointerDownEvent event) {
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 1) {
      _primary = event.pointer;
      _downAt = event.localPosition;
      _finger = event.localPosition;
      _moved = false;
      _loupe = false;
      _aimed = false;
      _hold?.cancel();
      _hold = Timer(kLongPressTimeout, _openLoupe);
    } else if (_pointers.length == 2) {
      _hold?.cancel();
      _closeLoupe();
      _moved = true;
      final List<Offset> points = _pointers.values.toList();
      _pinchDistance = math.max(1, (points[0] - points[1]).distance);
      _pinchScale = _scale;
      final Offset focal = (points[0] + points[1]) / 2;
      _pinchAnchor = (focal - _offset) / _scale;
    }
  }

  void _openLoupe() {
    if (_pointers.length != 1 || _moved || !mounted) return;
    if (_pageAt(_finger) == null) return;
    setState(() => _loupe = true);
  }

  void _closeLoupe() {
    if (_loupe && mounted) setState(() => _loupe = false);
    _loupe = false;
  }

  void _move(PointerMoveEvent event) {
    final Offset? before = _pointers[event.pointer];
    if (before == null) return;
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length >= 2) {
      final List<Offset> points = _pointers.values.take(2).toList();
      final double distance = math.max(1, (points[0] - points[1]).distance);
      final Offset focal = (points[0] + points[1]) / 2;
      final double next = _clampScale(_pinchScale * distance / _pinchDistance);
      setState(() {
        _fitted = false;
        _scale = next;
        _offset = _clamp(focal - _pinchAnchor * next, next);
      });
      return;
    }
    if (event.pointer != _primary) return;
    _finger = event.localPosition;
    if (_loupe) {
      if ((event.localPosition - _downAt).distance > kTouchSlop) _aimed = true;
      setState(() {});
      return;
    }
    if (!_moved && (event.localPosition - _downAt).distance > kTouchSlop / 2) {
      _moved = true;
      _hold?.cancel();
    }
    if (_moved) {
      setState(() {
        _fitted = false;
        _offset = _clamp(_offset + event.localDelta, _scale);
      });
    }
  }

  void _up(PointerUpEvent event) {
    final bool wasPrimary = event.pointer == _primary;
    _pointers.remove(event.pointer);
    _hold?.cancel();
    if (wasPrimary && _pointers.isEmpty) {
      final Offset at = event.localPosition;
      if (!_loupe && !_moved) {
        _paint(at);
      } else if (_loupe && !_aimed) {
        _inspect(at);
      }
      _primary = null;
    } else if (_pointers.isEmpty) {
      _primary = null;
    } else if (_pointers.length == 1) {
      // One finger of a pinch is left: it only moves the page.
      _primary = _pointers.keys.first;
      _moved = true;
    }
    _closeLoupe();
  }

  void _cancel(PointerCancelEvent event) {
    _pointers.remove(event.pointer);
    _hold?.cancel();
    _closeLoupe();
    if (_pointers.isEmpty) _primary = null;
  }

  void _signal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (
      PointerSignalEvent e,
    ) {
      final PointerScrollEvent scroll = e as PointerScrollEvent;
      _zoomAbout(scroll.localPosition, math.exp(-scroll.scrollDelta.dy / 300));
    });
  }

  /// The pixel of the page under [local], or `null` outside it.
  ({int x, int y})? _pageAt(Offset local) {
    final Offset page = (local - _offset) / _scale;
    final int x = page.dx.floor(), y = page.dy.floor();
    if (x < 0 || y < 0 || x >= _pageWidth || y >= _pageHeight) return null;
    return (x: x, y: y);
  }

  void _paint(Offset local) {
    final ({int x, int y})? pixel = _pageAt(local);
    if (pixel == null) return;
    unawaited(widget.session.tapAt(pixel.x, pixel.y));
  }

  void _inspect(Offset local) {
    final ({int x, int y})? pixel = _pageAt(local);
    if (pixel == null) return;
    widget.onInspectZone?.call(pixel.x, pixel.y);
  }

  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final PageTrySession session = widget.session;
    final InkColors ink = InkColors.of(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size size = constraints.biggest;
        if (size != _viewport ||
            _fittedPageWidth != session.pageWidth ||
            _fittedPageHeight != session.pageHeight) {
          _viewport = size;
          if (_fitted ||
              _fittedPageWidth != session.pageWidth ||
              _fittedPageHeight != session.pageHeight) {
            _fitted = true;
            _applyFit();
          } else {
            _scale = _clampScale(_scale);
            _offset = _clamp(_offset, _scale);
          }
        }
        // The zones are only worked out for someone who has them read.
        final bool reading = SemanticsBinding.instance.semanticsEnabled;
        if (reading && session.zones == null) unawaited(session.loadZones());
        if (!identical(session.zones, _zonesRead)) {
          _zonesRead = session.zones;
          _zone = 0;
          _outlined = false;
        }
        final List<PageZone>? zones =
            reading && (_zonesRead?.isNotEmpty ?? false) ? _zonesRead : null;
        return _semantics(
          zones,
          child: ClipRect(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _cancel,
              onPointerSignal: _signal,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  RepaintBoundary(
                    key: const ValueKey<String>('page-try-canvas'),
                    child: CustomPaint(
                      painter: _TilesPainter(
                        session: session,
                        scale: _scale,
                        offset: _offset,
                      ),
                    ),
                  ),
                  if (session.loadingTiles)
                    const Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      child: ExcludeSemantics(
                        child: LinearProgressIndicator(minHeight: 2),
                      ),
                    ),
                  if (zones != null && _outlined) _zoneOutline(zones[_zone]),
                  if (_loupe) _loupeOverlay(ink, size),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _zoneOutline(PageZone zone) => IgnorePointer(
    child: CustomPaint(
      key: const ValueKey<String>('page-try-zone-outline'),
      painter: _OutlinePainter(
        Rect.fromLTRB(
          _offset.dx + zone.bounds.minX * _scale,
          _offset.dy + zone.bounds.minY * _scale,
          _offset.dx + (zone.bounds.maxX + 1) * _scale,
          _offset.dy + (zone.bounds.maxY + 1) * _scale,
        ),
      ),
    ),
  );

  Widget _loupeOverlay(InkColors ink, Size size) {
    final Rect rect = photoLoupeRect(_finger, Offset.zero & size);
    final Offset page = (_finger - _offset) / _scale;
    return Positioned.fromRect(
      rect: rect,
      child: IgnorePointer(
        child: DecoratedBox(
          key: const ValueKey<String>('page-try-loupe'),
          decoration: const BoxDecoration(
            color: pageTryCanvasWhite,
            borderRadius: InkRadii.cardRadius,
          ),
          child: ClipRRect(
            borderRadius: InkRadii.cardRadius,
            child: CustomPaint(
              painter: _LoupePainter(
                session: widget.session,
                centre: page,
                scale: (_scale * 4).clamp(2.0, 12.0),
                halo: ink.surface,
                mark: ink.fg,
                edge: ink.line,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Draws the tiles of [session] under [transform], pixel for pixel when
/// [crisp], smoothed only to zoom out.
void _paintTiles(
  Canvas canvas,
  PageTrySession session,
  Rect visible,
  bool crisp,
) {
  final Paint paint = Paint()
    ..isAntiAlias = false
    ..filterQuality = crisp ? FilterQuality.none : FilterQuality.medium;
  for (final MapEntry<TileCoordinates, ui.Image> tile
      in session.tiles.entries) {
    final ui.Image image = tile.value;
    final Rect destination = Rect.fromLTWH(
      (tile.key.x * tileSize).toDouble(),
      (tile.key.y * tileSize).toDouble(),
      image.width.toDouble(),
      image.height.toDouble(),
    );
    if (!destination.overlaps(visible)) continue;
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      destination,
      paint,
    );
  }
}

class _TilesPainter extends CustomPainter {
  _TilesPainter({
    required this.session,
    required this.scale,
    required this.offset,
  }) : super(repaint: session);

  final PageTrySession session;
  final double scale;
  final Offset offset;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = pageTryCanvasWhite
        ..isAntiAlias = false,
    );
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.scale(scale);
    final Rect visible = Rect.fromLTWH(
      -offset.dx / scale,
      -offset.dy / scale,
      size.width / scale,
      size.height / scale,
    );
    _paintTiles(canvas, session, visible, scale >= pageTryCrispZoom);
    // The edge of the page, just outside it, so it shows on the white.
    canvas.drawRect(
      Rect.fromLTWH(
        0,
        0,
        session.pageWidth.toDouble(),
        session.pageHeight.toDouble(),
      ).inflate(0.5 / scale),
      Paint()
        ..color = pageTryCanvasBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1 / scale,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TilesPainter old) =>
      scale != old.scale || offset != old.offset || session != old.session;
}

/// A thin dark line over a light one around the zone a screen reader is on.
class _OutlinePainter extends CustomPainter {
  _OutlinePainter(this.rect);

  final Rect rect;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()..style = PaintingStyle.stroke;
    canvas.drawRect(
      rect,
      paint
        ..color = pageTryCropFrameLight
        ..strokeWidth = 4,
    );
    canvas.drawRect(
      rect,
      paint
        ..color = pageTryCropFrameDark
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_OutlinePainter old) => rect != old.rect;
}

class _LoupePainter extends CustomPainter {
  _LoupePainter({
    required this.session,
    required this.centre,
    required this.scale,
    required this.halo,
    required this.mark,
    required this.edge,
  }) : super(repaint: session);

  final PageTrySession session;
  final Offset centre;
  final double scale;
  final Color halo;
  final Color mark;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset middle = size.center(Offset.zero);
    canvas.drawRect(Offset.zero & size, Paint()..color = pageTryCanvasWhite);
    canvas.save();
    canvas.translate(middle.dx, middle.dy);
    canvas.scale(scale);
    canvas.translate(-centre.dx, -centre.dy);
    final Rect visible = Rect.fromCenter(
      center: centre,
      width: size.width / scale,
      height: size.height / scale,
    );
    _paintTiles(canvas, session, visible, true);
    canvas.restore();
    // The pixel that will be painted, marked with a halo that reads on any
    // colour.
    final Path marks = Path();
    for (final Offset direction in const <Offset>[
      Offset(1, 0),
      Offset(-1, 0),
      Offset(0, 1),
      Offset(0, -1),
    ]) {
      final Offset start = middle + direction * 5;
      final Offset end = middle + direction * 14;
      marks.moveTo(start.dx, start.dy);
      marks.lineTo(end.dx, end.dy);
    }
    canvas.drawPath(
      marks,
      Paint()
        ..color = halo
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.drawPath(
      marks,
      Paint()
        ..color = mark
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).deflate(0.5),
        const Radius.circular(InkRadii.card),
      ),
      Paint()
        ..color = edge
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_LoupePainter old) =>
      centre != old.centre ||
      scale != old.scale ||
      halo != old.halo ||
      mark != old.mark ||
      edge != old.edge;
}
