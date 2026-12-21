import 'dart:convert';

import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/models/equipment.dart';
import 'package:hisso/models/plan.dart';
import 'package:hisso/services/backend_connection.dart';
import 'package:hisso/services/hisso_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_secure_storage_platform.dart';
import '../support/fixtures.dart';

void main() {
  late BackendConnection connection;
  late List<http.Request> requests;

  setUp(() async {
    FlutterSecureStoragePlatform.instance = FakeSecureStoragePlatform();
    connection = BackendConnection();
    await connection.loadStored();
    await connection.connect(url: 'https://example.com', passphrase: 'letmein');
    requests = [];
  });

  HissoService serviceWith(http.Response Function(http.Request) respond) =>
      HissoService(
        connection: connection,
        httpClient: MockClient((request) async {
          requests.add(request);
          return respond(request);
        }),
      );

  String route(http.Request r) => '${r.method} ${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''}';

  test('sends the passphrase and parses equipment', () async {
    final service = serviceWith((_) => http.Response(jsonEncode(equipmentJson), 200));
    final items = await service.listEquipment();
    expect(items.first.name, 'Bar');
    expect(items.map((e) => e.weight), [28, 25, 5, 10, 12, 30]);
    expect(requests.single.headers['Authorization'], 'Bearer letmein');
  });

  test('saveEquipment POSTs new and PUTs existing', () async {
    final service = serviceWith((_) => http.Response(jsonEncode(barJson), 200));
    const input = EquipmentInput(kind: ItemKind.handle, name: 'Bar', weight: 28);
    await service.saveEquipment(input);
    await service.saveEquipment(input, id: 1);
    await service.deleteEquipment(1);
    expect(requests.map(route), ['POST /equipment', 'PUT /equipment/1', 'DELETE /equipment/1']);
    expect(jsonDecode(requests.first.body), containsPair('weight', 28));
  });

  test('getPlan passes the session to leave out', () async {
    final service = serviceWith((_) => http.Response(jsonEncode(planJson()), 200));
    final plan = await service.getPlan(1, sessionId: 9);
    expect(plan.exercises, hasLength(3));
    expect(route(requests.single), 'GET /workouts/1/plan?session=9');
  });

  test('startSession returns the sets already logged in a resumed session', () async {
    final service = serviceWith((_) => http.Response(
        jsonEncode({
          'id': 4,
          'sets': [
            {'exerciseName': 'Squat', 'setNumber': 2, 'load': 78, 'status': 'keep'},
          ],
        }),
        200));
    final started = await service.startSession(1);
    expect(started.id, 4);
    expect(started.logged['Squat']?[2]?.load, 78);
  });

  test('getNextPlan asks for a rotation only when given one', () async {
    final service = serviceWith((_) => http.Response(jsonEncode(planJson()), 200));
    await service.getNextPlan();
    await service.getNextPlan(rotation: 'Upper body');
    expect(requests.map((r) => r.url.toString()), [
      'https://example.com/plan/next',
      'https://example.com/plan/next?rotation=Upper+body',
    ]);
  });

  test('getNextPlan is null when there are no workouts', () async {
    final service = serviceWith((_) => http.Response(jsonEncode({'error': 'No workouts yet.'}), 404));
    expect(await service.getNextPlan(), isNull);
  });

  test('a non-JSON answer (an outdated backend) gives a readable error', () async {
    final service = serviceWith((_) => http.Response('404 Not Found', 404));
    expect(
      service.getNextPlan(),
      throwsA(isA<HissoServiceException>()
          .having((e) => e.message, 'message', contains('out of date'))),
    );
  });

  test('sessions: start, log and delete a set', () async {
    final service = serviceWith((r) => switch (r.method) {
          'POST' => http.Response(jsonEncode({'id': 7}), 201),
          'PUT' => http.Response(jsonEncode({'setNumber': 1, 'load': 78, 'status': 'up'}), 200),
          _ => http.Response('', 204),
        });
    expect((await service.startSession(1)).id, 7);
    final set = await service.logSet(
      sessionId: 7,
      exerciseName: 'Squat',
      setNumber: 1,
      load: 78,
      status: SetStatus.up,
      build: const SetBuild(holding: Holding.balanced, handleId: 1, pieces: [25]),
    );
    expect(set.status, SetStatus.up);
    await service.deleteSet(sessionId: 7, exerciseName: 'Squat', setNumber: 1);
    expect(requests.map(route), [
      'POST /sessions',
      'PUT /sessions/7/sets',
      'DELETE /sessions/7/sets?exercise=Squat&set=1',
    ]);
    expect(jsonDecode(requests[1].body),
        {
          'exerciseName': 'Squat',
          'setNumber': 1,
          'load': 78,
          'status': 'up',
          'equipmentId': 1,
          'holding': 'balanced',
          'pieces': [25],
        });
  });

  test('history', () async {
    final service = serviceWith((r) => r.url.path == '/history/exercises'
        ? http.Response(jsonEncode([{'name': 'Squat', 'lastDate': '2026-11-28 12:00:00', 'sessions': 3}]), 200)
        : http.Response(
            jsonEncode([
              {'sessionId': 1, 'workoutName': 'A', 'date': '2026-11-28 12:00:00', 'sets': <Object>[]},
            ]),
            200));
    expect((await service.listLoggedExercises()).single.sessions, 3);
    expect((await service.getHistory('Bench Press')).single.workoutName, 'A');
    expect(requests.last.url.queryParameters['exercise'], 'Bench Press');
  });

  test('throws with the server message, or a fallback', () async {
    final service = serviceWith((r) => r.url.path == '/workouts'
        ? http.Response(jsonEncode({'error': 'Unauthorized'}), 401)
        : http.Response('boom', 500));
    expect(service.listWorkouts(),
        throwsA(isA<HissoServiceException>().having((e) => e.message, 'message', 'Unauthorized')));
    expect(service.listEquipment(),
        throwsA(isA<HissoServiceException>().having((e) => e.message, 'message', 'Could not load equipment.')));
  });
}
