import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/blending_chain.dart' show isColourlessBlender;
import 'package:ink_lab/core/collection_selection.dart';
import 'package:ink_lab/core/ideas_engine.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/palette_advisor.dart';

List<MarkerColor> _range(MarkerBrand brand) =>
    parseColors(File(brand.assetPath).readAsStringSync(), brand: brand);

/// Everything a plan says, as plain data: what a shared pool must not change.
List<String> _shape(IdeaPlan plan) => <String>[
  for (final PaletteSuggestion s in plan.palette)
    '${s.role}|${s.reason}|${s.color.colorId}|${s.color.hex}',
];

void main() {
  final List<MarkerColor> deco = _range(MarkerBrand.decoTime);
  final List<MarkerColor> ohuhu = _range(MarkerBrand.ohuhuOahu);

  // A small collection (a handful of markers), a medium one (an owned set)
  // and a full one (every colour of every bundled brand).
  final Map<String, List<MarkerColor>> collections =
      <String, List<MarkerColor>>{
        'small': paletteCandidateColors(
          colors: deco,
          brand: MarkerBrand.decoTime,
          ownedMarkerCodes: deco
              .where((MarkerColor c) => !isColourlessBlender(c))
              .take(8)
              .map((MarkerColor c) => c.colorId)
              .toSet(),
        ),
        'medium': paletteCandidateColors(
          colors: ohuhu,
          brand: MarkerBrand.ohuhuOahu,
          activeSetIds: <String>{'classic_160'},
        ),
        'full': <MarkerColor>[
          for (final MarkerBrand brand in MarkerBrand.bundled) ..._range(brand),
        ],
      };

  test('the three collections are the sizes the check needs', () {
    expect(collections['small'], hasLength(8));
    expect(collections['medium']!.length, inInclusiveRange(100, 400));
    expect(collections['full']!.length, greaterThan(3000));
  });

  test('a pool holds every marker but the colourless blenders', () {
    for (final MapEntry<String, List<MarkerColor>> entry
        in collections.entries) {
      final IdeaSwatchPool pool = IdeasEngine.swatchPool(entry.value);
      expect(
        pool.length,
        entry.value.where((MarkerColor c) => !isColourlessBlender(c)).length,
        reason: entry.key,
      );
      expect(IdeasEngine.swatchPool(const <MarkerColor>[]).length, 0);
    }
  });

  for (final MapEntry<String, List<MarkerColor>> entry in collections.entries) {
    test('one shared pool gives the very same ideas (${entry.key})', () {
      final List<MarkerColor> collection = entry.value;
      final IdeaSwatchPool pool = IdeasEngine.swatchPool(collection);
      for (final int seed in <int>[0, 1, 2, 7]) {
        for (final IdeaPreset preset in IdeasEngine.presets) {
          // The plan of a recipe that builds its own pool (one per recipe).
          final IdeaPlan own = IdeasEngine.generatePlan(
            preset,
            collection,
            seed: seed,
          );
          // The plan of the same recipe over the pool shared by all of them.
          final IdeaPlan shared = IdeasEngine.generatePlan(
            preset,
            collection,
            seed: seed,
            pool: pool,
          );
          expect(
            _shape(shared),
            _shape(own),
            reason: '${preset.id} seed $seed (${entry.key})',
          );
          expect(shared.wanted, own.wanted, reason: preset.id);
          expect(shared.seed, own.seed, reason: preset.id);
          expect(shared.missing, own.missing, reason: preset.id);
          expect(shared.preset, same(preset));
        }
      }
    });
  }

  test('a pool built for another collection is never mixed up', () {
    final IdeaSwatchPool small = IdeasEngine.swatchPool(collections['small']!);
    final IdeaPlan plan = IdeasEngine.generatePlan(
      IdeasEngine.byId('one_color')!,
      collections['medium']!,
      pool: small,
    );
    // The pool decides: the plan only has the markers of the small one.
    expect(
      plan.palette.every(
        (PaletteSuggestion s) => collections['small']!.contains(s.color),
      ),
      isTrue,
    );
  });
}
