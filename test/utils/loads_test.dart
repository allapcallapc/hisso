import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/models/equipment.dart';
import 'package:hisso/utils/loads.dart';

// The user's own home gym; the same inventory as backend/test/fixtures.ts,
// so these mirror backend/test/loads.test.ts.
const bar = 1;
const dbHandle = 2;
final items = [
  const Equipment(id: bar, kind: ItemKind.handle, name: 'Barbell', weight: 17),
  const Equipment(id: dbHandle, kind: ItemKind.handle, name: 'Adjustable dumbbell', weight: 3, count: 2),
  for (final (i, (w, n)) in const [(44.0, 2), (22.0, 2), (11.0, 2), (5.5, 4), (2.75, 2)].indexed)
    Equipment(id: 10 + i, kind: ItemKind.plate, weight: w, count: n),
  const Equipment(id: 15, kind: ItemKind.plate, weight: 5, count: 4, fits: [dbHandle]),
  const Equipment(id: 16, kind: ItemKind.plate, weight: 2.5, count: 4, fits: [dbHandle]),
  for (final (i, w) in const [2.0, 3.0, 5.0, 8.0, 10.0, 12.0, 30.0].indexed)
    Equipment(id: 20 + i, kind: ItemKind.dumbbell, weight: w, count: 2),
];

List<double> loads(Holding holding, int? handleId, {Set<ItemKind>? kinds}) =>
    buildOptions(items, holding, handleId, kinds: kinds).map((o) => o.load).toList();

List<double>? piecesFor(List<BuildOption> options, double load) {
  for (final o in options) {
    if (o.load == load) return o.pieces;
  }
  return null;
}

void main() {
  test('balanced: from the empty bar, fewest plates, two of each per use', () {
    final options = buildOptions(items, Holding.balanced, bar);
    expect(loads(Holding.balanced, bar).take(4), [17, 22.5, 28, 33.5]);
    expect(piecesFor(options, 72), [22, 5.5]);
    expect(piecesFor(options, 66.5), [22, 2.75]);
    expect(piecesFor(options, 73), isNull);
    expect(options.last.load, 198.5);
    expect(normalizeBuild(items, Holding.balanced, null), (holding: Holding.stack, handleId: null));
  });

  test('stack: 10 + 8 is 18, steps stay with dumbbells, never mixed with plates', () {
    expect(loadOf(items, Holding.stack, null, [10, 8]), 18);
    expect(kindsOf(items, Holding.stack, null, [10, 8]), {ItemKind.dumbbell});
    final all = buildOptions(items, Holding.stack, null);
    expect(piecesFor(all, 18), [10, 8]);
    expect(piecesFor(all, 19.5), isNull);
    expect(all.first.load, 0);
    final dumbbells = buildOptions(items, Holding.stack, null, kinds: {ItemKind.dumbbell});
    expect(stepOption(dumbbells, 17, 1)?.pieces, [10, 8]);
    // Every dumbbell in one stack is as heavy as it gets.
    expect(stepOption(dumbbells, 140, 1), isNull);
  });

  test('stack on a handle: everything on one end, its own plates included', () {
    expect(loadOf(items, Holding.stack, dbHandle, [44, 11]), 58);
    final pool = piecePool(items, Holding.stack, dbHandle);
    expect(pool.firstWhere((p) => p.weight == 5).uses, 4);
    // The dumbbell's own plates don't go on the bar, nor loose.
    expect(piecePool(items, Holding.balanced, bar).map((p) => p.weight), isNot(contains(5)));
    expect(piecePool(items, Holding.stack, null).firstWhere((p) => p.weight == 5).kind, ItemKind.dumbbell);
  });

  test('pair: one hand, each plate counted 4 times; dumbbells one per hand', () {
    expect(loadOf(items, Holding.pair, dbHandle, [5.5, 5]), 24);
    expect(loads(Holding.pair, dbHandle), [3, 8, 13, 14, 18, 19, 24, 29]);
    final pool = piecePool(items, Holding.pair, dbHandle);
    expect(piecesLeft(pool, pool.firstWhere((p) => p.weight == 5.5), [5.5, 5]), 0);
    expect(piecesLeft(pool, pool.firstWhere((p) => p.weight == 2.5), [5.5, 5]), 1);
    final pair = buildOptions(items, Holding.pair, null, kinds: {ItemKind.dumbbell});
    expect(pair.first.pieces, [2]);
    expect(pair.last.load, 70);
  });

  test('closest option, ties to the lighter one', () {
    // One dumbbell per hand: 8 and 10 are as close to 9.
    final options = buildOptions(items, Holding.pair, null, kinds: {ItemKind.dumbbell});
    expect(closestOption(options, 9)?.load, 8);
    expect(closestOption(const [], 9), isNull);
  });

  group('a plate and a dumbbell of the same weight', () {
    // A loose 10 lb plate (x2) next to the 10 lb dumbbells (x2).
    final withPlate10 = [...items, const Equipment(id: 90, kind: ItemKind.plate, weight: 10, count: 2)];

    test('stay separate pieces', () {
      final tens = piecePool(withPlate10, Holding.pair, null).where((p) => p.weight == 10).toList();
      expect([for (final p in tens) (p.kind, p.uses)], [(ItemKind.dumbbell, 1), (ItemKind.plate, 1)]);
      final pair = buildOptions(withPlate10, Holding.pair, null, kinds: {ItemKind.dumbbell});
      expect(pair.any((o) => o.pieces.length == 2 && o.pieces.every((w) => w == 10)), isFalse);
      expect(piecesFor(buildOptions(withPlate10, Holding.stack, null, kinds: {ItemKind.plate}), 10), [10]);
    });

    test('a build of either kind is that kind; the tray counts them together', () {
      expect(kindsOf(withPlate10, Holding.stack, null, [10]), {ItemKind.dumbbell, ItemKind.plate});
      expect(kindsOf(withPlate10, Holding.stack, null, [10, 8]), {ItemKind.dumbbell});
      final pool = piecePool(withPlate10, Holding.stack, null);
      final dumbbell10 = pool.firstWhere((p) => p.weight == 10 && p.kind == ItemKind.dumbbell);
      expect(piecesLeft(pool, dumbbell10, [10, 10, 10]), 1);
    });
  });

  test('a typed weight steps with the kind that comes closest', () {
    expect(kindsNear(items, Holding.pair, null, 12), {ItemKind.dumbbell});
    expect(kindsNear(items, Holding.stack, null, 5.5), {ItemKind.plate});
    expect(kindsNear(items, Holding.balanced, bar, 60), {ItemKind.plate});
  });
}
