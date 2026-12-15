/// Backend-shaped JSON shared by the service and screen tests.
const barJson = {'id': 1, 'kind': 'handle', 'name': 'Bar', 'weight': 28, 'count': 1, 'fits': <int>[]};

Map<String, Object> plateJson(int id, num weight, {int count = 2, List<int> fits = const []}) =>
    {'id': id, 'kind': 'plate', 'name': '', 'weight': weight, 'count': count, 'fits': fits};

Map<String, Object> dumbbellJson(int id, num weight, {int count = 2}) =>
    {'id': id, 'kind': 'dumbbell', 'name': '', 'weight': weight, 'count': count, 'fits': <int>[]};

/// A bar (28), a pair of 25s and of 5s, and fixed dumbbells 10, 12, 30 (a pair each).
final List<Map<String, Object>> equipmentJson = [
  barJson,
  plateJson(5, 25),
  plateJson(6, 5),
  dumbbellJson(7, 10),
  dumbbellJson(8, 12),
  dumbbellJson(9, 30),
];

/// [lastFrom]: the workout Squat's last time was a session of (default:
/// this one).
Map<String, Object?> planJson({
  int workoutId = 1,
  String name = 'Upper A',
  String link = '',
  ({int? id, String name})? lastFrom,
}) => {
      'workout': {'id': workoutId, 'name': name, 'position': 0, 'notes': '', 'link': link},
      'exercises': [
        {
          'id': 10,
          'position': 0,
          'name': 'Squat',
          'sets': 2,
          'targetReps': '8-12',
          'notes': 'Slow down',
          'rest': '90s',
          'holding': 'balanced',
          'equipmentId': 1,
          'garminCount': 1,
          'startWeight': null,
          'suggestion': {
            'load': 78,
            'garmin': 78,
            'holding': 'balanced',
            'handleId': 1,
            'pieces': [25],
          },
          'last': {
            'sessionId': 3,
            'workoutId': lastFrom == null ? workoutId : lastFrom.id,
            'workoutName': lastFrom?.name ?? name,
            'date': '2026-11-28 12:00:00',
            'sets': [
              {
                'setNumber': 1,
                'load': 78,
                'status': 'keep',
                'equipmentId': 1,
                'holding': 'balanced',
                'pieces': [25],
              },
            ],
          },
        },
        {
          'id': 11,
          'position': 1,
          'name': 'Curl',
          'sets': 1,
          'targetReps': '10',
          'notes': '',
          'rest': '',
          'holding': 'pair',
          'equipmentId': null,
          'garminCount': 2,
          'startWeight': 12,
          'suggestion': {
            'load': 12,
            'garmin': 24,
            'holding': 'pair',
            'handleId': null,
            'pieces': [12],
          },
          'last': null,
        },
        {
          'id': 12,
          'position': 2,
          'name': 'Air Squat',
          'sets': 2,
          'targetReps': '10-15',
          'notes': '',
          'rest': '',
          'holding': 'stack',
          'equipmentId': null,
          'garminCount': 1,
          'startWeight': null,
          'suggestion': {
            'load': 0,
            'garmin': 0,
            'holding': 'stack',
            'handleId': null,
            'pieces': <num>[],
          },
          'last': null,
        },
      ],
      'equipment': equipmentJson,
    };

Map<String, Object?> workoutJson({int id = 1, String name = 'Upper A', String link = ''}) => {
      'id': id,
      'name': name,
      'position': 0,
      'notes': '',
      'link': link,
      'exercises': [
        {'id': 10, 'position': 0, 'name': 'Squat', 'sets': 2},
      ],
    };
