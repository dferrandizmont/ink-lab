import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../core/line_art/page_warp.dart' show isConvexPageQuad;
import '../../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../match/photo_sample_loupe.dart' show photoLoupeRect;
import 'page_try_canvas.dart'
    show pageTryCropFrameDark, pageTryCropFrameLight, pageTryCropScrim;
import 'page_try_crop.dart';

/// Space kept around the photo so a corner on its edge can still be grabbed
/// and drawn whole.
const double pageTryCropMargin = 22;

/// Half the side of the square that grabs a corner (a 48 dp target).
const double _grabReach = 24;

/// The shortest side the cut may have, in logical pixels.
const double _minSide = 24;

/// How much the loupe magnifies what is on screen.
const double _loupeZoom = 2.5;

/// The share of the photo a corner moves per accessibility action.
const double _nudge = 0.02;

/// Where corner [index] of [corners] ends up when it is dragged to [target]
/// (both normalized to the turned photo; [size] is the photo on screen, so
/// that lengths are in logical pixels).
///
/// The corner stays on the photo. When [target] would make the cut concave or
/// a side shorter than [_minSide], the corner stops where it last was valid
/// along the way, and slides along that limit if the finger moves along it, so
/// the handle never sticks while the finger is still going somewhere.
List<Offset> movePageTryCorner(
  List<Offset> corners,
  int index,
  Offset target,
  Size size,
) {
  final goal = Offset(target.dx.clamp(0.0, 1.0), target.dy.clamp(0.0, 1.0));
  final start = corners[index];

  List<Offset> with_(Offset p) => [
    for (var i = 0; i < corners.length; i++) i == index ? p : corners[i],
  ];

  // A start that is not acceptable already (a tiny photo) must not trap the
  // corner: only convexity is asked of it.
  final startLong = _sidesLongEnough(with_(start), size);
  bool valid(Offset p) {
    final quad = with_(p);
    return _isConvex(quad, size) &&
        (!startLong || _sidesLongEnough(quad, size));
  }

  Offset slide(Offset to) {
    if (valid(to)) return to;
    var low = 0.0, high = 1.0;
    for (var i = 0; i < 12; i++) {
      final mid = (low + high) / 2;
      if (valid(Offset.lerp(start, to, mid)!)) {
        low = mid;
      } else {
        high = mid;
      }
    }
    return Offset.lerp(start, to, low)!;
  }

  var best = slide(goal);
  for (final along in [Offset(goal.dx, start.dy), Offset(start.dx, goal.dy)]) {
    final candidate = slide(along);
    if ((candidate - goal).distanceSquared < (best - goal).distanceSquared) {
      best = candidate;
    }
  }
  return with_(best);
}

bool _isConvex(List<Offset> corners, Size size) => isConvexPageQuad([
  for (final p in corners) math.Point(p.dx * size.width, p.dy * size.height),
]);

bool _sidesLongEnough(List<Offset> corners, Size size) {
  for (var i = 0; i < 4; i++) {
    final a = corners[i], b = corners[(i + 1) % 4];
    final side = Offset(
      (a.dx - b.dx) * size.width,
      (a.dy - b.dy) * size.height,
    );
    if (side.distance < _minSide) return false;
  }
  return true;
}

/// The turned photo, a dim scrim outside the cut and four corners that follow
/// the finger. While a corner is held a round loupe shows the photo around it,
/// on the side the finger does not cover.
class PageTryCropView extends StatefulWidget {
  const PageTryCropView({
    super.key,
    required this.photo,
    required this.crop,
    required this.onChanged,
    required this.semanticLabel,
    this.onDragStarted,
    this.onDragEnded,
  });

  final ui.Image photo;
  final PageTryCrop crop;
  final ValueChanged<PageTryCrop> onChanged;
  final String semanticLabel;
  final VoidCallback? onDragStarted;

  /// Called when the finger lets go of a corner.
  final VoidCallback? onDragEnded;

  @override
  State<PageTryCropView> createState() => _PageTryCropViewState();
}

class _PageTryCropViewState extends State<PageTryCropView> {
  int? _active;
  int? _pointer;

  /// The finger minus the corner it holds when it landed: the corner keeps
  /// that distance, so it never jumps under the finger.
  Offset _grab = Offset.zero;
  Offset _finger = Offset.zero;

  // The photo on screen, from the last layout.
  Rect _rect = Rect.zero;

  void _down(PointerDownEvent event, List<Offset> corners) {
    if (_pointer != null) return;
    int? nearest;
    var best = double.infinity;
    for (var i = 0; i < corners.length; i++) {
      final delta = event.localPosition - corners[i];
      if (delta.dx.abs() > _grabReach || delta.dy.abs() > _grabReach) continue;
      if (delta.distanceSquared >= best) continue;
      best = delta.distanceSquared;
      nearest = i;
    }
    if (nearest == null) return;
    widget.onDragStarted?.call();
    setState(() {
      _pointer = event.pointer;
      _active = nearest;
      _grab = event.localPosition - corners[nearest!];
      _finger = event.localPosition;
    });
  }

  void _move(PointerMoveEvent event) {
    final active = _active;
    if (event.pointer != _pointer || active == null || _rect.isEmpty) return;
    final wanted = event.localPosition - _grab - _rect.topLeft;
    _moveTo(active, Offset(wanted.dx / _rect.width, wanted.dy / _rect.height));
    setState(() => _finger = event.localPosition);
  }

  void _up(PointerEvent event) {
    if (event.pointer != _pointer) return;
    setState(() {
      _pointer = null;
      _active = null;
    });
    widget.onDragEnded?.call();
  }

  void _moveTo(int index, Offset target) {
    final corners = widget.crop.corners;
    final next = movePageTryCorner(corners, index, target, _rect.size);
    if (listEquals(next, corners)) return;
    widget.onChanged(
      PageTryCrop(
        quarterTurns: widget.crop.quarterTurns,
        corners: List.unmodifiable(next),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ink = InkColors.of(context);
    final t = context.l10n;
    final labels = [
      t.pageTryCropCornerTopLeft,
      t.pageTryCropCornerTopRight,
      t.pageTryCropCornerBottomRight,
      t.pageTryCropCornerBottomLeft,
    ];
    return Semantics(
      label: widget.semanticLabel,
      container: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final area = constraints.biggest;
          final bounds = widget.crop.boundsOf(
            Size(widget.photo.width.toDouble(), widget.photo.height.toDouble()),
          );
          final available = Size(
            math.max(1, area.width - 2 * pageTryCropMargin),
            math.max(1, area.height - 2 * pageTryCropMargin),
          );
          final scale = math.min(
            available.width / bounds.width,
            available.height / bounds.height,
          );
          final rect = Rect.fromCenter(
            center: area.center(Offset.zero),
            width: bounds.width * scale,
            height: bounds.height * scale,
          );
          _rect = rect;
          final corners = [
            for (final p in widget.crop.corners)
              rect.topLeft + Offset(p.dx * rect.width, p.dy * rect.height),
          ];
          final active = _active;
          return SizedBox.fromSize(
            key: const ValueKey<String>('page-try-crop'),
            size: area,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) => _down(e, corners),
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _up,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _CropPainter(
                        photo: widget.photo,
                        radians: widget.crop.radians,
                        scale: scale,
                        photoRect: rect,
                        corners: corners,
                        active: active,
                        line: ink.line,
                      ),
                    ),
                  ),
                  for (var i = 0; i < 4; i++)
                    Positioned(
                      left: corners[i].dx - InkGeometry.target / 2,
                      top: corners[i].dy - InkGeometry.target / 2,
                      width: InkGeometry.target,
                      height: InkGeometry.target,
                      child: IgnorePointer(
                        child: Semantics(
                          label: labels[i],
                          customSemanticsActions: {
                            CustomSemanticsAction(
                              label: t.pageTryCropMoveLeft,
                            ): () => _moveTo(
                              i,
                              widget.crop.corners[i] - const Offset(_nudge, 0),
                            ),
                            CustomSemanticsAction(
                              label: t.pageTryCropMoveRight,
                            ): () => _moveTo(
                              i,
                              widget.crop.corners[i] + const Offset(_nudge, 0),
                            ),
                            CustomSemanticsAction(
                              label: t.pageTryCropMoveUp,
                            ): () => _moveTo(
                              i,
                              widget.crop.corners[i] - const Offset(0, _nudge),
                            ),
                            CustomSemanticsAction(
                              label: t.pageTryCropMoveDown,
                            ): () => _moveTo(
                              i,
                              widget.crop.corners[i] + const Offset(0, _nudge),
                            ),
                          },
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  if (active != null) _loupe(area, bounds, scale, ink, active),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _loupe(
    Size area,
    Size bounds,
    double scale,
    InkColors ink,
    int index,
  ) {
    final rect = photoLoupeRect(_finger, Offset.zero & area);
    return Positioned.fromRect(
      rect: rect,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: CustomPaint(
            key: const ValueKey<String>('page-try-crop-loupe'),
            painter: _CropLoupePainter(
              photo: widget.photo,
              radians: widget.crop.radians,
              bounds: bounds,
              corners: widget.crop.corners,
              index: index,
              zoom: scale * _loupeZoom,
              background: ink.line,
            ),
          ),
        ),
      ),
    );
  }
}

Paint _stroke(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeJoin = StrokeJoin.round
  ..strokeCap = StrokeCap.round;

class _CropPainter extends CustomPainter {
  _CropPainter({
    required this.photo,
    required this.radians,
    required this.scale,
    required this.photoRect,
    required this.corners,
    required this.active,
    required this.line,
  });

  final ui.Image photo;
  final double radians;
  final double scale;
  final Rect photoRect;
  final List<Offset> corners;
  final int? active;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.rotate(radians);
    canvas.translate(-photo.width / 2, -photo.height / 2);
    canvas.drawImage(
      photo,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
    canvas.drawRect(photoRect.inflate(0.5), _stroke(line, 1));

    final cut = Path()..addPolygon(corners, true);
    canvas.drawPath(
      Path()
        ..addRect(photoRect)
        ..addPolygon(corners, true)
        ..fillType = PathFillType.evenOdd,
      Paint()..color = pageTryCropScrim,
    );
    if (active != null) _grid(canvas);
    canvas.drawPath(cut, _stroke(pageTryCropFrameDark, 3));
    canvas.drawPath(cut, _stroke(pageTryCropFrameLight, 1));

    for (var i = 0; i < corners.length; i++) {
      _handle(canvas, corners[i], held: i == active);
    }
  }

  /// Thirds of the cut, to judge whether a straight line stays straight.
  void _grid(Canvas canvas) {
    Offset at(double u, double v) => Offset.lerp(
      Offset.lerp(corners[0], corners[1], u),
      Offset.lerp(corners[3], corners[2], u),
      v,
    )!;
    final path = Path();
    for (final t in const [1 / 3, 2 / 3]) {
      path
        ..moveTo(at(t, 0).dx, at(t, 0).dy)
        ..lineTo(at(t, 1).dx, at(t, 1).dy)
        ..moveTo(at(0, t).dx, at(0, t).dy)
        ..lineTo(at(1, t).dx, at(1, t).dy);
    }
    canvas.drawPath(path, _stroke(const Color(0x66000000), 2));
    canvas.drawPath(path, _stroke(const Color(0xB3FFFFFF), 1));
  }

  /// A ring with a dot at its centre: the corner itself stays visible under
  /// it. Dark outside and light inside, so it reads on any photo. Held, it
  /// grows and fills.
  void _handle(Canvas canvas, Offset at, {required bool held}) {
    final radius = held ? 17.0 : 13.0;
    if (held) {
      canvas.drawCircle(at, radius, Paint()..color = const Color(0x40FFFFFF));
    }
    canvas.drawCircle(at, radius, _stroke(pageTryCropFrameDark, 5));
    canvas.drawCircle(at, radius, _stroke(pageTryCropFrameLight, 2.5));
    canvas.drawCircle(at, 3.5, Paint()..color = pageTryCropFrameDark);
    canvas.drawCircle(at, 2, Paint()..color = pageTryCropFrameLight);
  }

  @override
  bool shouldRepaint(_CropPainter old) =>
      photo != old.photo ||
      radians != old.radians ||
      scale != old.scale ||
      photoRect != old.photoRect ||
      active != old.active ||
      line != old.line ||
      !listEquals(corners, old.corners);
}

/// The photo around one corner, magnified, with the cut drawn over it and a
/// crosshair on the corner.
class _CropLoupePainter extends CustomPainter {
  _CropLoupePainter({
    required this.photo,
    required this.radians,
    required this.bounds,
    required this.corners,
    required this.index,
    required this.zoom,
    required this.background,
  });

  final ui.Image photo;
  final double radians;

  /// The turned photo, in its own pixels.
  final Size bounds;

  /// Normalized to [bounds].
  final List<Offset> corners;
  final int index;

  /// Logical pixels per pixel of the photo.
  final double zoom;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.center(Offset.zero);
    final round = Offset.zero & size;
    canvas.save();
    canvas.clipPath(Path()..addOval(round));
    canvas.drawRect(round, Paint()..color = background);
    canvas.translate(middle.dx, middle.dy);
    canvas.scale(zoom);
    final held = Offset(
      corners[index].dx * bounds.width,
      corners[index].dy * bounds.height,
    );
    canvas.translate(-held.dx, -held.dy);
    canvas.save();
    canvas.translate(bounds.width / 2, bounds.height / 2);
    canvas.rotate(radians);
    canvas.translate(-photo.width / 2, -photo.height / 2);
    canvas.drawImage(
      photo,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
    final cut = Path()
      ..addPolygon([
        for (final p in corners)
          Offset(p.dx * bounds.width, p.dy * bounds.height),
      ], true);
    canvas.drawPath(cut, _stroke(pageTryCropFrameDark, 3 / zoom));
    canvas.drawPath(cut, _stroke(pageTryCropFrameLight, 1 / zoom));
    canvas.restore();

    final marks = Path();
    for (final direction in const [
      Offset(1, 0),
      Offset(-1, 0),
      Offset(0, 1),
      Offset(0, -1),
    ]) {
      marks
        ..moveTo(middle.dx + direction.dx * 5, middle.dy + direction.dy * 5)
        ..lineTo(middle.dx + direction.dx * 16, middle.dy + direction.dy * 16);
    }
    canvas.drawPath(marks, _stroke(pageTryCropFrameDark, 3));
    canvas.drawPath(marks, _stroke(pageTryCropFrameLight, 1));
    final ring = Offset(size.width / 2, size.height / 2);
    canvas.drawCircle(
      ring,
      size.width / 2 - 1.5,
      _stroke(pageTryCropFrameDark, 3),
    );
    canvas.drawCircle(
      ring,
      size.width / 2 - 1.5,
      _stroke(pageTryCropFrameLight, 1.5),
    );
  }

  @override
  bool shouldRepaint(_CropLoupePainter old) =>
      photo != old.photo ||
      radians != old.radians ||
      bounds != old.bounds ||
      index != old.index ||
      zoom != old.zoom ||
      background != old.background ||
      !listEquals(corners, old.corners);
}
