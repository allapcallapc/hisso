import '../models/equipment.dart';
import '../models/plan.dart';

/// How to build [total] on a bar with [plates]: the fewest plates per
/// side, heaviest first; null if it can't be built exactly. Mirrors
/// `buildBarbell` in backend/src/loads.ts (the backend does this for the
/// suggested load; the app needs it for loads stepped to in the set sheet).
BarbellBuild? buildBarbell(double total, double barWeight, List<PlatePair> plates) {
  // Hundredths of a pound, so 2.5 or 2.75 lb plates don't drift.
  int units(double lb) => (lb * 100).round();
  final sideTimesTwo = units(total) - units(barWeight);
  if (sideTimesTwo < 0 || sideTimesTwo.isOdd) return null;
  final target = sideTimesTwo ~/ 2;

  final best = <int, List<double>>{0: const []};
  final sorted = [...plates.where((p) => p.weight > 0 && p.pairs > 0)]
    ..sort((a, b) => b.weight.compareTo(a.weight));
  for (final plate in sorted) {
    final w = units(plate.weight);
    for (final entry in best.entries.toList()) {
      var sum = entry.key;
      var stack = entry.value;
      for (var n = 1; n <= plate.pairs; n++) {
        sum += w;
        stack = [...stack, plate.weight];
        final existing = best[sum];
        if (existing == null || existing.length > stack.length) best[sum] = stack;
      }
    }
  }
  final perSide = best[target];
  return perSide == null ? null : BarbellBuild(bar: barWeight, perSide: perSide);
}
