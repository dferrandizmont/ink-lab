import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/core/set_sharing/qr_image.dart';
import 'package:ink_lab/core/set_sharing/set_qr_payload.dart';
import 'package:ink_lab/core/set_sharing/shared_set.dart';
import 'package:ink_lab/ui/pages/custom/custom_import_preview_page.dart';
import 'package:ink_lab/ui/pages/custom/custom_set_page.dart';
import 'package:ink_lab/ui/pages/custom/custom_sets_sheet.dart';
import 'package:ink_lab/ui/pages/custom/share/set_import_page.dart';
import 'package:ink_lab/ui/pages/custom/share/share_image_page.dart';
import 'package:ink_lab/ui/pages/match/image_picker_service.dart';

import '../../../support/fake_share_sink.dart';
import '../../../support/l10n.dart';
import '../custom_ui_support.dart';
import 'set_share_support.dart';

// Sharing a set as QR cards and importing it from images (spec §4.11, §4.12,
// §8.4–§8.6), with the QR engine, the card painter and the picker faked.

ValueKey<String> _k(String key) => ValueKey<String>(key);

/// Names of random letters, so they compress as little as real names do
/// at worst: the named cards then outnumber the nameless ones.
List<String> _names(int count, int length, int seed) {
  final Random random = Random(seed);
  return <String>[
    for (int i = 0; i < count; i++)
      String.fromCharCodes(<int>[
        for (int j = 0; j < length; j++) 97 + random.nextInt(26),
      ]),
  ];
}

String _hex(int i) => (i * 40503 % 0x1000000).toRadixString(16).padLeft(6, '0');

CustomCatalog _catalog() {
  final List<String> big = _names(230, 14, 1);
  final List<String> huge = _names(500, 40, 2);
  return seedCatalog(
    <CustomMarkerSet>[
      seedSet('sbox00001', 'Ohuhu Amazon 80', <String>['3572', '193', 'S1']),
      seedSet('sbigset01', 'Big box', <String>[
        for (int i = 0; i < big.length; i++) 'B$i',
      ]),
      seedSet('shugeset1', 'Huge box', <String>[
        for (int i = 0; i < huge.length; i++) 'H$i',
      ]),
    ],
    <CustomMarker>[
      seedMarker('3572', hex: 'e8a0a8', name: 'Incarnadine Pink'),
      seedMarker('193', hex: 'cc2222', name: 'Red'),
      seedMarker('S1', name: 'Slate'),
      for (int i = 0; i < big.length; i++)
        seedMarker('B$i', hex: _hex(i), name: big[i]),
      for (int i = 0; i < huge.length; i++)
        seedMarker('H$i', hex: _hex(i * 7), name: huge[i]),
    ],
  );
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 40)),
  );
  await tester.pumpAndSettle();
}

Future<void> _openImagePage(
  WidgetTester tester, {
  String setId = 'sbox00001',
  FakeShareSink? sink,
  FakeQrWriter? writer,
  Size size = const Size(390, 844),
}) async {
  await CustomHarness.pump(
    tester,
    Launcher(
      onOpen: (BuildContext c) => CustomSetPage.open(
        c,
        setId,
        shareSink: sink,
        qrTools: fakeQrTools(writer: writer),
      ),
    ),
    catalog: _catalog(),
    size: size,
  );
  await tester.tap(find.byKey(_k('launch')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(_k('custom-set-overflow')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(_k('custom-set-share')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(_k('share-as-image')));
  await _settle(tester);
}

Future<void> _openImport(
  WidgetTester tester, {
  required FakeOriginalPicker picker,
  required FakeQrReader reader,
}) async {
  await CustomHarness.pump(
    tester,
    Launcher(
      onOpen: (BuildContext c) => showCustomSetsSheet(
        c,
        fileIo: FakeSetFileIo(),
        qrTools: fakeQrTools(reader: reader, picker: picker),
      ),
    ),
    catalog: _catalog(),
  );
  await tester.tap(find.byKey(_k('launch')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(_k('custom-set-import')));
  await tester.pumpAndSettle();
}

Future<void> _tapAndSettle(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(_k(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(_k(key)));
  await _settle(tester);
}

String _slot(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(_k('import-entry-problem'))).data!;

SharedSet _shared(String name, int count) {
  final List<String> names = _names(count, 16, count);
  return SharedSet(
    name: name,
    markers: <SharedMarker>[
      for (int i = 0; i < count; i++)
        SharedMarker(code: 'Q$i', name: names[i], hex: _hex(i)),
    ],
  );
}

void main() {
  setUp(paintedCards.clear);
  tearDown(tearDownCustom);

  group('As an image', () {
    testWidgets('one card: drawn with the set, shared as one PNG', (
      tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      final FakeQrWriter writer = FakeQrWriter();
      await _openImagePage(tester, sink: sink, writer: writer);
      expect(find.byKey(ShareImagePage.pageKey), findsOneWidget);
      expect(writer.texts, hasLength(1));
      expect(decodeSetQrPart(writer.texts.single).group.count, 1);
      expect(paintedCards.single.spec.name, 'Ohuhu Amazon 80');
      expect(paintedCards.single.spec.markers, l10n.collectionMarkers(3));
      expect(paintedCards.single.spec.footer, l10n.shareCardFooter);
      // The colours of the set, in order; the one without is left out.
      expect(paintedCards.single.spec.colours, <String>['e8a0a8', 'cc2222']);
      expect(find.byKey(_k('share-image-card-1')), findsOneWidget);
      // One card: no position, no switch, no note.
      expect(find.byKey(_k('share-image-position')), findsNothing);
      expect(find.byKey(_k('share-image-names')), findsNothing);
      expect(find.byKey(_k('share-image-names-left-out')), findsNothing);

      await _tapAndSettle(tester, 'share-image-share');
      expect(sink.shared.single, hasLength(1));
      expect(sink.shared.single.single.name, 'Ohuhu Amazon 80.png');
      expect(sink.subjects.single, 'Ohuhu Amazon 80');
    });

    testWidgets('several cards: the pager, Leave out names and the count', (
      tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      await _openImagePage(tester, setId: 'sbigset01', sink: sink);
      final int named = paintedCards.length;
      expect(named, greaterThan(1));
      expect(
        tester.widget<Text>(find.byKey(_k('share-image-position'))).data,
        l10n.shareCard(1, named),
      );
      await tester.tap(find.byKey(_k('share-image-next')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(_k('share-image-position'))).data,
        l10n.shareCard(2, named),
      );
      // The switch says what it saves.
      expect(find.byKey(_k('share-image-names')), findsOneWidget);
      final Finder hint = find.textContaining(
        l10n.shareLeaveOutNamesHint(1, named).substring(0, 6),
      );
      expect(hint, findsWidgets);
      paintedCards.clear();
      await _tapAndSettle(tester, 'share-image-names-switch');
      final int nameless = paintedCards.length;
      expect(nameless, lessThan(named));
      expect(
        find.text(l10n.shareLeaveOutNamesHint(nameless, named)),
        findsOneWidget,
      );
      // Back to the first card of the new variant.
      if (nameless > 1) {
        expect(
          tester.widget<Text>(find.byKey(_k('share-image-position'))).data,
          l10n.shareCard(1, nameless),
        );
      }
      await _tapAndSettle(tester, 'share-image-share');
      expect(sink.shared.single, hasLength(nameless));
      // Switching back draws nothing again: the named cards are kept.
      paintedCards.clear();
      await _tapAndSettle(tester, 'share-image-names-switch');
      expect(paintedCards, isEmpty);
      await _tapAndSettle(tester, 'share-image-share');
      expect(sink.shared.last, hasLength(named));
      expect(sink.shared.last.first.name, 'Big box-1.png');
      expect(sink.shared.last.last.name, 'Big box-$named.png');
    });

    testWidgets('only the nameless cards fit: they are used, with the note', (
      tester,
    ) async {
      final FakeQrWriter writer = FakeQrWriter();
      await _openImagePage(tester, setId: 'shugeset1', writer: writer);
      expect(find.byKey(_k('share-image-names-left-out')), findsOneWidget);
      expect(find.text(l10n.shareNamesLeftOut), findsOneWidget);
      expect(find.byKey(_k('share-image-names')), findsNothing);
      final SharedSet back = decodeSetQr(writer.texts);
      expect(back.markers.every((SharedMarker m) => m.name.isEmpty), isTrue);
    });

    testWidgets('a card that cannot be drawn says so and shares nothing', (
      tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      await _openImagePage(
        tester,
        sink: sink,
        writer: FakeQrWriter(fail: true),
      );
      expect(find.text(l10n.shareSetFailed), findsOneWidget);
      await tester.tap(find.byKey(_k('share-image-share')));
      await tester.pumpAndSettle();
      expect(sink.shared, isEmpty);
    });

    testWidgets('the share sheet failing leaves a notice', (tester) async {
      await _openImagePage(tester, sink: FakeShareSink(fail: true));
      await _tapAndSettle(tester, 'share-image-share');
      expect(find.text(l10n.shareSetFailed), findsOneWidget);
    });
  });

  group('From images', () {
    late SharedSet set;
    late List<String> parts;

    setUp(() {
      set = _shared('Shared studio', 260);
      parts = encodeSetQr(set, shareId: 'SHARE1').parts;
    });

    testWidgets('one image with every card opens the preview', (tester) async {
      expect(parts.length, greaterThan(1));
      final FakeOriginalPicker picker = FakeOriginalPicker()..offer(<int>[1]);
      await _openImport(
        tester,
        picker: picker,
        reader: FakeQrReader(<int, List<String>>{1: parts}),
      );
      expect(find.byKey(_k('import-from-images')), findsOneWidget);
      expect(find.byKey(_k('import-take-photo')), findsOneWidget);
      await _tapAndSettle(tester, 'import-from-images');
      expect(picker.sources, <PhotoSource>[PhotoSource.gallery]);
      expect(picker.limits, <int>[setQrMaxImages]);
      expect(find.byKey(CustomImportPreviewPage.pageKey), findsOneWidget);
      expect(find.text(l10n.importNewSet(260)), findsOneWidget);
    });

    testWidgets('parts that are missing are shown and only they are added', (
      tester,
    ) async {
      final FakeOriginalPicker picker = FakeOriginalPicker()
        ..offer(<int>[1])
        ..offer(<int>[2]);
      final int last = parts.length;
      await _openImport(
        tester,
        picker: picker,
        reader: FakeQrReader(<int, List<String>>{
          1: parts.sublist(0, last - 1),
          2: <String>[parts.last],
        }),
      );
      await _tapAndSettle(tester, 'import-from-images');
      expect(find.byKey(CustomImportPreviewPage.pageKey), findsNothing);
      expect(find.byKey(_k('import-parts')), findsOneWidget);
      expect(find.text(l10n.importPartsRead(last - 1, last)), findsOneWidget);
      expect(find.byKey(_k('import-part-1-read')), findsOneWidget);
      expect(find.byKey(_k('import-part-$last-missing')), findsOneWidget);
      expect(_slot(tester), isEmpty);
      await _tapAndSettle(tester, 'import-parts-add');
      expect(find.byKey(CustomImportPreviewPage.pageKey), findsOneWidget);
    });

    testWidgets('a photo of a card goes through the camera', (tester) async {
      final SharedSet small = _shared('One card', 20);
      final FakeOriginalPicker picker = FakeOriginalPicker()..offer(<int>[5]);
      await _openImport(
        tester,
        picker: picker,
        reader: FakeQrReader(<int, List<String>>{5: encodeSetQr(small).parts}),
      );
      await _tapAndSettle(tester, 'import-take-photo');
      expect(picker.sources, <PhotoSource>[PhotoSource.camera]);
      expect(find.byKey(CustomImportPreviewPage.pageKey), findsOneWidget);
    });

    testWidgets('cards of another share are another set', (tester) async {
      final List<String> other = encodeSetQr(set, shareId: 'OTHER2').parts;
      final FakeOriginalPicker picker = FakeOriginalPicker()
        ..offer(<int>[1, 2]);
      await _openImport(
        tester,
        picker: picker,
        reader: FakeQrReader(<int, List<String>>{
          1: <String>[parts.first],
          2: <String>[other.last],
        }),
      );
      await _tapAndSettle(tester, 'import-from-images');
      expect(_slot(tester), l10n.importPartsMixed);
      expect(find.byKey(_k('import-parts')), findsOneWidget);
      expect(find.byKey(CustomImportPreviewPage.pageKey), findsNothing);
    });

    testWidgets('an image without a set, or not an image, says so', (
      tester,
    ) async {
      final FakeOriginalPicker picker = FakeOriginalPicker()
        ..offer(<int>[3])
        ..offer(<int>[99]);
      await _openImport(
        tester,
        picker: picker,
        reader: FakeQrReader(<int, List<String>>{
          3: <String>['https://example.com/not-a-set'],
        }),
      );
      await _tapAndSettle(tester, 'import-from-images');
      expect(_slot(tester), l10n.importNoQr);
      expect(find.byKey(_k('import-parts')), findsNothing);
      await _tapAndSettle(tester, 'import-from-images');
      expect(_slot(tester), l10n.importNoQr);
    });

    testWidgets('a damaged part, or two that clash, are refused', (
      tester,
    ) async {
      // The same part number with another chunk: the group is refused.
      final List<String> clash = encodeSetQr(
        _shared('Shared studio', 261),
        shareId: 'SHARE1',
      ).parts;
      final String forged = parts.first.replaceRange(
        0,
        parts.first.indexOf('/', 15),
        clash.first.substring(0, clash.first.indexOf('/', 15)),
      );
      final FakeOriginalPicker picker = FakeOriginalPicker()
        ..offer(<int>[1, 2]);
      await _openImport(
        tester,
        picker: picker,
        reader: FakeQrReader(<int, List<String>>{
          1: <String>[clash.first],
          2: <String>[forged],
        }),
      );
      await _tapAndSettle(tester, 'import-from-images');
      expect(_slot(tester), l10n.importPartsBroken);
      expect(find.byKey(CustomImportPreviewPage.pageKey), findsNothing);
    });

    testWidgets('a file too big is never loaded; an image declaring too '
        'many pixels is refused; both say so', (tester) async {
      final FakeOriginalPicker picker = FakeOriginalPicker()
        ..offer(<int>[250])
        ..offer(<int>[7]);
      final _TooBigReader reader = _TooBigReader();
      await _openImport(tester, picker: picker, reader: reader);
      await _tapAndSettle(tester, 'import-from-images');
      expect(_slot(tester), l10n.importImageTooBig);
      // 250 MB: refused from its size on disk, before any read.
      expect(reader.reads, 0);
      await _tapAndSettle(tester, 'import-from-images');
      expect(_slot(tester), l10n.importImageTooBig);
      expect(reader.reads, 1);
      expect(find.byKey(_k('import-parts')), findsNothing);
    });

    testWidgets('a newer code asks for an update', (tester) async {
      final FakeOriginalPicker picker = FakeOriginalPicker()..offer(<int>[4]);
      await _openImport(
        tester,
        picker: picker,
        reader: FakeQrReader(<int, List<String>>{
          4: <String>[parts.first.replaceFirst('ILS1/', 'ILS2/')],
        }),
      );
      await _tapAndSettle(tester, 'import-from-images');
      expect(_slot(tester), l10n.importNewer);
    });

    testWidgets('cancelling changes nothing; a refused camera says so', (
      tester,
    ) async {
      final FakeOriginalPicker picker = FakeOriginalPicker()
        ..cancel()
        ..deny();
      final FakeQrReader reader = FakeQrReader();
      await _openImport(tester, picker: picker, reader: reader);
      await _tapAndSettle(tester, 'import-from-images');
      expect(_slot(tester), isEmpty);
      expect(reader.reads, 0);
      expect(find.byKey(_k('import-parts')), findsNothing);
      await _tapAndSettle(tester, 'import-take-photo');
      expect(_slot(tester), l10n.matchCameraDenied);
    });

    testWidgets('leaving the page drops the parts read so far', (tester) async {
      final FakeOriginalPicker picker = FakeOriginalPicker()
        ..offer(<int>[1])
        ..offer(<int>[2]);
      await _openImport(
        tester,
        picker: picker,
        reader: FakeQrReader(<int, List<String>>{
          1: <String>[parts.first],
          2: parts.sublist(1),
        }),
      );
      await _tapAndSettle(tester, 'import-from-images');
      expect(find.byKey(_k('import-parts')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('launch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('custom-set-import')));
      await tester.pumpAndSettle();
      expect(find.byKey(SetImportPage.pageKey), findsOneWidget);
      expect(find.byKey(_k('import-parts')), findsNothing);
      // The rest alone is not the whole set.
      await _tapAndSettle(tester, 'import-from-images');
      expect(find.byKey(CustomImportPreviewPage.pageKey), findsNothing);
      expect(find.byKey(_k('import-parts')), findsOneWidget);
    });
  });
}

/// A reader whose every image declares too many pixels.
class _TooBigReader extends FakeQrReader {
  @override
  Future<List<String>> read(Uint8List encodedImage) async {
    reads++;
    throw const QrImageTooBig('10000 × 10000');
  }
}
