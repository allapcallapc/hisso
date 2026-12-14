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

  Widget _buildPieces(BuildContext context, List<double> pieces) {
    final theme = Theme.of(context);
    final handle = _handle;
    final description = describeBuild(_build, handle: handle) ?? '';
    return Column(
      children: [
        if (handle != null)
          _BarView(
            keyPrefix: widget.keyPrefix,
            pieces: pieces,
            bothEnds: _holding != Holding.stack,
            onRemove: (i) => _setPieces([...pieces]..removeAt(i)),
          ),
        const SizedBox(height: 6),
        Text(description,
            key: _key('build'),
            textAlign: TextAlign.center,
            style: widget.large ? theme.textTheme.titleMedium : theme.textTheme.bodyLarge),
        if (handle != null && pieces.isNotEmpty)
          Text('Tap a plate to take it off', style: theme.textTheme.bodySmall),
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

/// A handle with its plates drawn to scale-ish: on both ends (balanced, a
/// pair) or one end (a stack). Tapping a plate takes it off.
class _BarView extends StatelessWidget {
  const _BarView({
    required this.keyPrefix,
    required this.pieces,
    required this.bothEnds,
    required this.onRemove,
  });

  final String keyPrefix;

  /// One end's plates, heaviest (innermost) first.
  final List<double> pieces;
  final bool bothEnds;
  final void Function(int index) onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final heaviest = pieces.isEmpty ? 1.0 : pieces.reduce(math.max);
    Widget plate(int i, String side) {
      final w = pieces[i];
      final height = 24 + 50 * math.sqrt(w / heaviest);
      return Semantics(
        button: true,
        label: 'Remove ${formatWeight(w)}',
        child: GestureDetector(
          key: Key('$keyPrefix-plate-$i-$side'),
          onTap: () => onRemove(i),
          child: Container(
            width: 18,
            height: height,
            margin: const EdgeInsets.symmetric(horizontal: 1),
            decoration: BoxDecoration(
              color: i.isEven ? scheme.primary : scheme.secondary,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ),
      );
    }

    final sleeve = Container(width: 8, height: 12, color: scheme.onSurfaceVariant);
    final bar = Expanded(child: Container(height: 8, color: scheme.onSurfaceVariant));
    final indexes = List.generate(pieces.length, (i) => i);
    return SizedBox(
      height: 80,
      child: Row(
        children: [
          sleeve,
          if (bothEnds) for (final i in indexes.reversed) plate(i, 'l'),
          bar,
          for (final i in indexes) plate(i, 'r'),
          sleeve,
        ],
      ),
    );
  }
}
