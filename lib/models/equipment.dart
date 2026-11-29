/// What kind of equipment: decides which fields matter.
enum EquipmentKind {
  barbell('barbell', 'Barbell'),
  weights('weights', 'Set of weights'),
  bodyweight('bodyweight', 'Bodyweight / other');

  const EquipmentKind(this.value, this.label);

  /// The backend's wire value.
  final String value;
  final String label;

  static EquipmentKind fromValue(String value) => EquipmentKind.values
      .firstWhere((k) => k.value == value, orElse: () => EquipmentKind.bodyweight);
}

/// One plate weight and how many pairs of it are owned.
class PlatePair {
  const PlatePair({required this.weight, required this.pairs});

  final double weight;
  final int pairs;

  factory PlatePair.fromJson(Map<String, dynamic> json) => PlatePair(
        weight: (json['weight'] as num).toDouble(),
        pairs: (json['pairs'] as num).toInt(),
      );

  Map<String, dynamic> toJson() => {'weight': weight, 'pairs': pairs};

  @override
  bool operator ==(Object other) =>
      other is PlatePair && other.weight == weight && other.pairs == pairs;

  @override
  int get hashCode => Object.hash(weight, pairs);
}

/// Equipment the user owns (see the backend's equipment table).
class Equipment {
  const Equipment({
    required this.id,
    required this.name,
    required this.kind,
    this.barWeight,
    this.plates = const [],
    this.weights = const [],
  });

  final int id;
  final String name;
  final EquipmentKind kind;

  /// Barbell only.
  final double? barWeight;

  /// Barbell only.
  final List<PlatePair> plates;

  /// "Set of weights" only: every weight for one implement.
  final List<double> weights;

  factory Equipment.fromJson(Map<String, dynamic> json) => Equipment(
        id: (json['id'] as num).toInt(),
        name: json['name'] as String,
        kind: EquipmentKind.fromValue(json['kind'] as String),
        barWeight: (json['barWeight'] as num?)?.toDouble(),
        plates: ((json['plates'] as List?) ?? const [])
            .map((p) => PlatePair.fromJson(p as Map<String, dynamic>))
            .toList(),
        weights: ((json['weights'] as List?) ?? const [])
            .map((w) => (w as num).toDouble())
            .toList(),
      );
}

/// What gets sent to create or update equipment.
class EquipmentInput {
  const EquipmentInput({
    required this.name,
    required this.kind,
    this.barWeight,
    this.plates = const [],
    this.weights = const [],
  });

  final String name;
  final EquipmentKind kind;
  final double? barWeight;
  final List<PlatePair> plates;
  final List<double> weights;

  Map<String, dynamic> toJson() => {
        'name': name,
        'kind': kind.value,
        if (kind == EquipmentKind.barbell) 'barWeight': barWeight,
        if (kind == EquipmentKind.barbell)
          'plates': plates.map((p) => p.toJson()).toList(),
        if (kind == EquipmentKind.weights) 'weights': weights,
      };
}
