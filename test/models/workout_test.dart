import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/models/workout.dart';

import '../support/fixtures.dart';

void main() {
  test('parses a workout rotation, none when the backend has none', () {
    expect(Workout.fromJson(workoutJson(rotation: 'Upper')).rotation, 'Upper');
    expect(Workout.fromJson(workoutJson()..remove('rotation')).rotation, '');
  });

  group('nextRotations', () {
    Workout w(String rotation) => Workout(id: 1, name: 'W', rotation: rotation);

    test('no workouts, no next one', () => expect(nextRotations(const []), isEmpty));

    test('no rotation labels: every workout is one rotation', () {
      expect(nextRotations([w(''), w('')]), [null]);
    });

    test('each rotation once, in the order of its first workout; unlabelled ones are outside', () {
      expect(nextRotations([w('Lower'), w(''), w('Upper'), w('Lower'), w('Upper')]), ['Lower', 'Upper']);
    });
  });
}
