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

  test('null when the total is below the bar or off by an odd amount', () {
    expect(buildBarbell(20, 28, plates), isNull);
    expect(buildBarbell(29, 28, plates), isNull);
  });
}
