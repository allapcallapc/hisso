import 'package:flutter/material.dart';

import '../models/equipment.dart';
import '../services/hisso_service.dart';
import '../utils/format.dart';

/// Everything the user owns, listed once: handles, plates (counted one by
/// one) and fixed dumbbells. Every set is built from these pieces.
class EquipmentScreen extends StatefulWidget {
  const EquipmentScreen({super.key, required this.service});

  final HissoService service;

  @override
  State<EquipmentScreen> createState() => _EquipmentScreenState();
}

class _EquipmentScreenState extends State<EquipmentScreen> {
  List<Equipment>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final items = await widget.service.listEquipment();
      if (mounted) setState(() => _items = items);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  List<Equipment> get _handles => [for (final i in _items ?? const <Equipment>[]) if (i.isHandle) i];

  void _showError(Object e) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
  }

  Future<void> _edit({Equipment? existing, ItemKind? kind}) async {
    final result = await showDialog<_DialogResult>(
      context: context,
      builder: (_) => EquipmentDialog(existing: existing, kind: kind, handles: _handles),
    );
    if (result == null || !mounted) return;
    try {
      final input = result.input;
      if (input == null) {
        if (!await _confirmDelete(existing!)) return;
        await widget.service.deleteEquipment(existing.id);
      } else {
        await widget.service.saveEquipment(input, id: existing?.id);
      }
      await _load();
    } catch (e) {
      _showError(e);
    }
  }

  Future<bool> _confirmDelete(Equipment item) async {
    final name = item.isHandle ? item.name : '${formatWeight(item.weight)} lb ${item.kind.label.toLowerCase()}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete $name?'),
        content: Text(item.isHandle
            ? 'Exercises and logged sets on it lose their handle. Their weights stay.'
            : 'It stops being suggested in builds. Logged sets keep their weights.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            key: const Key('equipment-delete-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _add() async {
    final kind = await showModalBottomSheet<ItemKind>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text('Add', style: Theme.of(context).textTheme.titleMedium)),
            for (final (kind, hint) in const [
              (ItemKind.handle, 'A bar or a dumbbell handle'),
              (ItemKind.plate, 'Goes on a handle, or held on its own'),
              (ItemKind.dumbbell, 'One weight, can\'t be changed'),
            ])
              ListTile(
                key: Key('add-${kind.value}'),
                title: Text(kind.label),
                subtitle: Text(hint),
                onTap: () => Navigator.pop(context, kind),
              ),
          ],
        ),
      ),
    );
    if (kind != null && mounted) await _edit(kind: kind);
  }

  /// "Adjustable dumbbell only" for a plate that doesn't fit everything.
  String? _fitsLabel(Equipment plate) {
    if (plate.fits.isEmpty) return null;
    final names = [for (final h in _handles) if (plate.fits.contains(h.id)) h.name];
    return names.isEmpty ? 'fits no handle' : '${names.join(', ')} only';
  }

  Widget _section(BuildContext context, String title, String? hint, List<Widget> rows) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(title.toUpperCase(),
                      style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.primary)),
                ),
                if (hint != null) Text(hint, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          ...rows,
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _row(Equipment item, {required String title, String? tag}) => ListTile(
        key: Key('equipment-${item.id}'),
        title: Row(
          children: [
            Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
            if (tag != null) ...[
              const SizedBox(width: 8),
              Chip(label: Text(tag), visualDensity: VisualDensity.compact),
            ],
          ],
        ),
        trailing: Text('× ${item.count}', style: const TextStyle(fontWeight: FontWeight.bold)),
        onTap: () => _edit(existing: item),
      );

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('Equipment')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('add-equipment'),
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
      body: _error != null
          ? Center(child: Text(_error!, textAlign: TextAlign.center))
          : items == null
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Nothing yet. Add your bar, plates and dumbbells so Hisso can suggest weights you can actually build.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : _buildList(context, items),
    );
  }

  Widget _buildList(BuildContext context, List<Equipment> items) {
    List<Equipment> ofKind(ItemKind kind) => [for (final i in items) if (i.kind == kind) i];
    final handles = ofKind(ItemKind.handle);
    final plates = ofKind(ItemKind.plate);
    final dumbbells = ofKind(ItemKind.dumbbell);
    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
          child: Text('Everything you own, listed once. Every set is built from these pieces.',
              style: Theme.of(context).textTheme.bodyMedium),
        ),
        if (handles.isNotEmpty)
          _section(context, 'Handles', null, [
            for (final h in handles) _row(h, title: '${h.name} · ${formatWeight(h.weight)} lb'),
          ]),
        if (plates.isNotEmpty)
          _section(context, 'Plates', 'count every plate', [
            for (final p in plates) _row(p, title: '${formatWeight(p.weight)} lb', tag: _fitsLabel(p)),
          ]),
        if (dumbbells.isNotEmpty)
          _section(context, 'Fixed dumbbells', null, [
            for (final d in dumbbells) _row(d, title: '${formatWeight(d.weight)} lb'),
          ]),
      ],
    );
  }
}

/// What the dialog decided: save [input], or (null) delete.
class _DialogResult {
  const _DialogResult(this.input);

  final EquipmentInput? input;
}

/// Add or edit one piece: a handle (name, weight, how many), a plate
/// (weight, how many plates, which handles it fits) or a fixed dumbbell.
class EquipmentDialog extends StatefulWidget {
  const EquipmentDialog({super.key, this.existing, this.kind, this.handles = const []});

  final Equipment? existing;

  /// For a new piece: what it is.
  final ItemKind? kind;

  /// The handles a plate could fit.
  final List<Equipment> handles;

  @override
  State<EquipmentDialog> createState() => _EquipmentDialogState();
}

class _EquipmentDialogState extends State<EquipmentDialog> {
  late final ItemKind _kind = widget.existing?.kind ?? widget.kind ?? ItemKind.plate;
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _weight = TextEditingController(
      text: widget.existing == null ? '' : formatWeight(widget.existing!.weight));
  late final _count = TextEditingController(
      text: '${widget.existing?.count ?? (_kind == ItemKind.handle ? 1 : 2)}');
  late final Set<int> _fits = {...?widget.existing?.fits};
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _weight.dispose();
    _count.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final weight = double.tryParse(_weight.text.trim().replaceAll(',', '.'));
    final count = int.tryParse(_count.text.trim());
    if (_kind == ItemKind.handle && name.isEmpty) return setState(() => _error = 'Give it a name.');
    if (weight == null || weight < 0 || (weight == 0 && _kind != ItemKind.handle)) {
      return setState(() => _error = 'Enter its weight in lb.');
    }
    if (count == null || count < 1 || count > 50) {
      return setState(() => _error = 'How many: 1 to 50.');
    }
    Navigator.pop(
      context,
      _DialogResult(EquipmentInput(
        kind: _kind,
        name: name,
        weight: weight,
        count: count,
        fits: [for (final h in widget.handles) if (_fits.contains(h.id)) h.id],
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final adding = widget.existing == null;
    return AlertDialog(
      title: Text('${adding ? 'Add' : 'Edit'} ${_kind.label.toLowerCase()}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_kind == ItemKind.handle) ...[
              TextField(
                key: const Key('equipment-name'),
                controller: _name,
                decoration: const InputDecoration(labelText: 'Name', hintText: 'Barbell'),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              key: const Key('equipment-weight'),
              controller: _weight,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: _kind == ItemKind.handle ? 'Empty weight (lb)' : 'Weight of one (lb)',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('equipment-count'),
              controller: _count,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'How many',
                helperText: _kind == ItemKind.plate ? 'Every plate: a pair is 2' : null,
              ),
            ),
            if (_kind == ItemKind.plate && widget.handles.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Fits', style: theme.textTheme.labelLarge),
              Text(
                'Leave all off if it fits everything (and can be held on its own).',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final handle in widget.handles)
                    FilterChip(
                      key: Key('fits-${handle.id}'),
                      label: Text('${handle.name} only'),
                      selected: _fits.contains(handle.id),
                      onSelected: (on) => setState(() => on ? _fits.add(handle.id) : _fits.remove(handle.id)),
                    ),
                ],
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        if (!adding)
          TextButton(
            key: const Key('equipment-delete'),
            onPressed: () => Navigator.pop(context, const _DialogResult(null)),
            child: const Text('Delete'),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(key: const Key('equipment-save'), onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
