/// The geometry of the one-sheet swatch chart: the whole collection on a
/// landscape page, one empty cell per marker, grouped by colour family, with
/// the code above the cell so that ink never covers it.
///
/// Pure Dart, in millimetres: the renderer in `ui/share/` only draws what this
/// decides. The design is `design/compact-chart/generate.mjs`, `blocks()`.
library;

import 'dart:math' as math;

import 'blending_chain.dart' show isColourlessBlender;
import 'collection_utils.dart';
import 'color_utils.dart';
import 'layout_rect.dart';
import 'models.dart';
import 'natural_sort.dart';

/// The paper of the sheet, landscape.
enum CompactPaper {
  a4('a4', 297, 210, 1),
  a3('a3', 420, 297, 1.4);

  const CompactPaper(this.id, this.width, this.height, this.capScale);

  /// What the file name says.
  final String id;

  /// Size in millimetres.
  final double width, height;

  /// How much bigger than on A4 a cell may grow.
  final double capScale;
}

/// The colour families of the sheet, in the order they are printed.
enum CompactFamily {
  pinks,
  reds,
  oranges,
  browns,
  yellows,
  greens,
  turquoises,
  blues,
  violets,
  greys,
}

/// The small shape that tells a brand apart from the most numerous one, in the
/// order they are handed out: enough for every [MarkerBrand] but one.
enum CompactMark {
  triangle,
  square,
  circle,
  diamond,
  triangleOutline,
  squareOutline,
  circleOutline,
  diamondOutline,
  plus,
  cross,
  triangleDown,
  triangleDownOutline,
  corner,
  cornerOutline,
  bars,
  target,
  asterisk,
}

/// The measurements of the sheet, in millimetres (see the design).
abstract final class CompactGeometry {
  /// Left, right and bottom margin of the grid.
  static const double margin = 10;

  /// Where the grid starts, under the header.
  static const double gridTop = 23;

  /// Between two family blocks of a band.
  static const double blockGap = 3.4;

  /// The room of a family name, above its block.
  static const double familyHeight = 5.2;

  /// Between two bands.
  static const double bandGap = 2.6;

  /// The room of a code, above its cell.
  static const double labelHeight = 3.4;

  /// Between two cells.
  static const double cellGap = 0.7;

  static const double minCellWidth = 7.2, minCellHeight = 3;

  /// The largest cell on A4; A3 scales it by [CompactPaper.capScale].
  static const double maxCellWidth = 24, maxCellHeight = 19;

  static const int maxBands = 3;

  /// The advance of a JetBrains Mono character, per unit of type size.
  static const double charAdvance = 0.6;

  /// The smallest type at which "new / old" codes are still printed.
  static const double minBothCodeSize = 2;

  /// The width a code leaves free in its cell, without and with a brand mark
  /// (the code stays centred, so the mark is counted on both sides).
  static const double codeReserve = 0.4, markReserve = 2.3;

  /// The same for "new/old" codes: long ones need air between neighbours.
  static const double bothCodeReserve = 1.6;
}

/// One cell: the marker it is for, the code above it and the box to colour.
/// A cell without a marker is a spare one, for a marker bought later.
final class CompactCell {
  const CompactCell({
    required this.label,
    required this.box,
    this.marker,
    this.code = '',
    this.codeSize = 0,
    this.mark,
  });

  /// Where the code goes, above [box].
  final LayoutRect label;

  /// The empty box.
  final LayoutRect box;

  final MarkerColor? marker;
  final String code;

  /// Type size of [code], in millimetres.
  final double codeSize;

  /// The mark of the marker's brand; `null` for the most numerous brand.
  final CompactMark? mark;

  bool get isSpare => marker == null;
}

/// The cells of one family on one page.
final class CompactBlock {
  const CompactBlock({
    required this.family,
    required this.name,
    required this.cells,
  });

  final CompactFamily family;

  /// Where the family name goes; a long name shrinks to fit it.
  final LayoutRect name;
  final List<CompactCell> cells;
}

/// One sheet of paper.
final class CompactPage {
  const CompactPage({
    required this.number,
    required this.cellWidth,
    required this.cellHeight,
    required this.blocks,
  });

  /// 1-based page number.
  final int number;

  /// The size of every box of the page.
  final double cellWidth, cellHeight;
  final List<CompactBlock> blocks;

  Iterable<CompactCell> get cells => blocks.expand((CompactBlock b) => b.cells);

  bool get hasSpare => cells.any((CompactCell c) => c.isSpare);
}

/// A brand of the sheet, the most numerous first.
final class CompactBrand {
  const CompactBrand({required this.brand, required this.count, this.mark});

  final MarkerBrand brand;
  final int count;

  /// `null` for the first brand, the one whose cells have no mark.
  final CompactMark? mark;
}

/// The whole chart.
final class CompactChart {
  const CompactChart({
    required this.paper,
    required this.pages,
    required this.brands,
    required this.markerCount,
    required this.bothCodes,
  });

  final CompactPaper paper;
  final List<CompactPage> pages;
  final List<CompactBrand> brands;

  /// Markers on the sheet (the colourless blender is left out).
  final int markerCount;

  /// Whether the codes are printed as "new / old".
  final bool bothCodes;
}

/// The family a colour of [hex] belongs to. A hex that cannot be read is a
/// grey, never an error.
CompactFamily compactFamily(String hex) => _Tone.of(hex).family;

/// The family of a colour given its OKLCh coordinates: lightness [l] in
/// `[0, 1]`, chroma [c] (`>= 0`) and hue [h] in `[0, 360)`.
CompactFamily compactFamilyFromOklch(double l, double c, double h) {
  // Above L 0.9 a tint is all a colour has, but "Pearl" (0.010) is a grey.
  if (c < (l > 0.9 ? 0.012 : 0.024)) return CompactFamily.greys;
  if (h >= 330 || h < 12) return CompactFamily.pinks;
  if (h < 35) {
    if (l > 0.76) return CompactFamily.pinks;
    return l < 0.42 || c < 0.075 ? CompactFamily.browns : CompactFamily.reds;
  }
  // Beiges: a pale, muted sandy tone ("Sandy Beige", "Sand White", "Dull
  // Ivory") is not an orange or a yellow to a person.
  if (h >= 62 && h < 95 && c < 0.04 && l < 0.95) return CompactFamily.browns;
  if (h < 82) {
    return l < 0.62 || (c < 0.055 && l < 0.9)
        ? CompactFamily.browns
        : CompactFamily.oranges;
  }
  // Khakis and sages of the earth ranges are not yellows either.
  if (h < 112) {
    // Past 100 the muted ones are yellow greens, which stay.
    return l < 0.55 || (c < 0.055 && l < 0.88 && h < 100)
        ? CompactFamily.browns
        : CompactFamily.yellows;
  }
  if (h < 165) return CompactFamily.greens;
  if (h < 222) return CompactFamily.turquoises;
  if (h < 283) return CompactFamily.blues;
  return CompactFamily.violets;
}

/// Lays out [markers] on [paper]: one page when they fit with the smallest
/// readable cell, else as few pages as possible. Every marker but the
/// colourless blender gets exactly one cell. Deterministic: the order of
/// [markers] does not matter.
CompactChart layoutCompactChart(
  Iterable<MarkerColor> markers, {
  CompactPaper paper = CompactPaper.a4,
  NameDisplayMode nameDisplay = NameDisplayMode.newOnly,
}) {
  final List<_Item> items = <_Item>[
    for (final MarkerColor marker in markers)
      if (!isColourlessBlender(marker)) _Item(marker),
  ];
  // One order whatever the input: by brand, then natural code.
  items.sort((_Item a, _Item b) {
    int r = a.brand.index.compareTo(b.brand.index);
    if (r != 0) return r;
    r = naturalCodeComparator(a.marker.newCode, b.marker.newCode);
    if (r != 0) return r;
    r = a.marker.hex.compareTo(b.marker.hex);
    if (r != 0) return r;
    r = a.marker.oldCode.compareTo(b.marker.oldCode);
    return r != 0 ? r : a.marker.newCode.compareTo(b.marker.newCode);
  });
  final List<CompactBrand> brands = _brandsOf(items);
  final Map<MarkerBrand, CompactMark?> marks = <MarkerBrand, CompactMark?>{
    for (final CompactBrand b in brands) b.brand: b.mark,
  };

  // Light to dark inside each family.
  final List<_Run> groups = <_Run>[
    for (final CompactFamily family in CompactFamily.values)
      if (items.any((_Item i) => i.tone.family == family))
        _Run(
          family,
          stableSortedBy(
            items.where((_Item i) => i.tone.family == family),
            (_Item i) => -i.tone.lightness,
          ),
        ),
  ];

  final _Sheet sheet = _Sheet(paper);
  final List<List<_Run>> pageRuns = sheet.paginate(groups);
  final List<_Placed> placed = <_Placed>[
    for (final List<_Run> runs in pageRuns) sheet.place(runs),
  ];

  // Both codes only when every one of them is readable on every page, and then
  // all at the size of the longest: mixed sizes side by side look like a fault.
  double bothSize = double.infinity;
  if (nameDisplay == NameDisplayMode.both) {
    for (final _Placed page in placed) {
      bothSize = math.min(bothSize, _codeSize(page.cellWidth));
      for (final _PlacedBlock block in page.blocks) {
        for (final _PlacedCell cell in block.cells) {
          final MarkerColor? marker = cell.marker;
          if (marker == null) continue;
          bothSize = math.min(
            bothSize,
            _codeRoom(
                  page.cellWidth,
                  marks[MarkerBrand.fromId(marker.brandId)],
                  both: true,
                ) /
                _codeWidth(_printedCode(marker, nameDisplay)),
          );
        }
      }
    }
  }
  final bool both =
      nameDisplay == NameDisplayMode.both &&
      bothSize >= CompactGeometry.minBothCodeSize - _epsilon;
  final NameDisplayMode mode = nameDisplay == NameDisplayMode.both && !both
      ? NameDisplayMode.newOnly
      : nameDisplay;

  return CompactChart(
    paper: paper,
    brands: brands,
    markerCount: items.length,
    bothCodes: both,
    pages: <CompactPage>[
      for (int i = 0; i < placed.length; i++)
        _page(
          i + 1,
          placed[i],
          mode,
          marks,
          maxCodeSize: both ? bothSize : double.infinity,
        ),
    ],
  );
}

const double _epsilon = 1e-9;

double _codeRoom(double cellWidth, CompactMark? mark, {bool both = false}) =>
    cellWidth -
    (mark != null
        ? CompactGeometry.markReserve
        : both
        ? CompactGeometry.bothCodeReserve
        : CompactGeometry.codeReserve);

/// The code as the sheet prints it: "new/old" without spaces, and the Roman
/// numerals of some old Ohuhu greys ("CG\u216104") in plain letters, because the
/// bundled code font has no glyph for them.
String _printedCode(MarkerColor marker, NameDisplayMode mode) => marker
    .displayCode(mode)
    .replaceAll(' / ', '/')
    .replaceAll('\u2160', 'I')
    .replaceAll('\u2161', 'II');

/// The type size of the codes in cells of [cellWidth].
double _codeSize(double cellWidth) =>
    math.min(3, 2.15 + (cellWidth - CompactGeometry.minCellWidth) * 0.12);

/// The width of [code] at a type size of 1.
double _codeWidth(String code) =>
    math.max(1, code.runes.length) * CompactGeometry.charAdvance;

CompactPage _page(
  int number,
  _Placed page,
  NameDisplayMode mode,
  Map<MarkerBrand, CompactMark?> marks, {
  required double maxCodeSize,
}) {
  // One type size per sheet; a code too long for its cell shrinks alone.
  final double size = math.min(maxCodeSize, _codeSize(page.cellWidth));
  CompactCell cell(_PlacedCell c) {
    final MarkerColor? marker = c.marker;
    if (marker == null) return CompactCell(label: c.label, box: c.box);
    final CompactMark? mark = marks[MarkerBrand.fromId(marker.brandId)];
    final String code = _printedCode(marker, mode);
    return CompactCell(
      label: c.label,
      box: c.box,
      marker: marker,
      code: code,
      codeSize: math.min(
        size,
        _codeRoom(page.cellWidth, mark) / _codeWidth(code),
      ),
      mark: mark,
    );
  }

  return CompactPage(
    number: number,
    cellWidth: page.cellWidth,
    cellHeight: page.cellHeight,
    blocks: <CompactBlock>[
      for (final _PlacedBlock block in page.blocks)
        CompactBlock(
          family: block.family,
          name: block.name,
          cells: <CompactCell>[
            for (final _PlacedCell c in block.cells) cell(c),
          ],
        ),
    ],
  );
}

/// The brands of [items], the most numerous first (ties in [MarkerBrand]
/// order), each but the first with its mark.
List<CompactBrand> _brandsOf(List<_Item> items) {
  final Map<MarkerBrand, int> counts = <MarkerBrand, int>{};
  for (final _Item item in items) {
    counts[item.brand] = (counts[item.brand] ?? 0) + 1;
  }
  final List<MarkerBrand> brands = counts.keys.toList()
    ..sort((MarkerBrand a, MarkerBrand b) {
      final int r = counts[b]!.compareTo(counts[a]!);
      return r != 0 ? r : a.index.compareTo(b.index);
    });
  return <CompactBrand>[
    for (int i = 0; i < brands.length; i++)
      CompactBrand(
        brand: brands[i],
        count: counts[brands[i]]!,
        mark: i == 0
            ? null
            : CompactMark.values[(i - 1) % CompactMark.values.length],
      ),
  ];
}

/// The OKLCh reading of a hex: its family, how light it is and its place in
/// the hue order of a row.
final class _Tone {
  const _Tone(this.family, this.lightness, this.hueOrder);

  factory _Tone.of(String hex) {
    final OklabColor lab;
    try {
      lab = hexToOklab(hex);
    } on FormatException {
      return const _Tone(CompactFamily.greys, 0, 0);
    }
    final double chroma = math.sqrt(lab.a * lab.a + lab.b * lab.b);
    final double hue = (math.atan2(lab.b, lab.a) * 180 / math.pi + 360) % 360;
    // The hue order starts in the pinks, so reds do not split in two.
    return _Tone(
      compactFamilyFromOklch(lab.l, chroma, hue),
      lab.l,
      (hue + 30) % 360,
    );
  }

  final CompactFamily family;
  final double lightness;
  final double hueOrder;
}

final class _Item {
  _Item(this.marker)
    : brand = MarkerBrand.fromId(marker.brandId),
      tone = _Tone.of(marker.hex);

  final MarkerColor marker;
  final MarkerBrand brand;
  final _Tone tone;
}

/// The items of one family that go on one page.
final class _Run {
  const _Run(this.family, this.items);

  final CompactFamily family;
  final List<_Item> items;
}

final class _PlacedCell {
  const _PlacedCell(this.label, this.box, this.marker);

  final LayoutRect label, box;
  final MarkerColor? marker;
}

final class _PlacedBlock {
  const _PlacedBlock(this.family, this.name, this.cells);

  final CompactFamily family;
  final LayoutRect name;
  final List<_PlacedCell> cells;
}

final class _Placed {
  const _Placed(this.cellWidth, this.cellHeight, this.blocks);

  final double cellWidth, cellHeight;
  final List<_PlacedBlock> blocks;
}

/// How the families are cut in bands and how many rows each band gets.
final class _Plan {
  const _Plan(this.bounds, this.rows, this.cellWidth, this.cellHeight);

  /// Band `i` holds the families `bounds[i]` to `bounds[i + 1]`.
  final List<int> bounds;
  final List<int> rows;
  final double cellWidth, cellHeight;
}

/// The search over one paper size.
final class _Sheet {
  _Sheet(this.paper);

  final CompactPaper paper;

  double get _innerWidth => paper.width - 2 * CompactGeometry.margin;
  double get _right => paper.width - CompactGeometry.margin;

  /// The height the rows of [bands] bands share.
  double _rowRoom(int bands) =>
      paper.height -
      CompactGeometry.margin -
      CompactGeometry.gridTop -
      CompactGeometry.familyHeight * bands -
      CompactGeometry.bandGap * (bands - 1);

  /// Rows that keep the minimum cell height, over all [bands].
  int _maxRows(int bands) =>
      (_rowRoom(bands) /
                  (CompactGeometry.minCellHeight +
                      CompactGeometry.labelHeight +
                      CompactGeometry.cellGap) +
              _epsilon)
          .floor();

  /// Columns that keep the minimum cell width in a band of [families].
  int _maxColumns(int families) =>
      ((_innerWidth - CompactGeometry.blockGap * (families - 1)) /
                  (CompactGeometry.minCellWidth + CompactGeometry.cellGap) +
              _epsilon)
          .floor();

  /// Every way to cut [n] families in one to three contiguous bands.
  Iterable<List<int>> _splits(int n) sync* {
    yield <int>[0, n];
    for (int i = 1; i < n; i++) {
      yield <int>[0, i, n];
      for (int j = i + 1; j < n; j++) {
        yield <int>[0, i, j, n];
      }
    }
  }

  /// For each band of [bounds], the columns it needs with 1, 2... rows, and
  /// the fewest rows that keep the minimum cell width; `null` when the
  /// minimum cell does not fit this cut.
  ({List<List<int>> columns, List<int> minRows})? _bands(
    List<int> counts,
    List<int> bounds,
  ) {
    final int bands = bounds.length - 1;
    final int maxRows = _maxRows(bands);
    final List<List<int>> columns = <List<int>>[];
    final List<int> minRows = <int>[];
    int needed = 0;
    for (int b = 0; b < bands; b++) {
      final int maxColumns = _maxColumns(bounds[b + 1] - bounds[b]);
      final List<int> forRows = List<int>.filled(maxRows + 1, 0);
      int first = 0;
      for (int r = 1; r <= maxRows; r++) {
        int sum = 0;
        for (int g = bounds[b]; g < bounds[b + 1]; g++) {
          sum += (counts[g] + r - 1) ~/ r;
        }
        forRows[r] = sum;
        if (first == 0 && sum <= maxColumns) first = r;
      }
      if (first == 0) return null;
      needed += first;
      if (needed > maxRows) return null;
      columns.add(forRows);
      minRows.add(first);
    }
    return (columns: columns, minRows: minRows);
  }

  /// Whether families of these sizes fit on one page.
  bool _fits(List<int> counts) =>
      _splits(counts.length)
          .any((List<int> bounds) => _bands(counts, bounds) != null);

  /// The cut and the rows with the biggest cells. [counts] must fit.
  _Plan _search(List<int> counts) {
    _Plan? best;
    double bestScore = double.negativeInfinity;
    for (final List<int> bounds in _splits(counts.length)) {
      final ({List<List<int>> columns, List<int> minRows})? cut = _bands(
        counts,
        bounds,
      );
      if (cut == null) continue;
      final int bands = bounds.length - 1;
      final int maxRows = _maxRows(bands);
      final double room = _rowRoom(bands);
      final List<int> rows = List<int>.filled(bands, 0);
      void band(int b, int used, int minAfter, double cellStep) {
        if (b == bands) {
          final double width = math.min(
            cellStep - CompactGeometry.cellGap,
            CompactGeometry.maxCellWidth * paper.capScale,
          );
          final double height = math.min(
            room / used - CompactGeometry.labelHeight - CompactGeometry.cellGap,
            CompactGeometry.maxCellHeight * paper.capScale,
          );
          final double score =
              math.min(height * 1.55, width) +
              0.02 * (height + width) -
              0.12 * bands;
          if (score > bestScore) {
            bestScore = score;
            best = _Plan(bounds, List<int>.of(rows), width, height);
          }
          return;
        }
        final int after = minAfter - cut.minRows[b];
        final double available =
            _innerWidth -
            CompactGeometry.blockGap * (bounds[b + 1] - bounds[b] - 1);
        for (int r = cut.minRows[b]; used + r + after <= maxRows; r++) {
          rows[b] = r;
          band(
            b + 1,
            used + r,
            after,
            math.min(cellStep, available / cut.columns[b][r]),
          );
        }
      }

      band(0, 0, cut.minRows.fold(0, (int a, int b) => a + b), double.infinity);
    }
    return best!;
  }

  /// The families of each page. Families stay whole unless one is bigger than
  /// a page; the fewest pages that keep their order.
  List<List<_Run>> paginate(List<_Run> groups) {
    final List<List<_Run>> whole = _fill(groups, fillLeftover: false);
    if (whole.length < 2) return whole;
    // A family bigger than a page may start in the room the page before left,
    // when that saves a page.
    final List<List<_Run>> filled = _fill(groups, fillLeftover: true);
    return filled.length < whole.length ? filled : whole;
  }

  List<List<_Run>> _fill(List<_Run> groups, {required bool fillLeftover}) {
    final List<List<_Run>> pages = <List<_Run>>[];
    List<_Run> page = <_Run>[];
    bool fitsWith(int count) =>
        _fits(<int>[for (final _Run run in page) run.items.length, count]);
    void turn() {
      pages.add(page);
      page = <_Run>[];
    }

    for (final _Run group in groups) {
      List<_Item> rest = group.items;
      while (rest.isNotEmpty) {
        if (fitsWith(rest.length)) {
          page.add(_Run(group.family, rest));
          break;
        }
        if (page.isNotEmpty && (!fillLeftover || _fits(<int>[rest.length]))) {
          turn();
          continue;
        }
        // The largest start of the family that still fits.
        int low = 0;
        int high = rest.length - 1;
        while (low < high) {
          final int mid = (low + high + 1) ~/ 2;
          if (fitsWith(mid)) {
            low = mid;
          } else {
            high = mid - 1;
          }
        }
        if (low == 0) {
          turn();
          continue;
        }
        page.add(_Run(group.family, rest.sublist(0, low)));
        turn();
        rest = rest.sublist(low);
      }
    }
    if (page.isNotEmpty) pages.add(page);
    return pages;
  }

  /// The cells of one page.
  _Placed place(List<_Run> runs) {
    final _Plan plan = _search(<int>[
      for (final _Run run in runs) run.items.length,
    ]);
    final double columnStep = plan.cellWidth + CompactGeometry.cellGap;
    final double rowStep =
        plan.cellHeight + CompactGeometry.labelHeight + CompactGeometry.cellGap;
    const double inset = CompactGeometry.cellGap / 2;
    final List<_PlacedBlock> blocks = <_PlacedBlock>[];
    double y = CompactGeometry.gridTop;
    for (int b = 0; b < plan.rows.length; b++) {
      final int rows = plan.rows[b];
      double x = CompactGeometry.margin;
      for (int g = plan.bounds[b]; g < plan.bounds[b + 1]; g++) {
        final List<_Item> items = runs[g].items;
        final int columns = (items.length + rows - 1) ~/ rows;
        final int used = (items.length + columns - 1) ~/ columns;
        final List<_PlacedCell> cells = <_PlacedCell>[];
        // The rows with markers, the rest of the last one and, when the band
        // has room, one spare row.
        for (int r = 0; r < math.min(rows, used + 1); r++) {
          final List<_Item> row = stableSortedBy(
            items.skip(r * columns).take(columns),
            (_Item i) => i.tone.hueOrder,
          );
          for (int c = 0; c < columns; c++) {
            final double left = x + c * columnStep + inset;
            final double top = y + CompactGeometry.familyHeight + r * rowStep;
            cells.add(
              _PlacedCell(
                LayoutRect(
                  left,
                  top,
                  plan.cellWidth,
                  CompactGeometry.labelHeight,
                ),
                LayoutRect(
                  left,
                  top + CompactGeometry.labelHeight,
                  plan.cellWidth,
                  plan.cellHeight,
                ),
                c < row.length ? row[c].marker : null,
              ),
            );
          }
        }
        blocks.add(
          _PlacedBlock(
            runs[g].family,
            LayoutRect(
              x + inset,
              y,
              // A name may use the gap after its block, never the margin.
              math.min(
                columns * columnStep + CompactGeometry.blockGap - 0.8,
                _right - x - inset,
              ),
              CompactGeometry.familyHeight,
            ),
            cells,
          ),
        );
        x += columns * columnStep + CompactGeometry.blockGap;
      }
      y +=
          CompactGeometry.familyHeight +
          rows * rowStep +
          CompactGeometry.bandGap;
    }
    return _Placed(plan.cellWidth, plan.cellHeight, blocks);
  }
}
