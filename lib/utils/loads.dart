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

/// Loads for a pair of dumbbells that needn't match, one dumbbell at most
/// one weight above the other: an uneven pair is the average of its two
/// weights (25 + 27.5 -> 26.25), so a load stays "per dumbbell" and the
/// Garmin number stays load × 2. [weights] = one dumbbell's weights,
/// ascending and distinct. Mirrors `pairLoads` in backend/src/loads.ts.
List<double> pairLoads(List<double> weights) => [
      for (var i = 0; i < weights.length; i++) ...[
        if (i > 0) (weights[i - 1] + weights[i]) / 2,
        weights[i],
      ],
    ];

/// The two dumbbells making up a [pairLoads] load, lighter first:
/// `(w, w)` when it's one of [weights], the neighbouring weights an uneven
/// pair averages to, else null (a weight the dumbbells can't make).
(double, double)? splitPair(List<double> weights, double load) {
  int units(double lb) => (lb * 100).round();
  final sorted = weights.where((w) => w > 0).toSet().toList()..sort();
  final target = units(load * 2);
  if (sorted.any((w) => units(w * 2) == target)) return (load, load);
  for (var i = 1; i < sorted.length; i++) {
    if (units(sorted[i - 1] + sorted[i]) == target) return (sorted[i - 1], sorted[i]);
  }
  return null;
}
