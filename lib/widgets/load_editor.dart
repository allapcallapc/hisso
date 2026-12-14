import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/equipment.dart';
import '../models/plan.dart';
import '../utils/format.dart';
import '../utils/loads.dart';

/// The weight control for one set, built from the pieces the user owns:
/// how it's held (balanced / one stack / pair) and on which handle; −/+
/// through every load that can be built (fewest pieces each); the Garmin
/// number; the build itself (tap a piece to take it off); the pieces that
/// can still go on (tap to add); or a weight typed by hand.
class LoadEditor extends StatefulWidget {
  const LoadEditor({
    super.key,
    required this.keyPrefix,
    required this.planned,
    required this.items,
    required this.initial,
    required this.onChanged,
    this.large = false,
  });

  final String keyPrefix;
  final PlannedExercise planned;

  /// Everything the user owns.
  final List<Equipment> items;

  /// Where the editor starts; pieces null = a typed weight.
  final SetValue initial;
  final ValueChanged<SetValue> onChanged;
  final bool large;

  @override
  State<LoadEditor> createState() => _LoadEditorState();
}

class _LoadEditorState extends State<LoadEditor> {
  late Holding _holding;
  int? _handleId;

  /// Null = typed by hand ([_typed]).
  List<double>? _pieces;
  double? _typed;
  late final TextEditingController _controller;
  String? _error;

  List<Equipment> get _items => widget.items;
  List<Equipment> get _handles => [for (final i in _items) if (i.isHandle) i];
  Equipment? get _handle => handleOf(_items, _handleId);
  Key _key(String name) => Key('${widget.keyPrefix}-$name');

  double? get _load {
    final pieces = _pieces;
    return pieces == null ? _typed : loadOf(_items, _holding, _handleId, pieces);
  }

  SetBuild get _build => SetBuild(holding: _holding, handleId: _handleId, pieces: _pieces);

  /// What −/+ steps through: the kind of piece in use (dumbbells stay
  /// dumbbells), for a typed weight the kind closest to it, or anything
  /// when the build is empty.
  List<BuildOption> get _options {
    final pieces = _pieces;
    final typed = _typed ?? 0;
    final kinds = pieces == null
        ? (typed > 0 ? kindsNear(_items, _holding, _handleId, typed) : null)
        : pieces.isEmpty
            ? null
            : kindsOf(_items, _holding, _handleId, pieces);
    return buildOptions(_items, _holding, _handleId, kinds: kinds);
  }

  @override
  void initState() {
    super.initState();
    final build = widget.initial.build;
    final norm = normalizeBuild(_items, build.holding, build.handleId);
    _holding = norm.holding;
    _handleId = norm.handleId;
    _pieces = build.pieces == null ? null : List.of(build.pieces!);
    _typed = widget.initial.load;
    _controller = TextEditingController(text: formatWeight(widget.initial.load ?? 0));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _emit() => widget.onChanged(SetValue(load: _load, build: _build));

  void _setPieces(List<double> pieces) {
    setState(() {
      _pieces = [...pieces]..sort((a, b) => b.compareTo(a));
      _error = null;
    });
    _emit();
  }

  void _step(int direction) {
    final option = stepOption(_options, _load ?? 0, direction);
    if (option != null) _setPieces(option.pieces);
  }

  /// Held another way or on another handle: the closest load it can build.
  void _rebuild(Holding holding, int? handleId) {
    final target = _load ?? 0;
    final norm = normalizeBuild(_items, holding, handleId);
    _holding = norm.holding;
    _handleId = norm.handleId;
    final closest = closestOption(buildOptions(_items, _holding, _handleId), target);
    _setPieces(closest?.pieces ?? const []);
  }

  void _setHolding(Holding holding) {
    var handleId = _handleId;
    if (holding == Holding.balanced && _handle == null && _handles.isNotEmpty) {
      handleId = _handles.first.id;
    }
    _rebuild(holding, handleId);
  }

  void _typeByHand() {
    setState(() {
      _typed = _load ?? 0;
      _controller.text = formatWeight(_typed!);
      _pieces = null;
      _error = null;
    });
    _emit();
  }

  void _usePieces() {
    final closest = closestOption(buildOptions(_items, _holding, _handleId), _typed ?? 0);
    _setPieces(closest?.pieces ?? const []);
  }

  void _typedChanged(String text) {
    final trimmed = text.trim().replaceAll(',', '.');
    final parsed = trimmed.isEmpty ? 0.0 : double.tryParse(trimmed);
    final valid = parsed != null && parsed >= 0 && parsed <= 2000;
    setState(() {
      _typed = valid ? parsed : null;
      _error = valid ? null : 'Enter a weight in lb';
    });
    _emit();
  }

  Future<void> _pickHandle() async {
    // A sentinel: the sheet returning null means "dismissed".
    const none = -1;
    final picked = await showModalBottomSheet<int>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text('On a handle?', style: Theme.of(context).textTheme.titleMedium)),
            for (final handle in _handles)
              ListTile(
                key: Key('handle-option-${handle.id}'),
                leading: Icon(handle.id == _handleId
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked),
                title: Text(handle.name),
                subtitle: Text('${formatWeight(handle.weight)} lb'),
                onTap: () => Navigator.pop(context, handle.id),
              ),
            ListTile(
              key: const Key('handle-option-none'),
              leading: Icon(
                  _handleId == null ? Icons.radio_button_checked : Icons.radio_button_unchecked),
              title: const Text('No handle'),
              subtitle: const Text('Fixed dumbbells, a plate held, bodyweight'),
              onTap: () => Navigator.pop(context, none),
            ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final handleId = picked == none ? null : picked;
    if (handleId != _handleId) _rebuild(_holding, handleId);
  }

  @override
  Widget build(BuildContext context) {
    final pieces = _pieces;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHoldingRow(context),
        const SizedBox(height: 16),
        if (pieces == null) _buildField(context) else _buildStepper(context),
        if (pieces != null) ...[
          const SizedBox(height: 12),
          _buildPieces(context, pieces),
          const SizedBox(height: 12),
          _buildTray(context, pieces),
        ],
        Align(
          alignment: Alignment.centerRight,
          child: pieces == null
              ? TextButton(
                  key: _key('use-pieces'), onPressed: _usePieces, child: const Text('Build it from pieces'))
              : TextButton(
                  key: _key('type-weight'), onPressed: _typeByHand, child: const Text('Type a weight')),
        ),
      ],
    );
  }

  Widget _buildHoldingRow(BuildContext context) {
    final handle = _handle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<Holding>(
          showSelectedIcon: false,
          segments: [
            for (final holding in Holding.values)
              ButtonSegment(
                value: holding,
                enabled: holding != Holding.balanced || _handles.isNotEmpty,
                label: Text(holding.label, key: _key('holding-${holding.value}'), maxLines: 1),
              ),
          ],
          selected: {_holding},
          onSelectionChanged: (selected) => _setHolding(selected.first),
        ),
        if (_handles.isNotEmpty)
          Align(
            alignment: Alignment.center,
            child: TextButton.icon(
              key: _key('handle'),
              onPressed: _pickHandle,
              icon: const Icon(Icons.swap_horiz, size: 18),
              label: Text('Handle: ${handle?.name ?? 'none'}', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
      ],
    );
  }

  /// "on Garmin", saying when the number is one hand.
  String _garminLabel(double load) {
    if (_holding == Holding.pair) {
      return widget.planned.exercise.garminCount == 1
          ? 'each hand · on Garmin'
          : 'on Garmin (${formatWeight(load)} each hand)';
    }
    if (load == 0 && _holding == Holding.stack && _handleId == null) return 'bodyweight only';
    return 'on Garmin';
  }

  Widget _buildStepper(BuildContext context) {
    final theme = Theme.of(context);
    final load = _load ?? 0;
    final options = _options;
    final numberStyle = (widget.large ? theme.textTheme.displayMedium : theme.textTheme.displaySmall)
        ?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.bold);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton.filledTonal(
          key: _key('load-down'),
          tooltip: 'Lighter',
          iconSize: widget.large ? 32 : 24,
          onPressed: stepOption(options, load, -1) == null ? null : () => _step(-1),
          icon: const Icon(Icons.remove),
        ),
        const SizedBox(width: 20),
        Flexible(
          child: Column(
            children: [
              Text(formatWeight(widget.planned.garminFor(load)),
                  key: _key('garmin-weight'), style: numberStyle),
              Text(_garminLabel(load), style: theme.textTheme.labelMedium, textAlign: TextAlign.center),
            ],
          ),
        ),
        const SizedBox(width: 20),
        IconButton.filledTonal(
          key: _key('load-up'),
          tooltip: 'Heavier',
          iconSize: widget.large ? 32 : 24,
          onPressed: stepOption(options, load, 1) == null ? null : () => _step(1),
          icon: const Icon(Icons.add),
        ),
      ],
    );
  }

  Widget _buildField(BuildContext context) {
    final theme = Theme.of(context);
    final load = _typed;
    final garmin = load == null ? null : widget.planned.garminFor(load);
    return TextField(
      key: _key('load-field'),
      controller: _controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: widget.large ? theme.textTheme.headlineMedium : null,
      decoration: InputDecoration(
        labelText: _holding == Holding.pair ? 'Weight in each hand (lb)' : 'Weight (lb)',
        helperText: garmin != null && garmin != load
            ? '${formatWeight(garmin)} on Garmin'
            : (_holding == Holding.stack && _handleId == null ? '0 = bodyweight only' : null),
        errorText: _error,
      ),
      onChanged: _typedChanged,
    );
  }

  /// Without a handle, which pieces are fixed dumbbells: a weight that's
  /// both counts as dumbbells first, as the tray does.
  List<bool> _dumbbellFlags(List<double> pieces) {
    if (_handleId != null) return [for (final _ in pieces) false];
    final pool = piecePool(_items, _holding, null);
    int units(double w) => (w * 100).round();
    final seen = <int, int>{};
    return [
      for (final w in pieces)
        () {
          final n = seen[units(w)] ?? 0;
          seen[units(w)] = n + 1;
          final dumbbells = pool
              .where((p) => p.kind == ItemKind.dumbbell && units(p.weight) == units(w))
              .fold<int>(0, (a, p) => a + p.uses);
          return n < dumbbells;
        }(),
    ];
  }

  Widget _buildPieces(BuildContext context, List<double> pieces) {
    final theme = Theme.of(context);
    final handle = _handle;
    final description = describeBuild(_build, handle: handle) ?? '';
    return Column(
      children: [
        _BuildView(
          keyPrefix: widget.keyPrefix,
          holding: _holding,
          hasHandle: handle != null,
          pieces: pieces,
          isDumbbell: _dumbbellFlags(pieces),
          onRemove: (i) => _setPieces([...pieces]..removeAt(i)),
        ),
        const SizedBox(height: 6),
        Text(description,
            key: _key('build'),
            textAlign: TextAlign.center,
            style: widget.large ? theme.textTheme.titleMedium : theme.textTheme.bodyLarge),
        if (pieces.isNotEmpty)
          Text(handle != null ? 'Tap a plate to take it off' : 'Tap one to take it off',
              style: theme.textTheme.bodySmall),
      ],
    );
  }

  /// Every piece the build can take, one chip each: highlighted when it's
  /// in the build, tap to put it on or take it off.
  Widget _buildTray(BuildContext context, List<double> pieces) {
    final theme = Theme.of(context);
    final pool = piecePool(_items, _holding, _handleId);
    if (pool.isEmpty) return const SizedBox.shrink();
    final hasHandle = _handleId != null;
    final title = switch (_holding) {
      Holding.balanced => 'On each end',
      Holding.pair => hasHandle ? 'On each end, both hands' : 'In each hand',
      Holding.stack => hasHandle ? 'On the end' : 'Pieces',
    };
    int units(double w) => (w * 100).round();
    // How many of each weight are in the build; a weight that's both a
    // plate and a dumbbell fills the dumbbell chips first (pool order).
    final inBuild = <int, int>{};
    for (final w in pieces) {
      inBuild[units(w)] = (inBuild[units(w)] ?? 0) + 1;
    }
    final shown = <int, int>{};
    Iterable<Widget> chips(PoolPiece piece) sync* {
      final weight = formatWeight(piece.weight);
      final twin = pool.where((p) => units(p.weight) == units(piece.weight)).length > 1;
      final prefix = twin && piece.kind == ItemKind.dumbbell ? 'tray-dumbbell-$weight' : 'tray-$weight';
      for (var n = 1; n <= piece.uses && n <= 10; n++) {
        final index = shown[units(piece.weight)] ?? 0;
        shown[units(piece.weight)] = index + 1;
        final on = index < (inBuild[units(piece.weight)] ?? 0);
        yield FilterChip(
          key: _key('$prefix-$n'),
          showCheckmark: false,
          selected: on,
          selectedColor: theme.colorScheme.primary,
          tooltip: on ? 'Take off $weight' : 'Put on $weight',
          label: Text(weight,
              style: TextStyle(
                  fontWeight: FontWeight.bold, color: on ? theme.colorScheme.onPrimary : null)),
          onSelected: (_) {
            if (on) {
              final i = pieces.lastIndexWhere((w) => units(w) == units(piece.weight));
              _setPieces([...pieces]..removeAt(i));
            } else {
              _setPieces([...pieces, piece.weight]);
            }
          },
        );
      }
    }

    Widget section(String label, List<PoolPiece> pieceList) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label.toUpperCase(),
                style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.primary)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final piece in pieceList) ...chips(piece)],
            ),
          ],
        );
    final dumbbells = [for (final p in pool) if (p.kind == ItemKind.dumbbell) p];
    final plates = [for (final p in pool) if (p.kind == ItemKind.plate) p];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (dumbbells.isNotEmpty) section('$title · dumbbells', dumbbells),
        if (dumbbells.isNotEmpty && plates.isNotEmpty) const SizedBox(height: 10),
        if (plates.isNotEmpty) section(dumbbells.isEmpty ? title : '$title · plates', plates),
      ],
    );
  }
}

/// The build drawn as it's held, every piece labelled with its weight:
/// a barbell (balanced), two loaded dumbbell handles (a pair on handles),
/// one handle loaded on one end (a stack on a handle), or the loose pieces
/// themselves - dumbbells and plates (no handle). Tapping a piece takes it
/// off.
class _BuildView extends StatelessWidget {
  const _BuildView({
    required this.keyPrefix,
    required this.holding,
    required this.hasHandle,
    required this.pieces,
    required this.isDumbbell,
    required this.onRemove,
  });

  final String keyPrefix;
  final Holding holding;
  final bool hasHandle;

  /// One end's (or one hand's, or everything's) pieces, heaviest first.
  final List<double> pieces;

  /// Without a handle: whether each piece is a fixed dumbbell (else a plate).
  final List<bool> isDumbbell;
  final void Function(int index) onRemove;

  double get _heaviest => pieces.isEmpty ? 1.0 : pieces.reduce(math.max);

  /// A plate on a handle, its weight on it.
  Widget _plate(BuildContext context, int i, String key, double width, double maxHeight) {
    final scheme = Theme.of(context).colorScheme;
    final w = pieces[i];
    final even = i.isEven;
    return Semantics(
      button: true,
      label: 'Remove ${formatWeight(w)}',
      child: GestureDetector(
        key: Key('$keyPrefix-$key'),
        onTap: () => onRemove(i),
        child: Container(
          width: width,
          height: maxHeight * (0.4 + 0.6 * math.sqrt(w / _heaviest)),
          margin: const EdgeInsets.symmetric(horizontal: 1),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: even ? scheme.primary : scheme.secondary,
            borderRadius: BorderRadius.circular(3),
          ),
          child: RotatedBox(
            quarterTurns: width < 24 ? 3 : 0,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(formatWeight(w),
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: even ? scheme.onPrimary : scheme.onSecondary)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _steel(BuildContext context, {double? width, double height = 8}) =>
      Container(width: width, height: height, color: Theme.of(context).colorScheme.onSurfaceVariant);

  /// A short dumbbell handle with its plates: both ends, or (a stack) all on one.
  Widget _dumbbell(BuildContext context, String key, {required bool bothEnds, required double plateWidth}) {
    final indexes = List.generate(pieces.length, (i) => i);
    return Row(
      key: Key('$keyPrefix-$key-handle'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (bothEnds) ...[
          _steel(context, width: 6, height: 10),
          for (final i in indexes.reversed) _plate(context, i, '$key-$i-l', plateWidth, 64),
        ],
        _steel(context, width: 40, height: 10),
        for (final i in indexes) _plate(context, i, '$key-$i-r', plateWidth, 64),
        _steel(context, width: 6, height: 10),
      ],
    );
  }

  /// A loose piece: a fixed dumbbell, or a plate held as is.
  Widget _loose(BuildContext context, int i) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final w = pieces[i];
    final scale = 0.6 + 0.4 * math.sqrt(w / _heaviest);
    final label = Text(formatWeight(w),
        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold));
    final Widget shape;
    if (isDumbbell[i]) {
      final bell = Container(
        width: 12,
        height: 40 * scale,
        decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(3)),
      );
      shape = Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          height: 40,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            bell,
            _steel(context, width: 22, height: 7),
            bell,
          ]),
        ),
        const SizedBox(height: 2),
        label,
      ]);
    } else {
      final size = 56 * scale;
      shape = SizedBox(
        height: 62,
        child: Center(
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.secondary,
              shape: BoxShape.circle,
              border: Border.all(color: scheme.onSecondary.withValues(alpha: 0.4), width: 2),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Text(formatWeight(w),
                    style: TextStyle(fontWeight: FontWeight.bold, color: scheme.onSecondary)),
              ),
            ),
          ),
        ),
      );
    }
    return Semantics(
      button: true,
      label: 'Remove ${formatWeight(w)}',
      child: InkWell(
        key: Key('$keyPrefix-piece-$i'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => onRemove(i),
        child: Padding(padding: const EdgeInsets.all(4), child: shape),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!hasHandle) {
      if (pieces.isEmpty) return const SizedBox.shrink();
      return Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.end,
        spacing: 6,
        runSpacing: 6,
        children: [for (var i = 0; i < pieces.length; i++) _loose(context, i)],
      );
    }
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final n = math.max(pieces.length, 1);
      double fit(double room, int count) => (room / count - 2).clamp(14.0, 30.0);
      switch (holding) {
        case Holding.balanced:
          // A barbell: plates on both ends of a long bar.
          final plateWidth = fit(width - 16 - 60, 2 * n);
          final indexes = List.generate(pieces.length, (i) => i);
          return SizedBox(
            height: 84,
            child: Row(children: [
              _steel(context, width: 8, height: 12),
              for (final i in indexes.reversed) _plate(context, i, 'plate-$i-l', plateWidth, 80),
              Expanded(child: _steel(context)),
              for (final i in indexes) _plate(context, i, 'plate-$i-r', plateWidth, 80),
              _steel(context, width: 8, height: 12),
            ]),
          );
        case Holding.pair:
          // One loaded dumbbell in each hand.
          final plateWidth = fit((width - 2 * 52 - 24) / 2, 2 * n);
          return SizedBox(
            height: 68,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              _dumbbell(context, 'plate', bothEnds: true, plateWidth: plateWidth),
              const SizedBox(width: 24),
              _dumbbell(context, 'plate2', bothEnds: true, plateWidth: plateWidth),
            ]),
          );
        case Holding.stack:
          // One handle, everything on one end.
          final plateWidth = fit(width - 52, n);
          return SizedBox(
            height: 68,
            child: Center(child: _dumbbell(context, 'plate', bothEnds: false, plateWidth: plateWidth)),
          );
      }
    });
  }
}
