import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/models/equipment.dart';
import 'package:hisso/utils/equipment_input.dart';

void main() {
  group('parsePlates', () {
    test('reads weight x pairs, with a bare weight meaning one pair', () {
      expect(parsePlates('25x1, 10 x 2; 2.5×1\n5'), const [
        PlatePair(weight: 25, pairs: 1),
        PlatePair(weight: 10, pairs: 2),
        PlatePair(weight: 2.5, pairs: 1),
        PlatePair(weight: 5, pairs: 1),
      ]);
    });

    test('empty text means no plates', () {
      expect(parsePlates('  '), isEmpty);
    });

    test('rejects malformed entries', () {
      expect(parsePlates('25x'), isNull);
      expect(parsePlates('heavy'), isNull);
      expect(parsePlates('10x0'), isNull);
    });

    test('round-trips through platesToText', () {
      const plates = [PlatePair(weight: 2.5, pairs: 1), PlatePair(weight: 45, pairs: 2)];
      expect(platesToText(plates), '2.5x1, 45x2');
      expect(parsePlates(platesToText(plates)), plates);
    });
  });

  group('parseWeights', () {
    test('reads comma or space separated weights', () {
      expect(parseWeights('2, 3 5,8'), [2, 3, 5, 8]);
      expect(weightsToText([2.5, 30]), '2.5, 30');
    });

    test('rejects nothing, zero and text', () {
      expect(parseWeights(''), isNull);
      expect(parseWeights('0'), isNull);
      expect(parseWeights('2, a'), isNull);
    });
  });
}
