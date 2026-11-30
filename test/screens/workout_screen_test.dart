import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/screens/workout_screen.dart';
import 'package:hisso/services/backend_connection.dart';
import 'package:hisso/services/hisso_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_secure_storage_platform.dart';
import '../support/fixtures.dart';

void main() {
  late List<http.Request> requests;

  setUp(() {
    FlutterSecureStoragePlatform.instance = FakeSecureStoragePlatform();
    requests = [];
  });

  Future<void> pumpWorkout(WidgetTester tester, {List<Map<String, Object>> resumedSets = const []}) async {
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
              jsonEncode({'setNumber': body['setNumber'], 'load': body['load'], 'status': body['status']}),
              200);
        }
        return http.Response('', 204);
      }),
    );
    await tester.pumpWidget(MaterialApp(
      home: WorkoutScreen(service: service, workoutId: 1, keepScreenOn: false),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('starts a session and shows each exercise with its Garmin number', (tester) async {
    await pumpWorkout(tester);

    expect(requests.map((r) => '${r.method} ${r.url.path}'), ['POST /sessions', 'GET /workouts/1/plan']);
    expect(requests[1].url.queryParameters['session'], '5');
    expect(find.text('Upper A'), findsOneWidget);
    expect(find.text('78'), findsOneWidget);
    expect(find.text('25 per side (bar 28)'), findsOneWidget);
    expect(find.text('24'), findsOneWidget); // 2 x 12 lb dumbbells
    expect(find.text('2 × 12 (Dumbbells)'), findsOneWidget);
    expect(find.textContaining('Last ('), findsOneWidget);
  });

  testWidgets('a resumed session brings back the sets already logged', (tester) async {
    await pumpWorkout(tester, resumedSets: [
      {'exerciseName': 'Squat', 'setNumber': 1, 'load': 88, 'status': 'up'},
    ]);

    expect(find.text('88 ↑'), findsOneWidget);
    // The next set starts from the resumed one.
    await tester.tap(find.byKey(const Key('set-2')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('status-keep')));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.lastWhere((r) => r.method == 'PUT').body)['load'], 88.0);
  });

  testWidgets('logs a set with a stepped weight and a status', (tester) async {
    await pumpWorkout(tester);

    await tester.tap(find.byKey(const Key('set-1')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sheet-garmin-weight')), findsOneWidget);
    await tester.tap(find.byKey(const Key('load-up')));
    await tester.pump();
    expect(find.text('25 + 5 per side (bar 28)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('status-up')));
    await tester.pumpAndSettle();

    final put = requests.lastWhere((r) => r.method == 'PUT');
    expect(put.url.path, '/sessions/5/sets');
    expect(jsonDecode(put.body), {'exerciseName': 'Squat', 'setNumber': 1, 'load': 88.0, 'status': 'up'});
    expect(find.text('88 ↑'), findsOneWidget);
  });

  testWidgets('the next set starts from the previous set, and a set can be removed', (tester) async {
    await pumpWorkout(tester);

    await tester.tap(find.byKey(const Key('set-1')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('load-up')));
    await tester.tap(find.byKey(const Key('status-keep')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('set-2')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('status-keep')));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.lastWhere((r) => r.method == 'PUT').body)['load'], 88.0);

    await tester.tap(find.text('88 =').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove this set'));
    await tester.pumpAndSettle();
    expect(requests.last.method, 'DELETE');
    expect(find.text('88 ='), findsOneWidget);
  });

  testWidgets('a bodyweight exercise can log added weight for the next set', (tester) async {
    // A phone-height screen so the third exercise's set chips are tappable.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpWorkout(tester);

    // Set 1 at bodyweight.
    await tester.scrollUntilVisible(find.text('Air Squat'), 200);
    final airSquatSet1 = find.descendant(
      of: find.ancestor(of: find.text('Air Squat'), matching: find.byType(Card)),
      matching: find.byKey(const Key('set-1')),
    );
    await tester.ensureVisible(airSquatSet1);
    await tester.tap(airSquatSet1);
    await tester.pumpAndSettle();
    expect(find.text('Added weight (lb)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('status-up')));
    await tester.pumpAndSettle();
    expect(find.text('BW ↑'), findsOneWidget);

    // Set 2 with a plate held on the chest.
    final airSquatSet2 = find.descendant(
      of: find.ancestor(of: find.text('Air Squat'), matching: find.byType(Card)),
      matching: find.byKey(const Key('set-2')),
    );
    await tester.ensureVisible(airSquatSet2);
    await tester.tap(airSquatSet2);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('load-field')), '11');
    await tester.tap(find.byKey(const Key('status-keep')));
    await tester.pumpAndSettle();

    final put = requests.lastWhere((r) => r.method == 'PUT');
    expect(jsonDecode(put.body), {'exerciseName': 'Air Squat', 'setNumber': 2, 'load': 11.0, 'status': 'keep'});
    expect(find.text('11 ='), findsOneWidget);
  });

  testWidgets('status buttons read down, keep, up from left to right', (tester) async {
    await pumpWorkout(tester);
    await tester.tap(find.byKey(const Key('set-1')).first);
    await tester.pumpAndSettle();

    final down = tester.getCenter(find.byKey(const Key('status-down'))).dx;
    final keep = tester.getCenter(find.byKey(const Key('status-keep'))).dx;
    final up = tester.getCenter(find.byKey(const Key('status-up'))).dx;
    expect(down < keep && keep < up, isTrue);
  });
}
