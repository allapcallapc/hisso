import '../models/equipment.dart';
import '../models/plan.dart';

/// A weight without pointless zeros: 45 -> "45", 2.5 -> "2.5", 2.75 -> "2.75".
String formatWeight(double weight) {
  final fixed = ((weight * 100).round() / 100).toStringAsFixed(2);
  return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
}

/// A build in words: "Barbell + 22 + 5.5 each end", "10 + 8",
/// "Each hand: Adjustable dumbbell + 5.5 + 5 each end". [handle] names
/// the handle (null when it's unknown or there's none); null when the
/// build has no pieces recorded (typed by hand).
String? describeBuild(SetBuild build, {Equipment? handle}) {
  final pieces = build.pieces;
  if (pieces == null) return null;
  final hasHandle = build.handleId != null;
  final name = handle?.name ?? 'handle';
  final plates = pieces.map(formatWeight).join(' + ');
  switch (build.holding) {
    case Holding.balanced:
      if (!hasHandle) return pieces.isEmpty ? 'Nothing' : '$plates each end';
      return pieces.isEmpty ? 'Empty $name' : '$name + $plates each end';
    case Holding.pair:
      if (!hasHandle) return pieces.isEmpty ? 'Nothing' : 'Each hand: $plates';
      return pieces.isEmpty ? 'Each hand: empty $name' : 'Each hand: $name + $plates each end';
    case Holding.stack:
      if (!hasHandle) return pieces.isEmpty ? 'Bodyweight' : plates;
      return pieces.isEmpty ? name : '$name + $plates on one end';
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

/// When a backend timestamp was, for a glance: its day ("Sat" within the
/// last week, else "Nov 28") and how long ago ("2 days ago").
({String day, String ago}) describeWhen(String backendTimestamp, {DateTime? now}) {
  final parsed = DateTime.tryParse('${backendTimestamp.replaceFirst(' ', 'T')}Z');
  if (parsed == null) return (day: backendTimestamp, ago: '');
  final local = parsed.toLocal();
  final today = now ?? DateTime.now();
  final days = DateTime(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime(local.year, local.month, local.day)).inDays;
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final day = days < 7 ? weekdays[local.weekday - 1] : '${months[local.month - 1]} ${local.day}';
  final ago = switch (days) {
    <= 0 => 'today',
    1 => 'yesterday',
    < 14 => '$days days ago',
    < 60 => '${days ~/ 7} weeks ago',
    _ => '${days ~/ 30} months ago',
  };
  return (day: day, ago: ago);
}

/// A logged load for display: 0 means bodyweight only ("BW").
String formatLoad(double load) => load == 0 ? 'BW' : formatWeight(load);

/// A session's sets at a glance, runs of the same set grouped:
/// "18 × 3 ↑ (10 + 8)", or "78 ↑ · 83 =" for sets logged before builds.
/// [handles] names the handles in the builds.
String describeSets(List<LoggedSet> sets, {List<Equipment> handles = const []}) {
  Equipment? handleFor(int? id) {
    for (final h in handles) {
      if (h.id == id) return h;
    }
    return null;
  }

  final runs = <({String load, String symbol, String built, int count})>[];
  for (final set in sets) {
    final build = set.build;
    var described = build == null ? null : describeBuild(build, handle: handleFor(build.handleId));
    if (described == 'Bodyweight') described = null; // "BW" says it already
    final load = formatLoad(set.load);
    final symbol = set.status.symbol;
    final built = described ?? '';
    final last = runs.isEmpty ? null : runs.last;
    if (last != null && last.load == load && last.symbol == symbol && last.built == built) {
      runs[runs.length - 1] = (load: load, symbol: symbol, built: built, count: last.count + 1);
    } else {
      runs.add((load: load, symbol: symbol, built: built, count: 1));
    }
  }
  return runs
      .map((run) {
        final times = run.count > 1 ? ' × ${run.count}' : '';
        return '${run.load}$times ${run.symbol}${run.built.isEmpty ? '' : ' (${run.built})'}';
      })
      .join(' · ');
}
