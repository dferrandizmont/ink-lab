import '../../core/model/marker_brand.dart';
import '../../l10n/app_localizations.dart';

/// The user-facing name of a brand in the current locale.
String brandLabel(AppLocalizations l10n, MarkerBrand brand) =>
    brand == MarkerBrand.custom ? l10n.brandCustom : brand.label;

/// The compact user-facing brand name.
String brandShortLabel(AppLocalizations l10n, MarkerBrand brand) =>
    brand == MarkerBrand.custom ? l10n.brandCustomShort : brand.shortLabel;
