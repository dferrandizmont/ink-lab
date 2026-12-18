import 'dart:typed_data';

import '../../../../core/set_sharing/qr_image.dart';
import '../../../share/set_card_renderer.dart';
import '../../../share/set_qr_zxing.dart';
import '../../match/image_picker_service.dart';

/// Draws one card of a set as a PNG.
typedef SetCardPainter = Future<Uint8List> Function(
  SetCardSpec spec,
  QrMatrix matrix, {
  required int card,
  required int total,
});

/// What the QR ways of sharing and importing a set work with: the QR engine,
/// the card renderer and the picker of original images. The app uses the
/// device's; tests hand in fakes.
final class SetQrTools {
  const SetQrTools({
    this.writer = systemQrWriter,
    this.reader = systemQrReader,
    this.renderCard = renderSetCard,
    this._picker,
  });

  final QrImageWriter writer;
  final QrImageReader reader;
  final SetCardPainter renderCard;
  final OriginalImagePicker? _picker;

  /// The images come from here; the platform picker unless a test gave one.
  OriginalImagePicker get picker => _picker ?? PlatformImagePickerService();
}
