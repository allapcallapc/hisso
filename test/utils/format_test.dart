import 'package:flutter_test/flutter_test.dart';
import 'package:hisso/models/equipment.dart';
import 'package:hisso/models/plan.dart';
import 'package:hisso/utils/format.dart';

void main() {
  test('formatWeight drops a pointless .0', () {
    expect(formatWeight(45), '45');
    expect(formatWeight(2.5), '2.5');
    expect(formatWeight(116.0), '116');
    expect(formatWeight(2.75), '2.75');
    expect(formatWeight(22.5), '22.5');
    expect(formatWeight(100), '100');
  });

  group('describeBuild', () {
    const bar = Equipment(id: 1, kind: ItemKind.handle, name: 'Barbell', weight: 17);
    const db = Equipment(id: 2, kind: ItemKind.handle, name: 'Adjustable dumbbell', weight: 3);
    SetBuild b(Holding holding, int? handleId, List<double>? pieces) =>
        SetBuild(holding: holding, handleId: handleId, pieces: pieces);

    test('balanced: the plates on each end', () {
      expect(describeBuild(b(Holding.balanced, 1, [22, 5.5]), handle: bar), 'Barbell + 22 + 5.5 each end');
      expect(describeBuild(b(Holding.balanced, 1, []), handle: bar), 'Empty Barbell');
      expect(describeBuild(b(Holding.balanced, 1, [22])), 'handle + 22 each end');
    });

    test('one stack: the pieces, or bodyweight', () {
      expect(describeBuild(b(Holding.stack, null, [10, 8])), '10 + 8');
      expect(describeBuild(b(Holding.stack, null, [])), 'Bodyweight');
      expect(describeBuild(b(Holding.stack, 2, [44, 11]), handle: db), 'Adjustable dumbbell + 44 + 11 on one end');
    });

    test('pair: each hand', () {
      expect(describeBuild(b(Holding.pair, null, [30])), 'Each hand: 30');
      expect(describeBuild(b(Holding.pair, 2, [5.5, 5]), handle: db),
          'Each hand: Adjustable dumbbell + 5.5 + 5 each end');
    });

    test('nothing to say about a typed weight', () {
      expect(describeBuild(b(Holding.stack, null, null)), isNull);
    });
  });

  test('describeTarget and describeSets', () {
    expect(describeTarget(3, '8-12'), '3 × 8-12');
    expect(describeTarget(2, ''), '2 sets');
    expect(
      describeSets(const [
        LoggedSet(setNumber: 1, load: 78, status: SetStatus.up),
        LoggedSet(setNumber: 2, load: 82.5, status: SetStatus.down),
        LoggedSet(setNumber: 3, load: 0, status: SetStatus.keep),
      ]),
      '78 ↑ · 82.5 ↓ · BW =',
    );
    const stack = Holding.stack;
    expect(
      describeSets(const [
        LoggedSet(setNumber: 1, load: 18, status: SetStatus.up, holding: stack, pieces: [10, 8]),
        LoggedSet(setNumber: 2, load: 18, status: SetStatus.up, holding: stack, pieces: [10, 8]),
        LoggedSet(setNumber: 3, load: 18, status: SetStatus.up, holding: stack, pieces: [10, 8]),
        LoggedSet(setNumber: 4, load: 19.5, status: SetStatus.keep, holding: stack),
      ]),
      '18 × 3 ↑ (10 + 8) · 19.5 =',
    );
    // Any handle name is fine, '|' included.
    const ez = Equipment(id: 3, kind: ItemKind.handle, name: 'EZ | curl', weight: 15);
    expect(
      describeSets(const [
        LoggedSet(setNumber: 1, load: 25, status: SetStatus.up, equipmentId: 3, holding: Holding.balanced, pieces: [5]),
        LoggedSet(setNumber: 2, load: 25, status: SetStatus.up, equipmentId: 3, holding: Holding.balanced, pieces: [5]),
      ], handles: const [ez]),
      '25 × 2 ↑ (EZ | curl + 5 each end)',
    );
  });

  test('formatDate keeps the date part of a backend timestamp', () {
    expect(formatDate('2026-11-28 12:00:00'), matches(RegExp(r'^2026-11-2[78]$')));
    expect(formatDate('garbage'), 'garbage');
  });

  test('describeWhen names the day and how long ago', () {
    // Local noon, written as a backend (UTC) timestamp.
    String at(DateTime local) => local.toUtc().toIso8601String().replaceFirst('T', ' ').substring(0, 19);
    final now = DateTime(2026, 12, 14, 18); // a Monday
    expect(describeWhen(at(DateTime(2026, 12, 14, 12)), now: now), (day: 'Mon', ago: 'today'));
    expect(describeWhen(at(DateTime(2026, 12, 13, 12)), now: now), (day: 'Sun', ago: 'yesterday'));
    expect(describeWhen(at(DateTime(2026, 12, 12, 12)), now: now), (day: 'Sat', ago: '2 days ago'));
    expect(describeWhen(at(DateTime(2026, 12, 4, 12)), now: now), (day: 'Dec 4', ago: '10 days ago'));
    expect(describeWhen(at(DateTime(2026, 11, 2, 12)), now: now), (day: 'Nov 2', ago: '6 weeks ago'));
    expect(describeWhen('garbage', now: now), (day: 'garbage', ago: ''));
  });
}
