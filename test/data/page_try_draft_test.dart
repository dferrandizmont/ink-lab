import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/line_art/line_art_engine.dart';
import 'package:ink_lab/core/line_art/paint_state.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/data/page_try_draft.dart';

import '../support/editable_page.dart';

void main() {
  test('reads a fixed IPD3 draft in the ink-probe-fase0 format', () async {
    // IPD3 metadata and an ILAS v1 snapshot of an 8x8 painted region.
    const fixture =
        'SVBEMwAAAIBYJBp3eyJtYXJrZXJzIjp7IjEiOiJvaHVodV9vYWh1OlQyIn0sInVu'
        'ZG8iOltudWxsXSwicmVkbyI6W10sImVudHJ5SWQiOiJlMSIsImJhc2VQYWludGVk'
        'UGhvdG8iOiJiYXNlLmpwZyIsImhhc1Vuc2F2ZWRDaGFuZ2VzIjpmYWxzZX1JTEFT'
        'AAAAAQAAAP8AAAAMAAAAC2fZghh7IndpZHRoIjo4LCJoZWlnaHQiOjgsImsiOjEs'
        'InpvbmVzIjoxLCJwYXJhbXMiOnsicGFwZXJSYWRpdXMiOm51bGwsImJyYWRsZXlX'
        'aW5kb3ciOm51bGwsImJyYWRsZXlUIjowLjE1LCJtaW5TcGVjayI6bnVsbCwiZGFy'
        'a1NwZWNrTHVtYSI6NTUsInNvbGlkSW5rUGVyY2VudCI6MjgsImsiOjF9LCJwYWlu'
        'dCI6eyJjb2xvcnMiOnsiMSI6NDI4NTE0NzY0N30sInVuZG8iOltbMSxudWxsLDQy'
        'ODUxNDc2NDddXSwicmVkbyI6W10sInJldmlzaW9uIjoxfX14nPv/nzIAABiYP8F4'
        'nGNggAAAAAgAAQ==';
    final bytes = base64Decode(fixture);
    expect(PageTryDraft.peekBasePaintedPhoto(bytes), 'base.jpg');
    final draft = await PageTryDraft.decode(bytes);
    expect(draft.entryId, 'e1');
    expect(draft.hasUnsavedChanges, isFalse);
    expect(draft.prefillDecision, isNull);
    expect(draft.prefilledZones, isEmpty);
    // Written before the starting state was kept: it is not known.
    expect(draft.baseline, isNull);
    expect(draft.hasWorkToLose, isTrue);
    expect(draft.markers, {1: 'ohuhu_oahu:T2'});
    final engine = await LineArtEngine.restore(draft.snapshot);
    addTearDown(engine.dispose);
    expect((await engine.undo()).zones, [1]);
    expect((await engine.redo()).zones, [1]);
  });

  group('the state a page started from survives the draft', () {
    Future<PageTryDraft> unlinked({
      required Map<int, String> markers,
      Map<int, String>? baseline,
      bool keepBaselineColors = false,
    }) async {
      final page = await editablePageFixture();
      return PageTryDraft(
        page.snapshot,
        markers: markers,
        undoMarkers: page.undoMarkers,
        redoMarkers: page.redoMarkers,
        baseline: baseline,
        baselineColors: keepBaselineColors ? page.colors : null,
      );
    }

    test(
      'a clean unlinked draft stays clean after encode and decode',
      () async {
        final zone = (await editablePageFixture()).markers.keys.single;
        // "Keep my colours": the page starts from the colours it came with.
        final Map<int, String> auto = {zone: '~ohuhu_oahu:T2'};
        final draft = await unlinked(
          markers: auto,
          baseline: auto,
          keepBaselineColors: true,
        );
        expect(draft.hasWorkToLose, isFalse);
        final decoded = await PageTryDraft.decode(await draft.encode());
        expect(decoded.baseline, auto);
        expect(decoded.markerAssignments, auto);
        // The decoder still calls an unlinked draft changed, as before.
        expect(decoded.hasUnsavedChanges, isTrue);
        expect(decoded.hasWorkToLose, isFalse);
        expect(
          (await PageTryDraft.decode(await decoded.encode())).hasWorkToLose,
          isFalse,
        );
      },
    );

    test('a changed draft keeps what it changed from', () async {
      final zone = (await editablePageFixture()).markers.keys.single;
      final decoded = await PageTryDraft.decode(
        await (await unlinked(
          markers: {zone: 'ohuhu_oahu:G1'},
          baseline: {zone: '~ohuhu_oahu:T2'},
        )).encode(),
      );
      expect(decoded.baseline, {zone: '~ohuhu_oahu:T2'});
      expect(decoded.hasWorkToLose, isTrue);
      final blank = await PageTryDraft.decode(
        await (await unlinked(
          markers: {zone: 'ohuhu_oahu:G1'},
          baseline: <int, String>{},
        )).encode(),
      );
      expect(blank.baseline, isEmpty);
      expect(blank.hasWorkToLose, isTrue);
    });

    test(
      'a draft of the previous release, with no baseline, still reads',
      () async {
        final zone = (await editablePageFixture()).markers.keys.single;
        final old = await unlinked(markers: {zone: 'ohuhu_oahu:T2'});
        final bytes = await old.encode();
        expect(
          utf8.decode(bytes, allowMalformed: true),
          isNot(contains('baselineDiff')),
        );
        final decoded = await PageTryDraft.decode(bytes);
        expect(decoded.baseline, isNull);
        expect(decoded.hasUnsavedChanges, isTrue);
        // Unknown: it counts as changed, as it always did.
        expect(decoded.hasWorkToLose, isTrue);
      },
    );

    test(
      'the colours it started from are kept: same marker, other colour',
      () async {
        final page = await editablePageFixture();
        final zone = page.markers.keys.single;
        final int now = page.colors[zone]!;
        PageTryDraft draft(Map<int, int>? was) => PageTryDraft(
          page.snapshot,
          markers: page.markerAssignments,
          undoMarkers: page.undoMarkers,
          redoMarkers: page.redoMarkers,
          baseline: page.markerAssignments,
          baselineColors: was,
        );
        expect(draft({zone: now}).hasWorkToLose, isFalse);
        final same = await PageTryDraft.decode(
          await draft({zone: now}).encode(),
        );
        expect(same.baselineColors, {zone: now});
        expect(same.hasWorkToLose, isFalse);
        // Same marker id, a colour that is not the one painted now.
        final other = await PageTryDraft.decode(
          await draft({zone: now ^ 0x0000ff}).encode(),
        );
        expect(other.baselineColors, {zone: now ^ 0x0000ff});
        expect(other.markerAssignments, page.markerAssignments);
        expect(other.hasWorkToLose, isTrue);
        // Matching markers cannot establish whether the colours changed.
        final unknown = await PageTryDraft.decode(await draft(null).encode());
        expect(unknown.baselineColors, isNull);
        expect(unknown.hasWorkToLose, isTrue);
      },
    );

    test('a baseline that names no zone of the page is refused', () async {
      final page = await editablePageFixture();
      final metadata = utf8.encode(
        jsonEncode({
          'markers': {'${page.markers.keys.single}': 'ohuhu_oahu:T2'},
          'undo': [null],
          'redo': ['ohuhu_oahu:G1'],
          'baselineDiff': {'99': 'ohuhu_oahu:T2'},
        }),
      );
      final snapshot = page.snapshot.toBytes();
      const headerSize = 12;
      final int offset = headerSize + metadata.length;
      final bytes = Uint8List(offset + snapshot.length)
        ..setRange(headerSize, offset, metadata)
        ..setRange(offset, offset + snapshot.length, snapshot);
      ByteData.sublistView(bytes)
        ..setUint32(0, 0x49504433)
        ..setUint32(4, metadata.length)
        ..setUint32(8, getCrc32(metadata));
      await expectLater(
        PageTryDraft.decode(bytes),
        throwsA(isA<FormatException>()),
      );
    });
  });

  test('IPD3 also writes single-zone pages and can still read IPD1', () async {
    final page = await editablePageFixture();
    final Uint8List bytes = await page.forEntry('e1').encode();
    expect(ByteData.sublistView(bytes).getUint32(0), 0x49504433);
    final linked = await PageTryDraft.decode(bytes);
    expect(linked.entryId, 'e1');
    expect(linked.basePaintedPhoto, isNull);
    expect(linked.hasUnsavedChanges, isTrue);
    expect(linked.prefillDecision, isNull);
    expect(linked.prefilledZones, isEmpty);

    final legacyMetadata = utf8.encode(
      jsonEncode({
        'markers': {'${page.markers.keys.single}': 'ohuhu_oahu:T2'},
        'undo': [null],
        'redo': ['ohuhu_oahu:G1'],
      }),
    );
    final snapshot = page.snapshot.toBytes();
    const headerSize = 12;
    final int offset = headerSize + legacyMetadata.length;
    final legacy = Uint8List(offset + snapshot.length)
      ..setRange(headerSize, offset, legacyMetadata)
      ..setRange(offset, offset + snapshot.length, snapshot);
    ByteData.sublistView(legacy)
      ..setUint32(0, 0x49504431)
      ..setUint32(4, legacyMetadata.length)
      ..setUint32(8, getCrc32(legacyMetadata));
    final oldDraft = await PageTryDraft.decode(legacy);
    expect(PageTryDraft.peekBasePaintedPhoto(legacy), isNull);
    expect(oldDraft.entryId, isNull);
    expect(oldDraft.basePaintedPhoto, isNull);
    expect(oldDraft.hasUnsavedChanges, isTrue);
    expect(oldDraft.markers, page.markers);
    expect(oldDraft.snapshot.paintState, page.snapshot.paintState);
    expect(oldDraft.undoMarkers, page.undoMarkers);
    expect(oldDraft.redoMarkers, page.redoMarkers);
    expect(oldDraft.prefillDecision, isNull);
  });

  test(
    'IPD3 saves and reopens 100 grouped fills as a draft and Diary page',
    () async {
      const zones = 501, height = 80, width = zones * 3 - 1;
      const fills = 100;
      const colors = [0xff6a29ff, 0xff238b45];
      const ids = ['ohuhu_oahu:T2', 'ohuhu_oahu:G1'];
      final rgba = Uint8List(width * height * 4)
        ..fillRange(0, width * height * 4, 255);
      for (var y = 0; y < height; y++) {
        for (var x = 2; x < width; x += 3) {
          final i = (y * width + x) * 4;
          rgba.fillRange(i, i + 3, 0);
        }
      }
      final engine = await LineArtEngine.start();
      addTearDown(engine.dispose);
      await engine.preview(
        rgba,
        width,
        height,
        params: const LineArtParams(k: 0),
      );
      final page = await engine.commit();
      final background = page.backgroundZones;
      expect(background, hasLength(zones));
      final undo = <PageTryMarkerStep>[];
      for (var i = 0; i < fills; i++) {
        expect((await engine.fillBackground(colors[i % 2])).zones, background);
        undo.add((
          zone: null,
          marker: <int, String?>{
            for (final zone in background)
              zone: i == 0 ? null : ids[(i - 1) % 2],
          },
        ));
      }
      await engine.undo();
      undo.removeLast();
      final snapshot = await engine.snapshot();
      final draft = PageTryDraft(
        snapshot,
        markers: {for (final zone in background) zone: ids.first},
        undoMarkers: undo,
        redoMarkers: [
          (
            zone: null,
            marker: <int, String?>{
              for (final zone in background) zone: ids.last,
            },
          ),
        ],
        entryId: 'e1',
        basePaintedPhoto: 'base.jpg',
        hasUnsavedChanges: false,
      );
      final support = await Directory.systemTemp.createTemp('draft-test');
      addTearDown(() => support.delete(recursive: true));
      final store = PageTryDraftStore(directory: () async => support);

      await store.write(draft);
      final restored = (await store.read())!;
      expect(restored.entryId, 'e1');
      expect(restored.basePaintedPhoto, 'base.jpg');
      expect(restored.hasUnsavedChanges, isFalse);
      expect(await store.referencedNames(), {'base.jpg'});

      final diary = StoredArtworkDiaryRepository(
        InMemoryKeyValueStore(),
        photos: InMemoryArtworkPhotoStore(),
        storage: InMemoryArtworkDiaryStorage(),
      );
      await diary.save(
        ArtworkEntry(
          id: 'e1',
          title: 'Painted background',
          date: DateTime(2026, 12, 1),
          createdAtEpochMs: 1,
          photos: ['base.jpg'],
          paintedPhoto: 'base.jpg',
        ),
        editablePage: draft,
      );
      final Uint8List diaryBytes = (await diary.editablePageStore.read(
        'base.jpg',
      ))!;
      final ByteData diaryHeader = ByteData.sublistView(diaryBytes);
      expect(diaryHeader.getUint32(0), 0x49504433);
      final metadataLength = diaryHeader.getUint32(4);
      expect(metadataLength, greaterThan(1024 * 1024));
      final metadata = jsonDecode(
        utf8.decode(Uint8List.sublistView(diaryBytes, 12, 12 + metadataLength)),
      ) as Map<String, Object?>;
      expect(metadata.keys, unorderedEquals(['markers', 'undo', 'redo']));
      expect(PageTryDraft.peekBasePaintedPhoto(diaryBytes), isNull);
      final diaryPage = (await diary.editablePage('e1'))!;
      expect(diaryPage.entryId, isNull);
      expect(diaryPage.basePaintedPhoto, isNull);
      expect(diaryPage.hasUnsavedChanges, isTrue);
      for (final page in [restored, diaryPage]) {
        expect(page.markers, draft.markers);
        expect(page.undoMarkers.map((step) => step.zone), everyElement(isNull));
        expect(
          page.undoMarkers.map((step) => step.marker),
          draft.undoMarkers.map((step) => step.marker),
        );
        expect(page.redoMarkers.single.zone, isNull);
        expect(page.redoMarkers.single.marker, draft.redoMarkers.single.marker);
        expect(page.snapshot.paintState, draft.snapshot.paintState);

        final reopened = await LineArtEngine.restore(page.snapshot);
        addTearDown(reopened.dispose);
        expect((await reopened.undo()).zones, background);
        expect((await reopened.redo()).zones, background);
        expect((await reopened.redo()).zones, background);
      }
    },
  );

  test('unsupported or corrupt drafts are absent and keep cleanup uncertain', () async {
    final page = await editablePageFixture();
    final Uint8List bytes = await page
        .forEntry('e1', basePaintedPhoto: 'base.jpg')
        .encode();
    final support = await Directory.systemTemp.createTemp('draft-test');
    addTearDown(() => support.delete(recursive: true));
    final File file = File(
      '${support.path}/${PageTryDraftStore.folderName}/${PageTryDraftStore.fileName}',
    );
    await file.create(recursive: true);
    final store = PageTryDraftStore(directory: () async => support);
    final temporary = File('${file.path}.tmp');
    for (final damaged in [
      Uint8List.fromList(bytes)..[3] = 0x32, // IPD2
      Uint8List.fromList(bytes)..[3] = 0x34, // Unknown version
      Uint8List.fromList(bytes)..[8] ^= 1, // Metadata checksum
      Uint8List.fromList(bytes)..[bytes.length - 1] ^= 1, // Snapshot checksum
    ]) {
      expect(
        () => PageTryDraft.peekBasePaintedPhoto(damaged),
        throwsFormatException,
      );
      await expectLater(PageTryDraft.decode(damaged), throwsFormatException);
      await file.writeAsBytes(damaged);
      expect(await store.read(), isNull);
      expect(await file.readAsBytes(), damaged);
      expect(await store.referencedNames(), isNull);

      await file.writeAsBytes(bytes);
      await temporary.writeAsBytes(damaged);
      expect((await store.read())?.entryId, 'e1');
      expect(await temporary.readAsBytes(), damaged);
      expect(await store.referencedNames(), isNull);
      await store.clear();
      expect(await store.referencedNames(), isEmpty);
    }
  });

  test('the store retains a draft after a non-format decoding error', () async {
    final Directory support = await Directory.systemTemp.createTemp(
      'draft-test',
    );
    addTearDown(() => support.delete(recursive: true));
    final File file = File(
      '${support.path}/${PageTryDraftStore.folderName}/${PageTryDraftStore.fileName}',
    );
    await file.create(recursive: true);
    await file.writeAsBytes([1, 2, 3]);
    final store = PageTryDraftStore(
      directory: () async => support,
      decode: (bytes) async {
        expect(bytes, [1, 2, 3]);
        throw StateError('decode failed');
      },
    );

    expect(await store.read(), isNull);
    expect(await file.readAsBytes(), [1, 2, 3]);
  });

  test(
    'decode and peek enforce the IPD3 metadata cap before checksumming',
    () async {
      final page = await editablePageFixture();
      final oversized = await page.encode();
      ByteData.sublistView(oversized).setUint32(4, 0xffffffff);
      final limit = throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'Oversized draft metadata',
        ),
      );
      expect(() => PageTryDraft.peekBasePaintedPhoto(oversized), limit);
      await expectLater(PageTryDraft.decode(oversized), limit);
    },
  );

  test('visible marker history is bounded across both stacks', () async {
    final page = await editablePageFixture();
    final markerOnly = (
      zone: page.markers.keys.single,
      marker: 'ohuhu_oahu:T2',
    );
    Future<Uint8List> encode({int extra = 0, int hidden = 0}) => PageTryDraft(
      page.snapshot,
      markers: page.markers,
      undoMarkers: [
        ...page.undoMarkers,
        ...List.filled(PaintState.maxHistory ~/ 2 - 1, markerOnly),
      ],
      redoMarkers: [
        ...page.redoMarkers,
        ...List.filled(PaintState.maxHistory ~/ 2 - 1 + extra, markerOnly),
      ],
      hiddenRedo: hidden,
    ).encode();

    final restored = await PageTryDraft.decode(await encode());
    expect(
      restored.undoMarkers.length + restored.redoMarkers.length,
      PaintState.maxHistory,
    );
    final oversized = await encode(extra: 1);
    await expectLater(PageTryDraft.decode(oversized), throwsFormatException);
    final withHidden = await PageTryDraft.decode(
      await encode(extra: 1, hidden: 1),
    );
    expect(withHidden.hiddenRedo, 1);
    expect(
      withHidden.undoMarkers.length +
          withHidden.redoMarkers.length -
          withHidden.hiddenRedo,
      PaintState.maxHistory,
    );
  });
}
