import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/models/equipment.dart';
import 'package:hisso/models/plan.dart';
import 'package:hisso/models/workout.dart';
import 'package:hisso/utils/format.dart';

PlannedExercise planned(Equipment? equipment, {int garminCount = 1}) => PlannedExercise(
      exercise: WorkoutExercise(id: 1, name: 'Curl', sets: 3, garminCount: garminCount),
      equipment: equipment,
    );

void main() {
  test('formatWeight drops a pointless .0', () {
    expect(formatWeight(45), '45');
    expect(formatWeight(2.5), '2.5');
    expect(formatWeight(116.0), '116');
    expect(formatWeight(2.75), '2.75');
    expect(formatWeight(22.5), '22.5');
    expect(formatWeight(100), '100');
  });

  group('describeBuild', () {
    const bar = Equipment(id: 1, name: 'Bar', kind: EquipmentKind.barbell, barWeight: 28);
    const dumbbells = Equipment(id: 2, name: 'Dumbbells', kind: EquipmentKind.weights);
    const pair = Equipment(
        id: 2, name: 'Dumbbells', kind: EquipmentKind.weights, weights: [25, 27.5, 30]);

    test('barbell lists plates per side', () {
      expect(
        describeBuild(planned(bar), 88, build: const BarbellBuild(bar: 28, perSide: [25, 5])),
        '25 + 5 per side (bar 28)',
      );
      expect(describeBuild(planned(bar), 28, build: const BarbellBuild(bar: 28, perSide: [])),
          'Empty bar (28)');
      expect(describeBuild(planned(bar), 90), '90 total on Bar');
    });

    test('dumbbells say how many', () {
      expect(describeBuild(planned(dumbbells, garminCount: 2), 30), '2 × 30 (Dumbbells)');
      expect(describeBuild(planned(dumbbells), 30), '30 (Dumbbells)');
    });

    test('an uneven pair of dumbbells names both', () {
      expect(describeBuild(planned(pair, garminCount: 2), 26.25), '25 + 27.5 (Dumbbells)');
      expect(describeBuild(planned(pair, garminCount: 2), 27.5), '2 × 27.5 (Dumbbells)');
    });

    test('formatSetLoad shows an uneven pair as the two dumbbells', () {
      expect(formatSetLoad(26.25, equipment: pair, garminCount: 2), '25+27.5');
      expect(formatSetLoad(27.5, equipment: pair, garminCount: 2), '27.5');
      expect(formatSetLoad(26.25, equipment: pair), '26.25');
      expect(formatSetLoad(0), 'BW');
    });

    test('nothing to say without equipment', () {
      expect(describeBuild(planned(null), 30), isNull);
    });
  });

  test('describeTarget and describeSets', () {
    expect(describeTarget(3, '8-12'), '3 × 8-12');
    expect(describeTarget(2, ''), '2 sets');
    expect(
      describeSets(const [
        LoggedSet(setNumber: 1, load: 78, status: SetStatus.up),
        LoggedSet(setNumber: 2, load: 82.5, status: SetStatus.down),
        LoggedSet(setNumber: 3, load: 0, status: SetStatus.keep),
      ]),
      '78 ↑ · 82.5 ↓ · BW =',
    );
  });

  test('formatDate keeps the date part of a backend timestamp', () {
    expect(formatDate('2026-11-28 12:00:00'), matches(RegExp(r'^2026-11-2[78]$')));
    expect(formatDate('garbage'), 'garbage');
  });
}
