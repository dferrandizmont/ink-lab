import 'model/marker_color.dart';

// The one rule that tells a tool from a colour. It depends on nothing else, so
// every colour calculation can use it.

/// Whether [color] is the colourless blender (it has no colour of its own and
/// never takes part in a colour calculation). It stays a marker of the
/// collection: inventory, recording and backups treat it like any other.
///
/// A marker that says it explicitly ([MarkerColor.blender], custom markers)
/// is believed: a coloured custom `0` is a colour, and a custom blender with
/// any code is a blender. The bundled brands leave it `null` and are
/// recognised by the code `0` or a name with "blender". The hex never decides:
/// there are real white inks.
bool isColourlessBlender(MarkerColor color) =>
    color.blender ??
    (color.newCode == '0' ||
        color.newName.toLowerCase().contains('blender') ||
        color.oldName.toLowerCase().contains('blender'));
