import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/ideas_engine.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/ideas/ideas_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/l10n.dart';

/// A marker repository that reads the real asset JSON from disk.
///
/// The loader is synchronous on purpose: the load future then completes on a
/// microtask, so widget tests settle without `tester.runAsync`.
MarkerRepository diskMarkerRepository() =>
    MarkerRepository(loadAsset: (String path) => File(path).readAsStringSync());

/// The ideas page inside an in-memory scope and a minimal Material app.
AppScope ideasScope({
  DateTime? today,
  VoidCallback? onOpenPalette,
  Locale locale = const Locale('en'),
}) => AppScope.inMemory(
  markers: diskMarkerRepository(),
  child: MaterialApp(
    locale: locale,
    localizationsDelegates: testLocalizationsDelegates,
    supportedLocales: testSupportedLocales,
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    home: Scaffold(
      body: IdeasPage(today: today, onOpenPalette: onOpenPalette),
    ),
  ),
);

/// Pumps the ideas page inside a fresh in-memory scope.
Future<AppScope> pumpIdeas(
  WidgetTester tester, {
  MarkerBrand brand = MarkerBrand.ohuhuOahu,
  Set<String>? ownedMarkerCodes,
  DateTime? today,
  VoidCallback? onOpenPalette,
  Size size = const Size(800, 4000),
  Locale locale = const Locale('en'),
  Future<void> Function(AppScope scope)? setup,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final AppScope scope = ideasScope(
    today: today ?? DateTime(2026, 10, 29),
    onOpenPalette: onOpenPalette,
    locale: locale,
  );
  if (brand != MarkerBrand.ohuhuOahu) {
    await scope.settings.setBrand(brand);
  }
  if (ownedMarkerCodes != null) {
    await scope.settings.setOwnedMarkerCodes(ownedMarkerCodes);
  }
  if (setup != null) await setup(scope);

  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

/// Scrolls the sideways row of category chips so that [chip] sits in the
/// middle of it, clear of the faded ends: a chip under a fade takes no tap.
Future<void> revealChip(WidgetTester tester, Finder chip) async {
  await Scrollable.ensureVisible(tester.element(chip), alignment: 0.5);
  await tester.pumpAndSettle();
}

/// Brings the row of idea [id] on screen: the overview only lists the first
/// ideas of each category, so the category's own tab is opened when needed.
Future<void> showIdeaRow(WidgetTester tester, String id) async {
  final Finder row = find.byKey(ValueKey<String>('ideas-preset-$id'));
  if (row.evaluate().isEmpty) {
    final IdeaCategory category = IdeasEngine.byId(id)!.category;
    final Finder chip = find.byKey(
      ValueKey<String>('ideas-category-${category.name}'),
    );
    await revealChip(tester, chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
  }
  await tester.scrollUntilVisible(
    row,
    300,
    scrollable: find
        .byWidgetPredicate(
          (Widget w) =>
              w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .first,
  );
  await tester.pumpAndSettle();
}
