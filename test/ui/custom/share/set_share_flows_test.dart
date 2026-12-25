import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/icons/ink_icons.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/set_sharing/set_file_format.dart';
import 'package:ink_lab/core/set_sharing/set_text_format.dart';
import 'package:ink_lab/core/set_sharing/shared_set.dart';
import 'package:ink_lab/ui/pages/custom/custom_paste_page.dart';
import 'package:ink_lab/ui/pages/custom/custom_set_page.dart';
import 'package:ink_lab/ui/pages/custom/custom_sets_sheet.dart';
import 'package:ink_lab/ui/pages/custom/share/set_file_io.dart';
import 'package:ink_lab/ui/pages/custom/share/set_import_page.dart';
import 'package:ink_lab/ui/pages/custom/share/share_text_page.dart';

import '../../../support/fake_share_sink.dart';
import '../../../support/l10n.dart';
import '../custom_ui_support.dart';
import 'set_share_support.dart';

// Sharing a set as text and as a file, and importing a set from a file or
// from pasted text (spec §4.11, §4.12, §8.2, §8.3), with custom markers
// offered through `debugOfferCustom`.

ValueKey<String> _k(String key) => ValueKey<String>(key);

CustomCatalog _catalog() => seedCatalog(
  <CustomMarkerSet>[
    seedSet('sbox00001', 'Ohuhu Amazon 80', <String>['3572', '193', '0', 'S1']),
    seedSet('sstudio01', 'Studio 48', <String>['193', 'T9']),
    seedSet('sempty001', 'Empty box', <String>[]),
  ],
  <CustomMarker>[
    seedMarker('3572', hex: 'e8a0a8', name: 'Incarnadine Pink'),
    seedMarker('193', hex: 'cc2222', name: 'Red'),
    seedMarker('0', hex: 'ffffff', name: 'Colorless Blender', blender: true),
    seedMarker('S1', name: 'Slate'),
    seedMarker('T9', hex: '112233', name: 'Night'),
  ],
);

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 40)),
  );
  await tester.pumpAndSettle();
}

Future<CustomHarness> _openSet(
  WidgetTester tester, {
  String setId = 'sbox00001',
  FakeShareSink? sink,
  CustomCatalog? catalog,
  Size size = const Size(390, 844),
}) async {
  final CustomHarness h = await CustomHarness.pump(
    tester,
    Launcher(
      onOpen: (BuildContext c) => CustomSetPage.open(c, setId, shareSink: sink),
    ),
    catalog: catalog ?? _catalog(),
    size: size,
  );
  await tester.tap(find.byKey(_k('launch')));
  await tester.pumpAndSettle();
  return h;
}

Future<void> _openMenuItem(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(_k('custom-set-overflow')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(_k(key)));
  await tester.pumpAndSettle();
}

Future<CustomHarness> _openSets(
  WidgetTester tester, {
  FakeSetFileIo? io,
  FakeShareSink? sink,
  CustomCatalog? catalog,
  MarkerBrand brand = MarkerBrand.custom,
}) async {
  final CustomHarness h = await CustomHarness.pump(
    tester,
    Launcher(
      onOpen: (BuildContext c) => showCustomSetsSheet(
        c,
        fileIo: io ?? FakeSetFileIo(),
        shareSink: sink,
      ),
    ),
    catalog: catalog ?? _catalog(),
    brand: brand,
  );
  await tester.tap(find.byKey(_k('launch')));
  await tester.pumpAndSettle();
  return h;
}

/// Sets sheet → Import a set → Open a file.
Future<void> _importFile(WidgetTester tester) async {
  await tester.tap(find.byKey(_k('custom-set-import')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(_k('import-open-file')));
  await _settle(tester);
}

/// The text of the notice slot under the import entry.
String _problem(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(_k('import-entry-problem'))).data!;

void main() {
  tearDown(tearDownCustom);

  group('Share set in the set menu', () {
    testWidgets('is offered, and an empty set cannot be shared', (
      tester,
    ) async {
      await _openSet(tester, setId: 'sempty001');
      await tester.tap(find.byKey(_k('custom-set-overflow')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.customSetShare), findsOneWidget);
      await tester.tap(find.byKey(_k('custom-set-share')));
      await tester.pumpAndSettle();
      // Disabled: nothing opened.
      expect(find.byKey(_k('share-as-text')), findsNothing);
    });

    testWidgets('Share set and Print chart do not wear the same icon', (
      tester,
    ) async {
      await _openSet(tester);
      await tester.tap(find.byKey(_k('custom-set-overflow')));
      await tester.pumpAndSettle();
      InkIcons iconOf(String key) => tester
          .widget<InkIcon>(
            find.descendant(
              of: find.byKey(_k(key)),
              matching: find.byType(InkIcon),
            ),
          )
          .icon;
      expect(iconOf('custom-set-share'), InkIcons.share);
      expect(iconOf('custom-set-print-chart'), InkIcons.printer);
    });

    testWidgets('the sheet offers text, file and image', (tester) async {
      await _openSet(tester);
      await _openMenuItem(tester, 'custom-set-share');
      expect(find.byKey(_k('share-as-text')), findsOneWidget);
      expect(find.byKey(_k('share-as-file')), findsOneWidget);
      expect(find.text(l10n.shareAsText), findsOneWidget);
      expect(find.text(l10n.shareAsTextHint), findsOneWidget);
      expect(find.text(l10n.shareAsFile), findsOneWidget);
      expect(find.text(l10n.shareAsFileHint), findsOneWidget);
      expect(find.byKey(_k('share-as-image')), findsOneWidget);
      expect(find.text(l10n.shareAsImage), findsOneWidget);
      expect(find.text(l10n.shareAsImageHint), findsOneWidget);
      expect(find.byType(InkWell), findsAtLeastNWidgets(3));
      expect(find.text('Ohuhu Amazon 80'), findsWidgets);
    });
  });

  group('As text', () {
    testWidgets('shows the block of the spec, its size, Copy and Share', (
      tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      final CustomHarness h = await _openSet(tester, sink: sink);
      await _openMenuItem(tester, 'custom-set-share');
      await tester.tap(find.byKey(_k('share-as-text')));
      await _settle(tester);
      final String expected = encodeSetText(
        SharedSet.fromCatalog(h.catalog, 'sbox00001'),
      );
      expect(
        expected,
        '```\nInk Lab set v1: Ohuhu Amazon 80\n\n'
        '3572 Incarnadine Pink #E8A0A8\n'
        '193 Red #CC2222\n'
        '0 [blender] Colorless Blender #FFFFFF\n'
        'S1 Slate #none\n```',
      );
      expect(
        tester
            .widget<TextFormField>(find.byKey(_k('share-text-field')))
            .initialValue,
        expected,
      );
      expect(
        find.text(l10n.shareTextSummary(4, expected.length)),
        findsOneWidget,
      );
      // Short: no Discord note, no parts.
      expect(find.byKey(_k('share-text-parts')), findsNothing);
      expect(find.text(l10n.shareTextDiscordNote), findsNothing);
    });

    testWidgets('Copy puts the exact text on the clipboard', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            copied =
                (call.arguments as Map<Object?, Object?>)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final CustomHarness h = await _openSet(tester);
      await _openMenuItem(tester, 'custom-set-share');
      await tester.tap(find.byKey(_k('share-as-text')));
      await _settle(tester);
      await tester.tap(find.byKey(_k('share-text-copy')));
      await _settle(tester);
      expect(
        copied,
        encodeSetText(SharedSet.fromCatalog(h.catalog, 'sbox00001')),
      );
      expect(find.text(l10n.shareCopied), findsOneWidget);
    });

    testWidgets('Share hands the text to the share sheet', (tester) async {
      final FakeShareSink sink = FakeShareSink();
      final CustomHarness h = await _openSet(tester, sink: sink);
      await _openMenuItem(tester, 'custom-set-share');
      await tester.tap(find.byKey(_k('share-as-text')));
      await _settle(tester);
      await tester.tap(find.byKey(_k('share-text-share')));
      await _settle(tester);
      expect(sink.sharedPlainTexts, <String>[
        encodeSetText(SharedSet.fromCatalog(h.catalog, 'sbox00001')),
      ]);
      expect(sink.sharedTexts, isEmpty);
    });

    testWidgets('a share sheet that fails says so', (tester) async {
      await _openSet(tester, sink: FakeShareSink(fail: true));
      await _openMenuItem(tester, 'custom-set-share');
      await tester.tap(find.byKey(_k('share-as-text')));
      await _settle(tester);
      await tester.tap(find.byKey(_k('share-text-share')));
      await _settle(tester);
      expect(find.text(l10n.shareSetFailed), findsOneWidget);
    });

    testWidgets('a long set: the Discord note and Copy in parts', (
      tester,
    ) async {
      final List<String> copies = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            copies.add(
              (call.arguments as Map<Object?, Object?>)['text'] as String,
            );
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final List<CustomMarker> markers = <CustomMarker>[
        for (int i = 0; i < 120; i++)
          seedMarker(
            'L${i.toString().padLeft(3, '0')}',
            hex: '${(i * 2).toRadixString(16).padLeft(2, '0')}80ff',
            name: 'A marker with a fairly long name $i',
          ),
      ];
      final CustomHarness h = await _openSet(
        tester,
        setId: 'slong0001',
        catalog: seedCatalog(<CustomMarkerSet>[
          seedSet('slong0001', 'Long set', <String>[
            for (final CustomMarker m in markers) m.code,
          ]),
        ], markers),
      );
      await _openMenuItem(tester, 'custom-set-share');
      await tester.tap(find.byKey(_k('share-as-text')));
      await _settle(tester);
      expect(find.text(l10n.shareTextDiscordNote), findsOneWidget);
      final List<String> parts = encodeSetTextParts(
        SharedSet.fromCatalog(h.catalog, 'slong0001'),
      );
      expect(parts.length, greaterThan(1));
      await tester.tap(find.byKey(_k('share-text-parts')));
      await _settle(tester);
      expect(find.text(l10n.sharePart(1, parts.length)), findsOneWidget);
      expect(find.text(l10n.sharePartsHint), findsOneWidget);
      for (final String part in parts) {
        expect(part.length, lessThanOrEqualTo(shareTextMessageLimit));
        expect(part, startsWith('```\nInk Lab set v1: Long set\n\n'));
      }
      // One tap copies one part and marks it.
      await tester.tap(find.byKey(_k('share-part-2')));
      await tester.pumpAndSettle();
      expect(copies, <String>[parts[1]]);
      expect(find.text(l10n.sharePartCopied), findsOneWidget);
      await tester.tap(find.byKey(_k('share-part-1')));
      await tester.pumpAndSettle();
      expect(copies, <String>[parts[1], parts[0]]);
      expect(find.text(l10n.sharePartCopied), findsNWidgets(2));
    });
  });

  group('As a file', () {
    testWidgets('hands over JSON named after the set, as application/json', (
      tester,
    ) async {
      final FakeShareSink sink = FakeShareSink();
      final CustomHarness h = await _openSet(tester, sink: sink);
      await _openMenuItem(tester, 'custom-set-share');
      await tester.tap(find.byKey(_k('share-as-file')));
      await _settle(tester);
      expect(sink.sharedTexts, hasLength(1));
      expect(sink.sharedTexts.single.name, 'Ohuhu Amazon 80.inklab-set.json');
      expect(sink.sharedMimeTypes, <String>['application/json']);
      final SharedSet back = decodeSetFile(
        Uint8List.fromList(utf8.encode(sink.sharedTexts.single.text)),
      );
      final SharedSet exported = SharedSet.fromCatalog(h.catalog, 'sbox00001');
      expect(back.name, exported.name);
      expect(
        back.markers.map(
          (SharedMarker m) => (m.code, m.name, m.hex, m.blender),
        ),
        exported.markers.map(
          (SharedMarker m) => (m.code, m.name, m.hex, m.blender),
        ),
      );
      // The sheet is gone, no failure shown.
      expect(find.byKey(_k('share-as-file')), findsNothing);
      expect(find.text(l10n.shareSetFailed), findsNothing);
    });

    testWidgets('the name is made safe for a file system', (tester) async {
      final FakeShareSink sink = FakeShareSink();
      await _openSet(
        tester,
        setId: 'sodd00001',
        sink: sink,
        catalog: seedCatalog(
          <CustomMarkerSet>[
            seedSet('sodd00001', 'A/B: "C"?', <String>['K1']),
          ],
          <CustomMarker>[seedMarker('K1', hex: '112233')],
        ),
      );
      await _openMenuItem(tester, 'custom-set-share');
      await tester.tap(find.byKey(_k('share-as-file')));
      await _settle(tester);
      expect(sink.sharedTexts.single.name, 'A_B_ _C__.inklab-set.json');
    });

    testWidgets('a share sheet that fails says so', (tester) async {
      await _openSet(tester, sink: FakeShareSink(fail: true));
      await _openMenuItem(tester, 'custom-set-share');
      await tester.tap(find.byKey(_k('share-as-file')));
      await _settle(tester);
      expect(find.text(l10n.shareSetFailed), findsOneWidget);
    });
  });

  group('Import a set', () {
    testWidgets('the entry offers pasted text and a file, nothing broken', (
      tester,
    ) async {
      await _openSets(tester);
      await tester.tap(find.byKey(_k('custom-set-import')));
      await tester.pumpAndSettle();
      expect(find.byType(SetImportPage), findsOneWidget);
      expect(find.text(l10n.importPasteText), findsOneWidget);
      expect(find.text(l10n.importOpenFile), findsOneWidget);
      expect(find.text(l10n.importEntryHint), findsOneWidget);
      expect(_problem(tester), isEmpty);
    });

    testWidgets('a valid file: preview, import, the new set, Undo', (
      tester,
    ) async {
      final FakeSetFileIo io = FakeSetFileIo()..offerText(setFileJson());
      // From another brand: the import selects the custom one and its Undo
      // still stands.
      final CustomHarness h = await _openSets(
        tester,
        io: io,
        brand: MarkerBrand.ohuhuOahu,
      );
      await _importFile(tester);
      // The preview: a new set named by the file, with its counts.
      expect(find.byKey(_k('import-set-name')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(_k('import-set-name')))
            .controller!
            .text,
        'Shared box',
      );
      expect(find.text(l10n.importSummary(2, 1, 0)), findsOneWidget);
      expect(find.text(l10n.importNewSet(3)), findsOneWidget);
      expect(h.catalog.setById('sbox00001')!.codes, hasLength(4));
      expect(io.discards, 1);
      await tester.tap(find.byKey(_k('import-apply')));
      await _settle(tester);
      final CustomMarkerSet imported = h.catalog.sets.firstWhere(
        (CustomMarkerSet s) => s.name == 'Shared box',
      );
      expect(imported.codes, <String>['N1', 'N2', '193']);
      // An imported colour is the shared one, as typed; yours stay yours.
      expect(h.catalog.markers['N1']!.hex, 'aabbcc');
      expect(h.catalog.markers['N2']!.hasColor, isFalse);
      expect(h.catalog.markers['193']!.hex, 'cc2222');
      expect(h.scope.settings.brand, MarkerBrand.custom);
      // The new set opens, with the notice and its Undo; the entry is gone.
      expect(find.byType(CustomSetPage), findsOneWidget);
      expect(find.byType(SetImportPage), findsNothing);
      expect(find.text(l10n.importAdded(3)), findsOneWidget);
      await tester.tap(find.text(l10n.paletteUndoButton));
      await _settle(tester);
      expect(
        h.catalog.sets.where((CustomMarkerSet s) => s.name == 'Shared box'),
        isEmpty,
      );
      expect(h.catalog.markers.containsKey('N1'), isFalse);
      expect(h.catalog.markers.containsKey('193'), isTrue);
    });

    testWidgets('the new markers count as yours: R2-Q3, ticked by default', (
      tester,
    ) async {
      final FakeSetFileIo io = FakeSetFileIo()..offerText(setFileJson());
      final CustomHarness h = await _openSets(tester, io: io);
      await _importFile(tester);
      await tester.tap(find.byKey(_k('import-apply')));
      await _settle(tester);
      // The coloured one is owned; the one without colour waits as intent.
      expect(h.scope.settings.settings.extraMarkerIds, contains('custom:N1'));
      expect(h.catalog.markers['N2']!.ownPending, isTrue);
    });

    testWidgets('unticking "I own these markers" owns none of the new ones', (
      tester,
    ) async {
      final FakeSetFileIo io = FakeSetFileIo()..offerText(setFileJson());
      final CustomHarness h = await _openSets(tester, io: io);
      await _importFile(tester);
      await tester.tap(find.byKey(_k('import-own')));
      await tester.pump();
      await tester.tap(find.byKey(_k('import-apply')));
      await _settle(tester);
      expect(
        h.scope.settings.settings.extraMarkerIds,
        isNot(contains('custom:N1')),
      );
      expect(h.catalog.markers['N2']!.ownPending, isFalse);
    });

    testWidgets(
      'reimporting an export creates a suffixed set with the same markers',
      (tester) async {
        final FakeShareSink sink = FakeShareSink();
        final FakeSetFileIo io = FakeSetFileIo();
        final CustomHarness h = await _openSets(tester, io: io, sink: sink);
        await tester.tap(find.byKey(_k('custom-set-sbox00001')));
        await tester.pumpAndSettle();
        await _openMenuItem(tester, 'custom-set-share');
        await tester.tap(find.byKey(_k('share-as-file')));
        await _settle(tester);
        io.offerText(sink.sharedTexts.single.text);
        // Back to the sets sheet's page: pop the set page, reopen the entry.
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(_k('launch')));
        await tester.pumpAndSettle();
        await _importFile(tester);
        // Every code is yours already, with the same colour or none.
        expect(find.text(l10n.importSummary(0, 4, 0)), findsOneWidget);
        expect(
          find.text(l10n.importSharedNotice(4, 'Ohuhu Amazon 80')),
          findsOneWidget,
        );
        expect(h.catalog.sets, hasLength(3));
        await tester.tap(find.byKey(_k('import-apply')));
        await _settle(tester);
        expect(h.catalog.sets.last.name, 'Ohuhu Amazon 80 (2)');
        expect(
          h.catalog.sets.last.codes,
          h.catalog.setById('sbox00001')!.codes,
        );
        expect(find.text(l10n.importAdded(4)), findsOneWidget);
        await tester.tap(find.text(l10n.paletteUndoButton));
        await _settle(tester);
        expect(h.catalog.sets, hasLength(3));
      },
    );

    testWidgets('a file with codes of another set: notice and prefix', (
      tester,
    ) async {
      final FakeSetFileIo io = FakeSetFileIo()..offerText(setFileJson());
      final CustomHarness h = await _openSets(tester, io: io);
      await _importFile(tester);
      // 193 is in "Ohuhu Amazon 80" and "Studio 48".
      expect(find.byKey(_k('import-notice')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(_k('import-notice'))).data,
        isNotEmpty,
      );
      await tester.tap(find.byKey(_k('import-prefix-button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_k('import-prefix-field')), 'X-');
      await tester.pumpAndSettle();
      expect(find.text(l10n.importSummary(3, 0, 0)), findsOneWidget);
      await tester.tap(find.byKey(_k('import-apply')));
      await _settle(tester);
      expect(
        h.catalog.sets
            .firstWhere((CustomMarkerSet s) => s.name == 'Shared box')
            .codes,
        <String>['X-N1', 'X-N2', 'X-193'],
      );
      // The other sets are untouched.
      expect(h.catalog.setById('sstudio01')!.codes, <String>['193', 'T9']);
    });

    testWidgets('a different colour keeps yours unless asked', (tester) async {
      final FakeSetFileIo io = FakeSetFileIo()
        ..offerText(
          setFileJson(
            markers: <Map<String, Object?>>[
              <String, Object?>{'code': '193', 'hex': '00ff00'},
              <String, Object?>{'code': 'N1', 'hex': 'aabbcc'},
            ],
          ),
        );
      final CustomHarness h = await _openSets(tester, io: io);
      await _importFile(tester);
      expect(find.byKey(_k('import-use-shared')), findsOneWidget);
      await tester.tap(find.byKey(_k('import-apply')));
      await _settle(tester);
      expect(h.catalog.markers['193']!.hex, 'cc2222');
    });

    testWidgets('going back from the preview writes nothing', (tester) async {
      final FakeSetFileIo io = FakeSetFileIo()..offerText(setFileJson());
      final CustomHarness h = await _openSets(tester, io: io);
      await _importFile(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(SetImportPage), findsOneWidget);
      expect(h.catalog.sets, hasLength(3));
      expect(h.catalog.markers.containsKey('N1'), isFalse);
    });

    testWidgets('cancelling the picker does nothing and says nothing', (
      tester,
    ) async {
      final FakeSetFileIo io = FakeSetFileIo();
      final CustomHarness h = await _openSets(tester, io: io);
      await _importFile(tester);
      expect(io.picks, 1);
      expect(io.reads, 0);
      expect(find.byType(SetImportPage), findsOneWidget);
      expect(_problem(tester), isEmpty);
      expect(h.catalog.sets, hasLength(3));
      // The row can be used again.
      io.offerText(setFileJson());
      await tester.tap(find.byKey(_k('import-open-file')));
      await _settle(tester);
      expect(find.byKey(_k('import-set-name')), findsOneWidget);
    });

    testWidgets('a file that is not a set says so and writes nothing', (
      tester,
    ) async {
      final FakeSetFileIo io = FakeSetFileIo()..offerText('this is not json');
      final CustomHarness h = await _openSets(tester, io: io);
      await _importFile(tester);
      expect(find.byType(SetImportPage), findsOneWidget);
      expect(_problem(tester), l10n.importFileInvalid);
      expect(io.discards, 1);
      expect(h.catalog.sets, hasLength(3));
    });

    testWidgets('a field that does not fit is named', (tester) async {
      final FakeSetFileIo io = FakeSetFileIo()
        ..offerText(
          setFileJson(
            markers: <Map<String, Object?>>[
              <String, Object?>{'code': 'A1', 'hex': 'NOTHEX'},
            ],
          ),
        );
      await _openSets(tester, io: io);
      await _importFile(tester);
      expect(
        _problem(tester),
        '${l10n.importFileInvalid}\n${l10n.importFileField('markers[0].hex')}',
      );
    });

    testWidgets('an unknown key is refused, naming it', (tester) async {
      final FakeSetFileIo io = FakeSetFileIo()
        ..offerText(setFileJson(extra: <String, Object?>{'colour': 'red'}));
      await _openSets(tester, io: io);
      await _importFile(tester);
      expect(
        _problem(tester),
        '${l10n.importFileInvalid}\n${l10n.importFileField('colour')}',
      );
    });

    testWidgets('a file from a newer Ink Lab says to update', (tester) async {
      final FakeSetFileIo io = FakeSetFileIo()
        ..offerText(setFileJson(version: 2));
      final CustomHarness h = await _openSets(tester, io: io);
      await _importFile(tester);
      expect(_problem(tester), l10n.importNewer);
      expect(h.catalog.sets, hasLength(3));
    });

    testWidgets('a file over 256 KB is refused without being read', (
      tester,
    ) async {
      final FakeSetFileIo io = FakeSetFileIo()
        ..offer(Uint8List(10), length: setFileMaxBytes + 1);
      await _openSets(tester, io: io);
      await _importFile(tester);
      expect(io.reads, 0);
      expect(io.discards, 1);
      expect(_problem(tester), l10n.importFileTooBig);
    });

    testWidgets('a picker that breaks says the file is not a set', (
      tester,
    ) async {
      final FakeSetFileIo io = FakeSetFileIo()
        ..next = SetFilePick(
          name: 'x.json',
          length: 10,
          read: () async => throw const FormatException('gone'),
        );
      await _openSets(tester, io: io);
      await _importFile(tester);
      expect(_problem(tester), l10n.importFileInvalid);
    });

    testWidgets('pasted text from the entry: preview, import, set page', (
      tester,
    ) async {
      final CustomHarness h = await _openSets(tester);
      await tester.tap(find.byKey(_k('custom-set-import')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_k('import-paste-text')));
      await tester.pumpAndSettle();
      expect(find.byType(CustomPastePage), findsOneWidget);
      await tester.enterText(
        find.byKey(_k('custom-paste-field')),
        '```\nInk Lab set v1: From Reddit\n\nQ1 Quill #112233\nQ2 Quartz #none\n```',
      );
      await tester.pump();
      await tester.tap(find.byKey(_k('custom-paste-check')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(_k('import-set-name')))
            .controller!
            .text,
        'From Reddit',
      );
      await tester.tap(find.byKey(_k('import-apply')));
      await _settle(tester);
      expect(
        h.catalog.sets
            .firstWhere((CustomMarkerSet s) => s.name == 'From Reddit')
            .codes,
        <String>['Q1', 'Q2'],
      );
      // The paste, the preview and the entry all closed.
      expect(find.byType(CustomPastePage), findsNothing);
      expect(find.byType(SetImportPage), findsNothing);
      expect(find.byType(CustomSetPage), findsOneWidget);
    });
  });
}
