/// Normalizes a marker code so that different spellings ("05", "5", "B315")
/// compare equal. Ported from the Kotlin `normalizeCodeForMatch`.
///
/// It lives in `core/` because custom marker codes use it as one of their
/// identity keys (see `custom_marker_codes.dart`); the AI layer re-exports it.
String normalizeCodeForMatch(String raw) {
  final String value = raw.trim().toUpperCase().replaceAll(RegExp(r'\.+$'), '');
  if (value.isEmpty) return '';
  if (value == '0.5') return value;
  if (RegExp(r'^\d{1,3}$').hasMatch(value)) {
    if (value == '0') return value;
    final int? numeric = int.tryParse(value);
    if (numeric == null) return value;
    return numeric >= 1 && numeric <= 99
        ? numeric.toString().padLeft(2, '0')
        : numeric.toString();
  }
  return value;
}
