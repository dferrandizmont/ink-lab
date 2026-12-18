// Catalogue, manifest and palette shared by the chart reading tests.
import 'package:ink_lab/core/chart_reading/chart_manifest.dart';
import 'package:ink_lab/core/chart_reading/readable_chart_layout.dart';
import 'package:ink_lab/core/color_utils.dart';
import 'package:ink_lab/core/model/custom_marker.dart';

const String fixtureSetId = 's00000001';
const String otherSetId = 's00000002';

/// Uid of fixture marker [i].
String fixtureUid(int i) => 'm${i.toString().padLeft(12, '0')}';

/// 40 markers in [fixtureSetId] (C1…C40) and 2 in [otherSetId]. Markers in
/// [recreated] keep their code but get a new uid (deleted and re-created).
CustomCatalog fixtureCatalog({
  Set<int> colored = const <int>{},
  Map<int, String> renamed = const <int, String>{},
  Set<int> deleted = const <int>{},
  Set<int> recreated = const <int>{},
}) {
  final List<CustomMarker> markers = <CustomMarker>[
    for (int i = 0; i < 42; i++)
      if (!deleted.contains(i))
        CustomMarker(
          uid: recreated.contains(i)
              ? 'r${i.toString().padLeft(12, '0')}'
              : fixtureUid(i),
          code: renamed[i] ?? 'C${i + 1}',
          name: 'Name ${i + 1}',
          hex: colored.contains(i) ? '336699' : null,
          source: colored.contains(i) ? CustomColorSource.typed : null,
          updatedAtEpochMs: 1,
        ),
  ];
  return CustomCatalog(
    revision: 1,
    sets: <CustomMarkerSet>[
      CustomMarkerSet(
        id: fixtureSetId,
        name: 'Studio 40',
        codes: <String>[
          for (final CustomMarker m in markers.take(markers.length - 2)) m.code,
        ],
        createdAtEpochMs: 1,
      ),
      CustomMarkerSet(
        id: otherSetId,
        name: 'Studio 48',
        codes: <String>[
          for (final CustomMarker m in markers.skip(markers.length - 2)) m.code,
        ],
        createdAtEpochMs: 1,
      ),
    ],
    markers: <String, CustomMarker>{for (final m in markers) m.code: m},
  );
}

/// The entries of the 40 markers of [fixtureSetId], in set order.
List<ReadableChartEntry> fixtureEntries() => <ReadableChartEntry>[
  for (int i = 0; i < 40; i++)
    ReadableChartEntry(
      code: 'C${i + 1}',
      name: 'Name ${i + 1}',
      uid: fixtureUid(i),
    ),
];

/// Two pages: 36 boxes, then 4.
final ChartManifest fixtureManifest = ChartManifest.print(
  id: 'a1b2c3d4e5f6',
  setId: fixtureSetId,
  createdAtEpochMs: 1000,
  mode: ChartPrintMode.all,
  entries: fixtureEntries(),
);

/// A one-page chart of [otherSetId].
final ChartManifest otherSetManifest = ChartManifest.print(
  id: '0f0e0d0c0b0a',
  setId: otherSetId,
  createdAtEpochMs: 2000,
  mode: ChartPrintMode.all,
  entries: <ReadableChartEntry>[
    for (int i = 40; i < 42; i++)
      ReadableChartEntry(code: 'C${i + 1}', name: '', uid: fixtureUid(i)),
  ],
);

/// 36 distinct, clearly coloured hexes (`rrggbb`), dark to light-ish.
final List<String> fixturePalette = <String>[
  for (int i = 0; i < 36; i++)
    rgbToHex(
      hsvToRgb(
        i * 47.0 % 360,
        0.35 + 0.6 * ((i * 7) % 10) / 9,
        0.3 + 0.6 * ((i * 3) % 8) / 7,
      ),
    ).toLowerCase(),
];

/// ΔE76 between two `rrggbb` colours.
double deltaEHex(String a, String b) => deltaE76(hexToLab(a), hexToLab(b));
