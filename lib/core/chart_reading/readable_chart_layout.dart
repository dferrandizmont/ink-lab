import 'dart:math' as math;

import '../layout_rect.dart';
import '../swatch_chart_layout.dart';

/// Version of the readable chart geometry, stored in every print manifest.
const int readableChartLayoutVersion = 1;

/// A point of the readable chart, in page pixels (A4 at 300 dpi).
typedef ChartPoint = math.Point<double>;

/// One box of a readable chart, in set order. Blenders get no box.
final class ReadableChartEntry {
  const ReadableChartEntry({
    required this.code,
    required this.name,
    required this.uid,
  });

  final String code;

  /// The name printed under the code, `''` when there is none.
  final String name;

  /// The marker's immutable uid: the box is bound to it, not to the code.
  final String uid;
}

/// The geometry of the chart that is printed, painted and read back from a
/// photo (spec §7.1).
///
/// The grid is [SwatchChartLayout.readable] (36 boxes of 488 x 170 px per A4
/// page). Around it: four registration marks whose centres are the corners of
/// the reference rectangle R, the page code strip in the footer, and reserved
/// paper that is never printed on, where the reader measures the paper white.
/// Every position is relative to the marks, so a page printed at any scale
/// ("fit to page" on US Letter) reads the same.
abstract final class ReadableChart {
  /// The grid of boxes, labels, header and footer.
  static const SwatchChartLayout grid = SwatchChartLayout.readable();

  static const double pageWidth = 2480, pageHeight = 3508;

  /// Distance from each page edge to the centre of its mark.
  static const double markInset = 132;

  /// Side of a solid black registration mark (6 mm).
  static const double markSide = 72;

  /// White border around each mark that nothing is printed on.
  static const double quietZone = 24;

  /// The reference rectangle R: the mark centres.
  static const double refLeft = markInset, refTop = markInset;
  static const double refRight = pageWidth - markInset;
  static const double refBottom = pageHeight - markInset;
  static const double refWidth = refRight - refLeft;
  static const double refHeight = refBottom - refTop;

  /// Page code strip: 72 square cells in two rows of 36, black = 1.
  static const int stripBits = 72, stripColumns = 36;
  static const double stripCell = 24, stripGap = 6;
  static const double stripWidth =
      stripColumns * stripCell + (stripColumns - 1) * stripGap;
  static const double stripHeight = 2 * stripCell + stripGap;

  /// Distance between sample points of one 3 x 3 paper or cell sample.
  static const double sampleStep = 6;

  /// The strip, right-aligned and vertically centred in the footer.
  static final LayoutRect strip = LayoutRect(
    _footer.right - stripWidth,
    _footer.top + (_footer.height - stripHeight) / 2,
    stripWidth,
    stripHeight,
  );

  /// Blank band under the footer, from 3300 to 3360.
  static final LayoutRect blankBand = LayoutRect(
    _footer.left,
    _footer.bottom + 2,
    _footer.width,
    60,
  );

  /// Where the usual footer text goes: the footer left of the strip.
  static final LayoutRect footerText = LayoutRect(
    _footer.left,
    _footer.top,
    strip.left - grid.columnGap - _footer.left,
    _footer.height,
  );

  /// Where the set name, "Swatch chart" and the page number go.
  static final LayoutRect header = _page.header;

  /// The 36 boxes of a full page, filled left to right, top to bottom.
  static final List<SwatchChartSlot> slots = _page.slots;

  /// Boxes per page.
  static int get perPage => grid.perPage;

  static final SwatchChartPage _page = grid.paginate(grid.perPage).single;
  static final LayoutRect _footer = _page.footer;

  /// The mark centres, clockwise from the top left: the corners of R.
  static const List<ChartPoint> markCentres = <ChartPoint>[
    ChartPoint(refLeft, refTop),
    ChartPoint(refRight, refTop),
    ChartPoint(refRight, refBottom),
    ChartPoint(refLeft, refBottom),
  ];

  /// The four marks, clockwise from the top left.
  static final List<LayoutRect> marks = <LayoutRect>[
    for (final ChartPoint c in markCentres)
      LayoutRect(c.x - markSide / 2, c.y - markSide / 2, markSide, markSide),
  ];

  /// Each mark with its quiet zone.
  static final List<LayoutRect> markQuietZones = <LayoutRect>[
    for (final LayoutRect mark in marks) mark.deflate(-quietZone),
  ];

  /// Cell [bit] of the strip: row 1 left to right, then row 2.
  static LayoutRect stripCellRect(int bit) {
    RangeError.checkValueInInterval(bit, 0, stripBits - 1, 'bit');
    final int row = bit ~/ stripColumns;
    final int column = bit % stripColumns;
    return LayoutRect(
      strip.left + column * (stripCell + stripGap),
      strip.top + row * (stripCell + stripGap),
      stripCell,
      stripCell,
    );
  }

  /// Points of the blank band right under the strip, where the strip's own
  /// white is measured.
  static final List<ChartPoint> stripWhitePoints = <ChartPoint>[
    for (int i = 0; i < 12; i++)
      ChartPoint(
        strip.left + stripCell / 2 + i * (stripWidth - stripCell) / 11,
        blankBand.top + blankBand.height / 2,
      ),
  ];

  /// Where the paper white is sampled (spec §7.5), all on reserved paper:
  /// [rowGapPoints], [columnGapPoints] and [edgePoints]. Nothing under the
  /// last row.
  static final List<ChartPoint> paperPoints = List<ChartPoint>.unmodifiable(
    <ChartPoint>[...rowGapPoints, ...columnGapPoints, ...edgePoints],
  );

  /// Three points in each gap between two rows of boxes.
  static final List<ChartPoint> rowGapPoints = List<ChartPoint>.unmodifiable(
    <ChartPoint>[
      for (int row = 0; row < grid.rows - 1; row++)
        for (final double f in const <double>[1 / 6, 1 / 2, 5 / 6])
          ChartPoint(
            grid.margin + f * (grid.pageWidth - 2 * grid.margin),
            slots[row * grid.columns].box.bottom + grid.rowGap / 2,
          ),
    ],
  );

  /// The gaps between columns, at the middle of each box row.
  static final List<ChartPoint> columnGapPoints = List<ChartPoint>.unmodifiable(
    <ChartPoint>[
      for (int row = 0; row < grid.rows; row++)
        for (int column = 0; column < grid.columns - 1; column++)
          ChartPoint(
            slots[row * grid.columns + column].box.right + grid.columnGap / 2,
            slots[row * grid.columns + column].box.top +
                slots[row * grid.columns + column].box.height / 2,
          ),
    ],
  );

  /// Points every 5 % along R's edges, outside the marks' quiet zones. The
  /// set is the same whichever corner is taken as the top left.
  static final List<ChartPoint> edgePoints = _edgePoints();

  static List<ChartPoint> _edgePoints() {
    final List<ChartPoint> points = <ChartPoint>[];
    const double clear = markSide / 2 + quietZone;
    for (int step = 1; step < 20; step++) {
      final double t = step / 20;
      for (final ChartPoint p in <ChartPoint>[
        ChartPoint(refLeft + t * refWidth, refTop),
        ChartPoint(refRight, refTop + t * refHeight),
        ChartPoint(refRight - t * refWidth, refBottom),
        ChartPoint(refLeft, refBottom - t * refHeight),
      ]) {
        final bool nearMark = markCentres.any(
          (ChartPoint c) =>
              (p.x - c.x).abs() < clear && (p.y - c.y).abs() < clear,
        );
        if (!nearMark) points.add(p);
      }
    }
    return List<ChartPoint>.unmodifiable(points);
  }

  /// Paper that is never printed on: the gaps between rows and columns of
  /// boxes, the blank band under the footer and thin bands along R's edges
  /// between the quiet zones.
  static final List<LayoutRect> reservedPaper = _reservedPaper();

  static List<LayoutRect> _reservedPaper() {
    final double gridLeft = grid.margin;
    final double gridWidth = grid.pageWidth - 2 * grid.margin;
    final double gridTop = slots.first.label.top;
    final double gridBottom = slots.last.box.bottom;
    const double half = sampleStep + 2;
    const double clear = markSide / 2 + quietZone;
    return List<LayoutRect>.unmodifiable(<LayoutRect>[
      for (int row = 0; row < grid.rows - 1; row++)
        LayoutRect(
          gridLeft,
          slots[row * grid.columns].box.bottom,
          gridWidth,
          grid.rowGap,
        ),
      for (int column = 0; column < grid.columns - 1; column++)
        LayoutRect(
          slots[column].box.right,
          gridTop,
          grid.columnGap,
          gridBottom - gridTop,
        ),
      blankBand,
      const LayoutRect(
        refLeft + clear,
        refTop - half,
        refWidth - 2 * clear,
        2 * half,
      ),
      const LayoutRect(
        refLeft + clear,
        refBottom - half,
        refWidth - 2 * clear,
        2 * half,
      ),
      const LayoutRect(
        refLeft - half,
        refTop + clear,
        2 * half,
        refHeight - 2 * clear,
      ),
      const LayoutRect(
        refRight - half,
        refTop + clear,
        2 * half,
        refHeight - 2 * clear,
      ),
    ]);
  }

  /// The part of [box] that is sampled: deflated by 15 % of its width and
  /// 22 % of its height on each side, away from the outline and from ink
  /// that stopped short of the edge.
  static LayoutRect sampleZone(LayoutRect box) => LayoutRect(
    box.left + 0.15 * box.width,
    box.top + 0.22 * box.height,
    0.7 * box.width,
    0.56 * box.height,
  );

  /// Sample points across and down a box's [sampleZone].
  static const int boxSamplesAcross = 16, boxSamplesDown = 6;

  /// The [boxSamplesAcross] x [boxSamplesDown] points of [box]'s sample zone,
  /// row by row.
  static List<ChartPoint> boxSamplePoints(LayoutRect box) {
    final LayoutRect zone = sampleZone(box);
    return <ChartPoint>[
      for (int j = 0; j < boxSamplesDown; j++)
        for (int i = 0; i < boxSamplesAcross; i++)
          ChartPoint(
            zone.left + (i + 0.5) * zone.width / boxSamplesAcross,
            zone.top + (j + 0.5) * zone.height / boxSamplesDown,
          ),
    ];
  }

  /// [entries] in pages of [perPage], in order. Empty for none.
  static List<List<ReadableChartEntry>> paginate(
    List<ReadableChartEntry> entries,
  ) => <List<ReadableChartEntry>>[
    for (int start = 0; start < entries.length; start += perPage)
      List<ReadableChartEntry>.unmodifiable(
        entries.sublist(start, math.min(entries.length, start + perPage)),
      ),
  ];
}
