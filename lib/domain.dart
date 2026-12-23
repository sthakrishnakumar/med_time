import 'package:intl/intl.dart';

/// Local calendar day. Date arithmetic uses constructors to cross DST boundaries.
DateTime day(DateTime t, [int offset = 0]) =>
    DateTime(t.year, t.month, t.day + offset);

/// Persist a wall time as minutes since local midnight, independent of locale.
DateTime at(DateTime d, int minutes) =>
    DateTime(d.year, d.month, d.day, minutes ~/ 60, minutes % 60);

/// Human-readable date and time patterns shared by preview, home and history.
final shortDate = DateFormat('EEE, MMM d');

/// Local 12-hour clock for dose cards.
final clock = DateFormat.jm();

/// Repeat options in picker order. Storage uses stable enum names, never indexes.
enum Repeat {
  daily('Every day', 0),
  gap1('1-day gap', 1),
  gap2('2-day gap', 2),
  gap3('3-day gap', 3),
  gap4('4-day gap', 4),
  gap5('5-day gap', 5),
  gap6('6-day gap', 6),
  weekly('Weekly'),
  twice('Twice a month'),
  monthly('Once a month');

  const Repeat(this.label, [this.gap]);

  /// Display name shown when editing and reviewing a schedule.
  final String label;

  /// Entire days to skip between two active dates.
  final int? gap;
}

/// A local profile has a stable ID even after renaming it.
typedef Person = ({String id, String name});

/// An immutable medicine prescription as entered by the user.
/// The app never derives a dosage or interval from the medicine name.
class Medicine {
  /// [times] are unique minutes from midnight. The end day is inclusive.
  const Medicine({
    required this.id,
    required this.owner,
    required this.name,
    required this.dose,
    required this.times,
    required this.start,
    this.end,
    this.repeat = Repeat.daily,
    this.weekday = 1,
    this.first = 1,
    this.second = 15,
    this.clamp = true,
    this.active = true,
    this.alarm = true,
    this.notes = '',
  });

  /// Schedule identity, independent of the editable name.
  final String id;

  /// Profile ID.
  final String owner;

  /// User-supplied label.
  final String name;

  /// Quantity and units exactly as entered.
  final String dose;

  /// Optional instructions.
  final String notes;

  /// Wall times in ascending order.
  final List<int> times;

  /// First eligible calendar date and recurrence anchor.
  final DateTime start;

  /// Last eligible day, or null for an open-ended course.
  final DateTime? end;

  /// Calendar rule, independent of the number of daily doses.
  final Repeat repeat;

  /// ISO weekday for weekly schedules.
  final int weekday;

  /// Monthly calendar day.
  final int first;

  /// Additional calendar day for twice-monthly schedules.
  final int second;

  /// Move unavailable dates to month end instead of skipping them.
  final bool clamp;

  /// Paused medicines remain editable without generating alarms.
  final bool active;

  /// Prefer a native alarm over an ordinary notification.
  final bool alarm;

  /// Checks a calendar date without converting local elapsed hours to days.
  /// A Monday plus two *skipped* days lands on Thursday, including DST weeks.
  bool occurs(DateTime date) {
    final d = day(date);
    if (d.isBefore(start) || (end != null && d.isAfter(end!))) return false;
    if (repeat.gap case final int gap) {
      DateTime serial(DateTime t) => DateTime.utc(t.year, t.month, t.day);
      return serial(d).difference(serial(start)).inDays % (gap + 1) == 0;
    }
    if (repeat == Repeat.weekly) return d.weekday == weekday;
    final last = DateTime(d.year, d.month + 1, 0).day;
    bool matches(int n) => d.day == (clamp && n > last ? last : n);
    // Two chosen dates can collapse onto the same short-month date. A boolean
    // union emits that day once and avoids duplicate alarms for the same dose.
    return matches(first) || (repeat == Repeat.twice && matches(second));
  }

  /// Produces a bounded preview even when the end date precedes the next dose.
  Iterable<DateTime> preview(DateTime from) sync* {
    var d = start.isAfter(from) ? start : day(from);
    for (
      var i = 0;
      i < 370 && (end == null || !d.isAfter(end!));
      i++, d = day(d, 1)
    ) {
      if (occurs(d)) yield d;
    }
  }

  /// Encode dates as local ISO values so a timezone change keeps their day.
  Map<String, dynamic> toJson() => {
    'id': id,
    'owner': owner,
    'name': name,
    'dose': dose,
    'notes': notes,
    'times': times,
    'start': start.toIso8601String(),
    'end': end?.toIso8601String(),
    'repeat': repeat.name,
    'weekday': weekday,
    'first': first,
    'second': second,
    'clamp': clamp,
    'active': active,
    'alarm': alarm,
  };

  /// Rebuilds an immutable schedule after a database read.
  factory Medicine.fromJson(Map m) => Medicine(
    id: m['id'],
    owner: m['owner'],
    name: m['name'],
    dose: m['dose'],
    notes: m['notes'],
    times: List<int>.from(m['times']),
    start: DateTime.parse(m['start']),
    end: m['end'] == null ? null : DateTime.parse(m['end']),
    repeat: Repeat.values.byName(m['repeat']),
    weekday: m['weekday'],
    first: m['first'],
    second: m['second'],
    clamp: m['clamp'],
    active: m['active'],
    alarm: m['alarm'],
  );
}

/// A single occurrence retains its original identity after snoozing.
typedef Dose = ({
  String key,
  Medicine med,
  DateTime due,
  DateTime fire,
  String? status,
});

/// Immutable screen data and the pure projections used by the alarm bridge.
class Plan {
  /// Empty installs begin with one editable profile and no fictitious doses.
  const Plan({
    this.people = const [(id: 'me', name: 'Me')],
    this.meds = const [],
    this.log = const {},
  });

  /// Household members on this device.
  final List<Person> people;

  /// Current schedules including pauses.
  final List<Medicine> meds;

  /// Latest action per occurrence. Includes immutable display snapshots.
  final Map<String, Map> log;

  /// Looks up the current profile name.
  String who(String id) => people.firstWhere((p) => p.id == id).name;

  /// Expand each eligible date to its individual times and join by original
  /// wall time. Marking the morning dose never acknowledges the evening dose.
  List<Dose> doses(DateTime date, [String? person]) {
    final result = <Dose>[];
    for (final m in meds) {
      if (!m.active || person != null && m.owner != person || !m.occurs(date)) {
        continue;
      }
      for (final minutes in m.times) {
        final due = at(date, minutes);
        // Reassigning the same medicine to a different person must never
        // carry over a previous profile’s Taken or Snoozed action.
        final key = '${m.owner}:${m.id}:${due.toIso8601String()}';
        final action = log[key];
        result.add((
          key: key,
          med: m,
          due: due,
          fire: action?['until'] == null
              ? due
              : DateTime.parse(action!['until']),
          status: action?['status'] as String?,
        ));
      }
    }
    return result..sort((a, b) => a.fire.compareTo(b.fire));
  }

  /// Match the exact firing instant, including yesterday’s snoozes that
  /// crossed midnight. The selected dashboard profile must not hide another
  /// family member’s dose when the native scheduler grouped them together.
  List<Dose> alarmDoses(DateTime instant) => [
    for (final date in [day(instant, -1), day(instant)])
      for (final dose in doses(date))
        if (dose.fire.millisecondsSinceEpoch == instant.millisecondsSinceEpoch)
          dose,
  ];

  /// Pack simultaneous reminders into one private alert so two profiles never
  /// compete for audio. The in-app list still has separate acknowledgement.
  /// Include yesterday to catch a late-night snooze crossing midnight.
  List<Map<String, dynamic>> alarms(DateTime now) {
    final groups = <int, bool>{};
    if (!meds.any((m) => m.active)) return [];
    for (int i = -1; i <= 366 && groups.length < 512; i++) {
      for (final d in doses(day(now, i))) {
        if (!d.fire.isAfter(now) || d.status != null && d.status != 'Snoozed') {
          continue;
        }
        final stamp = d.fire.millisecondsSinceEpoch;
        groups[stamp] = d.med.alarm || (groups[stamp] ?? false);
      }
    }
    return (groups.keys.toList()..sort())
        .take(512)
        .map((t) => <String, dynamic>{'time': t, 'alarm': groups[t]})
        .toList();
  }
}
