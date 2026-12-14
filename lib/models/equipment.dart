/// What a piece of equipment is: decides which fields matter.
enum ItemKind {
  handle('handle', 'Handle'),
  plate('plate', 'Plate'),
  dumbbell('dumbbell', 'Fixed dumbbell');

  const ItemKind(this.value, this.label);

  /// The backend's wire value.
  final String value;
  final String label;

  static ItemKind fromValue(String value) =>
      ItemKind.values.firstWhere((k) => k.value == value, orElse: () => ItemKind.plate);
}

/// How a set holds its weight (see the backend's loads.ts):
/// - balanced: one handle, the same plates on both ends (a barbell);
/// - stack: anything held as one weight, in one hand or both hands
///   together (10 + 8, everything on one end of a handle, a plate on the
///   chest); empty = bodyweight only;
/// - pair: the same build in each hand.
enum Holding {
  balanced('balanced', 'Balanced'),
  stack('stack', 'One stack'),
  pair('pair', 'Pair');

  const Holding(this.value, this.label);

  /// The backend's wire value.
  final String value;
  final String label;

  static Holding fromValue(String value) =>
      Holding.values.firstWhere((h) => h.value == value, orElse: () => Holding.stack);

  static Holding? tryFromValue(String? value) => value == null ? null : fromValue(value);
}

/// One kind of physical piece the user owns: a handle (bar, dumbbell
/// handle), a plate or a fixed dumbbell.
class Equipment {
  const Equipment({
    required this.id,
    required this.kind,
    this.name = '',
    required this.weight,
    this.count = 1,
    this.fits = const [],
  });

  final int id;
  final ItemKind kind;

  /// Handles only ('' otherwise).
  final String name;

  /// One piece's weight (a handle's empty weight), in lb.
  final double weight;

  /// How many (plates: every plate, not pairs).
  final int count;

  /// Plates only: the handles it goes on; empty = every handle, and loose.
  final List<int> fits;

  bool get isHandle => kind == ItemKind.handle;

  factory Equipment.fromJson(Map<String, dynamic> json) => Equipment(
        id: (json['id'] as num).toInt(),
        kind: ItemKind.fromValue(json['kind'] as String),
        name: (json['name'] as String?) ?? '',
        weight: (json['weight'] as num).toDouble(),
        count: (json['count'] as num?)?.toInt() ?? 1,
        fits: ((json['fits'] as List?) ?? const []).map((id) => (id as num).toInt()).toList(),
      );
}

/// What gets sent to create or update a piece of equipment.
class EquipmentInput {
  const EquipmentInput({
    required this.kind,
    this.name = '',
    required this.weight,
    this.count = 1,
    this.fits = const [],
  });

  final ItemKind kind;
  final String name;
  final double weight;
  final int count;
  final List<int> fits;

  Map<String, dynamic> toJson() => {
        'kind': kind.value,
        if (kind == ItemKind.handle) 'name': name,
        'weight': weight,
        'count': count,
        if (kind == ItemKind.plate) 'fits': fits,
      };
}
