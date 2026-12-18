/// Deliberately empty: see README.md.
///
/// Ink Lab imports `package:flutter_zxing/core.dart` only, and nothing that
/// file reaches imports `package:camera` (checked for flutter_zxing 4.2.0).
/// A future import of the scanner or the legacy API would fail to compile
/// here, which is the point: the live camera scanner is not part of the app.
library;
