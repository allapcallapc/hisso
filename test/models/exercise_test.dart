import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/models/exercise.dart';

void main() {
  test('fromJson/toJson round-trip', () {
    final exercise = Exercise.fromJson({'id': 3, 'name': 'Bench press'});

    expect(exercise.id, 3);
    expect(exercise.name, 'Bench press');
    expect(exercise.toJson(), {'id': 3, 'name': 'Bench press'});
  });
}
