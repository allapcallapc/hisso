import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/screens/workout_screen.dart';
import 'package:hisso/services/active_workout.dart';
import 'package:hisso/services/backend_connection.dart';
import 'package:hisso/services/hisso_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_secure_storage_platform.dart';
import '../support/fixtures.dart';

// planJson(): Squat (2 sets, barbell, suggests 78), Curl (1 set, dumbbells
// x2, suggests 12 -> 24 on Garmin), Air Squat (2 sets, bodyweight).

void main() {
  late List<http.Request> requests;

  setUp(() {
    FlutterSecureStoragePlatform.instance = FakeSecureStoragePlatform();
    requests = [];
  });

  Map<String, Object?> lastPut() =>
      jsonDecode(requests.lastWhere((r) => r.method == 'PUT').body) as Map<String, Object?>;

  Future<void> pumpWorkout(
    WidgetTester tester, {
    List<Map<String, Object>> resumedSets = const [],
    ActiveWorkoutStore? activeWorkout,
  }) async {
    // A phone-sized screen.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final connection = BackendConnection();
    await connection.loadStored();
    await connection.connect(url: 'https://example.com', passphrase: 'letmein');
    final service = HissoService(
      connection: connection,
      httpClient: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/sessions') {
          return http.Response(jsonEncode({'id': 5, 'sets': resumedSets}), resumedSets.isEmpty ? 201 : 200);
        }
        if (request.url.path.endsWith('/plan')) return http.Response(jsonEncode(planJson()), 200);
        if (request.method == 'PUT') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
              jsonEncode({
                'setNumber': body['setNumber'],
                'load': body['load'],
                'status': body['status'],
                'equipmentId': body['equipmentId'],
              }),
              200);
        }
        return http.Response('', 204);
      }),
    );
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => WorkoutScreen(
                  service: service,
                  workoutId: 1,
                  keepScreenOn: false,
                  activeWorkout: activeWorkout,
                ),
              )),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('starts on the first set with its Garmin number and plates', (tester) async {
    await pumpWorkout(tester);

    expect(requests.map((r) => '${r.method} ${r.url.path}'), ['POST /sessions', 'GET /workouts/1/plan']);
    expect(requests[1].url.queryParameters['session'], '5');
    expect(find.text('Squat'), findsWidgets);
    expect(find.text('Set 1 of 2 · 8-12'), findsOneWidget);
    expect(find.text('78'), findsOneWidget);
    expect(find.text('25 per side (bar 28)'), findsOneWidget);
    expect(find.textContaining('Last ('), findsOneWidget);
    expect(find.byKey(const Key('strip-2')), findsOneWidget);
  });

  testWidgets('a status tap logs the set and moves on, keeping the weight', (tester) async {
    await pumpWorkout(tester);

    await tester.tap(find.byKey(const Key('panel-load-up')));
    await tester.pump();
    expect(find.text('25 + 5 per side (bar 28)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('status-up')));
    await tester.pumpAndSettle();
    expect(lastPut(), {'exerciseName': 'Squat', 'setNumber': 1, 'load': 88.0, 'status': 'up', 'equipmentId': 1});

    // Set 2 of the same exercise, same weight.
    expect(find.text('Set 2 of 2 · 8-12'), findsOneWidget);
    expect(find.text('88'), findsOneWidget);
    expect(find.text('1: 88 ↑'), findsOneWidget);
    await tester.tap(find.byKey(const Key('status-keep')));
    await tester.pumpAndSettle();
    expect(lastPut(), {'exerciseName': 'Squat', 'setNumber': 2, 'load': 88.0, 'status': 'keep', 'equipmentId': 1});

    // Then the next exercise, at its own suggestion.
    expect(find.text('Set 1 of 1 · 10'), findsOneWidget);
    expect(find.text('24'), findsOneWidget); // 2 x 12 lb
    expect(find.text('2 × 12 (Dumbbells)'), findsOneWidget);
  });

  testWidgets('status buttons read down, keep, up from left to right', (tester) async {
    await pumpWorkout(tester);

    final down = tester.getCenter(find.byKey(const Key('status-down'))).dx;
    final keep = tester.getCenter(find.byKey(const Key('status-keep'))).dx;
    final up = tester.getCenter(find.byKey(const Key('status-up'))).dx;
    expect(down < keep && keep < up, isTrue);
  });

  testWidgets('a resumed session picks up at the next set to do', (tester) async {
    await pumpWorkout(tester, resumedSets: [
      {'exerciseName': 'Squat', 'setNumber': 1, 'load': 88, 'status': 'up'},
    ]);

    expect(find.text('Set 2 of 2 · 8-12'), findsOneWidget);
    expect(find.text('88'), findsOneWidget);
  });

  testWidgets('the strip jumps to another exercise', (tester) async {
    await pumpWorkout(tester);

    await tester.tap(find.byKey(const Key('strip-1')));
    await tester.pumpAndSettle();
    expect(find.text('Set 1 of 1 · 10'), findsOneWidget);
  });

  testWidgets('a logged set can be fixed, or removed to redo it', (tester) async {
    await pumpWorkout(tester);
    await tester.tap(find.byKey(const Key('status-up')));
    await tester.pumpAndSettle();

    // Fix: wrong status.
    await tester.tap(find.byKey(const Key('logged-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sheet-status-down')));
    await tester.pumpAndSettle();
    expect(lastPut(), {'exerciseName': 'Squat', 'setNumber': 1, 'load': 78.0, 'status': 'down', 'equipmentId': 1});
    expect(find.text('1: 78 ↓'), findsOneWidget);

    // Remove: that set is next again.
    await tester.tap(find.byKey(const Key('logged-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove this set'));
    await tester.pumpAndSettle();
    expect(requests.last.method, 'DELETE');
    expect(find.text('Set 1 of 2 · 8-12'), findsOneWidget);
  });

  testWidgets('a bodyweight exercise takes an optional added weight', (tester) async {
    await pumpWorkout(tester);
    await tester.tap(find.byKey(const Key('strip-2')));
    await tester.pumpAndSettle();

    expect(find.text('Added weight (lb)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('status-up')));
    await tester.pumpAndSettle();
    expect(lastPut(), {'exerciseName': 'Air Squat', 'setNumber': 1, 'load': 0.0, 'status': 'up', 'equipmentId': 3});
    expect(find.text('1: BW ↑'), findsOneWidget);

    // Set 2 with a plate on the chest; nonsense isn't accepted.
    await tester.enterText(find.byKey(const Key('panel-load-field')), 'abc');
    await tester.pump();
    expect(find.text('Enter a weight in lb'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('status-keep'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('panel-load-field')), '11');
    await tester.pump();
    await tester.tap(find.byKey(const Key('status-keep')));
    await tester.pumpAndSettle();
    expect(lastPut(), {'exerciseName': 'Air Squat', 'setNumber': 2, 'load': 11.0, 'status': 'keep', 'equipmentId': 3});
  });

  testWidgets('a set can be lifted with other equipment, and the next set follows', (tester) async {
    await pumpWorkout(tester);

    await tester.tap(find.byKey(const Key('panel-equipment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('equipment-option-2')));
    await tester.pumpAndSettle();
    // The dumbbell weight closest to 78.
    expect(find.text('30'), findsOneWidget);
    expect(find.text('30 (Dumbbells)'), findsOneWidget);
    expect(find.text('Dumbbells ▾'), findsOneWidget);

    await tester.tap(find.byKey(const Key('status-keep')));
    await tester.pumpAndSettle();
    expect(lastPut(), {'exerciseName': 'Squat', 'setNumber': 1, 'load': 30.0, 'status': 'keep', 'equipmentId': 2});
    expect(find.text('Set 2 of 2 · 8-12'), findsOneWidget);
    expect(find.text('Dumbbells ▾'), findsOneWidget);
  });

  testWidgets('a weight outside the equipment can be entered by hand', (tester) async {
    await pumpWorkout(tester);
    await tester.tap(find.byKey(const Key('strip-1')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('panel-equipment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('equipment-option-manual')));
    await tester.pumpAndSettle();
    expect(find.text('Entered manually ▾'), findsOneWidget);

    // 10 + 8 in each hand; the Curl logs both dumbbells on the Garmin.
    await tester.enterText(find.byKey(const Key('panel-load-field')), '18');
    await tester.pump();
    expect(find.textContaining('36 on Garmin'), findsOneWidget);
    await tester.tap(find.byKey(const Key('status-keep')));
    await tester.pumpAndSettle();
    expect(lastPut(), {'exerciseName': 'Curl', 'setNumber': 1, 'load': 18.0, 'status': 'keep', 'equipmentId': null});
  });

  testWidgets('both dumbbells counting steps one dumbbell at a time', (tester) async {
    await pumpWorkout(tester);
    await tester.tap(find.byKey(const Key('strip-1')));
    await tester.pumpAndSettle();
    expect(find.text('24'), findsOneWidget);
    expect(find.text('2 × 12 (Dumbbells)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('panel-load-up')));
    await tester.pump();
    expect(find.text('42'), findsOneWidget);
    expect(find.text('12 + 30 (Dumbbells)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('status-up')));
    await tester.pumpAndSettle();
    // Logged per dumbbell, so the Garmin number is still load × 2.
    expect(lastPut(), {'exerciseName': 'Curl', 'setNumber': 1, 'load': 21.0, 'status': 'up', 'equipmentId': 2});
  });

  testWidgets('switching an uneven pair to by hand keeps both dumbbells', (tester) async {
    await pumpWorkout(tester);
    await tester.tap(find.byKey(const Key('strip-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panel-load-up')));
    await tester.pump();

    await tester.tap(find.byKey(const Key('panel-equipment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('equipment-option-manual')));
    await tester.pumpAndSettle();
    expect(find.text('12+30'), findsOneWidget);
    expect(find.textContaining('42 on Garmin'), findsOneWidget);
    await tester.tap(find.byKey(const Key('status-keep')));
    await tester.pumpAndSettle();
    expect(lastPut()['load'], 21.0);
  });

  testWidgets('a weight entered by hand is never shown as a pair', (tester) async {
    await pumpWorkout(tester, resumedSets: [
      {'exerciseName': 'Curl', 'setNumber': 1, 'load': 11, 'status': 'keep'},
    ]);
    await tester.tap(find.byKey(const Key('strip-1')));
    await tester.pumpAndSettle();
    // 11 is 10 + 12's average, but it was typed, not lifted as that pair.
    expect(find.text('1: 11 ='), findsOneWidget);
  });

  testWidgets('by hand, two different dumbbells are typed as 25+30', (tester) async {
    await pumpWorkout(tester);
    await tester.tap(find.byKey(const Key('strip-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panel-equipment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('equipment-option-manual')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('panel-load-field')), '25+30');
    await tester.pump();
    expect(find.textContaining('55 on Garmin'), findsOneWidget);
    await tester.tap(find.byKey(const Key('status-keep')));
    await tester.pumpAndSettle();
    expect(lastPut(), {'exerciseName': 'Curl', 'setNumber': 1, 'load': 27.5, 'status': 'keep', 'equipmentId': null});
  });

  testWidgets('logging every set shows the end, and Finish forgets the open workout', (tester) async {
    final active = ActiveWorkoutStore();
    await pumpWorkout(tester, activeWorkout: active);
    expect(await active.load(), 1);

    // Squat x2, Curl x1, Air Squat x2.
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.byKey(const Key('status-keep')));
      await tester.pumpAndSettle();
    }
    expect(find.text('Workout complete'), findsOneWidget);

    await tester.tap(find.text('Finish workout'));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
    expect(await active.load(), isNull);
  });

  testWidgets('backing out also forgets the open workout', (tester) async {
    final active = ActiveWorkoutStore();
    await pumpWorkout(tester, activeWorkout: active);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(await active.load(), isNull);
  });
}
