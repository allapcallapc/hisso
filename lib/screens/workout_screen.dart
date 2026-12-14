import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/equipment.dart';
import '../models/plan.dart';
import '../services/active_workout.dart';
import '../services/hisso_service.dart';
import '../utils/format.dart';
import '../widgets/load_editor.dart';
import '../widgets/workout_link_button.dart';

/// Left to right like a scale: down, keep, up.
const _statusOrder = [SetStatus.down, SetStatus.keep, SetStatus.up];

/// The in-workout screen, one set at a time: the current set's Garmin
/// number and how to build it, and three big status buttons. Tapping a
/// status logs the set and moves on to the next one (same weight), then to
/// the next exercise. A strip of exercises at the top jumps around; logged
/// sets show as chips that open an editor.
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
  /// comes back here (see HomeScreen); forgotten on Finish or backing out.
  final ActiveWorkoutStore? activeWorkout;

  @override
  State<WorkoutScreen> createState() => _WorkoutScreenState();
}

class _WorkoutScreenState extends State<WorkoutScreen> {
  int? _sessionId;
  WorkoutPlan? _plan;
  String? _error;
  bool _saving = false;

  /// This session's logged sets: exercise name -> set number -> set.
  final Map<String, Map<int, LoggedSet>> _logged = {};

  /// The set on screen. `_setNumber > sets` = every set of that exercise is
  /// logged; `_exerciseIndex == null` = the whole workout is logged.
  int? _exerciseIndex = 0;
  int _setNumber = 1;

  /// The set on screen: its weight (null while what's typed isn't valid)
  /// and how it's built.
  SetValue? _value;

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
      setState(() {
        _plan = plan;
        _goTo(_nextOpenSet(plan, 0, 1));
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  bool _isLogged(PlannedExercise planned, int setNumber) =>
      _logged[planned.exercise.name]?.containsKey(setNumber) ?? false;

  /// The first set not logged yet, starting at (exercise, set) and wrapping
  /// around to the start (sets skipped by jumping ahead come back); null
  /// when every set of the workout is logged.
  ({int exercise, int set})? _nextOpenSet(WorkoutPlan plan, int fromExercise, int fromSet) {
    final count = plan.exercises.length;
    if (count == 0) return null;
    for (var step = 0; step <= count; step++) {
      final i = (fromExercise + step) % count;
      final planned = plan.exercises[i];
      final firstSet = step == 0 ? fromSet : 1;
      for (var n = firstSet; n <= planned.exercise.sets; n++) {
        if (!_isLogged(planned, n)) return (exercise: i, set: n);
      }
    }
    return null;
  }

  /// Puts [target] on screen (call inside setState).
  void _goTo(({int exercise, int set})? target) {
    if (target == null) {
      _exerciseIndex = null;
      return;
    }
    _exerciseIndex = target.exercise;
    _setNumber = target.set;
    _value = _defaultValue(_plan!.exercises[target.exercise], target.set);
  }

  /// Jump to an exercise from the strip: its first set not logged yet.
  void _jumpTo(int exerciseIndex) {
    final planned = _plan!.exercises[exerciseIndex];
    var set = 1;
    while (set <= planned.exercise.sets && _isLogged(planned, set)) {
      set++;
    }
    setState(() {
      _exerciseIndex = exerciseIndex;
      _setNumber = set;
      _value = _defaultValue(planned, set);
    });
  }

  /// How the exercise is held when nothing says otherwise.
  SetBuild _ownBuild(PlannedExercise planned, {List<double>? pieces}) =>
      planned.suggestion?.build.withPieces(pieces) ??
      SetBuild(
          holding: planned.exercise.holding, handleId: planned.exercise.equipmentId, pieces: pieces);

  /// What to pre-fill for a set: the previous set of this session (same
  /// weight, same build), else the suggestion.
  SetValue _defaultValue(PlannedExercise planned, int setNumber) {
    final logged = _logged[planned.exercise.name] ?? const {};
    for (var n = setNumber - 1; n >= 1; n--) {
      final previous = logged[n];
      if (previous != null) return _valueOf(planned, previous);
    }
    final suggestion = planned.suggestion;
    if (suggestion != null) return SetValue(load: suggestion.load, build: suggestion.build);
    return SetValue(load: 0, build: _ownBuild(planned, pieces: const []));
  }

  /// A logged set as an editor value; one logged before builds were
  /// recorded comes back as a typed weight.
  SetValue _valueOf(PlannedExercise planned, LoggedSet set) =>
      SetValue(load: set.load, build: set.build ?? _ownBuild(planned));

  List<Equipment> get _handles => [for (final e in _plan?.equipment ?? const <Equipment>[]) if (e.isHandle) e];

  /// Logs the set on screen and moves on to the next one.
  Future<void> _logCurrent(SetStatus status) async {
    final plan = _plan!;
    final index = _exerciseIndex!;
    final planned = plan.exercises[index];
    final value = _value;
    final load = value?.load;
    if (value == null || load == null || _saving) return;
    setState(() => _saving = true);
    try {
      final saved = await widget.service.logSet(
        sessionId: _sessionId!,
        exerciseName: planned.exercise.name,
        setNumber: _setNumber,
        load: load,
        status: status,
        build: value.build,
      );
      if (!mounted) return;
      setState(() {
        (_logged[planned.exercise.name] ??= {})[_setNumber] = saved;
        _goTo(_nextOpenSet(plan, index, _setNumber + 1));
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Fix or remove an already logged set.
  Future<void> _editSet(PlannedExercise planned, LoggedSet existing) async {
    final name = planned.exercise.name;
    final setNumber = existing.setNumber;
    final result = await showModalBottomSheet<_SetResult>(
      context: context,
      isScrollControlled: true,
      builder: (_) => LogSetSheet(
        planned: planned,
        items: _plan!.equipment,
        setNumber: setNumber,
        initial: _valueOf(planned, existing),
        initialStatus: existing.status,
      ),
    );
    if (result == null || !mounted) return;
    final sessionId = _sessionId!;
    try {
      if (result.delete) {
        await widget.service.deleteSet(sessionId: sessionId, exerciseName: name, setNumber: setNumber);
        if (!mounted) return;
        setState(() {
          _logged[name]?.remove(setNumber);
          // The removed set is the next one to do.
          _goTo((exercise: _plan!.exercises.indexOf(planned), set: setNumber));
        });
      } else {
        final saved = await widget.service.logSet(
          sessionId: sessionId,
          exerciseName: name,
          setNumber: setNumber,
          load: result.value!.load!,
          status: result.status!,
          build: result.value!.build,
        );
        if (mounted) setState(() => (_logged[name] ??= {})[setNumber] = saved);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  void _finish() {
    widget.activeWorkout?.clear();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    // Leaving on purpose (Finish or back) ends "this workout is open"; the
    // app being killed in the background doesn't, so relaunching comes back.
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) widget.activeWorkout?.clear();
      },
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final plan = _plan;
    return Scaffold(
      appBar: AppBar(
        title: Text(plan?.workout.name ?? 'Workout'),
        actions: [
          if (plan != null) WorkoutLinkButton(link: plan.workout.link),
          if (plan != null) TextButton(onPressed: _finish, child: const Text('Finish')),
        ],
      ),
      body: plan == null ? _buildLoadingOrError() : _buildWorkout(context, plan),
    );
  }

  Widget _buildLoadingOrError() => Center(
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
      );

  Widget _buildWorkout(BuildContext context, WorkoutPlan plan) {
    final index = _exerciseIndex;
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ExerciseStrip(
            plan: plan,
            selected: index,
            isDone: (p) =>
                List.generate(p.exercise.sets, (i) => i + 1).every((n) => _isLogged(p, n)),
            onTap: _jumpTo,
          ),
          Expanded(
            child: index == null
                ? _WorkoutDone(onFinish: _finish)
                : _buildCurrent(context, plan.exercises[index]),
          ),
        ],
      ),
    );
  }

  Widget _buildCurrent(BuildContext context, PlannedExercise planned) {
    final theme = Theme.of(context);
    final exercise = planned.exercise;
    final logged = (_logged[exercise.name] ?? const <int, LoggedSet>{}).values.toList()
      ..sort((a, b) => a.setNumber.compareTo(b.setNumber));
    final allLogged = _setNumber > exercise.sets;
    final last = planned.last;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            key: const Key('panel-list'),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
            children: [
              Text(exercise.name, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 4),
              Text(
                allLogged
                    ? 'All ${exercise.sets} sets logged'
                    : 'Set $_setNumber of ${exercise.sets}'
                        '${exercise.targetReps.isEmpty ? '' : ' · ${exercise.targetReps}'}',
                key: const Key('set-progress'),
                style: theme.textTheme.titleMedium,
              ),
              if (exercise.notes.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(exercise.notes, key: const Key('exercise-notes'), style: theme.textTheme.bodyMedium),
              ],
              const SizedBox(height: 20),
              if (!allLogged)
                LoadEditor(
                  key: ValueKey('editor-${exercise.id}-$_setNumber'),
                  keyPrefix: 'panel',
                  planned: planned,
                  items: _plan!.equipment,
                  initial: _value ?? _defaultValue(planned, _setNumber),
                  large: true,
                  onChanged: (value) => setState(() => _value = value),
                ),
              if (last != null) ...[
                const SizedBox(height: 12),
                Text(
                  'Last (${formatDate(last.date)}): ${describeSets(last.sets, handles: _handles)}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (logged.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Logged (tap to fix)', style: theme.textTheme.labelMedium),
                const SizedBox(height: 4),
                for (final set in logged)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: OutlinedButton(
                      key: Key('logged-${set.setNumber}'),
                      style: OutlinedButton.styleFrom(
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      ),
                      onPressed: () => _editSet(planned, set),
                      child: Text('${set.setNumber}: ${describeSets([set], handles: _handles)}'),
                    ),
                  ),
              ],
            ],
          ),
        ),
        if (!allLogged)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: StatusButtons(
              keyPrefix: 'status',
              large: true,
              onPressed: _value?.load == null || _saving ? null : _logCurrent,
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: FilledButton(
              onPressed: () => setState(
                  () => _goTo(_nextOpenSet(_plan!, _exerciseIndex!, exercise.sets + 1))),
              child: const Text('Next exercise'),
            ),
          ),
      ],
    );
  }
}

/// One chip per exercise; done ones get a check. Tapping jumps there.
class _ExerciseStrip extends StatelessWidget {
  const _ExerciseStrip({
    required this.plan,
    required this.selected,
    required this.isDone,
    required this.onTap,
  });

  final WorkoutPlan plan;
  final int? selected;
  final bool Function(PlannedExercise) isDone;
  final void Function(int index) onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        itemCount: plan.exercises.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final planned = plan.exercises[i];
          final done = isDone(planned);
          return ChoiceChip(
            key: Key('strip-$i'),
            avatar: done ? const Icon(Icons.check, size: 18) : null,
            label: Text('${i + 1}. ${planned.exercise.name}'),
            selected: selected == i,
            onSelected: (_) => onTap(i),
          );
        },
      ),
    );
  }
}

class _WorkoutDone extends StatelessWidget {
  const _WorkoutDone({required this.onFinish});

  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.emoji_events_outlined, size: 64, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text('Workout complete', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 4),
            const Text('Tap an exercise above to fix a set.'),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onFinish,
              icon: const Icon(Icons.check),
              label: const Text('Finish workout'),
            ),
          ],
        ),
      ),
    );
  }
}

/// ↓ Go down · = Keep · ↑ Go up, left to right. [onPressed] null = disabled.
class StatusButtons extends StatelessWidget {
  const StatusButtons({
    super.key,
    required this.keyPrefix,
    required this.onPressed,
    this.selected,
    this.large = false,
  });

  final String keyPrefix;
  final void Function(SetStatus status)? onPressed;
  final SetStatus? selected;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final style = large
        ? const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 64)))
        : null;
    return Row(
      children: [
        for (final status in _statusOrder) ...[
          Expanded(
            child: _button(status, style),
          ),
          if (status != _statusOrder.last) const SizedBox(width: 8),
        ],
      ],
    );
  }

  Widget _button(SetStatus status, ButtonStyle? style) {
    final press = onPressed;
    final key = Key('$keyPrefix-${status.value}');
    final label = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(status.symbol, style: TextStyle(fontSize: large ? 22 : 16)),
        Text(status.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ],
    );
    final callback = press == null ? null : () => press(status);
    return status == selected
        ? FilledButton(key: key, style: style, onPressed: callback, child: label)
        : OutlinedButton(key: key, style: style, onPressed: callback, child: label);
  }
}

class _SetResult {
  const _SetResult({this.value, this.status, this.delete = false});

  final SetValue? value;
  final SetStatus? status;
  final bool delete;
}

/// Bottom sheet to fix an already logged set: change the weight and/or the
/// status, or remove it.
class LogSetSheet extends StatefulWidget {
  const LogSetSheet({
    super.key,
    required this.planned,
    required this.setNumber,
    required this.initial,
    this.items = const [],
    this.initialStatus,
  });

  final PlannedExercise planned;

  /// Everything the user owns.
  final List<Equipment> items;
  final int setNumber;
  final SetValue initial;
  final SetStatus? initialStatus;

  @override
  State<LogSetSheet> createState() => _LogSetSheetState();
}

class _LogSetSheetState extends State<LogSetSheet> {
  late SetValue _value = widget.initial;

  @override
  Widget build(BuildContext context) {
    final value = _value;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${widget.planned.exercise.name} · set ${widget.setNumber}',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 16),
            LoadEditor(
              keyPrefix: 'sheet',
              planned: widget.planned,
              items: widget.items,
              initial: widget.initial,
              onChanged: (value) => setState(() => _value = value),
            ),
            const SizedBox(height: 20),
            StatusButtons(
              keyPrefix: 'sheet-status',
              selected: widget.initialStatus,
              onPressed: value.load == null
                  ? null
                  : (status) => Navigator.pop(context, _SetResult(value: value, status: status)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, const _SetResult(delete: true)),
              child: const Text('Remove this set'),
            ),
          ],
        ),
      ),
    );
  }
}
