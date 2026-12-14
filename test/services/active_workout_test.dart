import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/services/active_workout.dart';

import '../support/fake_secure_storage_platform.dart';

void main() {
  setUp(() {
    FlutterSecureStoragePlatform.instance = FakeSecureStoragePlatform();
  });

  test('remembers the open workout', () async {
    final store = ActiveWorkoutStore();
    expect(await store.load(), isNull);
    await store.save(3);
    expect(await store.load(), 3);
    await store.clear();
    expect(await store.load(), isNull);
  });

  test('forgets a workout opened too long ago', () async {
    var now = DateTime(2026, 11, 29, 17);
    final store = ActiveWorkoutStore(now: () => now);
    await store.save(3);
    now = now.add(const Duration(hours: 3, minutes: 59));
    expect(await store.load(), 3);
    now = now.add(const Duration(minutes: 2));
    expect(await store.load(), isNull);
  });

  test('reopening the same workout keeps when it was first opened', () async {
    var now = DateTime(2026, 11, 29, 17);
    final store = ActiveWorkoutStore(now: () => now);
    await store.save(3);
    now = now.add(const Duration(hours: 1));
    await store.save(3);
    expect((await store.entry())!.openedAt.isAtSameMomentAs(DateTime(2026, 11, 29, 17)), isTrue);
    await store.save(4);
    final entry = (await store.entry())!;
    expect(entry.workoutId, 4);
    expect(entry.openedAt.isAtSameMomentAs(DateTime(2026, 11, 29, 18)), isTrue);
  });
}
