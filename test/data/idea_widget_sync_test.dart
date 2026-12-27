import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/ideas_engine.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/data/idea_widget_sync.dart';

import '../support/custom_markers.dart';
import '../support/l10n.dart';

MarkerRepository _markers() =>
    MarkerRepository(loadAsset: (String path) => File(path).readAsStringSync());

/// A sync over in-memory stores that records what it writes.
({
  IdeaWidgetSync sync,
  List<String> writes,
  AppSettingsRepository settings,
  DriedMarkerRepository dried,
  OwnColorRepository ownColors,
})
_rig({
  AppLanguage language = AppLanguage.english,
  bool? enabled,
  IdeaWidgetWriter? writer,
  List<Locale> device = const <Locale>[Locale('en', 'US')],
}) {
  final InMemoryKeyValueStore store = InMemoryKeyValueStore();
  final StoredAppSettingsRepository settings = StoredAppSettingsRepository(
    store,
    initial: AppScope.previewSettings().copyWith(language: language),
  );
  final List<String> writes = <String>[];
  final MarkerRepository markers = _markers();
  final StoredOwnColorRepository ownColors = StoredOwnColorRepository(store);
  markers.ownColors = OwnColorOverlay(settings: settings, colors: ownColors);
  final StoredDriedMarkerRepository dried = StoredDriedMarkerRepository(store);
  final IdeaWidgetSync sync = IdeaWidgetSync(
    settings: settings,
    markers: markers,
    dried: dried,
    writer: writer ?? (String json) async => writes.add(json),
    enabled: enabled,
    deviceLocales: () => device,
    debounce: Duration.zero,
  );
  return (
    sync: sync,
    writes: writes,
    settings: settings,
    dried: dried,
    ownColors: ownColors,
  );
}

Map<String, Object?> _decode(String json) =>
    jsonDecode(json) as Map<String, Object?>;

/// The Kotlin widget's way of choosing the day's idea (`IdeaWidgetProvider`):
/// the days since the epoch from a plain civil-date count, no time zones.
int _kotlinIndex(DateTime day, int count) {
  int daysFromCivil(int y, int m, int d) {
    final int yy = m <= 2 ? y - 1 : y;
    final int era = (yy >= 0 ? yy : yy - 399) ~/ 400;
    final int yoe = yy - era * 400;
    final int doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) ~/ 5 + d - 1;
    final int doe = yoe * 365 + yoe ~/ 4 - yoe ~/ 100 + doy;
    return era * 146097 + doe - 719468;
  }

  final int days =
      daysFromCivil(day.year, day.month, day.day) - daysFromCivil(2024, 1, 1);
  return ((days % count) + count) % count;
}

void main() {
  test(
    'the home widget includes other owned brands only in mixed scope',
    () async {
      final rig = _rig();
      await rig.settings.setOwnedSetIds({});
      await rig.settings.setOwnedMarkerCodes({'ohuhu_oahu:B08', 'decotime:91'});
      await rig.settings.setScope(BrandScope.mixedBrands);
      await rig.sync.sync();
      final deco = (await _markers().loadColors(MarkerBrand.decoTime))
          .firstWhere((c) => c.newCode == '91');
      final hex = ideaWidgetHex(deco.hex)!;
      // Whether an idea of the last write uses the DecoTime marker.
      bool usesDeco() => (_decode(rig.writes.last)['items']! as List<Object?>)
          .cast<Map<String, Object?>>()
          .any((item) => (item['colors']! as List<Object?>).contains(hex));
      expect(usesDeco(), isTrue);
      await rig.settings.setScope(BrandScope.singleBrand);
      await rig.sync.sync();
      expect(usesDeco(), isFalse);
    },
  );
  group('the widget JSON', () {
    test('lists every idea in the catalogue order, with the epoch', () async {
      final rig = _rig();
      await rig.sync.sync();
      final Map<String, Object?> json = _decode(rig.writes.single);

      expect(json['epoch'], '2024-01-01');
      final List<Object?> items = json['items']! as List<Object?>;
      expect(items.length, IdeasEngine.presets.length);
      expect(
        <Object?>[for (final Object? i in items) (i! as Map)['id']],
        <String>[for (final IdeaPreset p in IdeasEngine.presets) p.id],
      );
      final Map<Object?, Object?> first = items.first! as Map;
      expect(
        first.keys,
        containsAll(<String>[
          'id',
          'title',
          'summary',
          'category',
          'minutes',
          'colors',
        ]),
      );
      expect(first['minutes'], IdeasEngine.presets.first.minutes);
    });

    test('colours are #RRGGBB, at most five, from the user markers', () async {
      final rig = _rig();
      await rig.sync.sync();
      final List<Object?> items =
          _decode(rig.writes.single)['items']! as List<Object?>;
      final RegExp hex = RegExp(r'^#[0-9A-F]{6}$');
      var withColors = 0;
      for (final Object? item in items) {
        final List<Object?> colors = (item! as Map)['colors']! as List<Object?>;
        expect(colors.length, lessThanOrEqualTo(5));
        for (final Object? c in colors) {
          expect(c, matches(hex));
        }
        if (colors.isNotEmpty) withColors++;
      }
      expect(withColors, greaterThan(0));
    });

    test('texts follow the app language and the minutes pattern', () {
      final List<MarkerColor> none = <MarkerColor>[];
      for (final (AppLocalizations l, String label, String fmt)
          in <(AppLocalizations, String, String)>[
            (l10n, 'Idea of the day', '{n} min'),
            (l10nEs, 'Idea del día', '{n} min'),
            (l10nDe, 'Idee des Tages', '{n} Min.'),
          ]) {
        final Map<String, Object?> json = _decode(
          buildIdeaWidgetJson(l10n: l, candidates: none),
        );
        expect(json['label'], label);
        expect(json['minutesFmt'], fmt);
        final Map<Object?, Object?> first =
            (json['items']! as List<Object?>).first! as Map;
        expect(first['title'], l.ideaTitle(IdeasEngine.presets.first));
        expect(first['summary'], l.ideaSummary(IdeasEngine.presets.first));
      }
      expect(
        l10nEs.ideaTitle(IdeasEngine.presets.first),
        isNot(l10n.ideaTitle(IdeasEngine.presets.first)),
      );
    });

    test('a forced language wins; "system" follows the device', () async {
      final es = _rig(language: AppLanguage.spanish);
      await es.sync.sync();
      expect(_decode(es.writes.single)['label'], 'Idea del día');

      final system = _rig(
        language: AppLanguage.system,
        device: const <Locale>[Locale('ca'), Locale('de', 'AT')],
      );
      await system.sync.sync();
      expect(_decode(system.writes.single)['label'], 'Idee des Tages');

      expect(
        ideaWidgetLocale(AppLanguage.system, const <Locale>[Locale('ja')]),
        const Locale('en'),
      );
    });

    test('catalogue hex values are normalised or dropped', () {
      expect(ideaWidgetHex('ffcc00'), '#FFCC00');
      expect(ideaWidgetHex('#ffcc00'), '#FFCC00');
      expect(ideaWidgetHex('ffcc0'), isNull);
      expect(ideaWidgetHex('zzzzzz'), isNull);
    });
  });

  group("today's idea", () {
    test('the Kotlin day count picks the same idea as featuredFor', () {
      final int count = IdeasEngine.presets.length;
      for (
        DateTime d = DateTime(2024);
        d.isBefore(DateTime(2032));
        d = DateTime(d.year, d.month, d.day + 1)
      ) {
        expect(
          IdeasEngine.presets[_kotlinIndex(d, count)].id,
          IdeasEngine.featuredFor(d).id,
          reason: '$d',
        );
      }
    });
  });

  group('the sync', () {
    test('does nothing off Android unless a writer is injected', () async {
      var called = false;
      final InMemoryKeyValueStore store = InMemoryKeyValueStore();
      final StoredAppSettingsRepository settings = StoredAppSettingsRepository(
        store,
        initial: AppScope.previewSettings(),
      );
      // No writer: the host running the tests is not Android, so the real
      // (plugin) writer is never reached.
      final IdeaWidgetSync sync = IdeaWidgetSync(
        settings: settings,
        markers: _markers(),
        dried: StoredDriedMarkerRepository(store),
      );
      expect(sync.enabled, isFalse);
      await sync.sync();
      sync.start(observeLifecycle: false);
      await sync.dispose();

      final rig = _rig(
        enabled: false,
        writer: (String json) async => called = true,
      );
      await rig.sync.sync();
      rig.sync.start(observeLifecycle: false);
      expect(called, isFalse);
    });

    test('swallows a failing writer', () async {
      final rig = _rig(
        writer: (String json) async => throw StateError('no widget'),
      );
      await rig.sync.sync();
    });

    test('swallows a catalogue that cannot load', () async {
      final InMemoryKeyValueStore store = InMemoryKeyValueStore();
      final StoredAppSettingsRepository settings = StoredAppSettingsRepository(
        store,
        initial: AppScope.previewSettings(),
      );
      final List<String> writes = <String>[];
      final IdeaWidgetSync sync = IdeaWidgetSync(
        settings: settings,
        markers: MarkerRepository(
          loadAsset: (String path) => throw const FileSystemException('x'),
        ),
        dried: StoredDriedMarkerRepository(store),
        writer: (String json) async => writes.add(json),
      );
      await sync.sync();
      // The ideas are still written, only without colours.
      final List<Object?> items =
          _decode(writes.single)['items']! as List<Object?>;
      expect(items, isNotEmpty);
    });

    test('writes at start and again when the language changes', () async {
      final rig = _rig();
      rig.sync.start(observeLifecycle: false);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(rig.writes, isNotEmpty);
      expect(_decode(rig.writes.last)['label'], 'Idea of the day');

      await rig.settings.setLanguage(AppLanguage.spanish);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(_decode(rig.writes.last)['label'], 'Idea del día');
      await rig.sync.dispose();
    });
  });

  group('only what the widget uses', () {
    test('the first sync always writes', () async {
      final rig = _rig();
      await rig.sync.sync();
      expect(rig.writes.length, 1);
    });

    test('ten favourite changes write nothing', () async {
      final rig = _rig();
      await rig.sync.sync();
      for (int i = 0; i < 10; i++) {
        await rig.settings.toggleFavorite('ohuhu_oahu:B0$i');
      }
      await rig.sync.sync();
      expect(
        rig.writes.length,
        1,
        reason: 'a favourite is not in the widget JSON',
      );
    });

    test('a burst of favourite changes schedules no widget job', () async {
      final rig = _rig();
      rig.sync.start(observeLifecycle: false);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(rig.writes.length, 1, reason: 'the start-up write');

      for (int i = 0; i < 10; i++) {
        await rig.settings.toggleFavorite('ohuhu_oahu:B0$i');
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(rig.writes.length, 1, reason: 'ten favourites');
      await rig.sync.dispose();
    });

    test('the other settings outside the collection write nothing', () async {
      final rig = _rig();
      await rig.sync.sync();
      await rig.settings.setThemeMode(AppThemeMode.dark);
      await rig.settings.setRailExpanded(true);
      await rig.settings.setNameDisplayMode(NameDisplayMode.both);
      await rig.settings.setMatchSuggestUnowned(false);
      await rig.settings.setOnboardingCompleted(true);
      await rig.sync.sync();
      expect(rig.writes.length, 1);
    });

    test('coming back to the front with the same collection writes nothing', () async {
      final rig = _rig();
      await rig.sync.sync();
      rig.sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(rig.writes.length, 1);
    });

    test('a forced language ignores the device languages', () async {
      final List<Locale> device = <Locale>[const Locale('en', 'US')];
      final rig = _rig(device: device);
      await rig.sync.sync();

      device
        ..clear()
        ..add(const Locale('de', 'AT'));
      await rig.sync.sync();

      expect(rig.writes.length, 1, reason: 'the resolved language is en');
    });

    test('"system" language follows the device languages', () async {
      final List<Locale> device = <Locale>[const Locale('en', 'US')];
      final rig = _rig(language: AppLanguage.system, device: device);
      await rig.sync.sync();
      expect(_decode(rig.writes.single)['label'], 'Idea of the day');

      device
        ..clear()
        ..add(const Locale('de', 'AT'));
      await rig.sync.sync();

      expect(rig.writes.length, 2);
      expect(_decode(rig.writes.last)['label'], 'Idee des Tages');
    });

    test('every input the widget reads writes again', () async {
      final rig = _rig();
      await rig.sync.sync();
      expect(rig.writes.length, 1);

      // The collection: a marker the user owns.
      await rig.settings.setOwnedMarkerCodes(<String>{'ohuhu_oahu:B08'});
      await rig.sync.sync();
      expect(rig.writes.length, 2, reason: 'the collection');

      // The scope.
      await rig.settings.setScope(BrandScope.mixedBrands);
      await rig.sync.sync();
      expect(rig.writes.length, 3, reason: 'the scope');

      // The brand.
      await rig.settings.setBrand(MarkerBrand.decoTime);
      await rig.sync.sync();
      expect(rig.writes.length, 4, reason: 'the brand');

      // A dried-out marker.
      await rig.dried.add('ohuhu_oahu:B08');
      await rig.sync.sync();
      expect(rig.writes.length, 5, reason: 'a dried-out marker');

      // The colour the user stored for a marker.
      await rig.ownColors.set('ohuhu_oahu:B08', 'ff0000');
      await rig.sync.sync();
      expect(rig.writes.length, 6, reason: 'an own colour');

      // "Use my colours" switched off: the effective colours change.
      await rig.settings.setUseOwnColors(false);
      await rig.sync.sync();
      expect(rig.writes.length, 7, reason: '"Use my colours"');

      // The language.
      await rig.settings.setLanguage(AppLanguage.spanish);
      await rig.sync.sync();
      expect(rig.writes.length, 8, reason: 'the language');

      // Nothing changed since: no further write.
      await rig.sync.sync();
      expect(rig.writes.length, 8);
    });

    test('a write that failed is tried again', () async {
      final List<String> writes = <String>[];
      var fail = true;
      final rig = _rig(
        writer: (String json) async {
          if (fail) throw StateError('no widget');
          writes.add(json);
        },
      );
      await rig.sync.sync();
      expect(writes, isEmpty);
      fail = false;
      await rig.sync.sync();
      expect(writes.length, 1);
      // And the same inputs do not write a second time.
      await rig.sync.sync();
      expect(writes.length, 1);
    });

    test('what the worker picks is what the engine makes', () async {
      final rig = _rig();
      await rig.settings.setOwnedMarkerCodes(<String>{
        'ohuhu_oahu:B08',
        'ohuhu_oahu:B09',
      });
      await rig.sync.sync();

      final List<MarkerColor> catalog = await _markers().loadCollectionCatalog(
        brand: rig.settings.brand,
        settings: rig.settings.settings,
        scope: rig.settings.scope,
      );
      final List<MarkerColor> candidates = paletteCandidateColors(
        colors: catalog,
        scope: rig.settings.scope,
        brand: rig.settings.brand,
        activeSetIds: rig.settings.settings.effectiveSetIds(),
        ownedMarkerCodes: rig.settings.settings.ownedMarkerCodes,
        driedColorIds: rig.dried.ids,
      );
      expect(candidates, isNotEmpty);
      expect(
        rig.writes.single,
        buildIdeaWidgetJson(l10n: l10n, candidates: candidates),
      );
    });
  });

  group('stale catalogues', () {
    tearDown(() => MarkerBrand.debugOfferCustom = null);

    test('a catalogue change while it reads is never written stale', () async {
      MarkerBrand.debugOfferCustom = true;
      final InMemoryKeyValueStore store = InMemoryKeyValueStore();
      final StoredAppSettingsRepository settings = StoredAppSettingsRepository(
        store,
        initial: AppScope.previewSettings().copyWith(
          brand: MarkerBrand.custom,
          settings: AppSettings(
            extraMarkerIds: <String>{
              for (final String code in <String>['A1', 'A2', 'A3', 'A4', 'A5'])
                'custom:$code',
            },
          ),
        ),
      );
      final MarkerRepository markers = _markers();
      // No colours yet; they all arrive while the widget reads.
      final RacingCustomMarkerSource source = RacingCustomMarkerSource(
        customCatalogOf(1, <String, String?>{
          'A1': null,
          'A2': null,
          'A3': null,
          'A4': null,
          'A5': null,
        }),
      )..next = customCatalogOf(2, <String, String?>{
          'A1': '0a1b2c',
          'A2': 'e8a0a8',
          'A3': '2b2a2c',
          'A4': '33aa55',
          'A5': 'ffcc00',
        });
      markers.customMarkers = source;
      final List<String> writes = <String>[];
      final IdeaWidgetSync sync = IdeaWidgetSync(
        settings: settings,
        markers: markers,
        dried: StoredDriedMarkerRepository(store),
        writer: (String json) async => writes.add(json),
        deviceLocales: () => const <Locale>[Locale('en', 'US')],
        debounce: Duration.zero,
      );
      await sync.sync();
      expect(source.next, isNull, reason: 'the race happened');
      expect(writes, hasLength(1));
      final List<Object?> items = _decode(writes.single)['items']! as List;
      expect(
        items.any((Object? i) => ((i! as Map)['colors']! as List).isNotEmpty),
        isTrue,
      );
    });
  });
}
