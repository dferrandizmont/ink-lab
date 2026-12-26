import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import '../support/l10n.dart';

/// Every language of the app besides the English template.
const List<String> _others = <String>['es', 'de', 'fr', 'pt', 'it'];

Map<String, dynamic> _arb(String locale) =>
    jsonDecode(File('lib/l10n/app_$locale.arb').readAsStringSync())
        as Map<String, dynamic>;

Set<String> _messageKeys(Map<String, dynamic> arb) => {
  for (final String key in arb.keys)
    if (!key.startsWith('@')) key,
};

/// Names used as `{name}` placeholders or ICU arguments in a message.
/// A brace right after a plural selector opens a branch: the one word in
/// `=1{colour}` is text, not a placeholder.
Set<String> _placeholders(String message) => {
  for (final RegExpMatch m in RegExp(
    r'(?<!=\d|zero|one|two|few|many|other)\{(\w+)[,}]',
  ).allMatches(message))
    m.group(1)!,
};

/// "Try on a page" is written in Spanish and English; German, French,
/// Italian and Portuguese carry the English text until phase 3 translates it.
/// The `pageTry` prefix includes the phase 2b export, draft and wishlist keys.
bool _awaitsTranslation(String locale, String key) =>
    locale != 'es' && key.startsWith('pageTry');

/// Brand names, units, codes and words that are the same in every language.
const Set<String> _sameEverywhere = <String>{
  'pageTrySetField',
  'chartTapLast',
  'pageTryRecentSlot',
  'toolsHueMagenta',
  'commonQualityLine',
  'appTitle',
  'collectionFamilyChip',
  'commonDeltaE',
  'commonOk',
  'commonRgb',
  'matchOkButton',
  'packFullLabel',
  'paletteOkButton',
  'settingsAiProviderOpenRouter',
  'settingsLanguageEnglish',
  'settingsLanguageFrench',
  'settingsLanguageGerman',
  'settingsLanguageItalian',
  'settingsLanguagePortuguese',
  'settingsLanguageSpanish',
  'swatchesHex',
  // "{sets} · {markers}" is only placeholders and a separator.
  'customBrandSummary',
};

/// What else a language legitimately spells like English (loanwords, product
/// line names, templates made only of placeholders). Anything else equal to
/// English is a missing translation.
const Map<String, Set<String>> _sameInLanguage = <String, Set<String>>{
  'es': <String>{
    'customSetsLabel',
    // "Series" is the same word in Spanish.
    'swatchesLines',
    'ideasDiaDeMuertosTitle',
    'ideasHoliColoursTitle',
    'collectionSets',
    'ideasMarkerSemantic',
    'ideasMinutes',
    'ideasRoleBase',
    'ideasTitle',
    'packLabel48Pastel',
    'packLabelPastel',
    'paletteVisionNormal',
    'reasonVariation',
    'roleBase',
    'swatchesAlternativeSemantics',
    'swatchesLabelPack',
    'swatchesScopePack',
  },
  'de': <String>{
    'collectionChartFormat',
    // German writes both as English does.
    'swatchShadingWarm',
    'swatchShadingNeutral',
    'customCodeLabel',
    'customNameLabel',
    'customSetsLabel',
    'ideasDiaDeMuertosTitle',
    'ideasHoliColoursTitle',
    'ideasSeasonWinter',
    'toolsHueOrange',
    'diaryPaletteTitle',
    'diaryStatusLabel',
    'categoryChallenges',
    'categorySignature',
    'ideasMarkerSemantic',
    'packLabelBasic',
    'packLabelBlossomPastels',
    'packLabelIllustration',
    'packLabelJapanVersion',
    'packLabelMidTones',
    'packLabelSweetPastels',
    'packLabelWhiteCase',
    'packLabelWhiteCaseVersion',
    'paletteChainOption',
    'paletteTitle',
    'paletteVisionNormal',
    'reasonVariation',
    'roleNeutral',
    'sceneCategoryFantasy',
    'settingsAppearanceSystem',
    'settingsExportBackup',
    'settingsImportBackup',
    'settingsLanguageSystem',
    'settingsVersion',
    'swatchesClassicPack',
    'swatchesDetailsTitle',
    'swatchesLabelPack',
    'swatchesScopePack',
    'variationPrefixWarm',
  },
  'fr': <String>{
    'collectionChartFormat',
    // Colour family names that French spells like English.
    'chartSheetFamilyOranges',
    'chartSheetFamilyTurquoises',
    'chartSheetFamilyViolets',
    'customCodeLabel',
    'ideasDiaDeMuertosTitle',
    'ideasHoliColoursTitle',
    'toolsHueOrange',
    'toolsHueViolet',
    'diaryDateLabel',
    'diaryNotesLabel',
    'diaryPaletteTitle',
    'diaryPhotosTitle',
    'categorySignature',
    'ideasCategoryTechnique',
    'ideasMinutes',
    'ideasRoleAccent',
    'ideasRoleBase',
    'ideasRoleBlush',
    'matchAlternatesTitle',
    'modeMonochrome',
    'modeRectangle',
    'packLabel48Pastel',
    'packLabelIllustration',
    'packLabelPastel',
    'packLabelPastels',
    'paletteChainOption',
    'paletteTitle',
    'roleAccent',
    'roleBase',
    'sceneCategoryFantasy',
    'sceneCategoryNature',
    'settingsVersion',
    'swatchesAlternativeSemantics',
    'swatchesCatalogueLabel',
  },
  'pt': <String>{
    'ideasHoliColoursTitle',
    'ideasMarkerSemantic',
    'ideasMinutes',
    'ideasRoleBase',
    'ideasRoleBlush',
    'packLabel48Pastel',
    'packLabelPastel',
    'paletteVisionDeuteranopia',
    'paletteVisionNormal',
    'paletteVisionProtanopia',
    'paletteVisionTritanopia',
    'reasonVariation',
    'roleBase',
    'swatchesAlternativeSemantics',
  },
  'it': <String>{
    'ideasDiaDeMuertosTitle',
    'ideasHoliColoursTitle',
    'ideasHanukkahCandlesTitle',
    'diaryPaletteTitle',
    'ideasMarkerSemantic',
    'matchCameraButton',
    'ideasMinutes',
    'ideasRoleBase',
    'paletteTitle',
    'paletteVisionDeuteranopia',
    'paletteVisionProtanopia',
    'paletteVisionTritanopia',
    'reasonVariation',
    'roleBase',
    'sceneCategoryFantasy',
    'swatchesAlternativeSemantics',
    'swatchesClassicPack',
    'swatchesLabelPack',
  },
};

void main() {
  const Map<String, String> deviceByLocale = <String, String>{
    'en': 'this device',
    'es': 'este dispositivo',
    'de': 'diesem Gerät',
    'fr': 'cet appareil',
    'it': 'questo dispositivo',
    'pt': 'neste dispositivo',
  };
  for (final MapEntry<String, String> entry in deviceByLocale.entries) {
    test('chart and photo messages say device in ${entry.key}', () {
      final AppLocalizations strings = lookupAppLocalizations(
        Locale(entry.key),
      );
      expect(
        strings.chartReadUnknown,
        contains(entry.key == 'pt' ? 'deste dispositivo' : entry.value),
      );
      expect(strings.chartReadNoPrints, contains(entry.value));
      expect(strings.matchPrivacyCaption, contains(entry.value));
    });
  }

  final Map<String, dynamic> en = _arb('en');
  final Map<String, Map<String, dynamic>> arbs = <String, Map<String, dynamic>>{
    for (final String locale in _others) locale: _arb(locale),
  };

  test('the template declares its own locale and the others theirs', () {
    expect(en['@@locale'], 'en');
    for (final String locale in _others) {
      expect(arbs[locale]!['@@locale'], locale, reason: locale);
    }
  });

  for (final String locale in _others) {
    group(locale, () {
      final Map<String, dynamic> arb = arbs[locale]!;

      test('defines exactly the same messages as English', () {
        expect(_messageKeys(arb), _messageKeys(en));
      });

      test('every message has non-empty text', () {
        for (final String key in _messageKeys(en)) {
          expect((en[key] as String).trim(), isNotEmpty, reason: 'en $key');
          expect((arb[key] as String).trim(), isNotEmpty, reason: key);
        }
      });

      test('uses the same placeholders as English', () {
        for (final String key in _messageKeys(en)) {
          expect(
            _placeholders(arb[key] as String),
            _placeholders(en[key] as String),
            reason: key,
          );
        }
      });

      test('is really translated', () {
        final Set<String> identical = <String>{
          for (final String key in _messageKeys(en))
            if (en[key] == arb[key] && !_awaitsTranslation(locale, key)) key,
        };
        expect(identical, <String>{
          for (final String key in <String>{
            ..._sameEverywhere,
            ..._sameInLanguage[locale]!,
          })
            if (!_awaitsTranslation(locale, key)) key,
        });
      });

      test('names the six languages, each in itself', () {
        expect(arb['settingsLanguageSpanish'], 'Español');
        expect(arb['settingsLanguageEnglish'], 'English');
        expect(arb['settingsLanguageGerman'], 'Deutsch');
        expect(arb['settingsLanguageFrench'], 'Français');
        expect(arb['settingsLanguagePortuguese'], 'Português');
        expect(arb['settingsLanguageItalian'], 'Italiano');
      });
    });
  }

  test('no language has metadata keys the template does not declare', () {
    final Set<String> declared = <String>{
      for (final String key in en.keys)
        if (key.startsWith('@') && !key.startsWith('@@')) key,
    };
    for (final String locale in _others) {
      final Set<String> own = <String>{
        for (final String key in arbs[locale]!.keys)
          if (key.startsWith('@') && !key.startsWith('@@')) key,
      };
      expect(own.difference(declared), isEmpty, reason: locale);
    }
  });

  test('the magnifier help is translated in every language', () {
    for (final String key in ['pageTryHint', 'pageTryHelpGestures']) {
      expect(en[key], contains('inspect'));
      expect(arbs['es']![key], contains('inspeccionar'));
      for (final String locale in ['de', 'fr', 'it', 'pt']) {
        expect(arbs[locale]![key], isNot(en[key]), reason: locale);
        expect(arbs[locale]![key], isNotEmpty, reason: locale);
      }
    }
  });
}
