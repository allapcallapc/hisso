import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/equipment.dart';
import '../models/plan.dart';
import '../services/active_workout.dart';
import '../services/hisso_service.dart';
import '../utils/format.dart';
import '../utils/loads.dart' show handleOf;
import '../widgets/load_editor.dart';
import '../widgets/set_status_mark.dart';
import '../widgets/workout_link_button.dart';

/// Left to right like a scale: down, keep, up.
const _statusOrder = [SetStatus.down, SetStatus.keep, SetStatus.up];

/// Where the workout is: setting up an exercise's weight, doing its sets,
/// between two exercises, or finished.
enum _Stage { load, sets, between, done }

/// The in-workout flow, one exercise at a time:
/// - **Load it**: the exercise's weight and how to build it, set up once;
/// - **sets**: the Garmin number, big, and down / keep / up; logging moves
///   to the next set (with Undo);
/// - **between**: after an exercise's last set, what was done and the next
///   exercise's weight, to get it ready while resting;
/// - **done**: the summary.
/// The "2 / 4" button at the top lists every exercise to jump around,
/// pause or finish. Backing out pauses: Home offers to resume.
class WorkoutScreen extends StatefulWidget {
  const WorkoutScreen({
    super.key,
    required this.service,
    required this.workoutId,
    this.keepScreenOn = true,
    this.activeWorkout,
    this.resume = true,
  });

  final HissoService service;
  final int workoutId;

  /// Keeps the display awake for the workout (off in tests: no plugin there).
  final bool keepScreenOn;

  /// Remembers that this workout is open, so Home offers to resume it;
  /// forgotten when the workout is finished.
  final ActiveWorkoutStore? activeWorkout;

  /// Picks up this workout's session from the last few hours, if any. False
  /// when it isn't the workout left open on Home (that one was ended or
  /// finished), so it starts afresh.
  final bool resume;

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

  _Stage _stage = _Stage.load;

  /// The exercise on screen (between: the next one) and its set.
  int _exerciseIndex = 0;
  int _setNumber = 1;

  /// Between: the exercise just finished.
  int? _finishedIndex;

  /// The weight set up for each exercise (Load it), kept for its sets.
  final Map<int, SetValue> _chosen = {};

  /// Load it: the weight being set up (null while what's typed isn't valid).
  SetValue? _editing;

  /// The set just logged, offered for Undo above the buttons.
  ({PlannedExercise planned, LoggedSet set})? _justLogged;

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
        final started = await widget.service.startSession(widget.workoutId, fresh: !widget.resume);
        sessionId = started.id;
        _sessionId = sessionId;
        _logged.addAll(started.logged);
      }
      final plan = await widget.service.getPlan(widget.workoutId, sessionId: sessionId);
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _enter(_nextOpenSet(plan, 0, 1));
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  bool _isLogged(PlannedExercise planned, int setNumber) =>
      _logged[planned.exercise.name]?.containsKey(setNumber) ?? false;

  List<LoggedSet> _loggedOf(PlannedExercise planned) =>
      (_logged[planned.exercise.name] ?? const <int, LoggedSet>{}).values.toList()
        ..sort((a, b) => a.setNumber.compareTo(b.setNumber));

  int get _setsLogged => _logged.values.fold(0, (a, sets) => a + sets.length);
  int get _setsPlanned => _plan!.exercises.fold(0, (a, p) => a + p.exercise.sets);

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

  /// Goes to [target] (call inside setState): Load it for an exercise not
  /// started yet, its sets otherwise; the summary when nothing's left.
  void _enter(({int exercise, int set})? target) {
    _justLogged = null;
    if (target == null) {
      _stage = _Stage.done;
      return;
    }
    _exerciseIndex = target.exercise;
    _setNumber = target.set;
    final started = _loggedOf(_plan!.exercises[target.exercise]).isNotEmpty;
    _stage = started || _chosen.containsKey(target.exercise) ? _Stage.sets : _Stage.load;
    if (_stage == _Stage.load) _editing = _valueFor(target.exercise, target.set);
  }

  /// From the overview: an exercise's first set not logged yet.
  void _jumpTo(int exerciseIndex) {
    final planned = _plan!.exercises[exerciseIndex];
    var set = 1;
    while (set <= planned.exercise.sets && _isLogged(planned, set)) {
      set++;
    }
    setState(() {
      _justLogged = null;
      _exerciseIndex = exerciseIndex;
      _setNumber = set;
      final started = _loggedOf(planned).isNotEmpty || _chosen.containsKey(exerciseIndex);
      if (started || set > planned.exercise.sets) {
        _stage = _Stage.sets;
      } else {
        _stage = _Stage.load;
        _editing = _valueFor(exerciseIndex, set);
      }
    });
  }

  /// How the exercise is held when nothing says otherwise.
  SetBuild _ownBuild(PlannedExercise planned, {List<double>? pieces}) =>
      planned.suggestion?.build.withPieces(pieces) ??
      SetBuild(holding: planned.exercise.holding, handleId: planned.exercise.equipmentId, pieces: pieces);

  /// The weight for a set: the one set up in Load it, else the previous
  /// set of this session (same weight, same build), else the suggestion.
  SetValue _valueFor(int exerciseIndex, int setNumber) {
    final chosen = _chosen[exerciseIndex];
    if (chosen != null) return chosen;
    final planned = _plan!.exercises[exerciseIndex];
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

  List<Equipment> get _handles => [
    for (final e in _plan?.equipment ?? const <Equipment>[])
      if (e.isHandle) e,
  ];

  /// Load it -> its sets, with the weight set up.
  void _startSets() {
    final value = _editing;
    if (value == null || value.load == null) return;
    setState(() {
      _chosen[_exerciseIndex] = value;
      _stage = _Stage.sets;
      _justLogged = null;
    });
  }

  /// Back to Load it for the exercise on screen.
  void _changeWeight() => setState(() {
    _justLogged = null;
    _editing = _valueFor(_exerciseIndex, _setNumber);
    _stage = _Stage.load;
  });

  /// Logs the set on screen and moves on: the next set, the next exercise
  /// (between), or the summary.
  Future<void> _logCurrent(SetStatus status) async {
    final plan = _plan!;
    final index = _exerciseIndex;
    final setNumber = _setNumber;
    final planned = plan.exercises[index];
    final value = _valueFor(index, setNumber);
    final load = value.load;
    if (load == null || _saving) return;
    setState(() => _saving = true);
    try {
      final saved = await widget.service.logSet(
        sessionId: _sessionId!,
        exerciseName: planned.exercise.name,
        setNumber: setNumber,
        load: load,
        status: status,
        build: value.build,
      );
      if (!mounted) return;
      setState(() {
        (_logged[planned.exercise.name] ??= {})[setNumber] = saved;
        final next = _nextOpenSet(plan, index, setNumber + 1);
        if (next == null) {
          _stage = _Stage.done;
        } else if (next.exercise == index) {
          _setNumber = next.set;
        } else {
          _finishedIndex = index;
          _exerciseIndex = next.exercise;
          _setNumber = next.set;
          _stage = _Stage.between;
        }
      });
      setState(() => _justLogged = (planned: planned, set: saved));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// "^ 72": a logged set, short, tinted by its status.
  Widget _short(LoggedSet set, {TextStyle? style, Color? color, bool pill = true}) => StatusLoad(
    key: Key('status-load-${set.status.value}'),
    load: formatLoad(set.load),
    status: set.status,
    style: style,
    color: color,
    pill: pill,
  );

  /// "Set 1 logged: 72 ↑ · Undo", above the buttons, until the next step.
  Widget _undoBar(BuildContext context) {
    final just = _justLogged;
    if (just == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Container(
      key: const Key('just-logged'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.only(left: 16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          // Shrinks to fit rather than overflow (narrow phone, large text).
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  Text('Set ${just.set.setNumber} logged:', style: theme.textTheme.bodyMedium),
                  const SizedBox(width: 6),
                  _short(just.set, style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          ),
          TextButton(
            key: const Key('undo'),
            onPressed: _saving ? null : () => _undo(just.planned, just.set.setNumber),
            child: const Text('Undo'),
          ),
        ],
      ),
    );
  }

  /// Removes a set just logged and goes back to it.
  Future<void> _undo(PlannedExercise planned, int setNumber) async {
    if (_saving) return;
    final name = planned.exercise.name;
    setState(() => _saving = true);
    try {
      await widget.service.deleteSet(sessionId: _sessionId!, exerciseName: name, setNumber: setNumber);
      if (!mounted) return;
      setState(() {
        _logged[name]?.remove(setNumber);
        _exerciseIndex = _plan!.exercises.indexOf(planned);
        _setNumber = setNumber;
        _stage = _Stage.sets;
        _justLogged = null;
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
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
          _exerciseIndex = _plan!.exercises.indexOf(planned);
          _setNumber = setNumber;
          _stage = _Stage.sets;
          _justLogged = null;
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
        if (mounted) {
          setState(() {
            (_logged[name] ??= {})[setNumber] = saved;
            _justLogged = null;
          });
        }
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  /// Every exercise with its progress: jump, pause or finish.
  Future<void> _showOverview() async {
    final plan = _plan!;
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        final theme = Theme.of(context);
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            children: [
              Row(
                children: [
                  Expanded(child: Text(plan.workout.name, style: theme.textTheme.titleLarge)),
                  Text('$_setsLogged of $_setsPlanned sets', style: theme.textTheme.bodyMedium),
                ],
              ),
              const SizedBox(height: 8),
              for (final (i, planned) in plan.exercises.indexed)
                () {
                  final done = _loggedOf(planned).length;
                  final total = planned.exercise.sets;
                  final complete = done >= total;
                  final current = _stage != _Stage.done && i == _exerciseIndex;
                  return ListTile(
                    key: Key('overview-$i'),
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 16,
                      backgroundColor: complete ? theme.colorScheme.primary : Colors.transparent,
                      foregroundColor: complete ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface,
                      child: complete ? const Icon(Icons.check, size: 18) : Text('${i + 1}'),
                    ),
                    title: Text(
                      planned.exercise.name,
                      style: current
                          ? TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.bold)
                          : null,
                    ),
                    subtitle: Text(_weightLine(i)),
                    trailing: Text('$done/$total'),
                    onTap: () => Navigator.pop(context, 'go-$i'),
                  );
                }(),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('pause'),
                      onPressed: () => Navigator.pop(context, 'pause'),
                      child: const Text('Pause'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      key: const Key('finish'),
                      onPressed: () => Navigator.pop(context, 'finish'),
                      child: const Text('Finish workout'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
    if (action == null || !mounted) return;
    if (action == 'pause') {
      Navigator.of(context).pop();
    } else if (action == 'finish') {
      setState(() => _stage = _Stage.done);
    } else {
      _jumpTo(int.parse(action.substring(3)));
    }
  }

  /// "72 · Barbell + 22 + 5.5 each end": the weight an exercise is set up
  /// with, for the overview.
  String _weightLine(int exerciseIndex) {
    final planned = _plan!.exercises[exerciseIndex];
    // Where it's at now: chosen, else the last logged set, else the suggestion.
    final value = _valueFor(exerciseIndex, planned.exercise.sets + 1);
    final load = value.load ?? 0;
    final build = describeBuild(value.build, handle: handleOf(_plan!.equipment, value.build.handleId));
    if (load == 0 && build == 'Bodyweight') return build!;
    return [formatWeight(planned.garminFor(load)), ?build].join(' · ');
  }

  /// Done with the workout: forget it's open, back to Home.
  Future<void> _close() async {
    await widget.activeWorkout?.clear();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final count = plan?.exercises.length ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: plan == null
            ? const Text('Workout')
            : _stage == _Stage.done || count == 0
            ? Text(plan.workout.name)
            : ActionChip(
                key: const Key('overview'),
                avatar: const Icon(Icons.expand_more, size: 18),
                label: Text(
                  '${_exerciseIndex + 1} / $count  ${plan.exercises[_exerciseIndex].exercise.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onPressed: _showOverview,
              ),
        actions: [if (plan != null) WorkoutLinkButton(link: plan.workout.link)],
      ),
      body: plan == null ? _buildLoadingOrError() : SafeArea(child: _buildStage(context, plan)),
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

  Widget _buildStage(BuildContext context, WorkoutPlan plan) {
    if (plan.exercises.isEmpty || _stage == _Stage.done) return _buildSummary(context, plan);
    final planned = plan.exercises[_exerciseIndex];
    return switch (_stage) {
      _Stage.load => _buildLoad(context, planned),
      _Stage.sets => _buildSets(context, planned),
      _Stage.between => _buildBetween(context, plan, planned),
      _Stage.done => _buildSummary(context, plan),
    };
  }

  /// "4 sets · 5-7 reps"
  String _target(PlannedExercise planned) {
    final e = planned.exercise;
    return [
      '${e.sets} ${e.sets == 1 ? 'set' : 'sets'}',
      if (e.targetReps.isNotEmpty) '${e.targetReps} reps',
    ].join(' · ');
  }

  /// The Garmin number between − and +: a step lighter or heavier, built
  /// from what's owned, right here (the build follows) - Change weight is
  /// only needed to build it another way.
  Widget _stepper(BuildContext context, PlannedExercise planned, SetValue value, TextStyle? style) {
    final items = _plan!.equipment;
    final lighter = stepValue(items, value, -1);
    final heavier = stepValue(items, value, 1);
    void choose(SetValue next) => setState(() => _chosen[_exerciseIndex] = next);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton.filledTonal(
          key: const Key('step-down'),
          tooltip: 'Lighter',
          iconSize: 32,
          onPressed: lighter == null ? null : () => choose(lighter),
          icon: const Icon(Icons.remove),
        ),
        const SizedBox(width: 16),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              formatWeight(planned.garminFor(value.load ?? 0)),
              key: const Key('garmin-weight'),
              style: style,
            ),
          ),
        ),
        const SizedBox(width: 16),
        IconButton.filledTonal(
          key: const Key('step-up'),
          tooltip: 'Heavier',
          iconSize: 32,
          onPressed: heavier == null ? null : () => choose(heavier),
          icon: const Icon(Icons.add),
        ),
      ],
    );
  }

  /// Today and last time, set by set: today's logged sets (tap one to fix
  /// it), the one on now ([current]) and those to come, each above what
  /// that set was last time.
  Widget _setsTable(BuildContext context, PlannedExercise planned, {required int current}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final exercise = planned.exercise;
    final today = _logged[exercise.name] ?? const <int, LoggedSet>{};
    final last = planned.last;
    final lastSets = {for (final s in last?.sets ?? const <LoggedSet>[]) s.setNumber: s};
    var columns = exercise.sets;
    for (final n in [...today.keys, ...lastSets.keys]) {
      if (n > columns) columns = n;
    }
    final when = last == null ? null : describeWhen(last.date);

    Widget label(String text, {bool strong = false}) => SizedBox(
      width: 56,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          style: strong
              ? theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold)
              : theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ),
    );
    Widget fitWidget(Widget child) => FittedBox(fit: BoxFit.scaleDown, child: child);
    Widget fit(String text, TextStyle? style) => fitWidget(Text(text, style: style, maxLines: 1));
    Widget row(Widget head, Widget Function(int n) cell) => Row(
      children: [
        head,
        for (var n = 1; n <= columns; n++)
          Expanded(
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 3), child: cell(n)),
          ),
      ],
    );

    Widget todayCell(int n) {
      final set = today[n];
      final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(18));
      if (set != null) {
        return Material(
          key: Key('logged-$n'),
          color: StatusLoad.tint(set.status, alpha: 0.2) ?? scheme.surfaceContainerHighest,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _editSet(planned, set),
            child: SizedBox(
              height: 36,
              child: Center(
                child: Tooltip(
                  message: 'Fix set $n',
                  child: fitWidget(
                    _short(
                      set,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                      pill: false,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }
      final now = n == current;
      return Container(
        key: Key('set-dot-$n'),
        height: 36,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          shape: shape.copyWith(
            side: BorderSide(color: now ? scheme.primary : scheme.outlineVariant, width: now ? 2 : 1),
          ),
        ),
        child: now
            ? fit(
                'now',
                theme.textTheme.titleSmall?.copyWith(color: scheme.primary, fontWeight: FontWeight.bold),
              )
            : null,
      );
    }

    String? lastBuild;
    final lastShown = last?.sets.isEmpty ?? true ? null : last!.sets.last.build;
    if (lastShown != null) {
      lastBuild = describeBuild(lastShown, handle: handleOf(_plan!.equipment, lastShown.handleId));
      if (lastBuild == 'Bodyweight') lastBuild = null;
    }

    return Card(
      key: const Key('sets-table'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 11, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            row(
              const SizedBox(width: 56),
              (n) => Center(child: fit(columns > 5 ? '$n' : 'Set $n', theme.textTheme.labelSmall)),
            ),
            const SizedBox(height: 6),
            row(label('Today', strong: true), todayCell),
            if (last != null) ...[
              const SizedBox(height: 8),
              row(label(when!.day), (n) {
                final set = lastSets[n];
                return SizedBox(
                  key: Key('last-$n'),
                  height: 28,
                  child: Center(
                    child: set == null
                        ? fit('–', theme.textTheme.titleSmall?.copyWith(color: scheme.onSurfaceVariant))
                        : fitWidget(
                            _short(
                              set,
                              style: theme.textTheme.titleSmall?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ),
                  ),
                );
              }),
              const SizedBox(height: 8),
              Text(
                [when.day, if (when.ago.isNotEmpty) when.ago].join(' · ') +
                    (lastBuild == null ? '' : ': $lastBuild'),
                key: const Key('last'),
                style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLoad(BuildContext context, PlannedExercise planned) {
    final theme = Theme.of(context);
    final exercise = planned.exercise;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            key: const Key('load-list'),
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            children: [
              Text(exercise.name, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 2),
              Text(_target(planned), key: const Key('target'), style: theme.textTheme.bodyMedium),
              if (exercise.notes.isNotEmpty)
                Text(exercise.notes, key: const Key('exercise-notes'), style: theme.textTheme.bodyMedium),
              const SizedBox(height: 10),
              _setsTable(context, planned, current: _setNumber),
              const SizedBox(height: 8),
              LoadEditor(
                key: ValueKey('editor-${exercise.id}'),
                keyPrefix: 'panel',
                planned: planned,
                items: _plan!.equipment,
                initial: _editing ?? _valueFor(_exerciseIndex, _setNumber),
                large: true,
                onChanged: (value) => setState(() => _editing = value),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: FilledButton(
            key: const Key('start-sets'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
            onPressed: _editing?.load == null ? null : _startSets,
            child: Text('Loaded · start set $_setNumber'),
          ),
        ),
      ],
    );
  }

  Widget _buildSets(BuildContext context, PlannedExercise planned) {
    final theme = Theme.of(context);
    final exercise = planned.exercise;
    final logged = _loggedOf(planned);
    final allLogged = _setNumber > exercise.sets;
    final value = _valueFor(_exerciseIndex, _setNumber);
    final load = value.load ?? 0;
    final handle = handleOf(_plan!.equipment, value.build.handleId);
    final build = describeBuild(value.build, handle: handle);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Column(
              children: [
                Text(exercise.name, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
                const SizedBox(height: 4),
                Text(
                  allLogged ? 'All ${exercise.sets} sets logged' : 'Set $_setNumber of ${exercise.sets}',
                  key: const Key('set-progress'),
                  style: theme.textTheme.headlineMedium,
                ),
                Text(
                  [
                    if (exercise.targetReps.isNotEmpty) '${exercise.targetReps} reps',
                    if (exercise.notes.isNotEmpty) exercise.notes,
                  ].join(' · '),
                  key: const Key('exercise-notes'),
                  style: theme.textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                if (!allLogged) ...[
                  const SizedBox(height: 28),
                  _stepper(
                    context,
                    planned,
                    value,
                    theme.textTheme.displayLarge?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.bold,
                      fontSize: 96,
                    ),
                  ),
                  Text(garminLabel(planned, value.build, load), style: theme.textTheme.labelLarge),
                  const SizedBox(height: 12),
                  if (build != null)
                    Text(
                      build,
                      key: const Key('build'),
                      style: theme.textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                  TextButton(
                    key: const Key('change-weight'),
                    onPressed: _changeWeight,
                    child: const Text('Change weight'),
                  ),
                ],
                const SizedBox(height: 16),
                _setsTable(context, planned, current: _setNumber),
                if (logged.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text('Tap a logged set to fix it', style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _undoBar(context),
              allLogged
                  ? FilledButton(
                      key: const Key('next-exercise'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                      onPressed: () =>
                          setState(() => _enter(_nextOpenSet(_plan!, _exerciseIndex, exercise.sets + 1))),
                      child: const Text('Next exercise'),
                    )
                  : StatusButtons(
                      keyPrefix: 'status',
                      large: true,
                      onPressed: value.load == null || _saving ? null : _logCurrent,
                    ),
            ],
          ),
        ),
      ],
    );
  }

  /// "Next time: heavier" - how the session's statuses move the weight
  /// (see the backend's sessionStatus).
  String? _nextTime(PlannedExercise planned) {
    final sets = _loggedOf(planned);
    if (sets.isEmpty) return null;
    if (sets.any((s) => s.status == SetStatus.down)) return 'Next time: lighter';
    if (sets.length >= planned.exercise.sets && sets.every((s) => s.status == SetStatus.up)) {
      return 'Next time: heavier';
    }
    return 'Next time: the same';
  }

  Widget _doneCard(BuildContext context, PlannedExercise planned, {Key? key}) {
    final theme = Theme.of(context);
    final sets = _loggedOf(planned);
    final next = _nextTime(planned);
    return Card(
      key: key,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(planned.exercise.name, style: theme.textTheme.titleMedium)),
                Text('${sets.length}/${planned.exercise.sets}', style: theme.textTheme.labelMedium),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              sets.isEmpty ? 'Nothing logged' : describeSets(sets, handles: _handles),
              style: theme.textTheme.bodyMedium,
            ),
            if (next != null)
              Text(next, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.primary)),
          ],
        ),
      ),
    );
  }

  Widget _buildBetween(BuildContext context, WorkoutPlan plan, PlannedExercise next) {
    final theme = Theme.of(context);
    final finished = _finishedIndex == null ? null : plan.exercises[_finishedIndex!];
    final value = _valueFor(_exerciseIndex, _setNumber);
    final load = value.load ?? 0;
    final handle = handleOf(plan.equipment, value.build.handleId);
    final build = describeBuild(value.build, handle: handle);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (finished != null) _doneCard(context, finished, key: const Key('finished-card')),
                const SizedBox(height: 20),
                Text(
                  'NEXT · ${_exerciseIndex + 1} / ${plan.exercises.length}',
                  style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.primary),
                ),
                Text(next.exercise.name, key: const Key('next-name'), style: theme.textTheme.headlineSmall),
                Text(_target(next), style: theme.textTheme.bodyMedium),
                const SizedBox(height: 16),
                _stepper(
                  context,
                  next,
                  value,
                  theme.textTheme.displayMedium?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Center(child: Text(garminLabel(next, value.build, load), style: theme.textTheme.labelLarge)),
                const SizedBox(height: 8),
                BuildPreview(keyPrefix: 'next', items: plan.equipment, setBuild: value.build),
                if (build != null)
                  Text(
                    build,
                    key: const Key('build'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium,
                  ),
                const SizedBox(height: 4),
                Text(
                  'Get it ready while you rest',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
                if (next.last != null) ...[
                  const SizedBox(height: 16),
                  _setsTable(context, next, current: _setNumber),
                ],
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _undoBar(context),
              FilledButton(
                key: const Key('ready'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: () => setState(() {
                  _chosen[_exerciseIndex] = value;
                  _stage = _Stage.sets;
                  _justLogged = null;
                }),
                child: Text('Ready · start set $_setNumber'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('change-first'),
                onPressed: _changeWeight,
                child: const Text('Change the weight first'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSummary(BuildContext context, WorkoutPlan plan) {
    final theme = Theme.of(context);
    final open = _nextOpenSet(plan, 0, 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            children: [
              Icon(Icons.check_circle, size: 56, color: theme.colorScheme.primary),
              const SizedBox(height: 8),
              Text(
                '${plan.workout.name} done',
                key: const Key('summary-title'),
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
              Text(
                '$_setsLogged of $_setsPlanned sets logged',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              for (final (i, planned) in plan.exercises.indexed)
                _doneCard(context, planned, key: Key('summary-$i')),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(
                key: const Key('done'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: _close,
                child: const Text('Done'),
              ),
              if (open != null)
                TextButton(
                  key: const Key('keep-going'),
                  onPressed: () => setState(() => _enter(open)),
                  child: const Text('Not yet: back to the workout'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// v Go down · - Keep · ^ Go up, left to right, the chevrons tinted
/// coral / mint like the logged sets. [onPressed] null = disabled.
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
    final style = large ? const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 64))) : null;
    return Row(
      children: [
        for (final status in _statusOrder) ...[
          Expanded(child: _button(status, style)),
          if (status != _statusOrder.last) const SizedBox(width: 8),
        ],
      ],
    );
  }

  Widget _button(SetStatus status, ButtonStyle? style) {
    final press = onPressed;
    final key = Key('$keyPrefix-${status.value}');
    final chosen = status == selected;
    final label = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          statusIcon(status),
          size: large ? 28 : 22,
          // On the filled (chosen) button the icon takes its ink, like the label.
          color: chosen || press == null ? null : statusColor(status),
        ),
        Text(status.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ],
    );
    final callback = press == null ? null : () => press(status);
    return chosen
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
            Text(
              '${widget.planned.exercise.name} · set ${widget.setNumber}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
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
