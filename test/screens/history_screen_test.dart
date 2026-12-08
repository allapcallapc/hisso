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
  setUp(() => FlutterSecureStoragePlatform.instance = FakeSecureStoragePlatform());

  Future<void> pumpHistory(WidgetTester tester, {bool equipmentFails = false}) async {
    final connection = BackendConnection();
    await connection.loadStored();
    await connection.connect(url: 'https://example.com', passphrase: 'letmein');
    final service = HissoService(
      connection: connection,
      httpClient: MockClient((request) async {
        if (request.url.path == '/equipment') {
          return equipmentFails
              ? http.Response(jsonEncode({'error': 'nope'}), 500)
              : http.Response(jsonEncode([dumbbellsJson]), 200);
        }
        return http.Response(
            jsonEncode([
              {
                'sessionId': 1,
                'workoutName': 'Upper A',
                'date': '2026-12-01 12:00:00',
                'sets': [
                  // 12 + 30 with the dumbbells; 11 typed by hand.
                  {'setNumber': 1, 'load': 21, 'status': 'up', 'equipmentId': 2},
                  {'setNumber': 2, 'load': 11, 'status': 'keep', 'equipmentId': null},
                ],
              },
            ]),
            200);
      }),
    );
    await tester.pumpWidget(MaterialApp(home: ExerciseHistoryScreen(service: service, exercise: 'Curl')));
    await tester.pumpAndSettle();
  }

  testWidgets('an uneven pair of dumbbells shows as the two', (tester) async {
    await pumpHistory(tester);
    expect(find.text('12+30 ↑ · 11 ='), findsOneWidget);
  });

  testWidgets('without the equipment, loads show as logged', (tester) async {
    await pumpHistory(tester, equipmentFails: true);
    expect(find.text('21 ↑ · 11 ='), findsOneWidget);
  });
}
