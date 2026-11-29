import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/screens/home_screen.dart';
import 'package:hisso/services/backend_connection.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../support/fake_secure_storage_platform.dart';

void main() {
  setUp(() {
    FlutterSecureStoragePlatform.instance = FakeSecureStoragePlatform();
  });

  Future<BackendConnection> pumpHome(WidgetTester tester, http.Client client) async {
    final connection = BackendConnection();
    await connection.loadStored();
    await connection.connect(url: 'https://example.com', passphrase: 'letmein');
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: connection,
        child: MaterialApp(
          home: HomeScreen(httpClientOverride: client, checkForUpdates: false),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return connection;
  }

  testWidgets('lists the exercises from the backend', (tester) async {
    await pumpHome(
      tester,
      MockClient((request) async => http.Response(jsonEncode([{'id': 1, 'name': 'Squat'}]), 200)),
    );

    expect(find.text('Squat'), findsOneWidget);
  });

  testWidgets('shows an empty state when there are no exercises', (tester) async {
    await pumpHome(tester, MockClient((request) async => http.Response('[]', 200)));

    expect(find.textContaining('No exercises yet'), findsOneWidget);
  });

  testWidgets('shows the error and a retry button when loading fails', (tester) async {
    await pumpHome(tester, MockClient((request) async => http.Response('boom', 500)));

    expect(find.textContaining('Could not load exercises.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);
  });

  testWidgets('adds an exercise through the dialog', (tester) async {
    final names = <String>[];
    await pumpHome(
      tester,
      MockClient((request) async {
        if (request.method == 'POST') {
          final name = (jsonDecode(request.body) as Map<String, dynamic>)['name'] as String;
          names.add(name);
          return http.Response(jsonEncode({'id': names.length, 'name': name}), 201);
        }
        return http.Response(
          jsonEncode([
            for (var i = 0; i < names.length; i++) {'id': i + 1, 'name': names[i]},
          ]),
          200,
        );
      }),
    );

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Bench press');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();

    expect(names, ['Bench press']);
    expect(find.text('Bench press'), findsOneWidget);
  });

  testWidgets('Disconnect clears the connection', (tester) async {
    final connection =
        await pumpHome(tester, MockClient((request) async => http.Response('[]', 200)));

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disconnect'));
    await tester.pumpAndSettle();

    expect(connection.isConnected, isFalse);
  });
}
