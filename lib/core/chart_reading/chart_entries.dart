import '../model/custom_marker.dart';
import 'chart_manifest.dart';
import 'readable_chart_layout.dart';

/// The markers of [set] that get a box on a readable chart, in set order
/// (spec §4.7): every marker that is not the colourless blender, or, with
/// [ChartPrintMode.withoutColour], only those still without a colour. At most
/// [ChartManifest.maxPages] pages are printed; a set holds far fewer markers
/// than that.
List<ReadableChartEntry> readableChartEntries(
  CustomCatalog catalog,
  CustomMarkerSet set,
  ChartPrintMode mode,
) {
  final List<ReadableChartEntry> entries = <ReadableChartEntry>[];
  for (final String code in set.codes) {
    final CustomMarker? marker = catalog.markers[code];
    if (marker == null || marker.blender) continue;
    if (mode == ChartPrintMode.withoutColour && marker.hasColor) continue;
    entries.add(
      ReadableChartEntry(code: marker.code, name: marker.name, uid: marker.uid),
    );
  }
  final int limit = ChartManifest.maxPages * ReadableChart.perPage;
  return entries.length <= limit ? entries : entries.sublist(0, limit);
}
