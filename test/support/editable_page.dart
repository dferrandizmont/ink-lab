import 'dart:typed_data';

import 'package:ink_lab/core/line_art/line_art_engine.dart';
import 'package:ink_lab/data/page_try_draft.dart';

Future<PageTryDraft> editablePageFixture() async {
  const int size = 32;
  final rgba = Uint8List(size * size * 4)..fillRange(0, size * size * 4, 255);
  final engine = await LineArtEngine.start();
  try {
    await engine.preview(rgba, size, size);
    await engine.commit();
    await engine.tap(16, 16, 0xFFEE8710);
    await engine.tap(16, 16, 0xFF238B45);
    await engine.undo();
    final snapshot = await engine.snapshot();
    final draft = PageTryDraft.fromSnapshot(snapshot);
    return PageTryDraft(
      snapshot,
      markers: {draft.markers.keys.single: 'ohuhu_oahu:T2'},
      undoMarkers: [(zone: null, marker: null)],
      redoMarkers: [(zone: null, marker: 'ohuhu_oahu:G1')],
    );
  } finally {
    await engine.dispose();
  }
}
