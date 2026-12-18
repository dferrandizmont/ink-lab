import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/collection_export.dart';
import 'package:ink_lab/core/custom_marker_source.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/own_colors.dart';

import 'fixtures.dart';

// Custom markers through the general APIs: the brand, the repository and its
// change propagation (spec docs/ideas/custom-markers.md §5.1, §5.4).

final class _OwnSource implements OwnColorSource {
  _OwnSource(this.revision);

  @override
  Map<String, String> activeOwnColors = const <String, String>{};

  @override
  int revision;

  // A test source: it lives as long as the test.
  // ignore: close_sinks
  final StreamController<void> controller = StreamController<void>.broadcast(
    sync: true,
  );

  bool get listened => controller.hasListener;

  @override
  Stream<void> get changes => controller.stream;
}

CustomMarker _marker(String code, {String? hex, String name = ''}) =>
    CustomMarker(
      uid: code.toLowerCase().padRight(13, 'x').substring(0, 13),
      code: code,
      name: name,
      hex: hex,
      source: hex == null ? null : CustomColorSource.typed,
      ownPending: hex == null,
      updatedAtEpochMs: 1,
    );

CustomCatalog _catalog(
  int revision,
  List<CustomMarker> markers, {
  List<CustomMarkerSet>? sets,
}) => CustomCatalog(
  revision: revision,
  sets:
      sets ??
      <CustomMarkerSet>[
        CustomMarkerSet(
          id: 'sabcdefgh',
          name: 'Ohuhu Amazon 80',
          codes: <String>[for (final CustomMarker m in markers) m.code],
          createdAtEpochMs: 1,
        ),
      ],
  markers: <String, CustomMarker>{for (final m in markers) m.code: m},
);

MarkerRepository _repository(List<String> reads) => MarkerRepository(
  loadAsset: (String path) {
    reads.add(path);
    return jsonEncode(<Object>[color('R1', 'aa1122').toJson()]);
  },
);

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  group('MarkerBrand.custom', () {
    test('is the last value, with its id and labels', () {
      expect(MarkerBrand.values.last, MarkerBrand.custom);
      expect(MarkerBrand.custom.id, 'custom');
      expect(MarkerBrand.custom.label, 'Custom markers');
      expect(MarkerBrand.custom.shortLabel, 'Custom');
      expect(MarkerBrand.custom.id, customBrandId);
      expect(MarkerBrand.fromId('custom'), MarkerBrand.custom);
      expect(
        MarkerBrand.fromJson(MarkerBrand.custom.toJson()),
        MarkerBrand.custom,
      );
      expect(MarkerBrand.custom.isCustom, isTrue);
      expect(MarkerBrand.copic.isCustom, isFalse);
      expect(MarkerBrand.custom.hasRetailSets, isFalse);
      expect(MarkerBrand.custom.productLines, isEmpty);
    });

    test('has no asset; every other brand has one', () {
      expect(MarkerBrand.custom.assetFile, isNull);
      expect(() => MarkerBrand.custom.assetPath, throwsStateError);
      for (final MarkerBrand brand in MarkerBrand.bundled) {
        expect(brand.assetPath, 'assets/data/${brand.assetFile}');
      }
      expect(MarkerBrand.bundled, hasLength(MarkerBrand.values.length - 1));
      expect(MarkerBrand.bundled, isNot(contains(MarkerBrand.custom)));
    });

    test('is not pickable while custom markers are switched off', () {
      MarkerBrand.debugOfferCustom = false;
      addTearDown(() => MarkerBrand.debugOfferCustom = null);
      expect(MarkerBrand.pickable, MarkerBrand.bundled);
    });

    test('is pickable in the build with custom markers (1.8.0)', () {
      expect(customMarkersEnabled, isTrue);
      expect(MarkerBrand.pickable, MarkerBrand.values);
    });

    test('its groups are the sets, named from the catalogue', () {
      final CustomCatalog catalog = _catalog(
        1,
        <CustomMarker>[_marker('3572', hex: 'e8a0a8'), _marker('193')],
        sets: <CustomMarkerSet>[
          CustomMarkerSet(
            id: 'sabcdefgh',
            name: 'Ohuhu Amazon 80',
            codes: const <String>['3572', '193'],
            createdAtEpochMs: 1,
          ),
          CustomMarkerSet(
            id: 'szzzzzzzz',
            name: 'Studio 48',
            codes: const <String>['3572'],
            createdAtEpochMs: 2,
          ),
        ],
      );
      expect(
        brandGroups(MarkerBrand.custom, catalog).map((BrandLine l) => l.id),
        <String>['sabcdefgh', 'szzzzzzzz'],
      );
      expect(brandGroups(MarkerBrand.custom, CustomCatalog.empty), isEmpty);
      expect(
        brandGroups(MarkerBrand.copic, catalog),
        same(MarkerBrand.copic.productLines),
      );
      expect(
        MarkerBrand.custom.rangeLabels(<String>[
          'szzzzzzzz',
          'sabcdefgh',
        ], customCatalog: catalog),
        <String>['Ohuhu Amazon 80', 'Studio 48'],
      );
      expect(MarkerBrand.custom.rangeLabels(<String>['sabcdefgh']), isEmpty);
    });

    test('is never the brand of a whole range', () {
      expect(rangeBrandFor(MarkerBrand.copic, const []), MarkerBrand.copic);
      expect(
        rangeBrandFor(MarkerBrand.custom, const <MarkerBrand>[]),
        MarkerBrand.ohuhuOahu,
      );
      expect(
        rangeBrandFor(MarkerBrand.custom, const <MarkerBrand>[
          MarkerBrand.custom,
          MarkerBrand.arrtx,
          MarkerBrand.copic,
        ]),
        MarkerBrand.arrtx,
      );
    });
  });

  group('MarkerRepository and custom markers', () {
    test(
      'without a source the brand has no colours and reads no asset',
      () async {
        final List<String> reads = <String>[];
        final MarkerRepository repository = _repository(reads);
        final Future<List<MarkerColor>> first = repository.loadColors(
          MarkerBrand.custom,
        );
        expect(repository.loadColors(MarkerBrand.custom), same(first));
        expect(await first, isEmpty);
        expect(repository.peekColors(MarkerBrand.custom), isEmpty);
        expect(repository.customCatalog.isEmpty, isTrue);
        expect(reads, isEmpty);
        expect(repository.catalogRevision, 0);
      },
    );

    test(
      'loadColors gives the coloured markers, one future per revision',
      () async {
        final List<String> reads = <String>[];
        final MarkerRepository repository = _repository(reads);
        final InMemoryCustomMarkerSource source = InMemoryCustomMarkerSource(
          _catalog(1, <CustomMarker>[
            _marker('3572', hex: 'e8a0a8', name: 'Incarnadine Pink'),
            _marker('193'),
          ]),
        );
        repository.customMarkers = source;
        final Future<List<MarkerColor>> first = repository.loadColors(
          MarkerBrand.custom,
        );
        expect(repository.loadColors(MarkerBrand.custom), same(first));
        final List<MarkerColor> colors = await first;
        expect(colors.map((MarkerColor c) => c.colorId), <String>[
          'custom:3572',
        ]);
        expect(colors.single.lines, <String>['sabcdefgh']);
        expect(repository.peekColors(MarkerBrand.custom), same(colors));
        expect(reads, isEmpty);

        // A new snapshot: a new future and new objects for what changed.
        source.publish(
          _catalog(2, <CustomMarker>[
            _marker('3572', hex: 'e8a0a8', name: 'Incarnadine Pink'),
            _marker('193', hex: 'cc0000', name: 'Red'),
          ]),
        );
        final Future<List<MarkerColor>> second = repository.loadColors(
          MarkerBrand.custom,
        );
        expect(second, isNot(same(first)));
        expect(repository.loadColors(MarkerBrand.custom), same(second));
        final List<MarkerColor> next = await second;
        expect(next, isNot(same(colors)));
        expect(next.map((MarkerColor c) => c.newCode), <String>['3572', '193']);
        // The first answer is not rewritten behind its owner's back.
        expect(await first, hasLength(1));
      },
    );

    test('own colours never apply to custom markers', () async {
      final MarkerRepository repository = _repository(<String>[]);
      repository.ownColors = _OwnSource(1)
        ..activeOwnColors = <String, String>{'custom:3572': '000000'};
      repository.customMarkers = InMemoryCustomMarkerSource(
        _catalog(1, <CustomMarker>[_marker('3572', hex: 'e8a0a8')]),
      );
      final List<MarkerColor> colors = await repository.loadColors(
        MarkerBrand.custom,
      );
      expect(colors.single.hex, 'e8a0a8');
      expect(colors.single.hasOwnColor, isFalse);
    });

    test('the mixed collection catalogue takes owned custom markers', () async {
      MarkerBrand.debugOfferCustom = true;
      addTearDown(() => MarkerBrand.debugOfferCustom = null);
      final MarkerRepository repository = _repository(<String>[]);
      repository.customMarkers = InMemoryCustomMarkerSource(
        _catalog(1, <CustomMarker>[_marker('3572', hex: 'e8a0a8')]),
      );
      final List<MarkerColor> mixed = await repository.loadCollectionCatalog(
        brand: MarkerBrand.ohuhuOahu,
        settings: AppSettings(extraMarkerIds: const <String>{'custom:3572'}),
        scope: BrandScope.mixedBrands,
      );
      expect(
        mixed.map((MarkerColor c) => c.colorId),
        containsAll(<String>['ohuhu_oahu:R1', 'custom:3572']),
      );
    });

    test('catalogRevision moves on every change and never repeats', () async {
      final MarkerRepository repository = _repository(<String>[]);
      final List<int> seen = <int>[repository.catalogRevision];
      void expectNew() {
        final int revision = repository.catalogRevision;
        expect(seen, isNot(contains(revision)));
        expect(revision, greaterThan(seen.last));
        seen.add(revision);
      }

      final _OwnSource own = _OwnSource(2 * 1 + 1);
      repository.ownColors = own;
      expectNew();
      // An own colour stored.
      own.revision = 2 * 2 + 1;
      expectNew();
      // "Use my colours" off: the overlay's revision goes down.
      own.revision = 2 * 2;
      expectNew();
      // And on again: the overlay is back to a revision it had.
      own.revision = 2 * 2 + 1;
      expectNew();
      expect(repository.catalogRevision, seen.last);

      final InMemoryCustomMarkerSource custom = InMemoryCustomMarkerSource();
      repository.customMarkers = custom;
      expectNew();
      custom.publish(_catalog(1, <CustomMarker>[_marker('3572')]));
      expectNew();
      expect(repository.colorRevision, repository.catalogRevision);
    });

    test(
      'catalogChanges fires after the revision moved, once per change',
      () async {
        final MarkerRepository repository = _repository(<String>[]);
        final _OwnSource own = _OwnSource(1);
        repository.ownColors = own;
        final InMemoryCustomMarkerSource custom = InMemoryCustomMarkerSource();
        repository.customMarkers = custom;
        final List<int> heard = <int>[];
        final StreamSubscription<void> subscription = repository.catalogChanges
            .listen((_) => heard.add(repository.catalogRevision));
        await _flush();
        // A new listener hears the current state once.
        expect(heard, <int>[repository.catalogRevision]);

        final int before = repository.catalogRevision;
        custom.publish(_catalog(1, <CustomMarker>[_marker('3572')]));
        await _flush();
        expect(heard, hasLength(2));
        expect(heard.last, greaterThan(before));

        own
          ..revision = 3
          ..controller.add(null);
        await _flush();
        expect(heard, hasLength(3));
        expect(heard.last, greaterThan(heard[1]));

        // An event that changes nothing is not passed on.
        own.controller.add(null);
        await _flush();
        expect(heard, hasLength(3));

        // A revision read before the event arrives still notifies.
        own.revision = 5;
        final int read = repository.catalogRevision;
        own.controller.add(null);
        await _flush();
        expect(heard, hasLength(4));
        expect(heard.last, read);
        await subscription.cancel();
      },
    );

    test(
      'catalogChanges is one stream that can be listened to many times',
      () async {
        final MarkerRepository repository = _repository(<String>[]);
        expect(repository.catalogChanges, same(repository.catalogChanges));
        int a = 0, b = 0;
        final StreamSubscription<void> first = repository.catalogChanges.listen(
          (_) => a++,
        );
        final StreamSubscription<void> second = repository.catalogChanges
            .listen((_) => b++);
        final InMemoryCustomMarkerSource custom = InMemoryCustomMarkerSource();
        repository.customMarkers = custom;
        await _flush();
        expect((a, b), (2, 2));
        await first.cancel();
        await second.cancel();
      },
    );

    test('a replaced own-colour source never fills the cache', () async {
      final Completer<String> asset = Completer<String>();
      final MarkerRepository repository = MarkerRepository(
        loadAsset: (_) => asset.future,
      );
      repository.ownColors = _OwnSource(3)
        ..activeOwnColors = <String, String>{'ohuhu_oahu:R1': '111111'};
      final Future<List<MarkerColor>> first = repository.loadColors(
        MarkerBrand.ohuhuOahu,
      );
      // Another source at the same revision, before the asset arrives.
      repository.ownColors = _OwnSource(3)
        ..activeOwnColors = <String, String>{'ohuhu_oahu:R1': '222222'};
      final Future<List<MarkerColor>> second = repository.loadColors(
        MarkerBrand.ohuhuOahu,
      );
      asset.complete(jsonEncode(<Object>[color('R1', 'aa1122').toJson()]));
      expect((await first).single.hex, '111111');
      expect((await second).single.hex, '222222');
      expect(repository.peekColors(MarkerBrand.ohuhuOahu)!.single.hex, '222222');
      expect(
        (await repository.loadColors(MarkerBrand.ohuhuOahu)).single.hex,
        '222222',
      );
    });

    test('setting a source cancels the old subscription', () async {
      final MarkerRepository repository = _repository(<String>[]);
      final _OwnSource old = _OwnSource(1);
      repository.ownColors = old;
      expect(old.listened, isTrue);
      final _OwnSource next = _OwnSource(1);
      repository.ownColors = next;
      await _flush();
      expect(old.listened, isFalse);
      expect(next.listened, isTrue);
      // A source with the same revision still counts as a change.
      final int revision = repository.catalogRevision;
      repository.ownColors = _OwnSource(1);
      expect(repository.catalogRevision, greaterThan(revision));

      final InMemoryCustomMarkerSource custom = InMemoryCustomMarkerSource(
        _catalog(1, <CustomMarker>[_marker('3572', hex: 'e8a0a8')]),
      );
      repository.customMarkers = custom;
      expect(await repository.loadColors(MarkerBrand.custom), hasLength(1));
      repository.customMarkers = null;
      expect(await repository.loadColors(MarkerBrand.custom), isEmpty);
      int heard = 0;
      final StreamSubscription<void> subscription = repository.catalogChanges
          .listen((_) => heard++);
      await _flush();
      heard = 0;
      // The old source is not heard any more.
      custom.publish(_catalog(2, <CustomMarker>[_marker('3572')]));
      await _flush();
      expect(heard, 0);
      await subscription.cancel();
    });
  });

  group('InMemoryCustomMarkerSource', () {
    test('revisions only grow', () {
      final InMemoryCustomMarkerSource source = InMemoryCustomMarkerSource();
      expect(source.snapshot, same(CustomCatalog.empty));
      final CustomCatalog first = _catalog(5, <CustomMarker>[_marker('1')]);
      source.publish(first);
      expect(source.snapshot, same(first));
      source.publish(_catalog(2, <CustomMarker>[_marker('2')]));
      expect(source.snapshot.revision, 6);
      expect(source.snapshot.markers.keys, <String>['2']);
    });
  });

  group('collection CSV', () {
    test('a cell that reads as a formula stays text', () {
      final String csv = collectionCsv(<MarkerColor>[
        MarkerColor(
          brandId: customBrandId,
          newCode: 'A1',
          oldCode: 'A1',
          newName: '=HYPERLINK("x")',
          oldName: '=HYPERLINK("x")',
          hex: 'e8a0a8',
          sets: const <String>[],
          lines: const <String>[],
        ),
        for (final String name in <String>['+1', '-1', '@a', '\tb', 'Red'])
          MarkerColor(
            brandId: customBrandId,
            newCode: 'B${name.length}${name.codeUnitAt(0)}',
            oldCode: 'B',
            newName: name,
            oldName: name,
            hex: '000000',
            sets: const <String>[],
            lines: const <String>[],
          ),
      ]);
      final List<String> lines = csv.trim().split('\n');
      expect(lines[1], 'Custom markers,A1,"\'=HYPERLINK(""x"")",#E8A0A8,ok');
      expect(csv, contains(",'+1,"));
      expect(csv, contains(",'-1,"));
      expect(csv, contains(",'@a,"));
      expect(csv, contains(",'\tb,"));
      expect(csv, contains(',Red,'));
    });
  });
}
