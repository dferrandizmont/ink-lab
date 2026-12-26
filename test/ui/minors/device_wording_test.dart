import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app runs on tablets too: its texts say "device", never "phone".
final Map<String, RegExp> _phone = <String, RegExp>{
  'en': RegExp(r'phone', caseSensitive: false),
  'es': RegExp(r'm[oó]vil|tel[eé]fono', caseSensitive: false),
  'de': RegExp(r'Handy|Telefon|Smartphone', caseSensitive: false),
  'fr': RegExp(r'téléphone|smartphone', caseSensitive: false),
  'it': RegExp(r'telefono|cellulare|smartphone', caseSensitive: false),
  'pt': RegExp(r'telem[oó]vel|telefone|celular', caseSensitive: false),
};

void main() {
  _phone.forEach((String language, RegExp word) {
    test('no text says "phone": $language', () {
      final Map<String, Object?> arb = jsonDecode(
        File('lib/l10n/app_$language.arb').readAsStringSync(),
      ) as Map<String, Object?>;
      expect(<String>[
        for (final MapEntry<String, Object?> e in arb.entries)
          if (!e.key.startsWith('@') && word.hasMatch('${e.value}')) e.key,
      ], isEmpty);
    });
  });
}
