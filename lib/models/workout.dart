/// One step of a workout, mirrored from Garmin Connect.
class WorkoutExercise {
  const WorkoutExercise({
    required this.id,
    required this.name,
    required this.sets,
    this.targetReps = '',
    this.notes = '',
    this.rest = '',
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
  final int? equipmentId;

  /// How many implements count on the Garmin (dumbbells: 1 or 2).
  final int garminCount;
  final double? startWeight;

  factory WorkoutExercise.fromJson(Map<String, dynamic> json) => WorkoutExercise(
        id: (json['id'] as num).toInt(),
        name: json['name'] as String,
        sets: (json['sets'] as num).toInt(),
        targetReps: (json['targetReps'] as String?) ?? '',
        notes: (json['notes'] as String?) ?? '',
        rest: (json['rest'] as String?) ?? '',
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
    this.exercises = const [],
  });

  final int id;
  final String name;
  final int position;
  final String notes;

  /// A URL that opens this workout in another app or site (e.g. Garmin
  /// Connect); '' = none. See WorkoutLinkButton.
  final String link;
  final List<WorkoutExercise> exercises;

  factory Workout.fromJson(Map<String, dynamic> json) => Workout(
        id: (json['id'] as num).toInt(),
        name: json['name'] as String,
        position: (json['position'] as num?)?.toInt() ?? 0,
        notes: (json['notes'] as String?) ?? '',
        link: (json['link'] as String?) ?? '',
        exercises: ((json['exercises'] as List?) ?? const [])
            .map((e) => WorkoutExercise.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}
