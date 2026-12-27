import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'opaque_image_encoder.dart';

/// Builds a PDF of full-page images, one per page.
///
/// A PNG has no paper size: the print dialog has to guess it. Here each page
/// says how many millimetres it measures, and the document asks to be printed
/// at actual size.
///
/// Only what the printable chart needs (PDF 1.4, opaque RGB images), so no
/// package is added for it.
final class ImagePdf {
  ImagePdf({required this.title});

  /// The document's title, as readers show it.
  final String title;

  final List<
    ({double width, double height, int columns, int rows, Uint8List data})
  >
  _pages = [];

  /// Adds a page of [width] x [height] millimetres filled with [image], which
  /// must be opaque. The caller still owns [image].
  Future<void> addPage(
    ui.Image image, {
    required double width,
    required double height,
  }) async {
    final ByteData? raw = await image.toByteData();
    if (raw == null) throw StateError('The image could not be read.');
    final Uint8List data = await compressOpaqueRgb(
      Uint8List.sublistView(raw),
      image.width,
      image.height,
    );
    addCompressedPage(
      width: width,
      height: height,
      columns: image.width,
      rows: image.height,
      data: data,
    );
  }

  /// Adds an already deflated, row-major RGB raster. The paper size is in
  /// millimetres. [data] is retained until [build] and must not be modified.
  void addCompressedPage({
    required double width,
    required double height,
    required int columns,
    required int rows,
    required Uint8List data,
  }) => _pages.add((
    width: width,
    height: height,
    columns: columns,
    rows: rows,
    data: data,
  ));

  /// The whole document.
  Uint8List build() {
    final BytesBuilder out = BytesBuilder(copy: false);
    final List<int> offsets = <int>[];
    void text(String s) => out.add(latin1.encode(s));
    void object(String dictionary, [Uint8List? stream]) {
      offsets.add(out.length);
      text('${offsets.length} 0 obj\n$dictionary\n');
      if (stream != null) {
        text('stream\n');
        out.add(stream);
        text('\nendstream\n');
      }
      text('endobj\n');
    }

    // The second line, of bytes over 127, tells transfer tools it is binary.
    text('%PDF-1.4\n%\u00e2\u00e3\u00cf\u00d3\n');
    // 1 catalogue, 2 page tree, 3 information; then page, contents and image
    // of each page.
    object(
      '<< /Type /Catalog /Pages 2 0 R '
      '/ViewerPreferences << /PrintScaling /None /DisplayDocTitle true >> >>',
    );
    final String kids = <String>[
      for (int i = 0; i < _pages.length; i++) '${4 + i * 3} 0 R',
    ].join(' ');
    object('<< /Type /Pages /Count ${_pages.length} /Kids [$kids] >>');
    object('<< /Title ${_utf16(title)} /Producer (Ink Lab) >>');
    for (int i = 0; i < _pages.length; i++) {
      final page = _pages[i];
      final String size = '${_points(page.width)} ${_points(page.height)}';
      final int first = 4 + i * 3;
      object(
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $size] '
        '/Resources << /XObject << /Im ${first + 2} 0 R >> >> '
        '/Contents ${first + 1} 0 R >>',
      );
      final Uint8List draw = latin1.encode(
        'q ${_points(page.width)} 0 0 ${_points(page.height)} 0 0 cm /Im Do Q',
      );
      object('<< /Length ${draw.length} >>', draw);
      object(
        '<< /Type /XObject /Subtype /Image /Width ${page.columns} '
        '/Height ${page.rows} /ColorSpace /DeviceRGB /BitsPerComponent 8 '
        '/Filter /FlateDecode /Length ${page.data.length} >>',
        page.data,
      );
    }
    final int table = out.length;
    text('xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n');
    for (final int offset in offsets) {
      text('${offset.toString().padLeft(10, '0')} 00000 n \n');
    }
    text(
      'trailer\n<< /Size ${offsets.length + 1} /Root 1 0 R /Info 3 0 R >>\n'
      'startxref\n$table\n%%EOF\n',
    );
    return out.takeBytes();
  }

  static String _points(double millimetres) =>
      (millimetres * 72 / 25.4).toStringAsFixed(2);

  /// A PDF text string that holds any language.
  static String _utf16(String s) =>
      '<FEFF${<String>[for (final int unit in s.codeUnits) unit.toRadixString(16).padLeft(4, '0')].join()}>';
}
