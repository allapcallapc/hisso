import 'package:flutter/material.dart';

import '../models/equipment.dart';
import '../services/hisso_service.dart';
import '../utils/equipment_input.dart';
import '../utils/format.dart';

/// The equipment the user owns. Hisso only suggests weights this
/// equipment can build.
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

  Future<void> _edit([Equipment? existing]) async {
    final input = await showDialog<EquipmentInput>(
      context: context,
      builder: (_) => EquipmentDialog(existing: existing),
    );
    if (input == null || !mounted) return;
    try {
      await widget.service.saveEquipment(input, id: existing?.id);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  Future<void> _delete(Equipment item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${item.name}?'),
        content: const Text('Exercises using it will no longer get weight suggestions.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.service.deleteEquipment(item.id);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  static String _summary(Equipment e) => switch (e.kind) {
        EquipmentKind.barbell =>
          'Bar ${formatWeight(e.barWeight ?? 0)} · plates ${platesToText(e.plates)}',
        EquipmentKind.weights => weightsToText(e.weights),
        EquipmentKind.bodyweight => 'No weight',
      };

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('Equipment')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(),
        tooltip: 'Add equipment',
        child: const Icon(Icons.add),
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
                          'No equipment yet. Add your bar, plates and dumbbells so Hisso can suggest weights you can actually build.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView(
                      children: [
                        for (final item in items)
                          ListTile(
                            title: Text(item.name),
                            subtitle: Text('${item.kind.label} · ${_summary(item)}'),
                            onTap: () => _edit(item),
                            trailing: IconButton(
                              tooltip: 'Delete',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => _delete(item),
                            ),
                          ),
                      ],
                    ),
    );
  }
}

/// Add/edit form. Plates are typed as "45x1, 25x2" (weight × pairs owned),
/// weights as "2, 3, 5".
class EquipmentDialog extends StatefulWidget {
  const EquipmentDialog({super.key, this.existing});

  final Equipment? existing;

  @override
  State<EquipmentDialog> createState() => _EquipmentDialogState();
}

class _EquipmentDialogState extends State<EquipmentDialog> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _bar = TextEditingController(
      text: widget.existing?.barWeight == null ? '' : formatWeight(widget.existing!.barWeight!));
  late final _plates =
      TextEditingController(text: platesToText(widget.existing?.plates ?? const []));
  late final _weights =
      TextEditingController(text: weightsToText(widget.existing?.weights ?? const []));
  late EquipmentKind _kind = widget.existing?.kind ?? EquipmentKind.barbell;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _bar.dispose();
    _plates.dispose();
    _weights.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty) return setState(() => _error = 'Give it a name.');
    switch (_kind) {
      case EquipmentKind.barbell:
        final bar = double.tryParse(_bar.text.trim().replaceAll(',', '.'));
        final plates = parsePlates(_plates.text);
        if (bar == null || bar < 0) return setState(() => _error = 'Enter the bar weight.');
        if (plates == null) {
          return setState(() => _error = 'Plates look like "45x1, 25x2" (weight x pairs).');
        }
        Navigator.pop(context,
            EquipmentInput(name: name, kind: _kind, barWeight: bar, plates: plates));
      case EquipmentKind.weights:
        final weights = parseWeights(_weights.text);
        if (weights == null) {
          return setState(() => _error = 'Weights look like "2, 3, 5, 8".');
        }
        Navigator.pop(context, EquipmentInput(name: name, kind: _kind, weights: weights));
      case EquipmentKind.bodyweight:
        Navigator.pop(context, EquipmentInput(name: name, kind: _kind));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Add equipment' : 'Edit equipment'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<EquipmentKind>(
              initialValue: _kind,
              decoration: const InputDecoration(labelText: 'Type'),
              items: [
                for (final kind in EquipmentKind.values)
                  DropdownMenuItem(value: kind, child: Text(kind.label)),
              ],
              onChanged: (kind) => setState(() => _kind = kind ?? _kind),
            ),
            const SizedBox(height: 12),
            if (_kind == EquipmentKind.barbell) ...[
              TextField(
                controller: _bar,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Bar weight (lb)'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _plates,
                decoration: const InputDecoration(
                  labelText: 'Plates (weight x pairs)',
                  hintText: '25x1, 10x2, 5x1, 2.5x1',
                ),
              ),
            ],
            if (_kind == EquipmentKind.weights)
              TextField(
                controller: _weights,
                decoration: const InputDecoration(
                  labelText: 'Weights for one (lb)',
                  hintText: '2, 3, 5, 8, 10, 12, 30',
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
