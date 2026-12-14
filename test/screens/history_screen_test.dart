import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/screens/history_screen.dart';
import 'package:hisso/services/backend_connection.dart';
import 'package:hisso/services/hisso_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_secure_storage_platform.dart';
import '../support/fixtures.dart';

void main() {
  setUp(() {
    FlutterSecureStoragePlatform.instance = FakeSecureStoragePlatform();
  });

  Future<HissoService> serviceWith(http.Response Function(http.Request) respond) async {
    final connection = BackendConnection();
    await connection.loadStored();
    await connection.connect(url: 'https://example.com', passphrase: 'letmein');
    return HissoService(connection: connection, httpClient: MockClient((r) async => respond(r)));
  }

  testWidgets("names each set's handle", (tester) async {
    final service = await serviceWith((r) => r.url.path == '/equipment'
        ? http.Response(jsonEncode(equipmentJson), 200)
        : http.Response(
            jsonEncode([
              {
                'sessionId': 1,
                'workoutName': 'Lower D',
                'date': '2026-12-12 12:00:00',
                'sets': [
                  {'setNumber': 1, 'load': 78, 'status': 'up', 'equipmentId': 1, 'holding': 'balanced', 'pieces': [25]},
                ],
              },
            ]),
            200));
    await tester.pumpWidget(MaterialApp(home: ExerciseHistoryScreen(service: service, exercise: 'Squat')));
    await tester.pumpAndSettle();
    expect(find.textContaining('78 ↑ (Bar + 25 each end)'), findsOneWidget);
  });

  testWidgets('a failed load says what failed', (tester) async {
    final service = await serviceWith((r) => r.url.path == '/equipment'
        ? http.Response(jsonEncode(equipmentJson), 200)
        : http.Response(jsonEncode({'error': 'Database is down.'}), 500));
    await tester.pumpWidget(MaterialApp(home: ExerciseHistoryScreen(service: service, exercise: 'Squat')));
    await tester.pumpAndSettle();
    expect(find.text('Database is down. (HTTP 500)'), findsOneWidget);
    expect(find.textContaining('ParallelWaitError'), findsNothing);
  });
}
