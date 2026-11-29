import '../models/equipment.dart';

/// Parses "45x1, 25x2, 2.5x1" (plate weight × pairs owned) into plate
/// pairs. A bare "10" means one pair. Returns null if anything is malformed.
List<PlatePair>? parsePlates(String text) {
  final plates = <PlatePair>[];
  for (final raw in text.split(RegExp(r'[,;\n]'))) {
    final part = raw.trim().toLowerCase();
    if (part.isEmpty) continue;
    final match = RegExp(r'^(\d+(?:[.,]\d+)?)\s*(?:lb)?\s*(?:[x×*]\s*(\d+))?$').firstMatch(part);
    if (match == null) return null;
    final weight = double.parse(match.group(1)!.replaceAll(',', '.'));
    final pairs = int.parse(match.group(2) ?? '1');
    if (weight <= 0 || pairs < 1) return null;
    plates.add(PlatePair(weight: weight, pairs: pairs));
  }
  return plates;
}

/// The text form [parsePlates] reads back.
String platesToText(List<PlatePair> plates) =>
    plates.map((p) => '${_num(p.weight)}x${p.pairs}').join(', ');

/// Parses "2, 3, 5, 8" into weights. Returns null if anything is malformed
/// or nothing is given.
List<double>? parseWeights(String text) {
  final weights = <double>[];
  for (final raw in text.split(RegExp(r'[,;\s]+'))) {
    final part = raw.trim();
    if (part.isEmpty) continue;
    final value = double.tryParse(part);
    if (value == null || value <= 0) return null;
    weights.add(value);
  }
  return weights.isEmpty ? null : weights;
}

String weightsToText(List<double> weights) => weights.map(_num).join(', ');

String _num(double w) => w == w.roundToDouble() ? w.toInt().toString() : w.toString();
