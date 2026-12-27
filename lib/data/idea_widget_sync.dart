import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';

import '../core/collection_selection.dart';
import '../core/ideas_engine.dart';
import '../core/marker_repository.dart';
import '../core/models.dart';
import '../l10n/l10n.dart';
import 'app_settings_repository.dart';
import 'app_settings_state.dart';
import 'color_id_set_repository.dart';

/// Writes the widget's JSON where the Android widget reads it, and asks the
/// home screen to redraw. Tests inject a recorder.
typedef IdeaWidgetWriter = Future<void> Function(String json);

/// Day zero of the idea of the day: the widget counts the days since this one
/// (it is part of the JSON, so the Kotlin side never hard-codes it).
const String ideaWidgetEpoch = '2024-01-01';

/// Key under which the JSON is stored for the widget.
const String ideaWidgetDataKey = 'ideas';

/// Fully qualified class of the Android widget provider.
const String ideaWidgetProvider = 'dev.inklab.ink_lab.IdeaWidgetProvider';

/// The most colour chips the widget draws.
const int ideaWidgetMaxColors = 5;

/// Placeholder for the minutes inside the localised "N min" pattern.
const String _minutesToken = '{n}';

/// A number no real duration reaches: swapped for [_minutesToken] after the
/// localisation formatted it.
const int _minutesProbe = 987654;

/// The language the widget texts use: the one forced in the settings, or the
/// first of the device's languages the app has, or English.
Locale ideaWidgetLocale(AppLanguage language, List<Locale> device) {
  final String? forced = language.languageCode;
  if (forced != null) return Locale(forced);
  for (final Locale locale in device) {
    if (AppLocalizations.supportedLocales.any(
      (Locale l) => l.languageCode == locale.languageCode,
    )) {
      return Locale(locale.languageCode);
    }
  }
  return const Locale('en');
}

/// `#RRGGBB` for a catalogue hex (`rrggbb`, with or without `#`), or `null`.
String? ideaWidgetHex(String hex) {
  final String raw = hex.startsWith('#') ? hex.substring(1) : hex;
  return RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(raw)
      ? '#${raw.toUpperCase()}'
      : null;
}

/// The colours of every idea of the catalogue picked from [candidates], in
/// the catalogue's order, at most [ideaWidgetMaxColors] each: everything the
/// widget draws, and nothing the app's language needs.
///
/// It only reads the engine (one shared [IdeaSwatchPool] for the whole
/// catalogue), so it can run in a worker: a hundred recipes over a few
/// hundred markers take longer than a frame.
List<List<String>> ideaWidgetPalettes(List<MarkerColor> candidates) {
  final IdeaSwatchPool pool = IdeasEngine.swatchPool(candidates);
  return <List<String>>[
    for (final IdeaPreset preset in IdeasEngine.presets)
      <String>[
        for (final s in IdeasEngine.generatePlan(
          preset,
          candidates,
          pool: pool,
        ).palette)
          if (ideaWidgetHex(s.color.hex) case final String hex) hex,
      ].take(ideaWidgetMaxColors).toList(),
  ];
}

/// The JSON the Android widget reads: every idea of the catalogue, in the
/// catalogue's order, with the texts of [l10n] and the palettes already
/// picked by [ideaWidgetPalettes] (one list per idea, in the same order).
///
/// The widget works out today's idea itself (days since [ideaWidgetEpoch]
/// modulo the number of items, like [IdeasEngine.featuredFor]), so it shows
/// the right idea every day without the app running. The JSON itself knows
/// nothing about the day.
String encodeIdeaWidgetJson({
  required AppLocalizations l10n,
  required List<List<String>> palettes,
}) {
  final List<IdeaPreset> presets = IdeasEngine.presets;
  final List<Map<String, Object>> items = <Map<String, Object>>[
    for (int i = 0; i < presets.length; i++)
      <String, Object>{
        'id': presets[i].id,
        'title': l10n.ideaTitle(presets[i]),
        'summary': l10n.ideaSummary(presets[i]),
        'category': presets[i].category.name,
        'minutes': presets[i].minutes,
        'colors': i < palettes.length ? palettes[i] : const <String>[],
      },
  ];
  return jsonEncode(<String, Object>{
    'epoch': ideaWidgetEpoch,
    'label': l10n.ideasFeaturedLabel,
    'minutesFmt': l10n
        .ideasMinutes(_minutesProbe)
        .replaceAll('$_minutesProbe', _minutesToken),
    'items': items,
  });
}

/// [encodeIdeaWidgetJson] with the palettes picked from [candidates].
String buildIdeaWidgetJson({
  required AppLocalizations l10n,
  required List<MarkerColor> candidates,
}) =>
    encodeIdeaWidgetJson(l10n: l10n, palettes: ideaWidgetPalettes(candidates));

/// The default [IdeaWidgetWriter]: stores the JSON for the widget and asks the
/// launcher to redraw it (Android only).
Future<void> writeIdeaWidgetData(String json) async {
  await HomeWidget.saveWidgetData<String>(ideaWidgetDataKey, json);
  await HomeWidget.updateWidget(qualifiedAndroidName: ideaWidgetProvider);
}

/// Keeps the "Idea of the day" home-screen widget up to date.
///
/// It writes the widget's JSON ([buildIdeaWidgetJson]) when the app starts or
/// comes back to the front, and when the language, the collection, the brand,
/// an own colour or a dried-out marker changes. Nothing runs in the
/// background: between those moments the widget picks the day's idea itself.
///
/// It does nothing off Android (iOS has no widget yet) and in tests, unless a
/// [writer] is injected, and a failure of any kind is swallowed: a widget that
/// is not updated never gets in the way of the app.
class IdeaWidgetSync with WidgetsBindingObserver {
  IdeaWidgetSync({
    required this.settings,
    required this.markers,
    required this.dried,
    IdeaWidgetWriter? writer,
    bool? enabled,
    List<Locale> Function()? deviceLocales,
    this.debounce = const Duration(milliseconds: 600),
  }) : writer = writer ?? writeIdeaWidgetData,
       enabled = enabled ?? (writer != null || _isAndroid),
       deviceLocales = deviceLocales ?? _platformLocales;

  final AppSettingsRepository settings;

  /// Its [MarkerRepository.catalogChanges] cover own colours, "Use my
  /// colours" and custom markers.
  final MarkerRepository markers;
  final DriedMarkerRepository dried;

  /// Where the JSON goes.
  final IdeaWidgetWriter writer;

  /// Whether to sync at all; off by default off Android.
  final bool enabled;

  /// The device's preferred languages, for the "system" language setting.
  final List<Locale> Function() deviceLocales;

  /// How long to wait after a change before writing, so a burst of changes
  /// (a whole set ticked) writes once.
  final Duration debounce;

  final List<StreamSubscription<Object?>> _subscriptions =
      <StreamSubscription<Object?>>[];
  Timer? _timer;
  bool _observing = false;
  bool _running = false;
  bool _again = false;

  /// What the JSON last written was made of; null while nothing was written.
  _WidgetInputs? _written;

  static bool get _isAndroid {
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  static List<Locale> _platformLocales() => PlatformDispatcher.instance.locales;

  /// Starts listening to the changes that alter the widget and writes once
  /// now. With [observeLifecycle] it also writes again every time the app comes
  /// back to the front (needs the widgets binding).
  void start({bool observeLifecycle = true}) {
    if (!enabled || _subscriptions.isNotEmpty) return;
    // Each of these emits its current value first, which is the start-up sync.
    _subscriptions
      ..add(settings.changes.listen((_) => _schedule()))
      ..add(markers.catalogChanges.listen((_) => _schedule()))
      ..add(dried.changes.listen((_) => _schedule()));
    if (observeLifecycle) {
      try {
        WidgetsBinding.instance.addObserver(this);
        _observing = true;
      } catch (_) {
        // No binding (a plain unit test): the streams are enough.
      }
    }
  }

  /// Stops listening.
  Future<void> dispose() async {
    _timer?.cancel();
    _timer = null;
    for (final StreamSubscription<Object?> s in _subscriptions) {
      await s.cancel();
    }
    _subscriptions.clear();
    if (_observing) {
      try {
        WidgetsBinding.instance.removeObserver(this);
      } catch (_) {}
      _observing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _schedule();
  }

  @override
  void didChangeLocales(List<Locale>? locales) => _schedule();

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(debounce, () => unawaited(sync()));
  }

  /// Writes the widget's JSON now. Never throws.
  Future<void> sync() async {
    if (!enabled) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        // A catalogue or settings change while it read: written again.
        if (!await _write()) _again = true;
      } while (_again);
    } catch (_) {
      // The widget keeps its last data; the app does not care.
    } finally {
      _running = false;
    }
  }

  /// Writes the JSON, or answers `false` without writing when the catalogue
  /// or the settings changed while the catalogue was read (stale data).
  ///
  /// Nothing is read and nothing is written while the inputs are the ones of
  /// the JSON already written: a favourite, a theme, the rail or a resume
  /// does not change what the widget shows.
  Future<bool> _write() async {
    final _WidgetInputs inputs = _read();
    if (inputs.sameAs(_written)) return true;
    List<MarkerColor> catalog;
    try {
      catalog = await markers.loadCollectionCatalog(
        brand: inputs.brand,
        settings: inputs.collection,
        scope: inputs.scope,
      );
    } catch (_) {
      catalog = const <MarkerColor>[];
    }
    if (!_read().sameAs(inputs)) return false;
    final List<MarkerColor> candidates = paletteCandidateColors(
      colors: catalog,
      scope: inputs.scope,
      brand: inputs.brand,
      activeSetIds: inputs.collection.effectiveSetIds(),
      ownedMarkerCodes: inputs.collection.ownedMarkerCodes,
      driedColorIds: inputs.driedColorIds,
    );
    // The hundred recipes of the catalogue run off the UI isolate; the texts
    // and the write stay here.
    final List<List<String>> palettes = await _palettes(candidates);
    // Something changed while it was picking: written again, never stale.
    if (!_read().sameAs(inputs)) return false;
    await writer(
      encodeIdeaWidgetJson(
        l10n: lookupAppLocalizations(inputs.locale),
        palettes: palettes,
      ),
    );
    // A catalogue that could not be read is never remembered as "the same":
    // the next trigger reads it again instead of leaving the widget without
    // colours for good. A custom brand without markers is simply empty.
    if (inputs.brand.isCustom ||
        catalog.any((MarkerColor c) => c.brandId == inputs.brand.id)) {
      _written = inputs;
    }
    return true;
  }

  /// The palettes of [candidates], in a worker when there is one.
  static Future<List<List<String>>> _palettes(
    List<MarkerColor> candidates,
  ) async {
    try {
      return await compute(
        ideaWidgetPalettes,
        candidates,
        debugLabel: 'idea-widget',
      );
    } catch (_) {
      // No worker, or one that failed: the widget is still written, on the
      // UI isolate as before.
      return ideaWidgetPalettes(candidates);
    }
  }

  /// Everything the JSON is made of, as it is right now.
  _WidgetInputs _read() => _WidgetInputs(
    brand: settings.brand,
    scope: settings.scope,
    collection: settings.settings,
    driedColorIds: dried.ids,
    catalogRevision: markers.catalogRevision,
    locale: ideaWidgetLocale(settings.language, deviceLocales()),
    ideas: IdeasEngine.presets.length,
  );
}

/// Everything the widget's JSON is made of, read at one moment.
///
/// The day is not one of them: the JSON holds every idea and the launcher
/// picks the idea of the day itself (see [buildIdeaWidgetJson]), so the same
/// inputs always make the same JSON and an input that is not here can never
/// leave the widget stale.
final class _WidgetInputs {
  const _WidgetInputs({
    required this.brand,
    required this.scope,
    required this.collection,
    required this.driedColorIds,
    required this.catalogRevision,
    required this.locale,
    required this.ideas,
  });

  final MarkerBrand brand;
  final BrandScope scope;

  /// The collection: the owned sets and the markers added by hand.
  final AppSettings collection;

  /// The markers that ran dry: they are left out of the palettes.
  final Set<String> driedColorIds;

  /// [MarkerRepository.catalogRevision]: own colours, "Use my colours" and
  /// custom markers, which change the colours of the collection.
  final int catalogRevision;

  /// The language the texts are written in, once resolved.
  final Locale locale;

  /// How many ideas the catalogue holds (the JSON lists them all).
  final int ideas;

  bool sameAs(_WidgetInputs? other) =>
      other != null &&
      brand == other.brand &&
      scope == other.scope &&
      catalogRevision == other.catalogRevision &&
      locale.languageCode == other.locale.languageCode &&
      ideas == other.ideas &&
      _sameSet(collection.ownedSetIds, other.collection.ownedSetIds) &&
      _sameSet(collection.extraMarkerIds, other.collection.extraMarkerIds) &&
      _sameSet(driedColorIds, other.driedColorIds);
}

bool _sameSet(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);
