import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/model/marker_brand.dart';
import 'package:ink_lab/l10n/app_localizations.dart';
import 'package:ink_lab/ui/widgets/brand_label.dart';

void main() {
  test('custom labels are localized and bundled labels are preserved', () {
    const labels = <String, (String, String)>{
      'en': ('Custom markers', 'Custom'),
      'es': ('Rotuladores propios', 'Propios'),
      'de': ('Eigene Marker', 'Eigene'),
      'fr': ('Marqueurs perso', 'Perso'),
      'it': ('Pennarelli personali', 'Personali'),
      'pt': ('Marcadores próprios', 'Próprios'),
    };
    for (final entry in labels.entries) {
      final l10n = lookupAppLocalizations(Locale(entry.key));
      expect(brandLabel(l10n, MarkerBrand.custom), entry.value.$1);
      expect(brandShortLabel(l10n, MarkerBrand.custom), entry.value.$2);
      expect(entry.value.$2.length, lessThanOrEqualTo(11));
      for (final brand in MarkerBrand.bundled) {
        expect(brandLabel(l10n, brand), brand.label);
        expect(brandShortLabel(l10n, brand), brand.shortLabel);
      }
    }
  });
}
