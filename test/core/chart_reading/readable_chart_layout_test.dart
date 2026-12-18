import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/layout_rect.dart';
import 'package:ink_lab/core/swatch_chart_layout.dart';

bool _contains(LayoutRect r, ChartPoint p) =>
    p.x >= r.left && p.x <= r.right && p.y >= r.top && p.y <= r.bottom;

void main() {
  test('the grid is the spec geometry: 36 boxes of 488 x 170', () {
    const SwatchChartLayout grid = ReadableChart.grid;
    expect(grid.pageWidth, 2480);
    expect(grid.pageHeight, 3508);
    expect(grid.perPage, 36);
    expect(ReadableChart.perPage, 36);
    expect(ReadableChart.slots, hasLength(36));
    expect(ReadableChart.slots.first.box.width, 488);
    expect(ReadableChart.slots.first.box.height, 170);
    expect(ReadableChart.slots.first.label.top, 420);
    expect(ReadableChart.slots.last.box.bottom, 3228);
    expect(ReadableChart.footerText.top, 3238);
    expect(ReadableChart.footerText.bottom, 3298);
  });

  test('the plain chart keeps its own geometry', () {
    const SwatchChartLayout plain = SwatchChartLayout();
    expect(plain.margin, 150);
    expect(plain.headerHeight, 220);
    expect(plain.perPage, 36);
  });

  test('marks: 72 px, centred 132 px in, quiet zones on blank margin', () {
    expect(ReadableChart.marks, hasLength(4));
    expect(ReadableChart.refWidth, 2216);
    expect(ReadableChart.refHeight, 3244);
    const LayoutRect page = LayoutRect(0, 0, 2480, 3508);
    final List<LayoutRect> printed = <LayoutRect>[
      ReadableChart.header,
      ReadableChart.footerText,
      ReadableChart.strip,
      for (final slot in ReadableChart.slots) ...<LayoutRect>[
        slot.label,
        slot.box,
      ],
    ];
    for (int i = 0; i < 4; i++) {
      final LayoutRect mark = ReadableChart.marks[i];
      final LayoutRect zone = ReadableChart.markQuietZones[i];
      expect(mark.width, 72);
      expect(mark.height, 72);
      expect(mark.left + 36, ReadableChart.markCentres[i].x);
      expect(mark.top + 36, ReadableChart.markCentres[i].y);
      expect(zone.width, 72 + 48);
      expect(page.contains(zone), isTrue);
      for (final LayoutRect r in printed) {
        expect(zone.overlaps(r), isFalse, reason: 'mark $i vs $r');
      }
    }
    expect(ReadableChart.markCentres[0], const ChartPoint(132, 132));
    expect(ReadableChart.markCentres[2], const ChartPoint(2348, 3376));
  });

  test('strip: 72 cells in two rows of 36 inside the footer', () {
    expect(ReadableChart.strip, const LayoutRect(1196, 3241, 1074, 54));
    final LayoutRect footer = LayoutRect(
      ReadableChart.footerText.left,
      ReadableChart.footerText.top,
      2270 - ReadableChart.footerText.left,
      60,
    );
    expect(footer.contains(ReadableChart.strip), isTrue);
    expect(ReadableChart.strip.overlaps(ReadableChart.footerText), isFalse);
    final Set<LayoutRect> cells = <LayoutRect>{};
    for (int bit = 0; bit < 72; bit++) {
      final LayoutRect cell = ReadableChart.stripCellRect(bit);
      expect(cell.width, 24);
      expect(ReadableChart.strip.contains(cell), isTrue);
      for (final LayoutRect other in cells) {
        expect(cell.overlaps(other), isFalse);
      }
      cells.add(cell);
    }
    expect(ReadableChart.stripCellRect(0).top, 3241);
    expect(ReadableChart.stripCellRect(35).right, 2270);
    expect(ReadableChart.stripCellRect(36).top, 3241 + 30);
    expect(() => ReadableChart.stripCellRect(72), throwsRangeError);
    expect(ReadableChart.blankBand.top, 3300);
    expect(ReadableChart.blankBand.bottom, 3360);
    for (final ChartPoint p in ReadableChart.stripWhitePoints) {
      expect(_contains(ReadableChart.blankBand, p), isTrue);
    }
  });

  test('reserved paper never overlaps text, boxes, strip or marks', () {
    final List<LayoutRect> printed = <LayoutRect>[
      ReadableChart.header,
      ReadableChart.footerText,
      ReadableChart.strip,
      ...ReadableChart.marks,
      for (final slot in ReadableChart.slots) ...<LayoutRect>[
        slot.label,
        slot.box,
      ],
    ];
    for (final LayoutRect paper in ReadableChart.reservedPaper) {
      for (final LayoutRect r in printed) {
        expect(paper.overlaps(r), isFalse, reason: '$paper vs $r');
      }
    }
  });

  test('paper samples sit, with their 3 x 3 spread, on reserved paper', () {
    const double s = ReadableChart.sampleStep;
    expect(ReadableChart.rowGapPoints, hasLength(8 * 3));
    expect(ReadableChart.columnGapPoints, hasLength(9 * 3));
    expect(ReadableChart.edgePoints, hasLength(4 * 19));
    for (final ChartPoint p in ReadableChart.paperPoints) {
      final LayoutRect spread = LayoutRect(p.x - s, p.y - s, 2 * s, 2 * s);
      expect(
        ReadableChart.reservedPaper.any((r) => r.contains(spread)),
        isTrue,
        reason: '$p',
      );
      // Never under the last row of boxes.
      expect(p.y < ReadableChart.slots.last.box.bottom || p.y > 3300, isTrue);
      for (final LayoutRect zone in ReadableChart.markQuietZones) {
        expect(_contains(zone, p), isFalse, reason: '$p');
      }
    }
  });

  test('the edge samples are the same whichever corner is the top left', () {
    final Set<String> points = <String>{
      for (final ChartPoint p in ReadableChart.edgePoints)
        '${((p.x - 132) / 2216).toStringAsFixed(3)},'
            '${((p.y - 132) / 3244).toStringAsFixed(3)}',
    };
    final Set<String> turned = <String>{
      for (final ChartPoint p in ReadableChart.edgePoints)
        '${(1 - (p.y - 132) / 3244).toStringAsFixed(3)},'
            '${((p.x - 132) / 2216).toStringAsFixed(3)}',
    };
    expect(turned, points);
  });

  test('box sample zone and points', () {
    final LayoutRect box = ReadableChart.slots.first.box;
    final LayoutRect zone = ReadableChart.sampleZone(box);
    expect(zone.left, closeTo(box.left + 73.2, 1e-9));
    expect(zone.top, closeTo(box.top + 37.4, 1e-9));
    final List<ChartPoint> points = ReadableChart.boxSamplePoints(box);
    expect(points, hasLength(96));
    for (final ChartPoint p in points) {
      expect(_contains(zone, p), isTrue);
    }
  });

  test('pagination: 36 per page, in order', () {
    List<ReadableChartEntry> entries(int n) => <ReadableChartEntry>[
      for (int i = 0; i < n; i++)
        ReadableChartEntry(code: 'C$i', name: '', uid: 'u$i'),
    ];
    expect(ReadableChart.paginate(entries(0)), isEmpty);
    expect(ReadableChart.paginate(entries(36)), hasLength(1));
    final List<List<ReadableChartEntry>> pages = ReadableChart.paginate(
      entries(80),
    );
    expect(pages.map((p) => p.length), <int>[36, 36, 8]);
    expect(pages[2].first.code, 'C72');
  });
}
