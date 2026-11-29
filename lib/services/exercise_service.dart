import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/exercise.dart';
import 'backend_connection.dart';

/// Thrown when the backend answers with a non-success status.
class ExerciseServiceException implements Exception {
  const ExerciseServiceException(this.message, this.statusCode);

  final String message;
  final int statusCode;

  @override
  String toString() => '$message (HTTP $statusCode)';
}

/// The only place in the app that makes data requests - every call is a
/// REST request to the Hisso backend Worker (see backend/src/index.ts),
/// using the URL + passphrase held by [BackendConnection].
class ExerciseService {
  ExerciseService({required BackendConnection connection, http.Client? httpClient})
      : _connection = connection,
        _httpClient = httpClient ?? http.Client();

  final BackendConnection _connection;
  final http.Client _httpClient;

  Uri _uri(String path) => Uri.parse('${_connection.url}$path');

  Future<List<Exercise>> listExercises() async {
    final response = await _httpClient.get(
      _uri('/exercises'),
      headers: _connection.authHeaders,
    );
    if (response.statusCode != 200) {
      throw ExerciseServiceException(
        _errorMessage(response, 'Could not load exercises.'),
        response.statusCode,
      );
    }
    final list = jsonDecode(response.body) as List<dynamic>;
    return list
        .map((e) => Exercise.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Exercise> addExercise(String name) async {
    final response = await _httpClient.post(
      _uri('/exercises'),
      headers: _connection.authHeaders,
      body: jsonEncode({'name': name}),
    );
    if (response.statusCode != 201) {
      throw ExerciseServiceException(
        _errorMessage(response, 'Could not add the exercise.'),
        response.statusCode,
      );
    }
    return Exercise.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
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
}
