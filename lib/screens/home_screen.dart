import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../models/exercise.dart';
import '../services/backend_connection.dart';
import '../services/exercise_service.dart';
import '../services/update_service.dart';
import '../widgets/update_dialog.dart';

/// Placeholder home screen for the initial scaffold: lists the exercises
/// stored on the backend and lets you add one. The real workout flow
/// (plate calculator, weight to log on Garmin, "go up" rule) replaces this.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.httpClientOverride, this.checkForUpdates = true});

  /// Lets tests inject a fake HTTP client into [ExerciseService].
  final http.Client? httpClientOverride;

  /// Tests turn this off so no real GitHub request is made.
  final bool checkForUpdates;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final ExerciseService _service = ExerciseService(
    connection: context.read<BackendConnection>(),
    httpClient: widget.httpClientOverride,
  );

  List<Exercise> _exercises = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    if (widget.checkForUpdates) {
      // Runs once per launch so a sideloaded install (the app ships as a
      // GitHub Release APK, not through the Play Store) still hears about
      // new releases - see UpdateService.
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkForAppUpdate());
    }
  }

  Future<void> _checkForAppUpdate() async {
    if (!UpdateService.isSupported) return;
    final updateService = UpdateService();
    final update = await updateService.checkForUpdate();
    if (update == null || !mounted) return;
    await showUpdateAvailableDialog(context, updateService, update);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final exercises = await _service.listExercises();
      if (!mounted) return;
      setState(() {
        _exercises = exercises;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _addExercise() async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => const _NewExerciseDialog(),
    );
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty || !mounted) return;

    try {
      await _service.addExercise(trimmed);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  Future<void> _disconnect() async {
    await context.read<BackendConnection>().disconnect();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Hisso'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'disconnect') _disconnect();
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'disconnect', child: Text('Disconnect')),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _addExercise,
        tooltip: 'Add exercise',
        child: const Icon(Icons.add),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: _load, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }
    if (_exercises.isEmpty) {
      return const Center(child: Text('No exercises yet. Tap + to add one.'));
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        itemCount: _exercises.length,
        itemBuilder: (context, index) => ListTile(
          leading: const Icon(Icons.fitness_center),
          title: Text(_exercises[index].name),
        ),
      ),
    );
  }
}

/// Owns its own [TextEditingController] so it's disposed with the dialog's
/// route - disposing it from the caller right after `showDialog` returns
/// would happen while the dialog's exit animation is still using it.
class _NewExerciseDialog extends StatefulWidget {
  const _NewExerciseDialog();

  @override
  State<_NewExerciseDialog> createState() => _NewExerciseDialogState();
}

class _NewExerciseDialogState extends State<_NewExerciseDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New exercise'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Name'),
        onSubmitted: (value) => Navigator.pop(context, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Add'),
        ),
      ],
    );
  }
}
