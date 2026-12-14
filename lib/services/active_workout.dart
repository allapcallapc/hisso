import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Remembers, on the device, which workout is open (paused or left when
/// Android killed the app), so Home offers to resume it. Only that workout
/// resumes its backend session, with the sets already logged (see POST
/// /sessions); once it's finished or ended, starting it again is fresh.
class ActiveWorkoutStore {
  ActiveWorkoutStore({FlutterSecureStorage? storage, DateTime Function()? now})
      : _storage = storage ?? const FlutterSecureStorage(),
        _now = now ?? DateTime.now;

  final FlutterSecureStorage _storage;
  final DateTime Function() _now;

  static const _key = 'active_workout';

  /// Matches the backend's RESUME_HOURS: past this, a new session starts
  /// anyway, so there's nothing to come back to.
  static const maxAge = Duration(hours: 4);

  /// Marks [workoutId] as open. Opening it again (resuming) keeps when it
  /// was first opened, as the backend's session does.
  Future<void> save(int workoutId) async {
    final open = await entry();
    if (open?.workoutId == workoutId) return;
    await _storage.write(
      key: _key,
      value: jsonEncode({
        'workoutId': workoutId,
        'openedAt': _now().toUtc().toIso8601String(),
      }),
    );
  }

  /// The open workout's id, or null when none was open in the last
  /// [maxAge] (or what's stored can't be read).
  Future<int?> load() async => (await entry())?.workoutId;

  /// The open workout and when it was first opened, or null.
  Future<({int workoutId, DateTime openedAt})?> entry() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null) return null;
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final openedAt = DateTime.parse(json['openedAt'] as String);
      if (_now().difference(openedAt) > maxAge) {
        await clear();
        return null;
      }
      return (workoutId: (json['workoutId'] as num).toInt(), openedAt: openedAt);
    } catch (_) {
      await clear();
      return null;
    }
  }

  /// Called when the user finishes or ends the workout.
  Future<void> clear() => _storage.delete(key: _key);
}
