import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/page_try/page_try_colors.dart';

// Custom markers are never a "whole range" brand (spec
// docs/ideas/custom-markers.md §4.1, default brand paths).

MarkerColor _color(String brandId, String code) => MarkerColor(
  brandId: brandId,
  newCode: code,
  oldCode: code,
  newName: code,
  oldName: code,
  hex: '336699',
  sets: const <String>[],
  lines: const <String>[],
);

PageTryCollection _collection(
  MarkerBrand active, {
  List<MarkerColor> mine = const <MarkerColor>[],
}) => PageTryCollection(
  catalogues: <MarkerBrand, List<MarkerColor>>{
    MarkerBrand.copic: <MarkerColor>[_color('copic', 'B00')],
    MarkerBrand.custom: <MarkerColor>[_color('custom', '3572')],
  },
  mine: mine,
  ownedSetIds: const <String>{},
  activeBrand: active,
);

void main() {
  test('a bundled active brand opens its own range', () {
    expect(_collection(MarkerBrand.copic).defaultRangeBrand, MarkerBrand.copic);
  });

  test('custom as the active brand opens the first bundled owned brand', () {
    expect(
      _collection(
        MarkerBrand.custom,
        mine: <MarkerColor>[_color('custom', '3572'), _color('arrtx', 'R1')],
      ).defaultRangeBrand,
      MarkerBrand.arrtx,
    );
  });

  test('custom as the active brand with no bundled brand opens Ohuhu', () {
    expect(
      _collection(
        MarkerBrand.custom,
        mine: <MarkerColor>[_color('custom', '3572')],
      ).defaultRangeBrand,
      MarkerBrand.ohuhuOahu,
    );
  });

  test('the whole range of custom markers is never listed', () {
    final PageTryCollection collection = _collection(MarkerBrand.copic);
    expect(
      pageTrySourceColors(
        collection,
        PageTrySource.range,
        PageTryFilter.all,
        const PageTryFilter(brand: MarkerBrand.custom),
        null,
      ),
      isEmpty,
    );
    expect(
      pageTrySourceColors(
        collection,
        PageTrySource.range,
        PageTryFilter.all,
        const PageTryFilter(brand: MarkerBrand.copic),
        null,
      ).map((MarkerColor c) => c.colorId),
      <String>['copic:B00'],
    );
  });
}
