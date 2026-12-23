import 'dart:convert';

import 'package:flutter/services.dart';

import 'domain.dart';

/// Shared wire size limit. Pass it to each picker so a document with missing
/// or misleading size metadata cannot exhaust memory before validation.
const backupLimit = 16 * 1024 * 1024;

/// Only transfer the bytes explicitly selected by the user. No persistent
/// directory access, shared-storage permissions, or server is needed.
class BackupFiles {
  // Both native pickers use the same channel contract. A save request sends
  // a suggested filename and UTF-8 bytes. A pick request sends the byte limit
  // and receives the document bytes. File paths and access grants stay native.
  static const _channel = MethodChannel('app.medtime/backups');

  /// Returns false on cancellation. Native code acknowledges completed writes.
  Future<bool> save(String name, Uint8List bytes) async =>
      await _channel.invokeMethod<bool>('save', {
        'name': name,
        'bytes': bytes,
      }) ??
      false;

  /// A cancelled file picker returns null, distinct from an empty document.
  Future<Uint8List?> pick() =>
      _channel.invokeMethod<Uint8List>('pick', backupLimit);
}

/// A fully validated snapshot. Keep this same instance from preview through
/// commit so replacing the selected file cannot change what gets restored.
class Backup {
  const Backup._(this.plan, this.created);

  /// Household including inactive prescriptions and historical dose snapshots.
  final Plan plan;

  /// Instant at which the snapshot was created, independent of the device zone.
  final DateTime created;

  /// Export application data only. Platform alarm IDs, notification access,
  /// paths and Sembast internals must never be restored on another phone.
  ///
  /// Version 1 is unencrypted UTF-8 JSON. The creation timestamp identifies
  /// one instant in UTC, while medicine dates and minutes preserve local wall
  /// time. For example, an 08:00 reminder remains at 08:00 after a move.
  ///
  /// Measure the encoded bytes so names in any script count toward the same
  /// limit enforced by both pickers. An oversized export fails before the
  /// operating system asks the user to choose a destination.
  static Uint8List encode(Plan plan, DateTime now) {
    final bytes = utf8.encode(
      jsonEncode({
        'format': 'medtime',
        'version': 1,
        'created': now.toUtc().toIso8601String(),
        'people': [
          for (final p in plan.people) {'id': p.id, 'name': p.name},
        ],
        'medicines': [for (final m in plan.meds) m.toJson()],
        'history': plan.log,
      }),
    );
    if (bytes.length > backupLimit) throw const FormatException('too_large');
    return bytes;
  }

  /// Check the entire document before touching the database. Convert bad
  /// field types and unknown enum names into a single safe, content-free error.
  ///
  /// The format marker distinguishes a MedTime export from unrelated JSON.
  /// Check the version before interpreting any fields. A future schema may
  /// change the meaning of a field even when its Dart type stays the same.
  ///
  /// Throws [FormatException] for invalid input. The caller can distinguish
  /// an unsupported version or oversized file without displaying raw data.
  static Backup decode(Uint8List bytes) {
    if (bytes.length > backupLimit) throw const FormatException('too_large');
    try {
      final doc = jsonDecode(utf8.decode(bytes)) as Map;
      _check(doc['format'] == 'medtime');
      if (doc['version'] is! int || doc['version'] != 1) {
        throw const FormatException('version');
      }
      final created = DateTime.parse(doc['created']);
      _check(created.isUtc && created.toIso8601String() == doc['created']);

      // Build the set of owners first. The editor uses the first profile as
      // its default and the dashboard looks up each medicine by owner ID.
      // Missing or duplicate IDs would make those lookups unreliable.
      final people = <Person>[];
      final owners = <String>{};
      for (final p in doc['people'] as List) {
        final id = _id(p['id']);
        _check(owners.add(id));
        people.add((id: id, name: _text(p['name'])));
      }
      _check(people.isNotEmpty);

      final meds = <Medicine>[];
      final ids = <String>{};
      for (final raw in doc['medicines'] as List) {
        final m = Medicine.fromJson(raw);
        _check(ids.add(_id(m.id)) && owners.contains(m.owner));
        _text(m.name);
        _text(m.dose);
        // A null end date explicitly means an ongoing course. A missing key
        // could indicate a damaged export. Silently treating it as null could
        // extend a finite schedule indefinitely.
        _check(raw.containsKey('end'));
        _check(_date(raw['start']) == day(m.start));
        if (m.end case final DateTime last) {
          _check(_date(raw['end']) == day(last) && !last.isBefore(m.start));
        }
        _check(
          m.weekday >= 1 &&
              m.weekday <= 7 &&
              m.first >= 1 &&
              m.first <= 31 &&
              m.second >= 1 &&
              m.second <= 31 &&
              (m.repeat != Repeat.twice || m.first != m.second),
        );
        _check(m.times.isNotEmpty && m.times.length <= 1440);
        // Each dose occupies one minute of the local day. Starting below
        // midnight accepts 00:00, and strict ordering catches duplicates
        // that would otherwise map to the same history entry.
        var previous = -1;
        for (final minute in m.times) {
          _check(minute > previous && minute < 1440);
          previous = minute;
        }
        // Check from the original start so completed courses remain valid.
        // A short weekly course can have valid dates yet contain no instance
        // of its selected weekday.
        _check(m.preview(m.start).isNotEmpty);
        meds.add(m);
      }

      // A deleted profile or medicine may still have historical entries. Check
      // their snapshot and original occurrence key, without requiring a live
      // foreign key or silently dropping records after a deletion.
      final history = <String, Map>{};
      for (final entry in (doc['history'] as Map<String, dynamic>).entries) {
        final row = entry.value as Map;
        final owner = _id(row['owner']);
        final due = _date(row['due']);
        // Plan.doses keys each action by owner, medicine and original due
        // time. The ISO timestamp itself contains colons, so take only the
        // medicine ID from the split and reconstruct the whole key for
        // comparison. A snooze changes delivery time but keeps this key.
        final parts = entry.key.split(':');
        _check(
          parts.length >= 3 &&
              entry.key == '$owner:${_id(parts[1])}:${row['due']}',
        );
        _check(due.second == 0 && due.millisecond == 0 && due.microsecond == 0);
        final status = row['status'];
        _check(const {'Taken', 'Skipped', 'Snoozed'}.contains(status));
        _date(row['at']);
        // Only a snoozed dose has a replacement delivery time. Completed
        // actions must never carry a stale snooze into the restored plan.
        if (status == 'Snoozed') {
          _date(row['until']);
        } else {
          _check(!row.containsKey('until'));
        }
        history[entry.key] = {
          'owner': owner,
          'person': _text(row['person']),
          'name': _text(row['name']),
          'dose': _text(row['dose']),
          'due': row['due'],
          'at': row['at'],
          'status': status,
          if (status == 'Snoozed') 'until': row['until'],
        };
      }
      return Backup._(Plan(people: people, meds: meds, log: history), created);
    } on TypeError {
      throw const FormatException('invalid');
    } on ArgumentError {
      throw const FormatException('invalid');
    }
  }

  static void _check(bool valid) {
    if (!valid) throw const FormatException('invalid');
  }

  static String _text(String value) {
    _check(value.trim().isNotEmpty);
    return value;
  }

  // IDs become components of a colon-delimited occurrence key. Restricting
  // them to this alphabet keeps the components unambiguous across devices.
  static String _id(String value) {
    _check(RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(value));
    return value;
  }

  // DateTime.parse normalizes impossible dates like February 31. Verify the
  // canonical spelling to avoid changing a medication's recurrence silently.
  static DateTime _date(String value) {
    final parsed = DateTime.parse(value);
    _check(
      !parsed.isUtc &&
          parsed.toIso8601String() == value &&
          !parsed.isBefore(DateTime(1900)) &&
          !day(parsed).isAfter(DateTime(2200)),
    );
    return parsed;
  }
}
