import 'package:flutter/material.dart';

import '../models/equipment.dart';
import '../models/plan.dart';
import '../services/hisso_service.dart';
import '../utils/format.dart';

/// Every exercise that has logged sets; tap one for its history.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, required this.service});

  final HissoService service;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<LoggedExercise>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final items = await widget.service.listLoggedExercises();
        if (mounted) setState(() => _items = items);
      } catch (e) {
        if (mounted) setState(() => _error = e.toString());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('History')),
      body: _error != null
          ? Center(child: Text(_error!, textAlign: TextAlign.center))
          : items == null
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
                  ? const Center(child: Text('Nothing logged yet.'))
                  : ListView(
                      children: [
                        for (final item in items)
                          ListTile(
                            title: Text(item.name),
                            subtitle: Text(
                                '${item.sessions} sessions · last ${formatDate(item.lastDate)}'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => ExerciseHistoryScreen(
                                service: widget.service,
                                exercise: item.name,
                              ),
                            )),
                          ),
                      ],
                    ),
    );
  }
}

/// One exercise over time: a chart of the top load per session, then
/// every session's sets, newest first.
class ExerciseHistoryScreen extends StatefulWidget {
  const ExerciseHistoryScreen({super.key, required this.service, required this.exercise});

  final HissoService service;
  final String exercise;

  @override
  State<ExerciseHistoryScreen> createState() => _ExerciseHistoryScreenState();
}

class _ExerciseHistoryScreenState extends State<ExerciseHistoryScreen> {
  List<PastSession>? _sessions;
  // To show an uneven pair of dumbbells as the two it was; without it
  // (failed to load), loads show as logged.
  Map<int, Equipment> _equipment = const {};
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final (sessions, equipment) = await (
          widget.service.getHistory(widget.exercise),
          widget.service.listEquipment().then<List<Equipment>>((e) => e, onError: (_) => const <Equipment>[]),
        ).wait;
        if (mounted) {
          setState(() {
            _sessions = sessions;
            _equipment = {for (final q in equipment) q.id: q};
          });
        }
      } catch (e) {
        if (mounted) setState(() => _error = e.toString());
      }
    });
  }

  /// A set's load; one lifted with dumbbells that isn't one of their
  /// weights can only be an uneven pair (both counting on the Garmin; the
  /// history doesn't know the exercise's garminCount), shown as "25+27.5".
  String _loadText(LoggedSet set) =>
      formatSetLoad(set.load, equipment: _equipment[set.equipmentId], garminCount: 2);

  @override
  Widget build(BuildContext context) {
    final sessions = _sessions;
    return Scaffold(
      appBar: AppBar(title: Text(widget.exercise)),
      body: _error != null
          ? Center(child: Text(_error!, textAlign: TextAlign.center))
          : sessions == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (sessions.length >= 2)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Heaviest set per session (lb)',
                                  style: Theme.of(context).textTheme.labelLarge),
                              Text(
                                'Bar total, or one dumbbell (a pair that didn\'t match: their average) - not the Garmin number for exercises logged with both.',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              const SizedBox(height: 12),
                              SizedBox(
                                height: 140,
                                child: CustomPaint(
                                  size: Size.infinite,
                                  painter: LoadChartPainter(
                                    values: sessions.reversed.map((s) => s.topLoad).toList(),
                                    color: Theme.of(context).colorScheme.primary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    for (final session in sessions)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${formatDate(session.date)} · ${session.workoutName}'),
                        subtitle: Text(describeSets(session.sets, loadText: _loadText)),
                      ),
                  ],
                ),
    );
  }
}

/// A plain line of values, oldest left, labelled with its min and max.
class LoadChartPainter extends CustomPainter {
  LoadChartPainter({required this.values, required this.color});

  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final minV = values.reduce((a, b) => a < b ? a : b);
    final maxV = values.reduce((a, b) => a > b ? a : b);
    final span = (maxV - minV).abs() < 0.001 ? 1.0 : maxV - minV;
    const labelWidth = 36.0;
    final width = size.width - labelWidth;

    Offset point(int i) => Offset(
          labelWidth + width * i / (values.length - 1),
          size.height - 8 - (size.height - 16) * (values[i] - minV) / span,
        );

    final path = Path()..moveTo(point(0).dx, point(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(point(i).dx, point(i).dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke,
    );
    final dot = Paint()..color = color;
    for (var i = 0; i < values.length; i++) {
      canvas.drawCircle(point(i), 3.5, dot);
    }

    void label(String text, double y) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: TextStyle(color: color, fontSize: 11)),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: labelWidth - 4);
      painter.paint(canvas, Offset(0, y - painter.height / 2));
    }

    label(formatWeight(maxV), 8);
    if (maxV != minV) label(formatWeight(minV), size.height - 8);
  }

  @override
  bool shouldRepaint(LoadChartPainter oldDelegate) =>
      oldDelegate.values != values || oldDelegate.color != color;
}
