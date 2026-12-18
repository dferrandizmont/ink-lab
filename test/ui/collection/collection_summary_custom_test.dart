import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/collection/collection_summary.dart';

import '../../support/l10n.dart';

void main() {
  test(
    'a custom brand with sets but no markers counts them, not "No sets"',
    () {
      const CollectionSummary summary = CollectionSummary(
        brand: MarkerBrand.custom,
        series: <MarkerLine>[],
        setCount: 1,
        markerCount: 0,
      );
      expect(
        summary.detail(l10n),
        '${l10n.collectionSets(1)} · '
        '${l10n.collectionMarkers(0)}',
      );
      expect(summary.counts(l10n), summary.detail(l10n));
      expect(summary.detail(l10n), isNot(l10n.customSetsEmptyTitle));
    },
  );

  test('a custom brand without sets still says there are none', () {
    const CollectionSummary summary = CollectionSummary(
      brand: MarkerBrand.custom,
      series: <MarkerLine>[],
      setCount: 0,
      markerCount: 0,
    );
    expect(summary.detail(l10n), l10n.customSetsEmptyTitle);
    expect(summary.counts(l10n), l10n.customSetsEmptyTitle);
  });
}
