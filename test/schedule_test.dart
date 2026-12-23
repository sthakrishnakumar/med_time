import 'package:flutter_test/flutter_test.dart';
import 'package:med_time/domain.dart';

void main() {
  final monday = DateTime(2026, 7, 6);
  Medicine med(
    Repeat r, {
    DateTime? start,
    DateTime? end,
    int first = 1,
    int second = 15,
    bool clamp = true,
    String id = 'id',
    bool alarm = true,
  }) => Medicine(
    id: id,
    name: 'A',
    dose: 'B',
    owner: 'me',
    times: [480, 1200],
    repeat: r,
    start: start ?? monday,
    end: end,
    first: first,
    second: second,
    clamp: clamp,
    weekday: 4,
    alarm: alarm,
  );
  for (final r in Repeat.values.where((r) => r.gap != null)) {
    test('${r.label} skips full calendar days', () {
      final m = med(r);
      expect(m.occurs(day(monday, -1)), isFalse);
      expect(m.preview(monday).take(5), [
        for (int i = 0; i < 5; i++) day(monday, i * (r.gap! + 1)),
      ]);
    });
  }
  test('weekly is anchored to selected weekday and end is inclusive', () {
    expect(med(Repeat.weekly, end: day(monday, 10)).preview(monday), [
      day(monday, 3),
      day(monday, 10),
    ]);
  });
  test('month end clamping, leap year and duplicate handling', () {
    final start = DateTime(2028, 2);
    final m = med(Repeat.twice, first: 30, second: 31);
    expect(m.preview(start).take(3), [
      DateTime(2028, 2, 29),
      DateTime(2028, 3, 30),
      DateTime(2028, 3, 31),
    ]);
    expect(
      med(Repeat.monthly, first: 31, clamp: false).preview(start).first,
      DateTime(2028, 3, 31),
    );
    expect(med(Repeat.twice).preview(start).take(2), [
      start,
      DateTime(2028, 2, 15),
    ]);
  });
  test(
    'round trip and simultaneous reminders retain separate dose identities',
    () {
      final m = med(Repeat.gap2);
      final plan = Plan(
        meds: [
          Medicine.fromJson(m.toJson()),
          med(Repeat.daily, id: 'b', alarm: false),
        ],
      );
      expect(plan.doses(monday), hasLength(4));
      final alerts = plan.alarms(monday);
      expect(alerts.first['alarm'], true);
      expect(alerts[1]['time'], at(monday, 1200).millisecondsSinceEpoch);
      expect(alerts[2]['alarm'], false);
    },
  );
  test('snoozed alarms keep their sound mode after a schedule reload', () {
    for (final loud in [true, false]) {
      final m = Medicine.fromJson(med(Repeat.daily, alarm: loud).toJson());
      final key = Plan(meds: [m]).doses(monday).first.key;
      final until = at(monday, 485);
      final plan = Plan(
        meds: [m],
        log: {
          key: {'status': 'Snoozed', 'until': until.toIso8601String()},
        },
      );
      expect(plan.alarms(at(monday, 480)).first, {
        'time': until.millisecondsSinceEpoch,
        'alarm': loud,
      });
    }
  });

  test('a snooze across midnight cannot move other doses', () {
    final m = med(Repeat.gap2);
    final entry = Plan(meds: [m]).doses(monday);
    final next = at(day(monday, 1), 5);
    final plan = Plan(
      meds: [m],
      log: {
        entry.first.key: {'status': 'Taken'},
        entry.last.key: {'status': 'Snoozed', 'until': next.toIso8601String()},
      },
    );
    final alerts = plan.alarms(day(monday, 1));
    expect(alerts.first['time'], next.millisecondsSinceEpoch);
    expect(alerts[1]['time'], at(day(monday, 3), 480).millisecondsSinceEpoch);
  });

  test('changing profile cannot inherit an intake action', () {
    final original = med(Repeat.daily);
    final key = Plan(meds: [original]).doses(monday).first.key;
    final moved = Medicine.fromJson({...original.toJson(), 'owner': 'another'});
    final plan = Plan(
      meds: [moved],
      log: {
        key: {'status': 'Taken'},
      },
    );
    expect(plan.doses(monday, 'another').first.status, isNull);
  });
  test('paused, expired and acknowledged reminders stay out of the queue', () {
    final active = med(Repeat.daily, end: monday);
    final paused = Medicine.fromJson({
      ...med(Repeat.daily, id: 'paused').toJson(),
      'active': false,
    });
    final expired = med(Repeat.daily, id: 'expired', end: monday);
    final key = Plan(meds: [active]).doses(monday).first.key;
    final plan = Plan(
      meds: [active, paused],
      log: {
        key: {'status': 'Skipped'},
      },
    );
    expect(
      plan.alarms(monday).single['time'],
      at(monday, 1200).millisecondsSinceEpoch,
    );
    expect(Plan(meds: [expired]).alarms(day(monday, 1)), isEmpty);
  });
}
