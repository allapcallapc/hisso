import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/models/plan.dart';
import 'package:hisso/screens/workout_screen.dart';
import 'package:hisso/services/active_workout.dart';
import 'package:hisso/services/backend_connection.dart';
import 'package:hisso/services/hisso_service.dart';
import 'package:hisso/utils/format.dart';
import 'package:hisso/widgets/set_status_mark.dart';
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

  Map<String, Object?> put(
    String exercise,
    int setNumber,
    double load,
    String status, {
    int? handle,
    required String holding,
    List<double>? pieces,
  }) => {
    'exerciseName': exercise,
    'setNumber': setNumber,
    'load': load,
    'status': status,
    'equipmentId': handle,
    'holding': holding,
    'pieces': pieces,
  };

  /// The number to type on the Garmin: in Load it's editor, or big on a set.
  /// The status a set shows inside the widget keyed [key].
  SetStatus statusIn(String key) => find
      .descendant(of: find.byKey(Key(key)), matching: find.byType(StatusLoad))
      .evaluate()
      .map((e) => (e.widget as StatusLoad).status)
      .single;

  String garmin(WidgetTester tester) {
    final editor = find.byKey(const Key('panel-garmin-weight'));
    return tester
        .widget<Text>(editor.evaluate().isNotEmpty ? editor : find.byKey(const Key('garmin-weight')))
        .data!;
  }

  /// Load it is a lazy list: scroll it until [finder] is built.
  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      100,
      scrollable: find
          .descendant(of: find.byKey(const Key('load-list')), matching: find.byType(Scrollable))
          .first,
    );
  }

  Future<void> tap(WidgetTester tester, String key) async {
    if (find.byKey(Key(key)).evaluate().isEmpty && find.byKey(const Key('load-list')).evaluate().isNotEmpty) {
      await scrollTo(tester, find.byKey(Key(key)));
    }
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  /// Opens the overview ("1 / 3 ...") and taps [key] in it.
  Future<void> overview(WidgetTester tester, String key) async {
    await tap(tester, 'overview');
    await tap(tester, key);
  }

  Future<void> pumpWorkout(
    WidgetTester tester, {
    List<Map<String, Object>> resumedSets = const [],
    ActiveWorkoutStore? activeWorkout,
    bool resume = true,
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
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => WorkoutScreen(
                      service: service,
                      workoutId: 1,
                      keepScreenOn: false,
                      activeWorkout: activeWorkout,
                      resume: resume,
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('an exercise starts with Load it: its target, notes, last time and weight', (tester) async {
    await pumpWorkout(tester);

    expect(find.text('1 / 3  Squat'), findsOneWidget);
    expect(find.text('2 sets · 8-12 reps'), findsOneWidget);
    expect(find.text('Slow down'), findsOneWidget);
    // Today vs last time, set by set: set 2 wasn't done last time.
    final when = describeWhen('2026-11-28 12:00:00');
    String cell(String key) =>
        tester.widget<Text>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text))).data!;
    expect(cell('set-dot-1'), 'now');
    expect(cell('last-1'), '78');
    expect(statusIn('last-1'), SetStatus.keep);
    expect(cell('last-2'), '–');
    expect(find.text('${when.day} · ${when.ago}: Bar + 25 each end'), findsOneWidget);
    expect(garmin(tester), '78');
    expect(find.text('Bar + 25 each end'), findsOneWidget);
    expect(find.text('Balanced · Bar'), findsOneWidget);
    expect(find.text('Loaded · start set 1'), findsOneWidget);
  });

  testWidgets('a set: the big number, then down / keep / up logs it and moves on, with Undo', (tester) async {
    await pumpWorkout(tester);
    await tap(tester, 'start-sets');

    expect(find.text('Set 1 of 2'), findsOneWidget);
    expect(garmin(tester), '78');
    expect(find.text('Bar + 25 each end'), findsOneWidget);
    await tap(tester, 'status-up');
    expect(lastPut(), put('Squat', 1, 78, 'up', handle: 1, holding: 'balanced', pieces: [25]));

    // The next set, same weight; the logged one can be undone.
    expect(find.text('Set 2 of 2'), findsOneWidget);
    expect(find.text('Set 1 logged:'), findsOneWidget);
    expect(statusIn('just-logged'), SetStatus.up);
    expect(
      find.descendant(of: find.byKey(const Key('just-logged')), matching: find.text('78')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('logged-1')), findsOneWidget);
    await tap(tester, 'undo');
    expect(requests.last.method, 'DELETE');
    expect(find.text('Set 1 of 2'), findsOneWidget);
    expect(find.byKey(const Key('logged-1')), findsNothing);
  });

  testWidgets('- and + on a set step the weight right there, built from what is owned', (tester) async {
    await pumpWorkout(tester);
    await tap(tester, 'start-sets');
    await tap(tester, 'status-keep');
    expect(find.byKey(const Key('just-logged')), findsOneWidget);

    await tap(tester, 'step-up');
    expect(garmin(tester), '88');
    expect(find.text('Bar + 25 + 5 each end'), findsOneWidget);
    // Stepping the next set doesn't take away Undo for the last one.
    expect(find.byKey(const Key('just-logged')), findsOneWidget);

    await tap(tester, 'step-down');
    await tap(tester, 'step-down');
    expect(garmin(tester), '38');
    expect(find.text('Bar + 5 each end'), findsOneWidget);

    await tap(tester, 'status-keep');
    expect(lastPut(), put('Squat', 2, 38, 'keep', handle: 1, holding: 'balanced', pieces: [5]));
  });

  testWidgets('- and + between exercises step the next one before it starts', (tester) async {
    await pumpWorkout(tester);
    await tap(tester, 'start-sets');
    await tap(tester, 'status-keep');
    await tap(tester, 'status-keep');
    expect(find.byKey(const Key('next-name')), findsOneWidget);
    expect(garmin(tester), '24'); // Curl: 12 each hand, Garmin wants both
    await tap(tester, 'step-up');
    expect(garmin(tester), '44'); // 12 + 10 each hand: the next pair it can build
    await tap(tester, 'ready');
    await tap(tester, 'status-keep');
    expect(lastPut(), put('Curl', 1, 22, 'keep', holding: 'pair', pieces: [12, 10]));
  });

  testWidgets('Change weight goes back to Load it; the new weight sticks for the next sets', (tester) async {
    await pumpWorkout(tester);
    await tap(tester, 'start-sets');
    await tap(tester, 'status-keep');

    await tap(tester, 'change-weight');
    await tap(tester, 'panel-load-up');
    expect(garmin(tester), '88');
    expect(find.text('Loaded · start set 2'), findsOneWidget);
    await tap(tester, 'start-sets');
    expect(garmin(tester), '88');
    await tap(tester, 'status-keep');
    expect(lastPut(), put('Squat', 2, 88, 'keep', handle: 1, holding: 'balanced', pieces: [25, 5]));
  });

  testWidgets('after the last set: what was done, then the next exercise to get ready', (tester) async {
    await pumpWorkout(tester);
    await tap(tester, 'start-sets');
    await tap(tester, 'status-up');
    await tap(tester, 'status-up');

    expect(
      find.descendant(
        of: find.byKey(const Key('finished-card')),
        matching: find.text('78 × 2 ↑ (Bar + 25 each end)'),
      ),
      findsOneWidget,
    );
    expect(find.text('Next time: heavier'), findsOneWidget);
    expect(find.text('Curl'), findsWidgets);
    expect(garmin(tester), '24');
    expect(find.text('on Garmin (12 each hand)'), findsOneWidget);
    expect(find.text('Each hand: 12'), findsOneWidget);

    await tap(tester, 'ready');
    expect(find.text('Set 1 of 1'), findsOneWidget);
    await tap(tester, 'status-keep');
    expect(lastPut(), put('Curl', 1, 12, 'keep', holding: 'pair', pieces: [12]));
  });

  testWidgets('or change the next exercise\'s weight first: a pair, then a typed weight', (tester) async {
    await pumpWorkout(tester);
    await tap(tester, 'start-sets');
    await tap(tester, 'status-keep');
    await tap(tester, 'status-keep');

    await tap(tester, 'change-first');
    await tap(tester, 'panel-tray-10-1');
    expect(garmin(tester), '44');
    expect(find.text('Each hand: 12 + 10'), findsOneWidget);
    await tap(tester, 'panel-type-weight');
    await tester.enterText(find.byKey(const Key('panel-load-field')), '18');
    await tester.pump();
    expect(find.text('36 on Garmin'), findsOneWidget);
    await tap(tester, 'start-sets');
    expect(garmin(tester), '36');
    await tap(tester, 'status-keep');
    expect(lastPut(), put('Curl', 1, 18, 'keep', holding: 'pair'));
  });

  testWidgets('Load it: tap a plate chip to put it on or take it off', (tester) async {
    await pumpWorkout(tester);

    expect(tester.widget<FilterChip>(find.byKey(const Key('panel-tray-25-1'))).selected, isTrue);
    expect(find.byKey(const Key('panel-tray-25-2')), findsNothing);
    await tap(tester, 'panel-tray-5-1');
    expect(garmin(tester), '88');
    await tap(tester, 'panel-tray-25-1');
    expect(find.text('Bar + 5 each end'), findsOneWidget);
    await tap(tester, 'panel-plate-0-r');
    expect(find.text('Empty Bar'), findsOneWidget);
  });

  testWidgets('how it\'s held is one line; it opens a sheet to change it', (tester) async {
    await pumpWorkout(tester);

    await tap(tester, 'panel-setup');
    await tap(tester, 'panel-holding-stack');
    await tap(tester, 'panel-setup-done');
    expect(find.text('One stack · Bar'), findsOneWidget);
    expect(garmin(tester), '78');
    expect(find.text('Bar + 25 + 25 on one end'), findsOneWidget);
    expect(find.byKey(const Key('panel-plate-handle')), findsOneWidget);

    await tap(tester, 'panel-setup');
    await tap(tester, 'panel-holding-pair');
    expect(find.byKey(const Key('panel-plate2-handle')), findsOneWidget);
    await tap(tester, 'handle-option-none');
    await tap(tester, 'panel-setup-done');
    expect(find.text('Pair · no handle'), findsOneWidget);
    await tap(tester, 'start-sets');
    await tap(tester, 'status-keep');
    final logged = lastPut();
    expect((logged['equipmentId'], logged['holding']), (null, 'pair'));
  });

  testWidgets('without a handle, only the kind of piece in the build; "+ plates" shows the rest', (
    tester,
  ) async {
    await pumpWorkout(tester);
    await overview(tester, 'overview-2');

    expect(find.text('Air Squat'), findsWidgets);
    expect(find.text('bodyweight only'), findsOneWidget);
    // Empty: everything is offered.
    expect(find.byKey(const Key('panel-tray-25-1')), findsOneWidget);
    await tap(tester, 'panel-tray-10-1');
    await tap(tester, 'panel-tray-12-1');
    expect(find.text('12 + 10'), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const Key('panel-piece-0')), matching: find.text('12')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('panel-tray-25-1')), findsNothing);
    await tap(tester, 'panel-more-kinds');
    expect(find.byKey(const Key('panel-tray-25-1')), findsOneWidget);
    // −/+ still step through dumbbells only: 24 = 12 + 12.
    await tap(tester, 'panel-load-up');
    expect(find.text('12 + 12'), findsOneWidget);
  });

  testWidgets('the overview jumps around; Finish shows the summary, Done forgets the workout', (
    tester,
  ) async {
    final active = ActiveWorkoutStore();
    await pumpWorkout(tester, activeWorkout: active);
    expect(await active.load(), 1);

    await tap(tester, 'overview');
    expect(find.text('0 of 5 sets'), findsOneWidget);
    expect(find.text('78 · Bar + 25 each end'), findsOneWidget);
    await tap(tester, 'overview-1');
    expect(find.text('2 / 3  Curl'), findsOneWidget);

    await overview(tester, 'finish');
    expect(find.text('Upper A done'), findsOneWidget);
    expect(find.text('0 of 5 sets logged'), findsOneWidget);
    await tap(tester, 'keep-going');
    expect(find.text('1 / 3  Squat'), findsOneWidget);

    await overview(tester, 'finish');
    await tap(tester, 'done');
    expect(find.text('open'), findsOneWidget);
    expect(await active.load(), isNull);
  });

  testWidgets('logging every set ends on the summary', (tester) async {
    await pumpWorkout(tester);
    await tap(tester, 'start-sets');
    await tap(tester, 'status-keep');
    await tap(tester, 'status-keep');
    await tap(tester, 'ready');
    await tap(tester, 'status-keep');
    await tap(tester, 'ready');
    await tap(tester, 'status-up');
    await tap(tester, 'status-up');

    expect(find.text('Upper A done'), findsOneWidget);
    expect(find.text('5 of 5 sets logged'), findsOneWidget);
    expect(find.text('BW × 2 ↑'), findsOneWidget);
    expect(find.byKey(const Key('keep-going')), findsNothing);
  });

  testWidgets('pausing (or backing out) keeps the workout open for Home to resume', (tester) async {
    final active = ActiveWorkoutStore();
    await pumpWorkout(tester, activeWorkout: active);
    await overview(tester, 'pause');
    expect(find.text('open'), findsOneWidget);
    expect(await active.load(), 1);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(await active.load(), 1);
  });

  testWidgets('a resumed session goes straight to the next set, at the last weight', (tester) async {
    await pumpWorkout(
      tester,
      resumedSets: [
        {
          'exerciseName': 'Squat',
          'setNumber': 1,
          'load': 88,
          'status': 'up',
          'equipmentId': 1,
          'holding': 'balanced',
          'pieces': [25, 5],
        },
      ],
    );

    expect(find.text('Set 2 of 2'), findsOneWidget);
    expect(garmin(tester), '88');
    expect(find.text('Bar + 25 + 5 each end'), findsOneWidget);
    expect(jsonDecode(requests.first.body), {'workoutId': 1});

    // The overview lists it at the weight it's at, not the suggestion.
    await tester.tap(find.byKey(const Key('overview')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('overview-0')),
        matching: find.text('88 · Bar + 25 + 5 each end'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a workout that is not the one left open starts a fresh session', (tester) async {
    await pumpWorkout(tester, resume: false);
    expect(jsonDecode(requests.first.body), {'workoutId': 1, 'fresh': true});
  });

  testWidgets('a set logged before builds were recorded comes back as a typed weight', (tester) async {
    await pumpWorkout(
      tester,
      resumedSets: [
        {'exerciseName': 'Squat', 'setNumber': 1, 'load': 80, 'status': 'keep', 'equipmentId': 1},
      ],
    );

    expect(garmin(tester), '80');
    expect(find.byKey(const Key('build')), findsNothing);
    await tap(tester, 'change-weight');
    expect(find.byKey(const Key('panel-load-field')), findsOneWidget);
  });

  testWidgets('a logged set can be fixed, or removed to redo it', (tester) async {
    await pumpWorkout(tester);
    await tap(tester, 'start-sets');
    await tap(tester, 'status-up');

    await tap(tester, 'logged-1');
    await tap(tester, 'sheet-status-down');
    expect(lastPut(), put('Squat', 1, 78, 'down', handle: 1, holding: 'balanced', pieces: [25]));
    expect(find.descendant(of: find.byKey(const Key('logged-1')), matching: find.text('78')), findsOneWidget);
    expect(statusIn('logged-1'), SetStatus.down);
    // Fixed by hand: the Undo bar for it is gone.
    expect(find.byKey(const Key('just-logged')), findsNothing);

    await tap(tester, 'logged-1');
    await tester.tap(find.text('Remove this set'));
    await tester.pumpAndSettle();
    expect(requests.last.method, 'DELETE');
    expect(find.text('Set 1 of 2'), findsOneWidget);
  });

  testWidgets('status buttons read down, keep, up from left to right', (tester) async {
    await pumpWorkout(tester);
    await tap(tester, 'start-sets');

    final down = tester.getCenter(find.byKey(const Key('status-down'))).dx;
    final keep = tester.getCenter(find.byKey(const Key('status-keep'))).dx;
    final up = tester.getCenter(find.byKey(const Key('status-up'))).dx;
    expect(down < keep && keep < up, isTrue);
  });
}
