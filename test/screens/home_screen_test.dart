import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/screens/home_screen.dart';
import 'package:hisso/services/active_workout.dart';
import 'package:hisso/services/backend_connection.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../support/fake_secure_storage_platform.dart';
import '../support/fixtures.dart';

void main() {
  setUp(() {
    FlutterSecureStoragePlatform.instance = FakeSecureStoragePlatform();
  });

  Future<BackendConnection> pumpHome(
      WidgetTester tester, http.Response Function(http.Request) respond) async {
    final connection = BackendConnection();
    await connection.loadStored();
    await connection.connect(url: 'https://example.com', passphrase: 'letmein');
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: connection,
        child: MaterialApp(
          home: HomeScreen(
            httpClientOverride: MockClient((request) async => respond(request)),
            checkForUpdates: false,
            keepScreenOn: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return connection;
  }

  http.Response backend(http.Request request) => switch (request.url.path) {
        '/plan/next' => http.Response(jsonEncode(planJson(name: 'Upper B')), 200),
        '/workouts' => http.Response(
            jsonEncode([workoutJson(name: 'Upper A'), workoutJson(id: 2, name: 'Upper B')]), 200),
        _ => http.Response('[]', 200),
      };

  testWidgets('shows the next workout and every workout', (tester) async {
    await pumpHome(tester, backend);

    expect(find.text('Next workout'), findsOneWidget);
    expect(find.text('Upper B'), findsNWidgets(2));
    expect(find.text('Upper A'), findsOneWidget);
    expect(find.text('Squat · Curl · Air Squat'), findsOneWidget);
  });

  testWidgets('shows a link button only for workouts that have a link', (tester) async {
    await pumpHome(
      tester,
      (r) => switch (r.url.path) {
        '/plan/next' => http.Response(jsonEncode(planJson(name: 'Upper B', link: 'myapp://b')), 200),
        '/workouts' => http.Response(
            jsonEncode([workoutJson(name: 'Upper A'), workoutJson(id: 2, name: 'Upper B', link: 'myapp://b')]),
            200),
        _ => http.Response('[]', 200),
      },
    );

    // Next-workout card + Upper B's tile; none for Upper A.
    expect(find.byTooltip('Open workout link'), findsNWidgets(2));
  });

  testWidgets('explains what to do when there are no workouts', (tester) async {
    await pumpHome(
      tester,
      (r) => r.url.path == '/plan/next'
          ? http.Response(jsonEncode({'error': 'No workouts yet.'}), 404)
          : http.Response('[]', 200),
    );

    expect(find.textContaining('Ask Claude to copy your Garmin workouts'), findsOneWidget);
  });

  testWidgets('shows the error and a retry button when loading fails', (tester) async {
    await pumpHome(tester, (r) => http.Response('boom', 500));

    expect(find.textContaining('Could not load'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);
  });

  testWidgets('Start opens the workout screen', (tester) async {
    await pumpHome(
      tester,
      (r) => r.url.path == '/sessions'
          ? http.Response(jsonEncode({'id': 5}), 201)
          : r.url.path == '/workouts/1/plan'
              ? http.Response(jsonEncode(planJson(name: 'Upper B')), 200)
              : backend(r),
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Start'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('panel-garmin-weight')), findsOneWidget);
  });

  testWidgets('Disconnect clears the connection', (tester) async {
    final connection = await pumpHome(tester, backend);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disconnect'));
    await tester.pumpAndSettle();

    expect(connection.isConnected, isFalse);
  });

  testWidgets('relaunching mid-workout reopens that workout; backing out forgets it', (tester) async {
    await ActiveWorkoutStore().save(1);
    await pumpHome(
      tester,
      (r) => r.url.path == '/sessions'
          ? http.Response(jsonEncode({'id': 5}), 200)
          : r.url.path == '/workouts/1/plan'
              ? http.Response(jsonEncode(planJson(name: 'Upper B')), 200)
              : backend(r),
    );

    expect(find.byKey(const Key('panel-garmin-weight')), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Next workout'), findsOneWidget);
    expect(await ActiveWorkoutStore().load(), isNull);
  });
}
