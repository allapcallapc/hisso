import '../models/equipment.dart';

// What can be built from the pieces the user owns. Mirrors
// backend/src/loads.ts (the backend does this for suggestions; the app
// needs it to step and build sets on the phone): keep the two in step.

/// One weight of piece that can go in a build, and how many times.
class PoolPiece {
  const PoolPiece({required this.weight, required this.kind, required this.uses});

  final double weight;

  /// A plate and a fixed dumbbell of the same weight are separate pieces.
  final ItemKind kind;

  /// How many can go in one build (each use takes [perUse] pieces).
  final int uses;
}

/// A buildable load and the fewest pieces that build it (heaviest first).
class BuildOption {
  const BuildOption({required this.load, required this.pieces});

  final double load;
  final List<double> pieces;
}

// Hundredths of a pound, so 2.5 or 2.75 lb plates don't drift.
int _units(double lb) => (lb * 100).round();
double _lb(int units) => units / 100;

List<double> _heaviestFirst(Iterable<double> pieces) => [...pieces]..sort((a, b) => b.compareTo(a));

/// The handle with [handleId], if it still exists.
Equipment? handleOf(List<Equipment> items, int? handleId) {
  if (handleId == null) return null;
  for (final item in items) {
    if (item.id == handleId && item.isHandle) return item;
  }
  return null;
}

/// The build as it can actually be made: an unknown handle means none, and
/// balanced needs a handle (without one it's a stack).
({Holding holding, int? handleId}) normalizeBuild(
    List<Equipment> items, Holding holding, int? handleId) {
  final handle = handleOf(items, handleId);
  return (
    holding: holding == Holding.balanced && handle == null ? Holding.stack : holding,
    handleId: handle?.id,
  );
}

/// How many pieces each piece in the build takes: both ends, both hands.
int perUse(Holding holding, bool hasHandle) => switch (holding) {
      Holding.balanced => 2,
      Holding.pair => hasHandle ? 4 : 2,
      Holding.stack => 1,
    };

/// Every weight of piece the build can take, heaviest first: plates that
/// fit the handle; with no handle, fixed dumbbells and plates that fit
/// anything. [kinds] keeps only those kinds.
List<PoolPiece> piecePool(List<Equipment> items, Holding holding, int? handleId,
    {Set<ItemKind>? kinds}) {
  final handle = handleOf(items, handleId);
  final per = perUse(holding, handle != null);
  final byKey = <(ItemKind, int), ({double weight, ItemKind kind, int uses})>{};
  for (final item in items) {
    if (item.weight <= 0 || item.isHandle) continue;
    final fits = handle != null
        ? item.kind == ItemKind.plate && (item.fits.isEmpty || item.fits.contains(handle.id))
        : item.kind == ItemKind.dumbbell || item.fits.isEmpty;
    if (!fits) continue;
    final key = (item.kind, _units(item.weight));
    final entry = byKey[key];
    byKey[key] = (weight: item.weight, kind: item.kind, uses: (entry?.uses ?? 0) + item.count ~/ per);
  }
  return [
    for (final e in byKey.values)
      if (e.uses > 0 && (kinds == null || kinds.isEmpty || kinds.contains(e.kind)))
        PoolPiece(weight: e.weight, kind: e.kind, uses: e.uses),
  ]..sort((a, b) {
      final byWeight = b.weight.compareTo(a.weight);
      if (byWeight != 0) return byWeight;
      return a.kind == ItemKind.dumbbell ? -1 : 1;
    });
}

/// Whether [pieces] fit in [pool] (each weight no more than its uses).
bool _covers(List<PoolPiece> pool, List<double> pieces) {
  final need = <int, int>{};
  for (final w in pieces) {
    need[_units(w)] = (need[_units(w)] ?? 0) + 1;
  }
  for (final MapEntry(key: w, value: n) in need.entries) {
    final have = pool.where((p) => _units(p.weight) == w).fold<int>(0, (a, p) => a + p.uses);
    if (have < n) return false;
  }
  return true;
}

/// Which kinds of piece [pieces] are: the kinds that can build them alone
/// (a 5 can be a plate or a dumbbell), else every kind any of them is.
Set<ItemKind> kindsOf(List<Equipment> items, Holding holding, int? handleId, List<double> pieces) {
  if (pieces.isEmpty) return {};
  final alone = {
    for (final kind in const [ItemKind.dumbbell, ItemKind.plate])
      if (_covers(piecePool(items, holding, handleId, kinds: {kind}), pieces)) kind,
  };
  if (alone.isNotEmpty) return alone;
  final all = piecePool(items, holding, handleId);
  return {
    for (final w in pieces)
      for (final p in all)
        if (_units(p.weight) == _units(w)) p.kind,
  };
}

/// The kind of piece to step with when only a load is known (typed by
/// hand): the kind that comes closest to it, dumbbells on a tie. Empty
/// when nothing can be built.
Set<ItemKind> kindsNear(List<Equipment> items, Holding holding, int? handleId, double load) {
  ItemKind? best;
  int? bestDistance;
  for (final kind in const [ItemKind.dumbbell, ItemKind.plate]) {
    if (piecePool(items, holding, handleId, kinds: {kind}).isEmpty) continue;
    final options = buildOptions(items, holding, handleId, kinds: {kind});
    if (options.isEmpty) continue;
    final distance = options.map((o) => (_units(o.load) - _units(load)).abs()).reduce((a, b) => a < b ? a : b);
    if (bestDistance == null || distance < bestDistance) {
      best = kind;
      bestDistance = distance;
    }
  }
  return {if (best != null) best};
}

/// The load a build makes: one hand for a pair, everything otherwise.
double loadOf(List<Equipment> items, Holding holding, int? handleId, List<double> pieces) {
  final handle = handleOf(items, handleId);
  final h = _units(handle?.weight ?? 0);
  final sum = pieces.fold<int>(0, (a, w) => a + _units(w));
  if (holding == Holding.stack) return _lb(h + sum);
  if (holding == Holding.pair && handle == null) return _lb(sum);
  return _lb(h + 2 * sum);
}

/// Every load the build can make, ascending, each with the fewest pieces
/// that make it. A pair needs something in each hand. Never mixes fixed
/// dumbbells and plates (an 18 is 10 + 8, not 11 + 5 + 2).
List<BuildOption> buildOptions(List<Equipment> items, Holding holding, int? handleId,
    {Set<ItemKind>? kinds}) {
  final norm = normalizeBuild(items, holding, handleId);
  final wanted = kinds == null || kinds.isEmpty ? {ItemKind.plate, ItemKind.dumbbell} : kinds;
  if (wanted.length > 1) {
    final byLoad = <int, BuildOption>{};
    for (final kind in wanted) {
      for (final option in buildOptions(items, norm.holding, norm.handleId, kinds: {kind})) {
        final existing = byLoad[_units(option.load)];
        if (existing == null || existing.pieces.length > option.pieces.length) {
          byLoad[_units(option.load)] = option;
        }
      }
    }
    return byLoad.values.toList()..sort((a, b) => a.load.compareTo(b.load));
  }
  final best = <int, List<double>>{0: const []};
  for (final piece in piecePool(items, norm.holding, norm.handleId, kinds: wanted)) {
    final w = _units(piece.weight);
    for (final entry in best.entries.toList()) {
      var sum = entry.key;
      var stack = entry.value;
      for (var n = 1; n <= piece.uses && n <= 50; n++) {
        sum += w;
        stack = [...stack, piece.weight];
        final existing = best[sum];
        if (existing == null || existing.length > stack.length) best[sum] = stack;
      }
    }
  }
  final noHandlePair = norm.holding == Holding.pair && norm.handleId == null;
  return [
    for (final pieces in best.values)
      if (!(noHandlePair && pieces.isEmpty))
        BuildOption(
          load: loadOf(items, norm.holding, norm.handleId, pieces),
          pieces: _heaviestFirst(pieces),
        ),
  ]..sort((a, b) => a.load.compareTo(b.load));
}

/// The option closest to [load] (ties go to the lighter one); null if none.
BuildOption? closestOption(List<BuildOption> options, double load) {
  BuildOption? best;
  for (final option in options) {
    if (best == null || (option.load - load).abs() < (best.load - load).abs()) best = option;
  }
  return best;
}

/// The next option above (direction > 0) or below [load]; null at the end.
BuildOption? stepOption(List<BuildOption> options, double load, int direction) {
  final at = _units(load);
  if (direction > 0) {
    for (final option in options) {
      if (_units(option.load) > at) return option;
    }
  } else {
    for (final option in options.reversed) {
      if (_units(option.load) < at) return option;
    }
  }
  return null;
}

/// How many more of [piece] the build can take, given [pieces] in it. A
/// weight that is both a plate and a dumbbell counts against both.
int piecesLeft(List<PoolPiece> pool, PoolPiece piece, List<double> pieces) {
  final w = _units(piece.weight);
  final total = pool.where((p) => _units(p.weight) == w).fold<int>(0, (a, p) => a + p.uses);
  final left = total - pieces.where((x) => _units(x) == w).length;
  return left < piece.uses ? (left < 0 ? 0 : left) : piece.uses;
}
