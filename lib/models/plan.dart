import 'equipment.dart';
import 'workout.dart';

/// How a set went - decides next session's weight.
enum SetStatus {
  up('up', 'Go up', '↑'),
  keep('keep', 'Keep', '='),
  down('down', 'Go down', '↓');

  const SetStatus(this.value, this.label, this.symbol);

  /// The backend's wire value.
  final String value;
  final String label;
  final String symbol;

  static SetStatus fromValue(String value) => SetStatus.values
      .firstWhere((s) => s.value == value, orElse: () => SetStatus.keep);
}

class LoggedSet {
  const LoggedSet({required this.setNumber, required this.load, required this.status});

  final int setNumber;
  final double load;
  final SetStatus status;

  factory LoggedSet.fromJson(Map<String, dynamic> json) => LoggedSet(
        setNumber: (json['setNumber'] as num).toInt(),
        load: (json['load'] as num).toDouble(),
        status: SetStatus.fromValue(json['status'] as String),
      );
}

/// One past time an exercise was done.
class PastSession {
  const PastSession({
    required this.sessionId,
    required this.workoutName,
    required this.date,
    required this.sets,
  });

  final int sessionId;
  final String workoutName;

  /// "YYYY-MM-DD HH:MM:SS" (UTC), as stored by the backend.
  final String date;
  final List<LoggedSet> sets;

  /// The heaviest load of the session (what the history chart plots).
  double get topLoad => sets.fold<double>(0, (max, s) => s.load > max ? s.load : max);

  factory PastSession.fromJson(Map<String, dynamic> json) => PastSession(
        sessionId: (json['sessionId'] as num).toInt(),
        workoutName: json['workoutName'] as String,
        date: json['date'] as String,
        sets: ((json['sets'] as List?) ?? const [])
            .map((s) => LoggedSet.fromJson(s as Map<String, dynamic>))
            .toList(),
      );
}

/// Barbell only: how to load the bar.
class BarbellBuild {
  const BarbellBuild({required this.bar, required this.perSide});

  final double bar;

  /// Plates on each side, heaviest first.
  final List<double> perSide;

  factory BarbellBuild.fromJson(Map<String, dynamic> json) => BarbellBuild(
        bar: (json['bar'] as num).toDouble(),
        perSide: ((json['perSide'] as List?) ?? const [])
            .map((p) => (p as num).toDouble())
            .toList(),
      );
}

/// What to lift this time.
class Suggestion {
  const Suggestion({required this.load, required this.garmin, this.build});

  final double load;

  /// The number to type on the Garmin.
  final double garmin;
  final BarbellBuild? build;

  factory Suggestion.fromJson(Map<String, dynamic> json) => Suggestion(
        load: (json['load'] as num).toDouble(),
        garmin: (json['garmin'] as num).toDouble(),
        build: json['build'] == null
            ? null
            : BarbellBuild.fromJson(json['build'] as Map<String, dynamic>),
      );
}

/// A workout step plus what the backend worked out for it.
class PlannedExercise {
  const PlannedExercise({
    required this.exercise,
    this.equipment,
    this.loads = const [],
    this.suggestion,
    this.last,
  });

  final WorkoutExercise exercise;
  final Equipment? equipment;

  /// Every load the equipment can be set to, ascending.
  final List<double> loads;
  final Suggestion? suggestion;
  final PastSession? last;

  bool get isBodyweight => equipment?.kind == EquipmentKind.bodyweight;

  /// The number to type on the Garmin for [load].
  double garminFor(double load) =>
      equipment?.kind == EquipmentKind.weights ? load * exercise.garminCount : load;

  factory PlannedExercise.fromJson(Map<String, dynamic> json) => PlannedExercise(
        exercise: WorkoutExercise.fromJson(json),
        equipment: json['equipment'] == null
            ? null
            : Equipment.fromJson(json['equipment'] as Map<String, dynamic>),
        loads: ((json['loads'] as List?) ?? const [])
            .map((l) => (l as num).toDouble())
            .toList(),
        suggestion: json['suggestion'] == null
            ? null
            : Suggestion.fromJson(json['suggestion'] as Map<String, dynamic>),
        last: json['last'] == null
            ? null
            : PastSession.fromJson(json['last'] as Map<String, dynamic>),
      );
}

class WorkoutPlan {
  const WorkoutPlan({required this.workout, required this.exercises});

  /// The workout itself (its exercises are in [exercises]).
  final Workout workout;
  final List<PlannedExercise> exercises;

  factory WorkoutPlan.fromJson(Map<String, dynamic> json) => WorkoutPlan(
        workout: Workout.fromJson(json['workout'] as Map<String, dynamic>),
        exercises: ((json['exercises'] as List?) ?? const [])
            .map((e) => PlannedExercise.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// An exercise that has history.
class LoggedExercise {
  const LoggedExercise({required this.name, required this.lastDate, required this.sessions});

  final String name;
  final String lastDate;
  final int sessions;

  factory LoggedExercise.fromJson(Map<String, dynamic> json) => LoggedExercise(
        name: json['name'] as String,
        lastDate: json['lastDate'] as String,
        sessions: (json['sessions'] as num).toInt(),
      );
}
