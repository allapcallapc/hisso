import 'equipment.dart';

/// One step of a workout, mirrored from Garmin Connect.
class WorkoutExercise {
  const WorkoutExercise({
    required this.id,
    required this.name,
    required this.sets,
    this.targetReps = '',
    this.notes = '',
    this.rest = '',
    this.holding = Holding.stack,
    this.equipmentId,
    this.garminCount = 1,
    this.startWeight,
  });

  final int id;
  final String name;
  final int sets;
  final String targetReps;
  final String notes;
  final String rest;

  /// How the weight is held, unless a set says otherwise.
  final Holding holding;

  /// The handle it's lifted on; null = none.
  final int? equipmentId;

  /// The Garmin number is the load (one hand for a pair) times this.
  final int garminCount;
  final double? startWeight;

  factory WorkoutExercise.fromJson(Map<String, dynamic> json) => WorkoutExercise(
        id: (json['id'] as num).toInt(),
        name: json['name'] as String,
        sets: (json['sets'] as num).toInt(),
        targetReps: (json['targetReps'] as String?) ?? '',
        notes: (json['notes'] as String?) ?? '',
        rest: (json['rest'] as String?) ?? '',
        holding: Holding.fromValue((json['holding'] as String?) ?? 'stack'),
        equipmentId: (json['equipmentId'] as num?)?.toInt(),
        garminCount: (json['garminCount'] as num?)?.toInt() ?? 1,
        startWeight: (json['startWeight'] as num?)?.toDouble(),
      );
}

/// A workout, mirrored from Garmin Connect. [position] = rotation order.
class Workout {
  const Workout({
    required this.id,
    required this.name,
    this.position = 0,
    this.notes = '',
    this.link = '',
    this.rotation = '',
    this.exercises = const [],
  });

  final int id;
  final String name;
  final int position;
  final String notes;

  /// A URL that opens this workout in another app or site (e.g. Garmin
  /// Connect); '' = none. See WorkoutLinkButton.
  final String link;

  /// The rotation it belongs to (e.g. "Upper"); '' = none. Each rotation
  /// has its own next workout - see [nextRotations].
  final String rotation;
  final List<WorkoutExercise> exercises;

  factory Workout.fromJson(Map<String, dynamic> json) => Workout(
        id: (json['id'] as num).toInt(),
        name: json['name'] as String,
        position: (json['position'] as num?)?.toInt() ?? 0,
        notes: (json['notes'] as String?) ?? '',
        link: (json['link'] as String?) ?? '',
        rotation: (json['rotation'] as String?) ?? '',
        exercises: ((json['exercises'] as List?) ?? const [])
            .map((e) => WorkoutExercise.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// The rotations that get a next workout, in the order of their first
/// workout ([workouts] in rotation order). Once any workout has a rotation,
/// a workout with none is outside the rotations (startable, never next);
/// until then, every workout is one rotation: `[null]`, the backend's
/// plain "next workout". Empty when there are no workouts.
List<String?> nextRotations(List<Workout> workouts) {
  final rotations = <String>[];
  for (final w in workouts) {
    if (w.rotation.isNotEmpty && !rotations.contains(w.rotation)) rotations.add(w.rotation);
  }
  if (rotations.isNotEmpty) return rotations;
  return workouts.isEmpty ? const [] : const [null];
}
