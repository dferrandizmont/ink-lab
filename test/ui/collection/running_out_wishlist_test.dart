import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/purchase_advisor.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/collection/collection_page.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/l10n.dart';

MarkerRepository _markers() =>
    MarkerRepository(loadAsset: (String path) => File(path).readAsStringSync());

Finder _key(String key) => find.byKey(ValueKey<String>(key));

List<MarkerColor> _owned() => ownedColors(
  colors: parseColors(
    File(MarkerBrand.ohuhuOahu.assetPath).readAsStringSync(),
    brand: MarkerBrand.ohuhuOahu,
  ),
  brand: MarkerBrand.ohuhuOahu,
  ownedSetIds: const <String>{'classic_160'},
);

Future<AppScope> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(412, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final AppScope scope = AppScope.inMemory(
    markers: _markers(),
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      home: const CollectionPage(),
    ),
  );
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return scope;
}

Future<void> _openCard(WidgetTester tester) async {
  await tester.ensureVisible(_key('wishlist-disclosure'));
  await tester.pumpAndSettle();
  await tester.tap(_key('wishlist-disclosure'));
  await tester.pumpAndSettle();
}

/// The ids of three markers of the preview collection, in code order.
(String, String, String) _three() {
  final List<MarkerColor> owned = _owned();
  return (owned[0].colorId, owned[1].colorId, owned[2].colorId);
}

void main() {
  setUpAll(loadAppFonts);

  group('Running out in the wishlist card', () {
    testWidgets('the card says how many markers are running out', (
      WidgetTester tester,
    ) async {
      final (String a, String b, _) = _three();
      final AppScope scope = await _pump(tester);
      expect(find.text(l10n.wishlistSubtitle), findsOneWidget);
      expect(
        find.textContaining(l10n.wishlistRunningOutCount(1)),
        findsNothing,
      );
      await scope.markerExtras.setLevel(a, InkLevel.runningOut);
      await scope.markerExtras.setLevel(b, InkLevel.runningOut);
      await tester.pumpAndSettle();
      expect(find.text(l10n.wishlistRunningOutCount(2)), findsOneWidget);
      // A dried marker is not running out any more.
      await scope.markerExtras.setLevel(b, InkLevel.dried);
      await tester.pumpAndSettle();
      expect(find.text(l10n.wishlistRunningOutCount(1)), findsOneWidget);
    });

    testWidgets('the group lists them with their note and puts them on the '
        'list', (WidgetTester tester) async {
      final (String a, String b, String c) = _three();
      final AppScope scope = await _pump(tester);
      await scope.markerExtras.setLevel(a, InkLevel.runningOut);
      await scope.markerExtras.setNote(a, 'Refilled 3 Nov');
      await scope.markerExtras.setLevel(b, InkLevel.runningOut);
      await scope.wishlist.add(b);
      await scope.markerExtras.setLevel(c, InkLevel.dried);
      await tester.pumpAndSettle();
      await _openCard(tester);

      // Only the first still has to be remembered: the second is on the list
      // already and the third is dried out, not running out.
      expect(_key('wishlist-running-out'), findsOneWidget);
      expect(find.text(l10n.commonRunningOut), findsOneWidget);
      expect(_key('running-out-row-$a'), findsOneWidget);
      expect(_key('running-out-row-$b'), findsNothing);
      expect(_key('running-out-row-$c'), findsNothing);
      expect(find.text('Refilled 3 Nov'), findsOneWidget);
      expect(find.text(l10n.wishlistRunningOutHint), findsOneWidget);

      await tester.ensureVisible(_key('running-out-add-$a'));
      await tester.pumpAndSettle();
      await tester.tap(_key('running-out-add-$a'));
      await tester.pumpAndSettle();
      expect(scope.wishlist.contains(a), isTrue);
      expect(_key('wishlist-row-$a'), findsOneWidget);
      // Nothing left to remember: the group goes.
      expect(_key('wishlist-running-out'), findsNothing);
    });

    testWidgets('only the markers of the active brand are listed', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pump(tester);
      await scope.markerExtras.setLevel('decotime:01', InkLevel.runningOut);
      await tester.pumpAndSettle();
      await _openCard(tester);
      expect(_key('wishlist-running-out'), findsNothing);
      expect(find.text(l10n.wishlistSubtitle), findsOneWidget);
      expect(
        find.textContaining(l10n.wishlistRunningOutCount(1)),
        findsNothing,
      );
    });

    testWidgets('the wishlist works as before with the group in it', (
      WidgetTester tester,
    ) async {
      final AppScope scope = await _pump(tester);
      await _openCard(tester);
      expect(find.text(l10n.wishlistEmpty), findsOneWidget);
      expect(_key('wishlist-running-out'), findsNothing);
      final (String a, String b, _) = _three();
      await scope.markerExtras.setLevel(a, InkLevel.runningOut);
      await scope.wishlist.add(b);
      await tester.pumpAndSettle();
      expect(_key('wishlist-copy'), findsOneWidget);
      expect(_key('wishlist-running-out'), findsOneWidget);
    });
  });

  group('Near-duplicates in the wishlist card', () {
    /// A wishlist marker and the owned markers that are almost its colour.
    (MarkerColor, List<NearDuplicate>) pair() {
      final List<MarkerColor> owned = _owned();
      for (final MarkerColor c in owned) {
        final List<NearDuplicate> near = findNearDuplicates(c, owned);
        if (near.isNotEmpty) return (c, near);
      }
      throw StateError('no near pair in the preview collection');
    }

    testWidgets('a marker close to one the user owns is flagged', (
      WidgetTester tester,
    ) async {
      final (MarkerColor wanted, List<NearDuplicate> near) = pair();
      final AppScope scope = await _pump(tester);
      await scope.wishlist.add(wanted.newCode);
      await tester.pumpAndSettle();
      await _openCard(tester);

      final String codes = near
          .take(3)
          .map(
            (NearDuplicate d) =>
                d.color.displayCode(scope.settings.state.nameDisplayMode),
          )
          .join(', ');
      expect(find.text(l10n.wishlistDuplicateNote(codes)), findsOneWidget);
    });

    testWidgets('a dried-out neighbour does not flag it', (
      WidgetTester tester,
    ) async {
      final (MarkerColor wanted, List<NearDuplicate> near) = pair();
      final AppScope scope = await _pump(tester);
      for (final NearDuplicate d in near) {
        await scope.dried.add(d.color.colorId);
      }
      await scope.wishlist.add(wanted.newCode);
      await tester.pumpAndSettle();
      await _openCard(tester);
      expect(find.textContaining('Very close to'), findsNothing);
      expect(_key('wishlist-row-${wanted.colorId}'), findsOneWidget);
    });
  });
}
