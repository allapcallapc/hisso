import 'dart:convert';

import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/services/backend_connection.dart';
import 'package:hisso/services/exercise_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_secure_storage_platform.dart';

void main() {
  late BackendConnection connection;

  setUp(() async {
    FlutterSecureStoragePlatform.instance = FakeSecureStoragePlatform();
    connection = BackendConnection();
    await connection.loadStored();
    await connection.connect(url: 'https://example.com', passphrase: 'letmein');
  });

  test('listExercises GETs /exercises with the passphrase', () async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.toString(), 'https://example.com/exercises');
      expect(request.headers['Authorization'], 'Bearer letmein');
      return http.Response(jsonEncode([{'id': 1, 'name': 'Squat'}]), 200);
    });

    final exercises =
        await ExerciseService(connection: connection, httpClient: client).listExercises();

    expect(exercises.single.name, 'Squat');
  });

  test('listExercises throws with the server message on error', () async {
    final client = MockClient(
      (request) async => http.Response(jsonEncode({'error': 'Unauthorized'}), 401),
    );

    expect(
      ExerciseService(connection: connection, httpClient: client).listExercises(),
      throwsA(isA<ExerciseServiceException>()
          .having((e) => e.message, 'message', 'Unauthorized')
          .having((e) => e.statusCode, 'statusCode', 401)),
    );
  });

  test('addExercise POSTs the name and returns the created exercise', () async {
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(jsonDecode(request.body), {'name': 'Deadlift'});
      return http.Response(jsonEncode({'id': 7, 'name': 'Deadlift'}), 201);
    });

    final exercise =
        await ExerciseService(connection: connection, httpClient: client).addExercise('Deadlift');

    expect(exercise.id, 7);
  });

  test('addExercise falls back to a generic message for non-JSON errors', () async {
    final client = MockClient((request) async => http.Response('boom', 500));

    expect(
      ExerciseService(connection: connection, httpClient: client).addExercise('X'),
      throwsA(isA<ExerciseServiceException>()
          .having((e) => e.message, 'message', 'Could not add the exercise.')),
    );
  });
}
