import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../../core/chart_reading/chart_reader.dart';
import '../../../../core/line_art/page_warp.dart';
import '../../../../core/model/custom_marker.dart';
import '../../../../data/custom_marker_service.dart';

/// One box of a page being reviewed: what the reader found, and what the
/// person did with it since (ticked it, read it again).
final class ChartReviewRow {
  ChartReviewRow(this.reading)
    : hex = reading.hex,
      status = reading.status,
      reason = reading.reason,
      ticked = reading.useByDefault;

  final ChartBoxReading reading;

  /// The colour that would be saved (`rrggbb`), `null` outside the photo.
  String? hex;

  /// What the box is now: [ChartBoxStatus.ready] after a re-read.
  ChartBoxStatus status;
  ChartBoxReason? reason;
  bool ticked;

  /// Whether the person read this box again with the loupe.
  bool reread = false;

  int get index => reading.index;
  String get code => reading.ref.code;
  CustomMarker? get marker => reading.marker;

  /// Whether the row can be saved at all: it has a colour and a marker.
  bool get canUse => hex != null && marker != null;

  /// Whether the row needs a look (anything but [ChartBoxStatus.ready]).
  bool get needsCheck => status != ChartBoxStatus.ready;

  /// The colour the marker has now, if it has one that [hex] would replace.
  String? get replaces {
    final String? old = marker?.hex;
    return old != null && old != hex ? old : null;
  }
}

/// The review of one read page (spec §4.7 step 5): the rows, their ticks and
/// the colours to save. A [ChangeNotifier]: the list and the photo rebuild
/// when a tick or a colour changes.
final class ChartReview extends ChangeNotifier {
  ChartReview(this.page, this.photo)
    : rows = List<ChartReviewRow>.unmodifiable(<ChartReviewRow>[
        for (final ChartBoxReading box in page.boxes) ChartReviewRow(box),
      ]);

  final ChartPageRead page;

  /// The pixels the page was read from, kept in memory only while the review
  /// is open.
  final PagePixels photo;
  final List<ChartReviewRow> rows;
  bool _saved = false;

  /// Whether the colours were saved: nothing is lost by leaving.
  bool get saved => _saved;

  int get tickedCount => rows.where((ChartReviewRow r) => r.ticked).length;

  /// Rows that need a look.
  int get toCheckCount => rows.where((ChartReviewRow r) => r.needsCheck).length;

  /// Ticked rows whose colour would replace one the marker already has.
  int get replacingCount =>
      rows.where((ChartReviewRow r) => r.ticked && r.replaces != null).length;

  /// Whether leaving would lose colours the person has ticked.
  bool get hasUnsaved => !_saved && tickedCount > 0;

  void setTicked(int index, bool ticked) {
    final ChartReviewRow row = rows[index];
    if (!row.canUse && ticked) return;
    if (row.ticked == ticked) return;
    row.ticked = ticked;
    notifyListeners();
  }

  /// Reads box [index] again around [tapSource], a source pixel of [photo]
  /// (spec §7.7). A colour makes the row ready and ticked.
  ChartReread rereadBox(int index, math.Point<double> tapSource) {
    final ChartReread result = page.reread(photo, index, tapSource);
    if (result is ChartRereadColour) {
      final ChartReviewRow row = rows[index];
      if (row.marker != null) {
        row.hex = result.hex;
        row.status = ChartBoxStatus.ready;
        row.reason = null;
        row.reread = true;
        row.ticked = true;
        notifyListeners();
      }
    }
    return result;
  }

  /// The colours to write: every ticked row, or, with [keepMine], only those
  /// that do not replace a colour the marker already has.
  Map<String, CustomColorAssignment> assignments({bool keepMine = false}) =>
      <String, CustomColorAssignment>{
        for (final ChartReviewRow row in rows)
          if (row.ticked && row.canUse && !(keepMine && row.replaces != null))
            row.marker!.uid: CustomColorAssignment(
              row.hex!,
              CustomColorSource.chart,
            ),
      };

  void markSaved() {
    _saved = true;
    notifyListeners();
  }

  /// The save was undone: the reading can be saved again.
  void markUnsaved() {
    _saved = false;
    notifyListeners();
  }
}
