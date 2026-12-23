import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sembast/sembast_io.dart';
import 'backup.dart';
import 'domain.dart';

/// Native scheduling receives only times and alarm flags. The separate
/// [BackupFiles] channel handles user-selected files with personal details.
class AlarmBridge {
  static const _channel = MethodChannel('app.medtime/alarms');

  /// Native hosts send epoch milliseconds on deliberate taps only. Negative
  /// values are diagnostics and must never expose or modify a real dose.
  Stream<int> get openings => const EventChannel(
    'app.medtime/details',
  ).receiveBroadcastStream().cast<int>();

  /// Obtain an app-private directory, excluded from cloud backup by the host.
  Future<String> directory() async =>
      (await _channel.invokeMethod<String>('directory'))!;

  /// Run a settings action, check access, or replace the native queue.
  Future<String> call(String method, [Object? data]) async =>
      await _channel.invokeMethod<String>(method, data) ?? '';
}

/// Snapshot fields keep an intake record independent of later edits.
class PlanDao {
  /// Inject an in-memory database for tests.
  PlanDao(this.db);

  /// Sembast owns transactions and file locking.
  final Database db;
  final _store = stringMapStoreFactory.store('household');

  /// Read a consistent snapshot. Missing data indicates the first launch.
  Future<Plan> read() async {
    final data = await _store.record('plan').get(db);
    if (data == null) return const Plan();
    return Plan(
      people: [
        for (final p in data['people'] as List)
          (id: p['id'] as String, name: p['name'] as String),
      ],
      meds: [for (final m in data['meds'] as List) Medicine.fromJson(m)],
      log: Map<String, Map>.from(data['log'] as Map),
    );
  }

  /// Save the complete household atomically. A crash cannot leave a medicine
  /// referencing a profile removed by a different write.
  Future<void> write(Plan p) async {
    await _store.record('plan').put(db, {
      'people': [
        for (final person in p.people) {'id': person.id, 'name': person.name},
      ],
      'meds': p.meds.map((m) => m.toJson()).toList(),
      'log': p.log,
    });
  }
}

/// Owns both persistence and the recoverable device alarm projection.
class PlanRepository {
  /// Explicit dependencies allow tests without a native device.
  PlanRepository(this.dao, this.bridge, {BackupFiles? files})
    : _files = files ?? BackupFiles();

  final BackupFiles _files;

  /// Use a fresh, non-identifying name for each manual export.
  /// The suggested filename and export metadata share one UTC timestamp.
  /// Strip colons from the filename for providers that reserve them.
  Future<bool> exportPlan(Plan plan) {
    final now = DateTime.now().toUtc();
    final stamp = now.toIso8601String().replaceAll(':', '-');
    return _files.save('MedTime-$stamp.json', Backup.encode(plan, now));
  }

  /// Preview is read-only. Cancellation never enters the write queue.
  Future<Backup?> pickBackup() async {
    final bytes = await _files.pick();
    return bytes == null ? null : Backup.decode(bytes);
  }

  /// Source of truth for profiles, schedules and dose actions.
  final PlanDao dao;

  /// Native alarm and notification capabilities.
  final AlarmBridge bridge;

  /// Open only after Flutter platform bindings have initialized.
  static Future<PlanRepository> open() async {
    final bridge = AlarmBridge();
    final db = await databaseFactoryIo.openDatabase(
      '${await bridge.directory()}/medtime.db',
    );
    return PlanRepository(PlanDao(db), bridge);
  }

  /// Subscribe after loading the database so a cold-start tap has a plan.
  Stream<int> get openings => bridge.openings;

  /// Load the last committed version on startup.
  Future<Plan> load() => dao.read();

  /// Commit before scheduling. A failed native call must not lose a dose log.
  Future<void> save(Plan p) => dao.write(p);

  /// Rebuild from persisted rules whenever the app becomes active.
  Future<String> sync(Plan p) => bridge.call('sync', p.alarms(DateTime.now()));

  /// Request user interaction only in response to an explicit UI action.
  Future<String> setting(String action) => bridge.call(action);
}

/// Overridden by the app and test harness with initialized storage.
final repository = Provider<PlanRepository>(
  (ref) => throw StateError('Database unavailable'),
);

/// Startup state read before mounting the dashboard.
final initialPlan = Provider<Plan>((ref) => const Plan());

/// Schedule and intake state shared across tabs.
final household = NotifierProvider<Household, Plan>(Household.new);

/// Latest operating system status, kept separate from persisted health data.
final readiness = NotifierProvider<Readiness, String>(Readiness.new);

/// Display native failures without implying the saved schedule was discarded.
class Readiness extends Notifier<String> {
  @override
  String build() => '';

  /// Replace a previous diagnostic after a successful recheck.
  void show(String text) => state = text;
}

/// Serializes user actions and foreground refreshes, including while a system
/// permission sheet temporarily backgrounds the Flutter activity.
class Household extends Notifier<Plan> {
  Future<void> _tail = Future.value();
  PlanRepository get _repo => ref.read(repository);
  @override
  Plan build() => ref.read(initialPlan);

  // Opening a native picker can trigger a foreground refresh on return.
  // Sequence that refresh with edits and restores so an older alarm update
  // cannot finish after the replacement plan has been scheduled.
  Future<void> _queue(Future<void> Function() action) {
    final result = _tail.then((_) => action());
    // Let the caller see write errors, without poisoning subsequent operations.
    _tail = result.catchError((Object _) {});
    return result;
  }

  Future<void> _sync() async {
    try {
      final status = await _repo.sync(state);
      ref.read(readiness.notifier).show(status);
    } catch (_) {
      ref
          .read(readiness.notifier)
          .show('Alarm setup failed. Check permissions and retry.');
    }
  }

  /// A launch event is navigation only. It never acknowledges a dose.
  Stream<int> get openings => _repo.openings;

  /// Refresh the bounded native queue after restart, travel or permission edits.
  Future<void> refresh() => _queue(_sync);

  /// Return a readable result for test alarms and settings shortcuts.
  Future<String> setting(String action) async {
    try {
      return await _repo.setting(action);
    } catch (_) {
      return 'Could not open this setting. Check device settings.';
    }
  }

  // Run the update against the latest committed state when its turn arrives.
  // Publish only after Sembast succeeds. If scheduling then fails, _sync
  // records a readiness warning and the next refresh retries from this plan.
  Future<void> _commit(Plan Function(Plan) update) => _queue(() async {
    final next = update(state);
    await _repo.save(next);
    state = next;
    await _sync();
  });

  /// Wait for earlier edits before taking a snapshot. The file picker itself
  /// stays outside the queue so resuming from it cannot deadlock alarm sync.
  Future<bool> exportBackup() async {
    await _tail;
    return _repo.exportPlan(state);
  }

  /// Return a validated candidate for review without changing the active plan.
  Future<Backup?> previewBackup() => _repo.pickBackup();

  /// Replace all collections in a single database write, then rebuild the
  /// local alarm queue. A failed write leaves both the UI and alarms intact.
  ///
  /// The caller confirms replacement before invoking this method. Ignore the
  /// previous plan entirely so records absent from the backup disappear and
  /// importing the same backup twice cannot append duplicate doses.
  Future<void> restore(Backup backup) => _commit((_) => backup.plan);

  /// Upsert a family member while preserving profile order.
  Future<void> person(Person p, {bool remove = false}) => _commit(
    (s) => Plan(
      people: [
        for (final old in s.people)
          if (old.id != p.id) old else if (!remove) p,
        if (!remove && !s.people.any((e) => e.id == p.id)) p,
      ],
      meds: s.meds,
      log: s.log,
    ),
  );

  /// Replace or delete an active schedule. Logged doses keep their snapshots.
  Future<void> medicine(Medicine m, {bool remove = false}) => _commit(
    (s) => Plan(
      people: s.people,
      meds: [
        for (final old in s.meds)
          if (old.id != m.id) old,
        if (!remove) m,
      ],
      log: s.log,
    ),
  );

  /// The stable key makes repeated taps idempotent. A snooze changes only the
  /// delivery time, never the schedule anchor or the next ordinary dose.
  Future<void> record(Dose d, String? status, {int minutes = 5}) =>
      _commit((s) {
        final log = {...s.log};
        final now = DateTime.now();
        if (status == null) {
          log.remove(d.key);
        } else {
          log[d.key] = {
            'name': d.med.name,
            'dose': d.med.dose,
            'person': s.who(d.med.owner),
            'owner': d.med.owner,
            'due': d.due.toIso8601String(),
            'at': now.toIso8601String(),
            'status': status,
            if (status == 'Snoozed')
              'until': now.add(Duration(minutes: minutes)).toIso8601String(),
          };
        }
        return Plan(people: s.people, meds: s.meds, log: log);
      });
}
