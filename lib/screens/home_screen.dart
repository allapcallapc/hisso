import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../models/plan.dart';
import '../models/workout.dart';
import '../services/active_workout.dart';
import '../widgets/workout_link_button.dart';
import '../services/backend_connection.dart';
import '../services/hisso_service.dart';
import '../services/update_service.dart';
import '../widgets/update_dialog.dart';
import 'equipment_screen.dart';
import 'history_screen.dart';
import 'workout_screen.dart';

/// The next workout of each rotation (e.g. Upper and Lower), front and
/// center, with every workout below it. Workouts are mirrored from Garmin Connect by Claude
/// (MCP server), so they're read-only here.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.httpClientOverride,
    this.checkForUpdates = true,
    this.keepScreenOn = true,
  });

  /// Lets tests inject a fake HTTP client into [HissoService].
  final http.Client? httpClientOverride;

  /// Tests turn this off so no real GitHub request is made.
  final bool checkForUpdates;

  /// Passed to [WorkoutScreen]; tests turn it off (no wakelock plugin there).
  final bool keepScreenOn;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final HissoService _service = HissoService(
    connection: context.read<BackendConnection>(),
    httpClient: widget.httpClientOverride,
  );

  final _activeWorkout = ActiveWorkoutStore();

  /// The next workout of each rotation (see [nextRotations]); a null
  /// rotation = every workout as one rotation.
  List<({String? rotation, WorkoutPlan plan})> _next = const [];
  List<Workout> _workouts = const [];

  /// A workout left open (paused, or the app was closed mid-workout).
  ({int workoutId, DateTime openedAt})? _open;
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

  /// Ends the open workout: what was logged stays logged.
  Future<void> _endOpenWorkout() async {
    await _activeWorkout.clear();
    if (mounted) setState(() => _open = null);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final workouts = await _service.listWorkouts();
      final rotations = nextRotations(workouts);
      final plans = await Future.wait(rotations.map((r) => _service.getNextPlan(rotation: r)));
      final open = await _activeWorkout.entry();
      if (!mounted) return;
      setState(() {
        _next = [
          for (final (i, plan) in plans.indexed)
            if (plan != null) (rotation: rotations[i], plan: plan),
        ];
        _workouts = workouts;
        // Only a workout that still exists.
        _open = open != null && workouts.any((w) => w.id == open.workoutId) ? open : null;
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

  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    if (mounted) _load();
  }

  void _startWorkout(int workoutId) => _push(
        WorkoutScreen(
          service: _service,
          workoutId: workoutId,
          keepScreenOn: widget.keepScreenOn,
          activeWorkout: _activeWorkout,
          // Only the workout left open resumes; anything else (or one ended
          // with "End it" / finished) starts a new session.
          resume: _open?.workoutId == workoutId,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Hisso'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (value) {
              switch (value) {
                case 'equipment':
                  _push(EquipmentScreen(service: _service));
                case 'history':
                  _push(HistoryScreen(service: _service));
                case 'disconnect':
                  // An open workout belongs to this backend.
                  _activeWorkout.clear();
                  context.read<BackendConnection>().disconnect();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'equipment', child: Text('Equipment')),
              PopupMenuItem(value: 'history', child: Text('History')),
              PopupMenuItem(value: 'disconnect', child: Text('Disconnect')),
            ],
          ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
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
    final open = _open;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (open != null)
            _OpenWorkoutCard(
              name: _workouts.firstWhere((w) => w.id == open.workoutId).name,
              openedAt: open.openedAt,
              onResume: () => _startWorkout(open.workoutId),
              onEnd: _endOpenWorkout,
            )
          else if (_next.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Text(
                'No workouts yet.\nAsk Claude to copy your Garmin workouts into Hisso.',
                textAlign: TextAlign.center,
              ),
            )
          else
            for (final (i, next) in _next.indexed) ...[
              if (i > 0) const SizedBox(height: 12),
              _NextWorkoutCard(
                rotation: next.rotation,
                plan: next.plan,
                onStart: () => _startWorkout(next.plan.workout.id),
              ),
            ],
          if (_workouts.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text('All workouts', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final w in _workouts)
              Card(
                child: ListTile(
                  title: Text(w.name),
                  subtitle: Text([
                    if (w.rotation.isNotEmpty) w.rotation,
                    '${w.exercises.length} exercises',
                  ].join(' · ')),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      WorkoutLinkButton(link: w.link),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                  onTap: () => _startWorkout(w.id),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _NextWorkoutCard extends StatelessWidget {
  const _NextWorkoutCard({required this.rotation, required this.plan, required this.onStart});

  /// Null = every workout is one rotation.
  final String? rotation;
  final WorkoutPlan plan;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(rotation == null ? 'Next workout' : 'Next · $rotation', style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(child: Text(plan.workout.name, style: theme.textTheme.headlineMedium)),
                WorkoutLinkButton(link: plan.workout.link),
              ],
            ),
            const SizedBox(height: 8),
            Text(plan.exercises.map((e) => e.exercise.name).join(' · ')),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onStart,
                icon: const Icon(Icons.play_arrow),
                label: const Text('Start'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A workout left open: resume it, or end it (what was logged stays).
class _OpenWorkoutCard extends StatelessWidget {
  const _OpenWorkoutCard({
    required this.name,
    required this.openedAt,
    required this.onResume,
    required this.onEnd,
  });

  final String name;
  final DateTime openedAt;
  final VoidCallback onResume;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final minutes = DateTime.now().difference(openedAt).inMinutes;
    final ago = minutes < 1
        ? 'just now'
        : minutes < 60
            ? '$minutes min ago'
            : '${minutes ~/ 60} h ${minutes % 60} min ago';
    return Card(
      key: const Key('open-workout'),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: theme.colorScheme.primary),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('In progress · started $ago', style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            Text(name, style: theme.textTheme.headlineMedium),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    key: const Key('resume'),
                    onPressed: onResume,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Resume'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton(
                    key: const Key('end-workout'),
                    onPressed: onEnd,
                    child: const Text('End it'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
