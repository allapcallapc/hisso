import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/plan.dart';
import '../services/active_workout.dart';
import '../services/hisso_service.dart';
import '../utils/format.dart';

/// The in-workout screen: one card per exercise, in Garmin order, with the
/// number to type on the watch, how to build it, and a row of set chips to
/// log each set's weight and status.
class WorkoutScreen extends StatefulWidget {
  const WorkoutScreen({
    super.key,
    required this.service,
    required this.workoutId,
    this.keepScreenOn = true,
    this.activeWorkout,
  });

  final HissoService service;
  final int workoutId;

  /// Keeps the display awake for the workout (off in tests: no plugin there).
  final bool keepScreenOn;

  /// Remembers that this workout is open, so relaunching the app mid-workout
  /// comes back here (see HomeScreen); forgotten when the user backs out.
  final ActiveWorkoutStore? activeWorkout;

  @override
  State<WorkoutScreen> createState() => _WorkoutScreenState();
}

class _WorkoutScreenState extends State<WorkoutScreen> {
  int? _sessionId;
  WorkoutPlan? _plan;
  String? _error;

  /// This session's logged sets: exercise name -> set number -> set.
  final Map<String, Map<int, LoggedSet>> _logged = {};

  @override
  void initState() {
    super.initState();
    if (widget.keepScreenOn) _setWakelock(true);
    widget.activeWorkout?.save(widget.workoutId);
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    if (widget.keepScreenOn) _setWakelock(false);
    super.dispose();
  }

  Future<void> _setWakelock(bool on) async {
    try {
      await WakelockPlus.toggle(enable: on);
    } catch (_) {
      // Not available on this platform - the workout still works.
    }
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      var sessionId = _sessionId;
      if (sessionId == null) {
        // Resumes the session if this workout was opened in the last few
        // hours, bringing back the sets already logged.
        final started = await widget.service.startSession(widget.workoutId);
        sessionId = started.id;
        _sessionId = sessionId;
        _logged.addAll(started.logged);
      }
      final plan = await widget.service.getPlan(widget.workoutId, sessionId: sessionId);
      if (!mounted) return;
      setState(() => _plan = plan);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  /// The load to pre-fill for a set: the previous set of this session,
  /// else the suggestion, else last time's last set.
  double _defaultLoad(PlannedExercise planned, int setNumber) {
    final logged = _logged[planned.exercise.name] ?? const {};
    for (var n = setNumber - 1; n >= 1; n--) {
      final previous = logged[n];
      if (previous != null) return previous.load;
    }
    final suggestion = planned.suggestion;
    if (suggestion != null) return suggestion.load;
    final last = planned.last;
    if (last != null && last.sets.isNotEmpty) return last.sets.last.load;
    if (planned.loads.isNotEmpty) return planned.loads.first;
    return 0;
  }

  Future<void> _editSet(PlannedExercise planned, int setNumber) async {
    final name = planned.exercise.name;
    final existing = _logged[name]?[setNumber];
    final result = await showModalBottomSheet<_SetResult>(
      context: context,
      isScrollControlled: true,
      builder: (_) => LogSetSheet(
        planned: planned,
        setNumber: setNumber,
        initialLoad: existing?.load ?? _defaultLoad(planned, setNumber),
        initialStatus: existing?.status,
        canDelete: existing != null,
      ),
    );
    if (result == null || !mounted) return;
    final sessionId = _sessionId!;
    try {
      if (result.delete) {
        await widget.service.deleteSet(sessionId: sessionId, exerciseName: name, setNumber: setNumber);
        setState(() => _logged[name]?.remove(setNumber));
      } else {
        final saved = await widget.service.logSet(
          sessionId: sessionId,
          exerciseName: name,
          setNumber: setNumber,
          load: result.load,
          status: result.status!,
        );
        setState(() => (_logged[name] ??= {})[setNumber] = saved);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    // Leaving on purpose (back) ends "this workout is open"; the app being
    // killed in the background doesn't, so relaunching comes back here.
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) widget.activeWorkout?.clear();
      },
      child: _buildScaffold(context, plan),
    );
  }

  Widget _buildScaffold(BuildContext context, WorkoutPlan? plan) {
    return Scaffold(
      appBar: AppBar(title: Text(plan?.workout.name ?? 'Workout')),
      body: plan != null
          ? ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
              children: [
                if (plan.workout.notes.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                    child: Text(plan.workout.notes),
                  ),
                for (final planned in plan.exercises)
                  ExerciseCard(
                    planned: planned,
                    logged: _logged[planned.exercise.name] ?? const {},
                    onTapSet: (n) => _editSet(planned, n),
                  ),
              ],
            )
          : Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          FilledButton(onPressed: _start, child: const Text('Retry')),
                        ],
                      ),
                    ),
            ),
    );
  }
}

/// One exercise: the Garmin number in large type, how to build it, the
/// target, last time, and a chip per set.
class ExerciseCard extends StatelessWidget {
  const ExerciseCard({
    super.key,
    required this.planned,
    required this.logged,
    required this.onTapSet,
  });

  final PlannedExercise planned;
  final Map<int, LoggedSet> logged;
  final void Function(int setNumber) onTapSet;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final exercise = planned.exercise;
    final suggestion = planned.suggestion;
    final build = suggestion == null
        ? null
        : describeBuild(planned, suggestion.load, build: suggestion.build);
    final last = planned.last;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(exercise.name, style: theme.textTheme.titleMedium),
                      Text(describeTarget(exercise.sets, exercise.targetReps)),
                    ],
                  ),
                ),
                if (suggestion != null)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        formatWeight(suggestion.garmin),
                        key: const Key('garmin-weight'),
                        style: theme.textTheme.displaySmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text('on Garmin', style: theme.textTheme.labelSmall),
                    ],
                  ),
              ],
            ),
            if (build != null) ...[
              const SizedBox(height: 8),
              Text(build, style: theme.textTheme.bodyLarge),
            ],
            if (suggestion == null && !planned.isBodyweight)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('No suggestion yet: log your first set.'),
              ),
            if (exercise.notes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(exercise.notes, style: theme.textTheme.bodySmall),
            ],
            if (last != null) ...[
              const SizedBox(height: 8),
              Text(
                'Last (${formatDate(last.date)}): ${describeSets(last.sets)}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var n = 1; n <= exercise.sets; n++)
                  _SetChip(setNumber: n, logged: logged[n], onTap: () => onTapSet(n)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SetChip extends StatelessWidget {
  const _SetChip({required this.setNumber, required this.logged, required this.onTap});

  final int setNumber;
  final LoggedSet? logged;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final set = logged;
    return ActionChip(
      key: Key('set-$setNumber'),
      avatar: set == null ? null : Icon(_icon(set.status), size: 18),
      label: Text(set == null
          ? 'Set $setNumber'
          : '${formatLoad(set.load)} ${set.status.symbol}'),
      onPressed: onTap,
    );
  }

  static IconData _icon(SetStatus status) => switch (status) {
        SetStatus.up => Icons.arrow_upward,
        SetStatus.keep => Icons.check,
        SetStatus.down => Icons.arrow_downward,
      };
}

class _SetResult {
  const _SetResult({required this.load, this.status, this.delete = false});

  final double load;
  final SetStatus? status;
  final bool delete;
}

/// Bottom sheet for one set: step the weight through the loads the
/// equipment can build, then tap a status to save.
class LogSetSheet extends StatefulWidget {
  const LogSetSheet({
    super.key,
    required this.planned,
    required this.setNumber,
    required this.initialLoad,
    this.initialStatus,
    this.canDelete = false,
  });

  final PlannedExercise planned;
  final int setNumber;
  final double initialLoad;
  final SetStatus? initialStatus;
  final bool canDelete;

  @override
  State<LogSetSheet> createState() => _LogSetSheetState();
}

class _LogSetSheetState extends State<LogSetSheet> {
  static const _statusOrder = [SetStatus.down, SetStatus.keep, SetStatus.up];

  late double _load = widget.initialLoad;
  late final _controller = TextEditingController(text: formatWeight(widget.initialLoad));

  List<double> get _loads => widget.planned.loads;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _step(int direction) {
    final loads = _loads;
    if (loads.isEmpty) return;
    double next;
    if (direction > 0) {
      next = loads.firstWhere((l) => l > _load + 0.01, orElse: () => loads.last);
    } else {
      next = loads.lastWhere((l) => l < _load - 0.01, orElse: () => loads.first);
    }
    setState(() => _load = next);
  }

  double get _currentLoad {
    if (_loads.isNotEmpty) return _load;
    return double.tryParse(_controller.text.trim().replaceAll(',', '.')) ?? 0;
  }

  /// Saving happens on the status tap; the current status is filled in.
  Widget _statusButton(BuildContext context, SetStatus status) {
    void save() => Navigator.pop(context, _SetResult(load: _currentLoad, status: status));
    final label = Text('${status.symbol} ${status.label}');
    final key = Key('status-${status.value}');
    return status == widget.initialStatus
        ? FilledButton(key: key, onPressed: save, child: label)
        : OutlinedButton(key: key, onPressed: save, child: label);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final planned = widget.planned;
    final load = _currentLoad;
    final build = _loads.isNotEmpty ? describeBuild(planned, load) : null;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            20, 16, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${planned.exercise.name} · set ${widget.setNumber}',
                style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),
            if (_loads.isNotEmpty)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton.filledTonal(
                    key: const Key('load-down'),
                    onPressed: () => _step(-1),
                    icon: const Icon(Icons.remove),
                  ),
                  const SizedBox(width: 16),
                  Column(
                    children: [
                      Text(formatWeight(planned.garminFor(load)),
                          key: const Key('sheet-garmin-weight'),
                          style: theme.textTheme.displaySmall),
                      Text('on Garmin', style: theme.textTheme.labelSmall),
                    ],
                  ),
                  const SizedBox(width: 16),
                  IconButton.filledTonal(
                    key: const Key('load-up'),
                    onPressed: () => _step(1),
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
            if (build != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(build, textAlign: TextAlign.center),
              ),
            // Bodyweight exercises can still be loaded (e.g. a plate held on
            // the chest), so they get a free weight field - 0 = bodyweight.
            if (_loads.isEmpty)
              TextField(
                key: const Key('load-field'),
                controller: _controller,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: planned.isBodyweight ? 'Added weight (lb)' : 'Weight (lb)',
                  helperText: planned.isBodyweight ? '0 = bodyweight only' : null,
                ),
                onChanged: (_) => setState(() {}),
              ),
            const SizedBox(height: 20),
            // Left to right like a scale: down, keep, up.
            Row(
              children: [
                for (final status in _statusOrder) ...[
                  Expanded(child: _statusButton(context, status)),
                  if (status != _statusOrder.last) const SizedBox(width: 8),
                ],
              ],
            ),
            if (widget.canDelete)
              TextButton(
                onPressed: () => Navigator.pop(context, _SetResult(load: _currentLoad, delete: true)),
                child: const Text('Remove this set'),
              ),
          ],
        ),
      ),
    );
  }
}
