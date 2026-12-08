/// Backend-shaped JSON shared by the service and screen tests.
const barJson = {
  'id': 1,
  'name': 'Bar',
  'kind': 'barbell',
  'barWeight': 28,
  'plates': [
    {'weight': 25, 'pairs': 1},
    {'weight': 5, 'pairs': 1},
  ],
  'weights': <num>[],
};

const dumbbellsJson = {
  'id': 2,
  'name': 'Dumbbells',
  'kind': 'weights',
  'barWeight': null,
  'plates': <Object>[],
  'weights': [10, 12, 30],
};

const stepsJson = {
  'id': 3,
  'name': 'Steps',
  'kind': 'bodyweight',
  'barWeight': null,
  'plates': <Object>[],
  'weights': <num>[],
};

Map<String, Object?> planJson({int workoutId = 1, String name = 'Upper A', String link = ''}) => {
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
          'equipmentId': 1,
          'garminCount': 1,
          'startWeight': null,
          'equipment': barJson,
          'loads': [28, 38, 78, 88],
          'suggestion': {
            'load': 78,
            'garmin': 78,
            'build': {
              'bar': 28,
              'perSide': [25],
            },
          },
          'last': {
            'sessionId': 3,
            'workoutName': name,
            'date': '2026-11-28 12:00:00',
            'sets': [
              {'setNumber': 1, 'load': 78, 'status': 'keep'},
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
          'equipmentId': 2,
          'garminCount': 2,
          'startWeight': 12,
          'equipment': dumbbellsJson,
          // Both dumbbells count: uneven pairs (10+12, 12+30) are loads too.
          'loads': [10, 11, 12, 21, 30],
          'suggestion': {'load': 12, 'garmin': 24, 'build': null},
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
          'equipmentId': 3,
          'garminCount': 1,
          'startWeight': null,
          'equipment': stepsJson,
          'loads': <num>[],
          'suggestion': null,
          'last': null,
        },
      ],
      'equipment': [
        {...barJson, 'loads': [28, 38, 78, 88]},
        {...dumbbellsJson, 'loads': [10, 12, 30]},
        {...stepsJson, 'loads': <num>[]},
      ],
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
