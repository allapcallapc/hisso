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

/// How a set is (or was) built. [pieces]: one end for balanced and for a
/// pair on handles, one hand for a pair without handles, everything for a
/// stack; null = a weight typed by hand.
class SetBuild {
  const SetBuild({required this.holding, this.handleId, this.pieces});

  final Holding holding;

  /// The handle; null = none.
  final int? handleId;
  final List<double>? pieces;

  /// The same holding and handle, built from [pieces] instead.
  SetBuild withPieces(List<double>? pieces) =>
      SetBuild(holding: holding, handleId: handleId, pieces: pieces);
}

/// What a set editor holds: the weight (null while what's typed isn't
/// valid) and how it's built.
class SetValue {
  const SetValue({required this.load, required this.build});

  final double? load;
  final SetBuild build;
}

List<double>? _pieces(Object? json) =>
    (json as List?)?.map((p) => (p as num).toDouble()).toList();

class LoggedSet {
  const LoggedSet({
    required this.setNumber,
    required this.load,
    required this.status,
    this.equipmentId,
    this.holding,
    this.pieces,
  });

  final int setNumber;
  final double load;
  final SetStatus status;

  /// The handle it was lifted on; null = none.
  final int? equipmentId;

  /// Null = logged before builds were recorded.
  final Holding? holding;

  /// See [SetBuild]; null = typed by hand, or logged before builds.
  final List<double>? pieces;

  /// How it was built; null when that wasn't recorded.
  SetBuild? get build =>
      holding == null ? null : SetBuild(holding: holding!, handleId: equipmentId, pieces: pieces);

  factory LoggedSet.fromJson(Map<String, dynamic> json) => LoggedSet(
        setNumber: (json['setNumber'] as num).toInt(),
        load: (json['load'] as num).toDouble(),
        status: SetStatus.fromValue(json['status'] as String),
        equipmentId: (json['equipmentId'] as num?)?.toInt(),
        holding: Holding.tryFromValue(json['holding'] as String?),
        pieces: _pieces(json['pieces']),
      );
}

/// One past time an exercise was done.
class PastSession {
  const PastSession({
    required this.sessionId,
    this.workoutId,
    this.workoutKnown = true,
    required this.workoutName,
    required this.date,
    required this.sets,
  });

  final int sessionId;

  /// The workout it was a session of; null once that workout is deleted.
  final int? workoutId;

  /// False when the backend didn't say ([workoutId] is newer than it).
  final bool workoutKnown;

  /// The workout's name now (as it was, once deleted).
  final String workoutName;

  /// "YYYY-MM-DD HH:MM:SS" (UTC), as stored by the backend.
  final String date;
  final List<LoggedSet> sets;

  /// The heaviest load of the session (what the history chart plots).
  double get topLoad => sets.fold<double>(0, (max, s) => s.load > max ? s.load : max);

  /// Whether this was a session of a workout other than [workout]. A
  /// deleted workout's sessions are told apart by name (it may have been
  /// deleted and made again); with no workout id from the backend, never.
  bool isFromOtherThan(Workout workout) {
    if (!workoutKnown) return false;
    if (workoutId != null) return workoutId != workout.id;
    return workoutName.toLowerCase() != workout.name.toLowerCase();
  }

  factory PastSession.fromJson(Map<String, dynamic> json) => PastSession(
        sessionId: (json['sessionId'] as num).toInt(),
        workoutId: (json['workoutId'] as num?)?.toInt(),
        workoutKnown: json.containsKey('workoutId'),
        workoutName: json['workoutName'] as String,
        date: json['date'] as String,
        sets: ((json['sets'] as List?) ?? const [])
            .map((s) => LoggedSet.fromJson(s as Map<String, dynamic>))
            .toList(),
      );
}

/// What to lift this time, and how to build it.
class Suggestion {
  const Suggestion({required this.load, required this.garmin, required this.build});

  final double load;

  /// The number to type on the Garmin.
  final double garmin;

  /// Its pieces are null when the load can't be built exactly.
  final SetBuild build;

  factory Suggestion.fromJson(Map<String, dynamic> json) => Suggestion(
        load: (json['load'] as num).toDouble(),
        garmin: (json['garmin'] as num).toDouble(),
        build: SetBuild(
          holding: Holding.fromValue((json['holding'] as String?) ?? 'stack'),
          handleId: (json['handleId'] as num?)?.toInt(),
          pieces: _pieces(json['pieces']),
        ),
      );
}

/// A workout step plus what the backend worked out for it.
class PlannedExercise {
  const PlannedExercise({required this.exercise, this.suggestion, this.last});

  final WorkoutExercise exercise;
  final Suggestion? suggestion;
  final PastSession? last;

  /// The number to type on the Garmin for [load] (one hand for a pair).
  double garminFor(double load) => ((load * exercise.garminCount) * 100).round() / 100;

  factory PlannedExercise.fromJson(Map<String, dynamic> json) => PlannedExercise(
        exercise: WorkoutExercise.fromJson(json),
        suggestion: json['suggestion'] == null
            ? null
            : Suggestion.fromJson(json['suggestion'] as Map<String, dynamic>),
        last: json['last'] == null
            ? null
            : PastSession.fromJson(json['last'] as Map<String, dynamic>),
      );
}

class WorkoutPlan {
  const WorkoutPlan({required this.workout, required this.exercises, this.equipment = const []});

  /// The workout itself (its exercises are in [exercises]).
  final Workout workout;
  final List<PlannedExercise> exercises;

  /// Everything the user owns, to build any set from.
  final List<Equipment> equipment;

  factory WorkoutPlan.fromJson(Map<String, dynamic> json) => WorkoutPlan(
        workout: Workout.fromJson(json['workout'] as Map<String, dynamic>),
        exercises: ((json['exercises'] as List?) ?? const [])
            .map((e) => PlannedExercise.fromJson(e as Map<String, dynamic>))
            .toList(),
        equipment: ((json['equipment'] as List?) ?? const [])
            .map((e) => Equipment.fromJson(e as Map<String, dynamic>))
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
