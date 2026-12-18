import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/l10n.dart';

import 'package:ink_lab/ui/pages/custom/custom_widgets.dart'
    show CustomUndoNoticeObserver;

export 'package:ink_lab/ui/pages/custom/custom_widgets.dart'
    show CustomMarkerScope;

/// A custom set of [markers] (code to hex, `null` for no colour yet) named
/// [name], for a repository to start with.
CustomMarkerSet seedSet(String id, String name, Iterable<String> codes) =>
    CustomMarkerSet(
      id: id,
      name: name,
      codes: codes.toList(),
      createdAtEpochMs: 1,
    );

CustomMarker seedMarker(
  String code, {
  String? hex,
  String name = '',
  bool blender = false,
  bool ownPending = false,
}) => CustomMarker(
  uid: code.toLowerCase().padRight(13, 'x').substring(0, 13),
  code: code,
  name: name,
  hex: hex,
  source: hex == null ? null : CustomColorSource.typed,
  blender: blender,
  ownPending: ownPending,
  updatedAtEpochMs: 1,
);

/// A catalogue of [sets] over [markers].
CustomCatalog seedCatalog(
  List<CustomMarkerSet> sets,
  List<CustomMarker> markers,
) => CustomCatalog(
  revision: 1,
  sets: sets,
  markers: <String, CustomMarker>{for (final m in markers) m.code: m},
);

/// The app around [page]: a Material app at a phone size (or [size]) whose
/// scope has the custom markers of [catalog] (offered through
/// `debugOfferCustom`; [tearDownCustom] puts it back).
class CustomHarness {
  CustomHarness._(this.scope, this.repository);

  final AppScope scope;
  final StoredCustomMarkerRepository repository;

  static Future<CustomHarness> pump(
    WidgetTester tester,
    Widget page, {
    CustomCatalog? catalog,
    MarkerBrand brand = MarkerBrand.custom,
    Size size = const Size(390, 844),
    double textScale = 1,
    Locale locale = const Locale('en'),
    bool dark = false,
    AppSettingsState? settingsState,
    InMemoryKeyValueStore? store,
  }) async {
    MarkerBrand.debugOfferCustom = true;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final StoredCustomMarkerRepository repository =
        StoredCustomMarkerRepository(store ?? InMemoryKeyValueStore());
    await repository.load();
    if (catalog != null) await repository.restore(catalog.toJson());
    final AppScope scope = AppScope.inMemory(
      markers: MarkerRepository(
        loadAsset: (String path) => File(path).readAsStringSync(),
      ),
      customMarkers: repository,
      settingsState:
          settingsState ?? AppScope.previewSettings().copyWith(brand: brand),
      child: page,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: testLocalizationsDelegates,
        supportedLocales: testSupportedLocales,
        theme: dark ? AppTheme.dark() : AppTheme.light(),
        navigatorObservers: <NavigatorObserver>[CustomUndoNoticeObserver()],
        builder: (BuildContext context, Widget? child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(body: scope),
      ),
    );
    await tester.pumpAndSettle();
    return CustomHarness._(scope, repository);
  }

  CustomCatalog get catalog => repository.snapshot;
}

/// Call from `tearDown` of every test file that offers custom markers.
void tearDownCustom() => MarkerBrand.debugOfferCustom = null;

/// The page that opens a widget under test from a button, so the widget is
/// pushed on a navigator the way the app does.
class Launcher extends StatelessWidget {
  const Launcher({super.key, required this.onOpen});

  final void Function(BuildContext context) onOpen;

  @override
  Widget build(BuildContext context) => Center(
    child: InkButton(
      key: const ValueKey<String>('launch'),
      label: 'open',
      onPressed: () => onOpen(context),
    ),
  );
}
