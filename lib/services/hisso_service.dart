import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/equipment.dart';
import '../models/plan.dart';
import '../models/workout.dart';
import 'backend_connection.dart';

/// Thrown when the backend answers with a non-success status.
class HissoServiceException implements Exception {
  const HissoServiceException(this.message, this.statusCode);

  final String message;
  final int statusCode;

  @override
  String toString() => '$message (HTTP $statusCode)';
}

/// The only place in the app that makes data requests - every call is a
/// REST request to the Hisso backend Worker (see backend/src/index.ts),
/// using the URL + passphrase held by [BackendConnection].
class HissoService {
  HissoService({required BackendConnection connection, http.Client? httpClient})
      : _connection = connection,
        _httpClient = httpClient ?? http.Client();

  final BackendConnection _connection;
  final http.Client _httpClient;

  Uri _uri(String path, [Map<String, String>? query]) {
    final uri = Uri.parse('${_connection.url}$path');
    return query == null ? uri : uri.replace(queryParameters: query);
  }

  Future<dynamic> _send(
    String method,
    String path,
    String fallback, {
    Object? body,
    Map<String, String>? query,
    Set<int> ok = const {200, 201, 204},
  }) async {
    final request = http.Request(method, _uri(path, query))
      ..headers.addAll(_connection.authHeaders);
    if (body != null) request.body = jsonEncode(body);
    final response = await http.Response.fromStream(await _httpClient.send(request));
    if (!ok.contains(response.statusCode)) {
      throw HissoServiceException(_errorMessage(response, fallback), response.statusCode);
    }
    if (response.body.isEmpty) return null;
    try {
      return jsonDecode(response.body);
    } on FormatException {
      // Not our JSON: typically a backend too old to know this route
      // (Hono's plain "404 Not Found").
      throw HissoServiceException(
        '$fallback The backend may be out of date or not a Hisso backend.',
        response.statusCode,
      );
    }
  }

  static String _errorMessage(http.Response response, String fallback) {
    try {
      final body = jsonDecode(response.body);
      if (body is Map<String, dynamic> && body['error'] is String) {
        return body['error'] as String;
      }
    } catch (_) {
      // Not JSON - use the fallback.
    }
    return fallback;
  }

  static List<Map<String, dynamic>> _list(dynamic json) =>
      (json as List).cast<Map<String, dynamic>>();

  // ---------------------------------------------------------------- equipment

  Future<List<Equipment>> listEquipment() async =>
      _list(await _send('GET', '/equipment', 'Could not load equipment.'))
          .map(Equipment.fromJson)
          .toList();

  /// Creates the equipment, or replaces it when [id] is given.
  Future<Equipment> saveEquipment(EquipmentInput input, {int? id}) async {
    final json = id == null
        ? await _send('POST', '/equipment', 'Could not add the equipment.', body: input.toJson())
        : await _send('PUT', '/equipment/$id', 'Could not save the equipment.',
            body: input.toJson());
    return Equipment.fromJson(json as Map<String, dynamic>);
  }

  Future<void> deleteEquipment(int id) =>
      _send('DELETE', '/equipment/$id', 'Could not delete the equipment.');

  // ----------------------------------------------------------------- workouts

  Future<List<Workout>> listWorkouts() async =>
      _list(await _send('GET', '/workouts', 'Could not load workouts.'))
          .map(Workout.fromJson)
          .toList();

  /// A workout with suggested weights. [sessionId] = the session in
  /// progress, left out of "last time".
  Future<WorkoutPlan> getPlan(int workoutId, {int? sessionId}) async {
    final json = await _send(
      'GET',
      '/workouts/$workoutId/plan',
      'Could not load the workout.',
      query: sessionId == null ? null : {'session': '$sessionId'},
    );
    return WorkoutPlan.fromJson(json as Map<String, dynamic>);
  }

  /// The next workout of [rotation] (null = every workout as one
  /// rotation), or null when it has no workouts.
  Future<WorkoutPlan?> getNextPlan({String? rotation}) async {
    final json = await _send('GET', '/plan/next', 'Could not load the next workout.',
        query: rotation == null ? null : {'rotation': rotation}, ok: const {200, 404});
    final map = json as Map<String, dynamic>;
    return map.containsKey('workout') ? WorkoutPlan.fromJson(map) : null;
  }

  // ----------------------------------------------------------------- sessions

  /// Starts a session of [workoutId], or resumes the one opened in the last
  /// few hours (see the backend's RESUME_HOURS) unless [fresh]. Returns its
  /// id and the sets already logged in it: exercise name -> set number -> set.
  Future<({int id, Map<String, Map<int, LoggedSet>> logged})> startSession(int workoutId,
      {bool fresh = false}) async {
    final json = await _send('POST', '/sessions', 'Could not start the workout.',
        body: {'workoutId': workoutId, if (fresh) 'fresh': true}) as Map<String, dynamic>;
    final logged = <String, Map<int, LoggedSet>>{};
    for (final raw in (json['sets'] as List?) ?? const []) {
      final map = raw as Map<String, dynamic>;
      final set = LoggedSet.fromJson(map);
      (logged[map['exerciseName'] as String] ??= {})[set.setNumber] = set;
    }
    return (id: (json['id'] as num).toInt(), logged: logged);
  }

  /// Logs (or re-logs) one set.
  Future<LoggedSet> logSet({
    required int sessionId,
    required String exerciseName,
    required int setNumber,
    required double load,
    required SetStatus status,
    required SetBuild build,
  }) async {
    final json = await _send('PUT', '/sessions/$sessionId/sets', 'Could not save the set.', body: {
      'exerciseName': exerciseName,
      'setNumber': setNumber,
      'load': load,
      'status': status.value,
      'equipmentId': build.handleId,
      'holding': build.holding.value,
      'pieces': build.pieces,
    });
    return LoggedSet.fromJson(json as Map<String, dynamic>);
  }

  Future<void> deleteSet({
    required int sessionId,
    required String exerciseName,
    required int setNumber,
  }) =>
      _send('DELETE', '/sessions/$sessionId/sets', 'Could not remove the set.',
          query: {'exercise': exerciseName, 'set': '$setNumber'});

  // ------------------------------------------------------------------ history

  Future<List<LoggedExercise>> listLoggedExercises() async =>
      _list(await _send('GET', '/history/exercises', 'Could not load history.'))
          .map(LoggedExercise.fromJson)
          .toList();

  /// Sessions of [exercise], newest first.
  Future<List<PastSession>> getHistory(String exercise) async =>
      _list(await _send('GET', '/history', 'Could not load history.',
              query: {'exercise': exercise}))
          .map(PastSession.fromJson)
          .toList();
}
