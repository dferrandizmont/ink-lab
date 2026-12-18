import 'set_qr_payload.dart';
import 'shared_set.dart';

/// The two exports of a set as QR cards, with and without marker names, and
/// what the share page offers with them (spec §4.11):
///
/// - both fit and leaving the names out saves cards: a "Leave out names"
///   switch, off at first;
/// - only the nameless one fits in 8 cards: it is the one used, with a note;
/// - neither fits: no cards ("Too big for images").
///
/// Both variants share one share id; their CRCs tell them apart.
final class SetCardPlan {
  SetCardPlan._(this.named, this.nameless);

  /// Plans [set]; [shareId] makes the cards reproducible (tests).
  factory SetCardPlan.of(SharedSet set, {String? shareId}) {
    final SetQrExport named = encodeSetQr(set, shareId: shareId);
    final String? id =
        shareId ??
        (named.fits ? decodeSetQrPart(named.parts.first).group.shareId : null);
    return SetCardPlan._(
      named,
      encodeSetQr(set, includeNames: false, shareId: id),
    );
  }

  final SetQrExport named;
  final SetQrExport nameless;

  /// Some cards can be made.
  bool get fits => named.fits || nameless.fits;

  /// Only the cards without names fit in [setQrMaxParts].
  bool get namesLeftOut => !named.fits && nameless.fits;

  /// Leaving the names out is a choice worth offering: it saves cards.
  bool get canLeaveOutNames =>
      named.fits && nameless.fits && nameless.cardCount < named.cardCount;

  /// The export to draw. [leaveOutNames] counts only when it is a choice.
  SetQrExport export({bool leaveOutNames = false}) {
    if (namesLeftOut) return nameless;
    return canLeaveOutNames && leaveOutNames ? nameless : named;
  }
}
