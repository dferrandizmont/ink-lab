import 'collection_wheel.dart';
import 'colourless_blender.dart';
import 'compact_chart_layout.dart';
import 'model/marker_color.dart';

enum _Family {
  red,
  orange,
  yellow,
  green,
  blue,
  violet,
  pink,
  brown,
  grey,
  black,
  white,
}

// Basic colour words in English, Spanish, French, German, Italian and
// Portuguese. Languages share words such as "rosa", "verde" and "marron".
const Map<_Family, String> _words = <_Family, String>{
  _Family.red:
      'red reds rojo roja rojos rojas rouge rouges '
      'rot rote roten roter rotes rotem rosso rossa rossi rosse '
      'vermelho vermelha vermelhos vermelhas',
  _Family.orange:
      'orange oranges naranja naranjas anaranjado anaranjada anaranjados anaranjadas '
      'orangé orangée orangés orangées orangene orangenen orangener orangenes orangenem '
      'arancio arancione arancioni laranja laranjas '
      'alaranjado alaranjada alaranjados alaranjadas',
  _Family.yellow:
      'yellow yellows amarillo amarilla amarillos amarillas jaune jaunes '
      'gelb gelbe gelben gelber gelbes gelbem giallo gialla gialli gialle '
      'amarelo amarela amarelos amarelas',
  _Family.green:
      'green greens verde verdes vert verte verts vertes '
      'grün grüne grünen grüner grünes grünem verdi',
  _Family.blue:
      'blue blues azul azules bleu bleue bleus bleues '
      'blau blaue blauen blauer blaues blauem blu azzurro azzurra azzurri azzurre azuis',
  _Family.violet:
      'purple purples violet violets violeta violetas '
      'morado morada morados moradas púrpura púrpuras '
      'violette violettes pourpre pourpres mauve mauves '
      'violett violetten violetter violettes violettem lila lilás '
      'viola roxo roxa roxos roxas',
  _Family.pink:
      'pink pinks rosa rosas rose roses rosé rosée rosés rosées '
      'rosado rosada rosados rosadas rosato rosata rosati rosate',
  _Family.brown:
      'brown browns marrón marrones marron marrons café cafés '
      'castaño castaña castaños castañas pardo parda pardos pardas '
      'brun brune bruns brunes braun braune braunen brauner braunes braunem '
      'marrone marroni marrom castanho castanha castanhos castanhas',
  _Family.grey:
      'grey greys gray grays gris grises grise '
      'grau graue grauen grauer graues grauem grigio grigia grigi grigie '
      'cinza cinzas cinzento cinzenta cinzentos cinzentas',
  _Family.black:
      'black blacks negro negra negros negras noir noire noirs noires '
      'schwarz schwarze schwarzen schwarzer schwarzes schwarzem '
      'nero nera neri nere preto preta pretos pretas',
  _Family.white:
      'white whites blanco blanca blancos blancas blanc blanche blancs blanches '
      'weiß weiße weißen weißer weißes weißem bianco bianca bianchi bianche '
      'branco branca brancos brancas',
};

final Map<String, _Family> _familiesByWord = <String, _Family>{
  for (final MapEntry<_Family, String> entry in _words.entries)
    for (final String word in entry.value.split(' ')) _fold(word): entry.key,
};

final RegExp _combiningMarks = RegExp(r'[\u0300-\u036f]');
final Map<RegExp, String> _accents = <RegExp, String>{
  RegExp('[àáâãä]'): 'a',
  RegExp('[èéêë]'): 'e',
  RegExp('[ìíîï]'): 'i',
  RegExp('[òóôõö]'): 'o',
  RegExp('[ùúûü]'): 'u',
  RegExp('ñ'): 'n',
};

String _fold(String text) {
  String folded = text.trim().toLowerCase().replaceAll(_combiningMarks, '');
  for (final MapEntry<RegExp, String> entry in _accents.entries) {
    folded = folded.replaceAll(entry.key, entry.value);
  }
  return folded.replaceAll('ß', 'ss');
}

/// Markers in the family of an exact basic colour word, in catalogue order.
Iterable<MarkerColor> colourWordMatches(
  String query,
  Iterable<MarkerColor> markers,
) sync* {
  final _Family? family = _familiesByWord[_fold(query)];
  if (family == null) return;
  for (final MarkerColor marker in markers) {
    if (!isColourlessBlender(marker) && _familyOf(marker) == family) {
      yield marker;
    }
  }
}

_Family? _familyOf(MarkerColor marker) {
  final WheelDot? tone = WheelDot.of(marker);
  if (tone == null) return null;
  final double lightness = tone.lightness;
  return switch (compactFamilyFromOklch(lightness, tone.chroma, tone.hue)) {
    CompactFamily.reds => _Family.red,
    CompactFamily.oranges => _Family.orange,
    CompactFamily.yellows => _Family.yellow,
    CompactFamily.greens => _Family.green,
    CompactFamily.blues || CompactFamily.turquoises => _Family.blue,
    CompactFamily.violets => _Family.violet,
    CompactFamily.pinks => _Family.pink,
    CompactFamily.browns => _Family.brown,
    CompactFamily.greys when lightness < 0.29 => _Family.black,
    CompactFamily.greys when lightness >= 0.94 => _Family.white,
    CompactFamily.greys => _Family.grey,
  };
}
