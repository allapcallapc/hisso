/// One exercise the user tracks (e.g. "Bench press"). Deliberately minimal
/// for the initial scaffold - sets, weights and the progression rule come
/// later.
class Exercise {
  const Exercise({required this.id, required this.name});

  final int id;
  final String name;

  factory Exercise.fromJson(Map<String, dynamic> json) => Exercise(
        id: (json['id'] as num).toInt(),
        name: json['name'] as String,
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}
