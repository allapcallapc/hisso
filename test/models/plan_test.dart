import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/models/equipment.dart';
import 'package:hisso/models/plan.dart';

import '../support/fixtures.dart';

void main() {
  test('parses a backend plan', () {
    final plan = WorkoutPlan.fromJson(planJson());
    expect(plan.workout.name, 'Upper A');
    final squat = plan.exercises[0];
    expect(squat.exercise.name, 'Squat');
    expect(squat.equipment?.kind, EquipmentKind.barbell);
    expect(squat.equipment?.plates.first, const PlatePair(weight: 25, pairs: 1));
    expect(squat.suggestion?.build?.perSide, [25]);
    expect(squat.last?.sets.single.status, SetStatus.keep);
    expect(squat.last?.topLoad, 78);
    expect(plan.exercises[1].last, isNull);
    expect(plan.exercises[2].isBodyweight, isTrue);
  });

  test('garminFor counts both dumbbells when garminCount is 2', () {
    final plan = WorkoutPlan.fromJson(planJson());
    expect(plan.exercises[1].garminFor(30), 60);
    expect(plan.exercises[0].garminFor(78), 78);
  });

  test('EquipmentInput only sends the fields its kind uses', () {
    expect(
      const EquipmentInput(name: 'Bar', kind: EquipmentKind.barbell, barWeight: 28, plates: [PlatePair(weight: 10, pairs: 2)]).toJson(),
      {
        'name': 'Bar',
        'kind': 'barbell',
        'barWeight': 28,
        'plates': [
          {'weight': 10.0, 'pairs': 2},
        ],
      },
    );
    expect(const EquipmentInput(name: 'DB', kind: EquipmentKind.weights, weights: [5, 10]).toJson(),
        {'name': 'DB', 'kind': 'weights', 'weights': [5.0, 10.0]});
    expect(const EquipmentInput(name: 'Mat', kind: EquipmentKind.bodyweight).toJson(),
        {'name': 'Mat', 'kind': 'bodyweight'});
  });

  test('unknown wire values fall back safely', () {
    expect(EquipmentKind.fromValue('kettle'), EquipmentKind.bodyweight);
    expect(SetStatus.fromValue('meh'), SetStatus.keep);
  });
}
