import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/screens/workout_screen.dart';
import 'package:hisso/services/active_workout.dart';
import 'package:hisso/services/backend_connection.dart';
import 'package:hisso/services/hisso_service.dart';
import 'package:hisso/utils/format.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_secure_storage_platform.dart';
import '../support/fixtures.dart';

// planJson(): Squat (2 sets, balanced on the 28 lb bar, suggests 78 = 25
// each end), Curl (1 set, a pair of dumbbells, suggests 12 each hand -> 24
// on Garmin), Air Squat (2 sets, a stack of nothing = bodyweight). The
// inventory: the bar, a pair of 25s and of 5s, dumbbells 10, 12, 30 (x2).

void main() {
  late List<http.Request> requests;

  setUp(() {
    FlutterSecureStoragePlatform.instance = FakeSecureStoragePlatform();
    requests = [];
  });

  Map<String, Object?> lastPut() =>
      jsonDecode(requests.lastWhere((r) => r.method == 'PUT').body) as Map<String, Object?>;

  Map<String, Object?> put(String exercise, int setNumber, double load, String status,
          {int? handle, required String holding, List<double>? pieces}) =>
      {
        'exerciseName': exercise,
        'setNumber': setNumber,
        'load': load,
        'status': status,
        'equipmentId': handle,
        'holding': holding,
        'pieces': pieces,
      };

  String garmin(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('panel-garmin-weight'))).data!;

  /// The workout panel is a lazy list: scroll it until [finder] is built.
  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(finder, 100,
        scrollable: find.descendant(of: find.byKey(const Key('panel-list')), matching: find.byType(Scrollable)).first);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    if (key.startsWith('strip-')) {
      // The exercise strip scrolls sideways.
      await tester.scrollUntilVisible(find.byKey(Key(key)).hitTestable(), 100,
          scrollable: find.ancestor(of: find.byKey(const Key('strip-0')), matching: find.byType(Scrollable)));
    } else if (find.byKey(Key(key)).evaluate().isEmpty) {
      await scrollTo(tester, find.byKey(Key(key)));
    }
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> pumpWorkout(
    WidgetTester tester, {
    List<Map<String, Object>> resumedSets = const [],
    ActiveWorkoutStore? activeWorkout,
  }) async {
    // A phone-sized screen.
    tester.view.physicalSize = const Size(390, 844);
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
          return http.Response(jsonEncode({...body}..remove('exerciseName')), 200);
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

  testWidgets('starts on the first set with its Garmin number and build', (tester) async {
    await pumpWorkout(tester);

    expect(requests.map((r) => '${r.method} ${r.url.path}'), ['POST /sessions', 'GET /workouts/1/plan']);
    expect(requests[1].url.queryParameters['session'], '5');
    expect(find.text('Squat'), findsWidgets);
    expect(find.text('Set 1 of 2 · 8-12'), findsOneWidget);
    expect(garmin(tester), '78');
    expect(find.text('Bar + 25 each end'), findsOneWidget);
    expect(find.text('Handle: Bar'), findsOneWidget);
    expect(find.text('Last (${formatDate('2026-11-28 12:00:00')}): 78 = (Bar + 25 each end)'), findsOneWidget);
    expect(find.byKey(const Key('strip-2')), findsOneWidget);
  });

  testWidgets('a status tap logs the set with its build and moves on', (tester) async {
    await pumpWorkout(tester);

    await tap(tester, 'panel-load-up');
    expect(garmin(tester), '88');
    expect(find.text('Bar + 25 + 5 each end'), findsOneWidget);
    // One chip per plate each end can take, highlighted when it's on.
    expect(tester.widget<FilterChip>(find.byKey(const Key('panel-tray-25-1'))).selected, isTrue);
    expect(tester.widget<FilterChip>(find.byKey(const Key('panel-tray-5-1'))).selected, isTrue);
    expect(find.byKey(const Key('panel-tray-25-2')), findsNothing);
    await tap(tester, 'status-up');
    expect(lastPut(), put('Squat', 1, 88, 'up', handle: 1, holding: 'balanced', pieces: [25, 5]));

    // Set 2 of the same exercise, same build.
    expect(find.text('Set 2 of 2 · 8-12'), findsOneWidget);
    expect(garmin(tester), '88');
    await scrollTo(tester, find.text('1: 88 ↑ (Bar + 25 + 5 each end)'));
    expect(find.text('1: 88 ↑ (Bar + 25 + 5 each end)'), findsOneWidget);
    await tap(tester, 'status-keep');
    expect(lastPut(), put('Squat', 2, 88, 'keep', handle: 1, holding: 'balanced', pieces: [25, 5]));

    // Then the next exercise, at its own suggestion: one hand, x2 on the Garmin.
    expect(find.text('Set 1 of 1 · 10'), findsOneWidget);
    expect(garmin(tester), '24');
    expect(find.text('on Garmin (12 each hand)'), findsOneWidget);
    expect(find.text('Each hand: 12'), findsOneWidget);
  });

  testWidgets('tapping a plate on the bar takes it off, the tray puts it back', (tester) async {
    await pumpWorkout(tester);

    await tap(tester, 'panel-plate-0-r');
    expect(garmin(tester), '28');
    expect(find.text('Empty Bar'), findsOneWidget);
    await tap(tester, 'panel-tray-5-1');
    expect(garmin(tester), '38');
    expect(find.text('Bar + 5 each end'), findsOneWidget);
  });

  testWidgets('the drawing shows what is held, every piece with its weight', (tester) async {
    await pumpWorkout(tester);
    // A barbell: the 25 on both ends, labelled.
    expect(find.descendant(of: find.byKey(const Key('panel-plate-0-l')), matching: find.text('25')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('panel-plate-0-r')), matching: find.text('25')), findsOneWidget);

    // A stack on the bar: everything on one end.
    await tap(tester, 'panel-holding-stack');
    expect(find.byKey(const Key('panel-plate-0-l')), findsNothing);
    expect(find.byKey(const Key('panel-plate-1-r')), findsOneWidget);
    expect(find.byKey(const Key('panel-plate-handle')), findsOneWidget);

    // A pair on handles: two of them.
    await tap(tester, 'panel-holding-pair');
    expect(find.byKey(const Key('panel-plate-handle')), findsOneWidget);
    expect(find.byKey(const Key('panel-plate2-handle')), findsOneWidget);

    // No handle: the pieces themselves; tapping one takes it off.
    await tap(tester, 'strip-1');
    expect(find.descendant(of: find.byKey(const Key('panel-piece-0')), matching: find.text('12')), findsOneWidget);
    await tap(tester, 'panel-piece-0');
    expect(find.byKey(const Key('panel-piece-0')), findsNothing);
  });

  testWidgets('a plate chip toggles: tap to put it on, tap again to take it off', (tester) async {
    await pumpWorkout(tester);

    expect(tester.widget<FilterChip>(find.byKey(const Key('panel-tray-5-1'))).selected, isFalse);
    await tap(tester, 'panel-tray-5-1');
    expect(garmin(tester), '88');
    expect(tester.widget<FilterChip>(find.byKey(const Key('panel-tray-5-1'))).selected, isTrue);
    await tap(tester, 'panel-tray-25-1');
    expect(garmin(tester), '38');
    expect(find.text('Bar + 5 each end'), findsOneWidget);
    await tap(tester, 'panel-tray-5-1');
    expect(find.text('Empty Bar'), findsOneWidget);
  });

  testWidgets("the exercise's notes sit under its name", (tester) async {
    await pumpWorkout(tester);
    final notes = tester.getTopLeft(find.byKey(const Key('exercise-notes'))).dy;
    expect(notes, lessThan(tester.getTopLeft(find.byKey(const Key('panel-garmin-weight'))).dy));
    expect(notes, greaterThan(tester.getTopLeft(find.byKey(const Key('set-progress'))).dy));
  });

  testWidgets('status buttons read down, keep, up from left to right', (tester) async {
    await pumpWorkout(tester);

    final down = tester.getCenter(find.byKey(const Key('status-down'))).dx;
    final keep = tester.getCenter(find.byKey(const Key('status-keep'))).dx;
    final up = tester.getCenter(find.byKey(const Key('status-up'))).dx;
    expect(down < keep && keep < up, isTrue);
  });

  testWidgets('a resumed session picks up at the next set, built the same', (tester) async {
    await pumpWorkout(tester, resumedSets: [
      {
        'exerciseName': 'Squat',
        'setNumber': 1,
        'load': 88,
        'status': 'up',
        'equipmentId': 1,
        'holding': 'balanced',
        'pieces': [25, 5],
      },
    ]);

    expect(find.text('Set 2 of 2 · 8-12'), findsOneWidget);
    expect(garmin(tester), '88');
    expect(find.text('Bar + 25 + 5 each end'), findsOneWidget);
  });

  testWidgets('a set logged before builds were recorded comes back as a typed weight', (tester) async {
    await pumpWorkout(tester, resumedSets: [
      {'exerciseName': 'Squat', 'setNumber': 1, 'load': 61, 'status': 'keep'},
    ]);

    expect(tester.widget<TextField>(find.byKey(const Key('panel-load-field'))).controller?.text, '61');
    await tap(tester, 'panel-use-pieces');
    expect(garmin(tester), '78');
  });

  testWidgets('the strip jumps to another exercise', (tester) async {
    await pumpWorkout(tester);

    await tap(tester, 'strip-1');
    expect(find.text('Set 1 of 1 · 10'), findsOneWidget);
  });

  testWidgets('a logged set can be fixed, or removed to redo it', (tester) async {
    await pumpWorkout(tester);
    await tap(tester, 'status-up');

    // Fix: wrong status.
    await tap(tester, 'logged-1');
    await tap(tester, 'sheet-status-down');
    expect(lastPut(), put('Squat', 1, 78, 'down', handle: 1, holding: 'balanced', pieces: [25]));
    expect(find.text('1: 78 ↓ (Bar + 25 each end)'), findsOneWidget);

    // Remove: that set is next again.
    await tap(tester, 'logged-1');
    await tester.tap(find.text('Remove this set'));
    await tester.pumpAndSettle();
    expect(requests.last.method, 'DELETE');
    expect(find.text('Set 1 of 2 · 8-12'), findsOneWidget);
  });

  testWidgets('bodyweight is an empty stack; a plate held, or a typed weight, adds to it', (tester) async {
    await pumpWorkout(tester);
    await tap(tester, 'strip-2');

    expect(garmin(tester), '0');
    expect(find.text('bodyweight only'), findsOneWidget);
    await tap(tester, 'status-up');
    expect(lastPut(), put('Air Squat', 1, 0, 'up', holding: 'stack', pieces: []));
    expect(find.text('1: BW ↑'), findsOneWidget);

    // Set 2 with a plate on the chest.
    await tap(tester, 'panel-tray-25-1');
    expect(garmin(tester), '25');
    // Or typed by hand; nonsense isn't accepted.
    await tap(tester, 'panel-type-weight');
    await tester.enterText(find.byKey(const Key('panel-load-field')), 'abc');
    await tester.pump();
    expect(find.text('Enter a weight in lb'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('status-keep'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('panel-load-field')), '11');
    await tester.pump();
    await tap(tester, 'status-keep');
    expect(lastPut(), put('Air Squat', 2, 11, 'keep', holding: 'stack'));
  });

  testWidgets('two dumbbells held as one stack: 12 + 10', (tester) async {
    await pumpWorkout(tester);
    await tap(tester, 'strip-2');

    await tap(tester, 'panel-tray-10-1');
    await tap(tester, 'panel-tray-12-1');
    expect(garmin(tester), '22');
    expect(find.text('12 + 10'), findsOneWidget);
    // −/+ step through dumbbells only (no plates): 24 = 12 + 12.
    await tap(tester, 'panel-load-up');
    expect(find.text('12 + 12'), findsOneWidget);
    await tap(tester, 'status-keep');
    expect(lastPut(), put('Air Squat', 1, 24, 'keep', holding: 'stack', pieces: [12, 12]));
  });

  testWidgets('held another way: one stack on the bar, then no handle; the next set follows', (tester) async {
    await pumpWorkout(tester);

    await tap(tester, 'panel-holding-stack');
    expect(garmin(tester), '78');
    expect(find.text('Bar + 25 + 25 on one end'), findsOneWidget);

    await tap(tester, 'panel-handle');
    await tap(tester, 'handle-option-none');
    expect(find.text('Handle: none'), findsOneWidget);
    await tap(tester, 'status-keep');
    final logged = lastPut();
    expect((logged['equipmentId'], logged['holding']), (null, 'stack'));
    expect(find.text('Set 2 of 2 · 8-12'), findsOneWidget);
    expect(find.text('Handle: none'), findsOneWidget);
  });

  testWidgets('a pair adds to each hand; a typed weight counts on the Garmin too', (tester) async {
    await pumpWorkout(tester);
    await tap(tester, 'strip-1');

    await tap(tester, 'panel-tray-10-1');
    expect(garmin(tester), '44');
    expect(find.text('Each hand: 12 + 10'), findsOneWidget);

    await tap(tester, 'panel-type-weight');
    await tester.enterText(find.byKey(const Key('panel-load-field')), '18');
    await tester.pump();
    expect(find.text('36 on Garmin'), findsOneWidget);
    await tap(tester, 'status-keep');
    expect(lastPut(), put('Curl', 1, 18, 'keep', holding: 'pair'));
  });

  testWidgets('logging every set shows the end, and Finish forgets the open workout', (tester) async {
    final active = ActiveWorkoutStore();
    await pumpWorkout(tester, activeWorkout: active);
    expect(await active.load(), 1);

    // Squat x2, Curl x1, Air Squat x2.
    for (var i = 0; i < 5; i++) {
      await tap(tester, 'status-keep');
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
