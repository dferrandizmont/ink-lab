import 'package:flutter/widgets.dart';

/// The text scale up to which the interface keeps its usual layout. Above it
/// (accessibility sizes) the layouts that would break a word in the middle
/// adapt: they take fewer columns or stack.
const double inkLargeTextFrom = 1.15;

/// Whether [scaler] makes text larger than the usual layout holds. Measured
/// on a 16 dp font, so a scaler that is not linear (iOS Dynamic Type grows
/// small fonts more than large ones) is judged by the body text.
bool inkLargeText(TextScaler scaler) =>
    scaler.scale(16) / 16 > inkLargeTextFrom;
