import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/models/equipment.dart';
import 'package:hisso/utils/loads.dart';

void main() {
  const plates = [
    PlatePair(weight: 25, pairs: 1),
    PlatePair(weight: 10, pairs: 2),
    PlatePair(weight: 5, pairs: 1),
    PlatePair(weight: 2.5, pairs: 1),
  ];

  test('builds a total with the fewest plates, heaviest first', () {
    expect(buildBarbell(78, 28, plates)?.perSide, [25]);
    expect(buildBarbell(83, 28, plates)?.perSide, [25, 2.5]);
    expect(buildBarbell(116, 28, plates)?.perSide, isNull); // 44/side isn't buildable
    expect(buildBarbell(118, 28, plates)?.perSide, [25, 10, 10]);
    expect(buildBarbell(28, 28, plates)?.perSide, isEmpty);
  });

  test('kilogram plates (2.75 lb) add up exactly', () {
    const kgPlates = [
      PlatePair(weight: 44, pairs: 1),
      PlatePair(weight: 22, pairs: 1),
      PlatePair(weight: 11, pairs: 1),
      PlatePair(weight: 5.5, pairs: 1),
      PlatePair(weight: 2.75, pairs: 1),
    ];
    expect(buildBarbell(22.5, 17, kgPlates)?.perSide, [2.75]);
    expect(buildBarbell(116, 17, kgPlates)?.perSide, [44, 5.5]);
  });

  test('null when the total is below the bar or off by an odd amount', () {
    expect(buildBarbell(20, 28, plates), isNull);
    expect(buildBarbell(29, 28, plates), isNull);
  });

  test('pairLoads adds uneven pairs between neighbouring weights', () {
    expect(pairLoads([25, 27.5, 30]), [25, 26.25, 27.5, 28.75, 30]);
    expect(pairLoads([10]), [10]);
    expect(pairLoads([]), isEmpty);
  });

  test('splitPair finds the dumbbells a pair load is made of', () {
    const weights = [25.0, 27.5, 30.0];
    expect(splitPair(weights, 27.5), (27.5, 27.5));
    expect(splitPair(weights, 26.25), (25.0, 27.5));
    expect(splitPair(weights, 28.75), (27.5, 30.0));
    // Nothing the dumbbells can make.
    expect(splitPair(weights, 20), isNull);
    // 2.75 lb steps: 22 + 24.75 = 23.375 per dumbbell.
    expect(splitPair([22, 24.75], 23.375), (22.0, 24.75));
  });
}
