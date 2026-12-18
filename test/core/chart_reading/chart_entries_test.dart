import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/chart_reading/chart_entries.dart';
import 'package:ink_lab/core/chart_reading/chart_manifest.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/model/custom_marker.dart';

import '../../ui/custom/custom_ui_support.dart'
    show seedCatalog, seedMarker, seedSet;

void main() {
  final CustomCatalog catalog = seedCatalog(
    <CustomMarkerSet>[
      seedSet('sbox00001', 'Box', <String>['B1', '0', 'B2', 'B3', 'B4']),
    ],
    <CustomMarker>[
      seedMarker('B1', hex: 'e8a0a8', name: 'Pink'),
      seedMarker('0', hex: 'ffffff', name: 'Blender', blender: true),
      seedMarker('B2', name: 'Two'),
      seedMarker('B3', hex: '112233'),
      seedMarker('B4'),
    ],
  );
  final CustomMarkerSet set = catalog.setById('sbox00001')!;

  test('every marker but the blender, in set order', () {
    final List<ReadableChartEntry> all = readableChartEntries(
      catalog,
      set,
      ChartPrintMode.all,
    );
    expect(all.map((ReadableChartEntry e) => e.code), <String>[
      'B1',
      'B2',
      'B3',
      'B4',
    ]);
    expect(all.first.uid, catalog.markers['B1']!.uid);
    expect(all.first.name, 'Pink');
  });

  test('without colour: only those that still have none', () {
    final List<ReadableChartEntry> without = readableChartEntries(
      catalog,
      set,
      ChartPrintMode.withoutColour,
    );
    expect(without.map((ReadableChartEntry e) => e.code), <String>['B2', 'B4']);
  });

  test('a long set stops at the pages a strip can number', () {
    final List<CustomMarker> markers = <CustomMarker>[
      for (int i = 0; i < 500; i++) seedMarker('M$i'),
    ];
    final CustomCatalog big = seedCatalog(<CustomMarkerSet>[
      seedSet('sbig00001', 'Big', <String>[for (final m in markers) m.code]),
    ], markers);
    final List<ReadableChartEntry> entries = readableChartEntries(
      big,
      big.setById('sbig00001')!,
      ChartPrintMode.all,
    );
    expect(entries, hasLength(500));
    expect(ReadableChart.paginate(entries), hasLength(14));
    expect(
      ChartManifest.print(
        id: 'a1b2c3d4e5f6',
        setId: 'sbig00001',
        createdAtEpochMs: 1,
        mode: ChartPrintMode.all,
        entries: entries,
      ).pageCount,
      14,
    );
  });
}
