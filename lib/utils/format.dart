import '../models/equipment.dart';
import '../models/plan.dart';
import 'loads.dart';

/// A weight without pointless zeros: 45 -> "45", 2.5 -> "2.5", 2.75 -> "2.75".
String formatWeight(double weight) {
  final fixed = ((weight * 100).round() / 100).toStringAsFixed(2);
  return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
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
      if (planned.exercise.garminCount != 2) return '${formatWeight(load)} (${equipment!.name})';
      final pair = splitPair(equipment!.weights, load);
      return pair == null || pair.$1 == pair.$2
          ? '2 × ${formatWeight(load)} (${equipment.name})'
          : '${formatWeight(pair.$1)} + ${formatWeight(pair.$2)} (${equipment.name})';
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

/// A logged load for display, given what it was lifted with: an uneven
/// pair of dumbbells (both counting on the Garmin) reads "25+27.5", the
/// dumbbells it was; anything else as [formatLoad].
String formatSetLoad(double load, {Equipment? equipment, int garminCount = 1}) {
  if (garminCount == 2 && equipment?.kind == EquipmentKind.weights) {
    final pair = splitPair(equipment!.weights, load);
    if (pair != null && pair.$1 != pair.$2) {
      return '${formatWeight(pair.$1)}+${formatWeight(pair.$2)}';
    }
  }
  return formatLoad(load);
}

/// "78 ↑ · 78 ↑ · 83 =" - a session's sets at a glance; [loadText] formats
/// each set's load (default [formatLoad]).
String describeSets(List<LoggedSet> sets, {String Function(LoggedSet set)? loadText}) => sets
    .map((s) => '${loadText?.call(s) ?? formatLoad(s.load)} ${s.status.symbol}')
    .join(' · ');
