import '../models/equipment.dart';
import '../models/plan.dart';
import 'loads.dart';

/// A weight without a pointless ".0": 45 -> "45", 2.5 -> "2.5".
String formatWeight(double weight) {
  final rounded = (weight * 10).round() / 10;
  return rounded == rounded.roundToDouble()
      ? rounded.toInt().toString()
      : rounded.toStringAsFixed(1);
}

/// How to build [load] with the exercise's equipment, in words; null when
/// there's nothing to explain (no equipment, bodyweight).
String? describeBuild(PlannedExercise planned, double load, {BarbellBuild? build}) {
  final equipment = planned.equipment;
  switch (equipment?.kind) {
    case EquipmentKind.barbell:
      final b = build ??
          buildBarbell(load, equipment!.barWeight ?? 0, equipment.plates);
      if (b == null) return '${formatWeight(load)} total on ${equipment!.name}';
      if (b.perSide.isEmpty) return 'Empty bar (${formatWeight(b.bar)})';
      return '${b.perSide.map(formatWeight).join(' + ')} per side '
          '(bar ${formatWeight(b.bar)})';
    case EquipmentKind.weights:
      final count = planned.exercise.garminCount;
      return count == 2
          ? '2 × ${formatWeight(load)} (${equipment!.name})'
          : '${formatWeight(load)} (${equipment!.name})';
    default:
      return null;
  }
}

/// "3 × 8-12" from a workout step.
String describeTarget(int sets, String targetReps) =>
    targetReps.isEmpty ? '$sets sets' : '$sets × $targetReps';

/// "2026-11-28" out of the backend's "2026-11-28 18:02:11" (UTC) timestamp,
/// converted to the device's local date.
String formatDate(String backendTimestamp) {
  final parsed = DateTime.tryParse('${backendTimestamp.replaceFirst(' ', 'T')}Z');
  if (parsed == null) return backendTimestamp;
  final local = parsed.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)}';
}

/// A logged load for display: 0 means bodyweight only ("BW").
String formatLoad(double load) => load == 0 ? 'BW' : formatWeight(load);

/// "78 ↑ · 78 ↑ · 83 =" - a session's sets at a glance.
String describeSets(List<LoggedSet> sets) =>
    sets.map((s) => '${formatLoad(s.load)} ${s.status.symbol}').join(' · ');
