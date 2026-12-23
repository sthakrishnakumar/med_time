import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:med_time/backup.dart';
import 'package:med_time/domain.dart';
import 'package:med_time/main.dart';
import 'package:med_time/repository.dart';
import 'package:sembast/sembast_memory.dart' show databaseFactoryMemory;

class _Files extends BackupFiles {
  Uint8List? chosen;
  String? fileName;
  @override
  Future<Uint8List?> pick() async => chosen;
  @override
  Future<bool> save(String name, Uint8List bytes) async {
    fileName = name;
    chosen = bytes;
    return true;
  }
}

class _Alarms extends AlarmBridge {
  @override
  Stream<int> get openings => const Stream.empty();
  final calls = <Object?>[];
  bool fail = false;
  @override
  Future<String> call(String method, [Object? data]) async {
    if (method == 'sync') calls.add(data);
    if (fail) throw StateError('Scheduling unavailable');
    return '';
  }
}

class _FailingDao extends PlanDao {
  _FailingDao(super.db);
  @override
  Future<void> write(Plan p) async => throw StateError('Storage full');
}

Plan _fixture() {
  final start = day(DateTime.now());
  final med = Medicine(
    id: 'm',
    owner: 'p',
    name: 'Vitamin D',
    dose: '1 tablet',
    start: start,
    times: [480, 1200],
    notes: 'After food',
    repeat: Repeat.gap2,
  );
  final due = at(start, 480).toIso8601String();
  final atTime = DateTime.now();
  return Plan(
    people: const [(id: 'p', name: 'माया'), (id: 'other', name: 'Ali')],
    meds: [
      med,
      Medicine.fromJson({
        ...med.toJson(),
        'id': 'paused',
        'owner': 'other',
        'repeat': 'twice',
        'first': 12,
        'second': 31,
        'active': false,
        'alarm': false,
        'clamp': false,
      }),
    ],
    log: {
      'p:m:$due': {
        'owner': 'p',
        'person': 'माया',
        'name': med.name,
        'dose': med.dose,
        'at': atTime.toIso8601String(),
        'status': 'Snoozed',
        'due': due,
        'until': atTime.add(const Duration(minutes: 5)).toIso8601String(),
      },
      'old:deleted:$due': {
        'owner': 'old',
        'person': 'Retired profile',
        'name': 'Past medicine',
        'dose': '1',
        'at': atTime.toIso8601String(),
        'status': 'Taken',
        'due': due,
      },
    },
  );
}

void main() {
  final stamp = DateTime.utc(2026, 3, 12);
  test(
    'versioned backup retains all profiles, pauses, snoozes and deleted history',
    () {
      final original = _fixture();
      final backup = Backup.decode(Backup.encode(original, stamp));
      expect(backup.created, stamp);
      expect(backup.plan.people, original.people);
      expect(
        backup.plan.meds.map((m) => m.toJson()),
        original.meds.map((m) => m.toJson()),
      );
      expect(backup.plan.log, original.log);
      final now = DateTime.now();
      expect(backup.plan.alarms(now), original.alarms(now));
      expect(
        Backup.decode(Backup.encode(const Plan(), stamp)).plan.meds,
        isEmpty,
      );
    },
  );

  test('reject malformed, unsupported and oversized documents', () {
    for (final bytes in [
      Uint8List(0),
      Uint8List.fromList([255]),
      utf8.encode('[]'),
      utf8.encode('{"format":"medtime","version":2}'),
      Uint8List(backupLimit + 1),
    ]) {
      expect(() => Backup.decode(bytes), throwsFormatException);
    }
  });

  test(
    'invalid relationships, calendar rules and history never produce a candidate',
    () {
      final bytes = Backup.encode(_fixture(), stamp);
      for (final corrupt in <void Function(Map)>[
        (d) => d.remove('history'),
        (d) => d['people'].add(d['people'].first),
        (d) => d['people'].clear(),
        (d) => d['medicines'][1]['id'] = 'm',
        (d) => d['medicines'][0]['owner'] = 'unknown',
        (d) => d['medicines'][0]['times'] = [60, 60],
        (d) => d['medicines'][0]['times'] = [1440],
        (d) => d['medicines'][0]['repeat'] = 'unrecognized',
        (d) => d['medicines'][0]['start'] = '2026-02-31T00:00:00.000',
        (d) => d['medicines'][1]['second'] = 12,
        (d) => d['history'].values.first.remove('until'),
        (d) => d['history'].values.first['owner'] = 'someone_else',
        (d) => d['history'].values.first['status'] = 'Unknown',
      ]) {
        final doc = jsonDecode(utf8.decode(bytes)) as Map;
        corrupt(doc);
        expect(
          () => Backup.decode(utf8.encode(jsonEncode(doc))),
          throwsFormatException,
        );
      }
    },
  );

  test('a failed write cannot change active state or native alarms', () async {
    final db = await databaseFactoryMemory.openDatabase('failed');
    addTearDown(db.close);
    final alarms = _Alarms();
    final container = ProviderContainer.test(
      overrides: [
        repository.overrideWithValue(PlanRepository(_FailingDao(db), alarms)),
      ],
    );
    final vm = container.read(household.notifier);
    await expectLater(
      vm.restore(Backup.decode(Backup.encode(_fixture(), stamp))),
      throwsStateError,
    );
    expect(container.read(household).people.single.id, 'me');
    expect(alarms.calls, isEmpty);
  });

  test(
    'alarm failure after commit reports a warning and keeps restored data',
    () async {
      final db = await databaseFactoryMemory.openDatabase('warning');
      addTearDown(db.close);
      final alarms = _Alarms()..fail = true;
      final repo = PlanRepository(PlanDao(db), alarms);
      final container = ProviderContainer.test(
        overrides: [repository.overrideWithValue(repo)],
      );
      await container
          .read(household.notifier)
          .restore(Backup.decode(Backup.encode(_fixture(), stamp)));
      expect(container.read(readiness), isNotEmpty);
      expect((await repo.load()).meds, hasLength(2));
    },
  );

  testWidgets('missing native picker allows retry without changing data', (
    t,
  ) async {
    // A native binary without the channel returns a null message. The
    // MethodChannel then throws MissingPluginException. This differs from
    // cancelling Files, which returns a success envelope containing null.
    const channel = 'app.medtime/backups';
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMessageHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMessageHandler(channel, null));
    final db = await databaseFactoryMemory.openDatabase('missing-picker');
    final alarms = _Alarms();
    final repo = PlanRepository(PlanDao(db), alarms);
    await t.pumpWidget(
      ProviderScope(
        overrides: [repository.overrideWithValue(repo)],
        child: const MedTime(),
      ),
    );
    await t.pumpAndSettle();
    for (final id in ['tab_3', 'open_backups', 'import_backup']) {
      final control = find.byKey(ValueKey(id));
      await t.ensureVisible(control);
      await t.pumpAndSettle();
      await t.tap(control);
      await t.pumpAndSettle();
    }
    expect(find.textContaining('File picker unavailable'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('import_backup')).evaluate().single.widget,
      isA<OutlinedButton>().having((button) => button.enabled, 'enabled', true),
    );
    expect((await t.runAsync(repo.load))!.people.single.id, 'me');
    await t.pumpWidget(const SizedBox.shrink());
    await db.close();
  });

  testWidgets('export, cancel and confirm full restore from Profiles', (
    t,
  ) async {
    t.view.physicalSize = const Size(360, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = await databaseFactoryMemory.openDatabase('backup-ui');
    final files = _Files();
    final alarms = _Alarms();
    final repo = PlanRepository(PlanDao(db), alarms, files: files);
    await t.pumpWidget(
      ProviderScope(
        overrides: [repository.overrideWithValue(repo)],
        child: const MedTime(),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String k) async {
      final finder = find.byKey(ValueKey(k));
      await t.ensureVisible(finder);
      await t.pump();
      await t.tap(finder);
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
    }

    await tap('tab_3');
    await tap('open_backups');
    await tap('export_backup');
    expect(files.fileName, endsWith('.json'));
    expect(Backup.decode(files.chosen!).plan.people.single.name, 'Me');
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    files.chosen = null;
    await tap('import_backup');
    expect(find.text('Replace all data?'), findsNothing);
    files.chosen = utf8.encode('{}');
    await tap('import_backup');
    expect(find.textContaining('Invalid MedTime backup'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    final snapshot = _fixture();
    files.chosen = Backup.encode(snapshot, stamp);
    final count = alarms.calls.length;
    await tap('import_backup');
    expect(
      find.text('2 profiles · 2 medicines · 2 dose records'),
      findsOneWidget,
    );
    await tap('cancel_restore');
    expect(alarms.calls.length, count);
    expect((await t.runAsync(repo.load))!.people.single.id, 'me');
    await tap('import_backup');
    // Simulate losing access to the selected file while the preview is open.
    // Confirmation must restore the validated snapshot without a second read.
    files.chosen = null;
    await tap('confirm_restore');
    await t.pumpAndSettle();
    final restored = (await t.runAsync(repo.load))!;
    expect(restored.people, snapshot.people);
    expect(restored.log, snapshot.log);
    expect(alarms.calls.last, snapshot.alarms(DateTime.now()));
    expect(find.text('Vitamin D'), findsWidgets);
    await t.pumpWidget(const SizedBox.shrink());
    await db.close();
  });
}
