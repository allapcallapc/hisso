import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/models/equipment.dart';
import 'package:hisso/models/plan.dart';
import 'package:hisso/models/workout.dart';

import '../support/fixtures.dart';

void main() {
  test('parses a backend plan', () {
    final plan = WorkoutPlan.fromJson(planJson());
    expect(plan.workout.name, 'Upper A');
    final squat = plan.exercises[0];
    expect(squat.exercise.name, 'Squat');
    expect(squat.exercise.holding, Holding.balanced);
    final build = squat.suggestion!.build;
    expect((build.holding, build.handleId), (Holding.balanced, 1));
    expect(build.pieces, [25.0]);
    final last = squat.last!.sets.single;
    expect(last.status, SetStatus.keep);
    expect(last.build?.pieces, [25.0]);
    expect(squat.last?.topLoad, 78);
    expect(plan.exercises[1].last, isNull);
    expect(plan.equipment.map((e) => e.kind).toSet(), {ItemKind.handle, ItemKind.plate, ItemKind.dumbbell});
  });

  test('isFromOtherThan: by id, by name once deleted, never with no id from the backend', () {
    const upper = Workout(id: 1, name: 'Upper A');
    PastSession from(Map<String, Object?> workout) =>
        PastSession.fromJson({'sessionId': 1, ...workout, 'date': '2026-11-28 12:00:00'});
    expect(from({'workoutId': 1, 'workoutName': 'Upper A'}).isFromOtherThan(upper), isFalse);
    expect(from({'workoutId': 2, 'workoutName': 'Upper A'}).isFromOtherThan(upper), isTrue);
    expect(from({'workoutId': null, 'workoutName': 'upper a'}).isFromOtherThan(upper), isFalse);
    expect(from({'workoutId': null, 'workoutName': 'Lower B'}).isFromOtherThan(upper), isTrue);
    expect(from({'workoutName': 'Lower B'}).isFromOtherThan(upper), isFalse);
  });

  test('garminFor is the load (one hand for a pair) times garminCount', () {
    final plan = WorkoutPlan.fromJson(planJson());
    expect(plan.exercises[1].garminFor(30), 60);
    expect(plan.exercises[0].garminFor(78), 78);
  });

  test('a set logged before builds were recorded has no build', () {
    final set = LoggedSet.fromJson({'setNumber': 1, 'load': 61, 'status': 'keep', 'equipmentId': 3});
    expect(set.holding, isNull);
    expect(set.build, isNull);
    final typed = LoggedSet.fromJson({'setNumber': 1, 'load': 19.5, 'status': 'keep', 'holding': 'stack'});
    expect(typed.build?.pieces, isNull);
  });

  test('EquipmentInput only sends the fields its kind uses', () {
    expect(const EquipmentInput(kind: ItemKind.handle, name: 'Bar', weight: 17).toJson(),
        {'kind': 'handle', 'name': 'Bar', 'weight': 17.0, 'count': 1});
    expect(const EquipmentInput(kind: ItemKind.plate, weight: 5, count: 4, fits: [2]).toJson(),
        {'kind': 'plate', 'weight': 5.0, 'count': 4, 'fits': [2]});
    expect(const EquipmentInput(kind: ItemKind.dumbbell, weight: 8, count: 2).toJson(),
        {'kind': 'dumbbell', 'weight': 8.0, 'count': 2});
  });

  test('unknown wire values fall back safely', () {
    expect(ItemKind.fromValue('kettle'), ItemKind.plate);
    expect(Holding.fromValue('juggle'), Holding.stack);
    expect(SetStatus.fromValue('meh'), SetStatus.keep);
  });
}
