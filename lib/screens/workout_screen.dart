import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/equipment.dart';
import '../models/plan.dart';
import '../services/active_workout.dart';
import '../services/hisso_service.dart';
import '../utils/format.dart';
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

  /// The weight in the load editor; null while what's typed isn't valid.
  double? _load;

  /// The equipment the set on screen is lifted with; null = entered by hand.
  int? _equipmentId;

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
    final planned = _plan!.exercises[target.exercise];
    _load = _defaultLoad(planned, target.set);
    _equipmentId = _defaultEquipment(planned, target.set);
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
      _load = _defaultLoad(planned, set);
      _equipmentId = _defaultEquipment(planned, set);
    });
  }

  /// The equipment to pre-select for a set: what the previous set of this
  /// session was lifted with, else what the plan starts on.
  int? _defaultEquipment(PlannedExercise planned, int setNumber) {
    final logged = _logged[planned.exercise.name] ?? const {};
    for (var n = setNumber - 1; n >= 1; n--) {
      final previous = logged[n];
      if (previous != null) return previous.equipmentId;
    }
    return planned.equipment?.id;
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

  /// Logs the set on screen and moves on to the next one.
  Future<void> _logCurrent(SetStatus status) async {
    final plan = _plan!;
    final index = _exerciseIndex!;
    final planned = plan.exercises[index];
    final load = _load;
    if (load == null || _saving) return;
    setState(() => _saving = true);
    try {
      final saved = await widget.service.logSet(
        sessionId: _sessionId!,
        exerciseName: planned.exercise.name,
        setNumber: _setNumber,
        load: load,
        status: status,
        equipmentId: _equipmentId,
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
        options: _plan!.equipment,
        setNumber: setNumber,
        initialLoad: existing.load,
        initialEquipmentId: existing.equipmentId,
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
          load: result.load,
          status: result.status!,
          equipmentId: result.equipmentId,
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

  /// [set]'s load as lifted: "25+27.5" for an uneven pair of dumbbells.
  /// A set without equipment was entered by hand (or predates uneven
  /// pairs), so it's never split into dumbbells.
  String _setLoadText(PlannedExercise planned, LoggedSet set) {
    final id = set.equipmentId;
    Equipment? equipment;
    for (final option in _plan?.equipment ?? const <EquipmentLoads>[]) {
      if (option.equipment.id == id) equipment = option.equipment;
    }
    return formatSetLoad(set.load,
        equipment: equipment, garminCount: planned.exercise.garminCount);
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
              const SizedBox(height: 20),
              if (!allLogged)
                LoadEditor(
                  key: ValueKey('editor-${exercise.id}-$_setNumber'),
                  keyPrefix: 'panel',
                  planned: planned,
                  options: _plan!.equipment,
                  initialLoad: _load ?? _defaultLoad(planned, _setNumber),
                  initialEquipmentId: _equipmentId,
                  large: true,
                  onChanged: (load, equipmentId) => setState(() {
                    _load = load;
                    _equipmentId = equipmentId;
                  }),
                ),
              if (exercise.notes.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(exercise.notes, style: theme.textTheme.bodyMedium),
              ],
              if (last != null) ...[
                const SizedBox(height: 12),
                Text(
                  'Last (${formatDate(last.date)}): '
                  '${describeSets(last.sets, loadText: (s) => _setLoadText(planned, s))}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (logged.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Logged (tap to fix)', style: theme.textTheme.labelMedium),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final set in logged)
                      ActionChip(
                        key: Key('logged-${set.setNumber}'),
                        label: Text('${set.setNumber}: ${_setLoadText(planned, set)} ${set.status.symbol}'),
                        onPressed: () => _editSet(planned, set),
                      ),
                  ],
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
              onPressed: _load == null || _saving ? null : _logCurrent,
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

/// What a [LoadEditor] reports: the weight (null while what's typed isn't
/// valid) and the equipment it's lifted with (null = entered by hand).
typedef LoadChanged = void Function(double? load, int? equipmentId);

/// The weight control: −/+ through the loads the equipment can build, with
/// the Garmin number and the plates; or, entered by hand (or bodyweight),
/// a field to type it. A button under it switches to any other equipment,
/// or to entering the weight by hand.
class LoadEditor extends StatefulWidget {
  const LoadEditor({
    super.key,
    required this.keyPrefix,
    required this.planned,
    required this.initialLoad,
    required this.onChanged,
    this.options = const [],
    this.initialEquipmentId,
    this.large = false,
  });

  final String keyPrefix;

  /// The exercise; its own equipment/loads are ignored in favour of
  /// [initialEquipmentId] and [options].
  final PlannedExercise planned;
  final double initialLoad;
  final LoadChanged onChanged;

  /// All the user's equipment, to switch to.
  final List<EquipmentLoads> options;

  /// The equipment to start on; null = entered by hand.
  final int? initialEquipmentId;
  final bool large;

  @override
  State<LoadEditor> createState() => _LoadEditorState();
}

class _LoadEditorState extends State<LoadEditor> {
  late double _load = widget.initialLoad;
  // An id that's no longer among the options (deleted) = by hand.
  late int? _equipmentId = _options.any((o) => o.equipment.id == widget.initialEquipmentId)
      ? widget.initialEquipmentId
      : null;
  late final _controller = TextEditingController(text: _fieldText(widget.initialLoad));
  String? _error;

  /// The options (with uneven dumbbell pairs when both count on the
  /// Garmin), plus the exercise's own equipment if they don't have it (a
  /// plan from an older backend).
  List<EquipmentLoads> get _options {
    final own = widget.planned.equipment;
    final count = widget.planned.exercise.garminCount;
    final options = [for (final o in widget.options) o.forGarminCount(count)];
    if (own == null || options.any((o) => o.equipment.id == own.id)) return options;
    return [...options, EquipmentLoads(equipment: own, loads: widget.planned.loads)];
  }

  EquipmentLoads? get _option {
    final id = _equipmentId;
    if (id == null) return null;
    for (final option in _options) {
      if (option.equipment.id == id) return option;
    }
    return null;
  }

  PlannedExercise get _planned => widget.planned.withEquipment(_option);
  List<double> get _loads => _option?.loads ?? const [];
  Key _key(String name) => Key('${widget.keyPrefix}-$name');

  String _fieldText(double load) => formatWeight(load);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _step(int direction) {
    final loads = _loads;
    final next = direction > 0
        ? loads.firstWhere((l) => l > _load + 0.001, orElse: () => loads.last)
        : loads.lastWhere((l) => l < _load - 0.001, orElse: () => loads.first);
    setState(() => _load = next);
    widget.onChanged(next, _equipmentId);
  }

  void _typed(String text) {
    final trimmed = text.trim().replaceAll(',', '.');
    double? value;
    if (trimmed.isEmpty && _planned.isBodyweight) {
      value = 0;
    } else {
      final parsed = _parseWeight(trimmed);
      if (parsed != null && parsed >= 0 && parsed <= 2000) value = parsed;
    }
    setState(() {
      _error = value == null ? 'Enter a weight in lb' : null;
      if (value != null) _load = value;
    });
    widget.onChanged(value, _equipmentId);
  }

  /// A typed weight; by hand with both dumbbells counting, "25+30" is a
  /// pair that doesn't match, logged per dumbbell (27.5: 55 on the Garmin).
  double? _parseWeight(String text) {
    final parts = text.split('+');
    if (parts.length == 2 && _option == null && widget.planned.exercise.garminCount == 2) {
      final a = double.tryParse(parts[0].trim());
      final b = double.tryParse(parts[1].trim());
      return a == null || b == null || a < 0 || b < 0 ? null : (a + b) / 2;
    }
    return double.tryParse(text);
  }

  /// Switches to [option] (null = by hand), from the closest weight it has.
  void _switchTo(EquipmentLoads? option) {
    final loads = option?.loads ?? const <double>[];
    var load = _load;
    if (loads.isNotEmpty) {
      load = loads.reduce((a, b) => (b - _load).abs() < (a - _load).abs() ? b : a);
    }
    // To by hand from an uneven pair: "25+27.5", which _parseWeight takes
    // back exactly (its average may have three decimals: 23.375).
    final text = formatSetLoad(load,
        equipment: _option?.equipment, garminCount: widget.planned.exercise.garminCount);
    setState(() {
      _equipmentId = option?.equipment.id;
      _load = load;
      _error = null;
      _controller.text = option == null && load != 0 ? text : _fieldText(load);
    });
    widget.onChanged(load, _equipmentId);
  }

  Future<void> _pickEquipment() async {
    // A sentinel: the sheet returning null means "dismissed".
    const byHand = -1;
    final picked = await showModalBottomSheet<int>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text('Lifted with', style: Theme.of(context).textTheme.titleMedium)),
            for (final option in _options)
              ListTile(
                key: Key('equipment-option-${option.equipment.id}'),
                leading: Icon(option.equipment.id == _equipmentId
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked),
                title: Text(option.equipment.name),
                subtitle: Text(option.equipment.kind.label),
                onTap: () => Navigator.pop(context, option.equipment.id),
              ),
            ListTile(
              key: const Key('equipment-option-manual'),
              leading: Icon(_equipmentId == null
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked),
              title: const Text('Enter manually'),
              subtitle: const Text('Any weight, e.g. two dumbbells in one hand'),
              onTap: () => Navigator.pop(context, byHand),
            ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    if (picked == byHand) {
      if (_equipmentId != null) _switchTo(null);
      return;
    }
    if (picked == _equipmentId) return;
    _switchTo(_options.firstWhere((o) => o.equipment.id == picked));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _loads.isEmpty ? _buildField(context) : _buildStepper(context),
        const SizedBox(height: 4),
        Center(
          child: TextButton.icon(
            key: _key('equipment'),
            onPressed: _pickEquipment,
            icon: const Icon(Icons.fitness_center, size: 18),
            label: Text('${_option?.equipment.name ?? 'Entered manually'} ▾'),
          ),
        ),
      ],
    );
  }

  Widget _buildField(BuildContext context) {
    final theme = Theme.of(context);
    final planned = _planned;
    final garmin = planned.garminFor(_load);
    String? helper;
    final pairs = planned.equipment == null && planned.exercise.garminCount == 2;
    if (planned.isBodyweight) {
      helper = '0 = bodyweight only';
    } else if (pairs) {
      // Always there, as it's why the keyboard has letters.
      helper = '${_error == null ? '${formatWeight(garmin)} on Garmin · ' : ''}'
          'e.g. 25+30 for two different dumbbells';
    } else if (_error == null && garmin != _load) {
      helper = '${formatWeight(garmin)} on Garmin';
    }
    return TextField(
      key: _key('load-field'),
      controller: _controller,
      // "+" for a pair of different dumbbells, which the number pad lacks.
      keyboardType: pairs
          ? TextInputType.text
          : const TextInputType.numberWithOptions(decimal: true),
      style: widget.large ? theme.textTheme.headlineMedium : null,
      decoration: InputDecoration(
        // Bodyweight exercises can still be loaded (e.g. a plate held on
        // the chest) - 0 = bodyweight only.
        labelText: planned.isBodyweight ? 'Added weight (lb)' : 'Weight (lb)',
        helperText: helper,
        errorText: _error,
      ),
      onChanged: _typed,
    );
  }

  Widget _buildStepper(BuildContext context) {
    final theme = Theme.of(context);
    final planned = _planned;
    final build = describeBuild(planned, _load);
    final numberStyle = (widget.large ? theme.textTheme.displayMedium : theme.textTheme.displaySmall)
        ?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.bold);
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton.filledTonal(
              key: _key('load-down'),
              iconSize: widget.large ? 32 : 24,
              onPressed: () => _step(-1),
              icon: const Icon(Icons.remove),
            ),
            const SizedBox(width: 20),
            Column(
              children: [
                Text(formatWeight(planned.garminFor(_load)),
                    key: _key('garmin-weight'), style: numberStyle),
                Text('on Garmin', style: theme.textTheme.labelMedium),
              ],
            ),
            const SizedBox(width: 20),
            IconButton.filledTonal(
              key: _key('load-up'),
              iconSize: widget.large ? 32 : 24,
              onPressed: () => _step(1),
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        if (build != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(build,
                key: _key('build'),
                textAlign: TextAlign.center,
                style: widget.large ? theme.textTheme.titleMedium : null),
          ),
      ],
    );
  }
}

class _SetResult {
  const _SetResult({required this.load, this.equipmentId, this.status, this.delete = false});

  final double load;
  final int? equipmentId;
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
    required this.initialLoad,
    this.options = const [],
    this.initialEquipmentId,
    this.initialStatus,
  });

  final PlannedExercise planned;
  final List<EquipmentLoads> options;
  final int setNumber;
  final double initialLoad;

  /// What the set was lifted with; null = entered by hand.
  final int? initialEquipmentId;
  final SetStatus? initialStatus;

  @override
  State<LogSetSheet> createState() => _LogSetSheetState();
}

class _LogSetSheetState extends State<LogSetSheet> {
  late double? _load = widget.initialLoad;
  late int? _equipmentId = widget.initialEquipmentId;

  @override
  Widget build(BuildContext context) {
    final load = _load;
    return SafeArea(
      child: Padding(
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
              options: widget.options,
              initialLoad: widget.initialLoad,
              initialEquipmentId: widget.initialEquipmentId,
              onChanged: (value, equipmentId) => setState(() {
                _load = value;
                _equipmentId = equipmentId;
              }),
            ),
            const SizedBox(height: 20),
            StatusButtons(
              keyPrefix: 'sheet-status',
              selected: widget.initialStatus,
              onPressed: load == null
                  ? null
                  : (status) => Navigator.pop(
                      context, _SetResult(load: load, equipmentId: _equipmentId, status: status)),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, _SetResult(load: widget.initialLoad, delete: true)),
              child: const Text('Remove this set'),
            ),
          ],
        ),
      ),
    );
  }
}
