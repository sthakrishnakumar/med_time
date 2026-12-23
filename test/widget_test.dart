import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:med_time/domain.dart';
import 'package:med_time/main.dart';
import 'package:med_time/repository.dart';
import 'package:sembast/sembast_memory.dart' show databaseFactoryMemory;

/// Navigation should never record a dose. Count even attempted writes.
class _RecordingDao extends Fake implements PlanDao {
  int writes = 0;
  @override
  Future<void> write(Plan p) async {
    writes++;
  }
}

class _FakeAlarms extends AlarmBridge {
  @override
  Stream<int> openings = const Stream.empty();
  Object? queue;
  @override
  Future<String> call(String method, [Object? data]) async {
    if (method == 'sync') queue = data;
    return '';
  }
}

/// Optional local render check. Load real fonts instead of the test Ahem font.
const _fonts = String.fromEnvironment('MEDTIME_FONTS');
Future<void> _capture(WidgetTester t, String name) async {
  if (_fonts.isEmpty) return;
  await t.runAsync(() async {
    final root = t.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('capture')),
    );
    final image = await root.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('build/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (_fonts.isEmpty) return;
    for (final family in ['Roboto', 'MaterialIcons']) {
      final loader = FontLoader(family);
      for (final weight
          in family == 'Roboto' ? ['Regular', 'Bold', 'Medium'] : ['Regular']) {
        loader.addFont(
          File(
            '$_fonts/$family-$weight.${family == 'Roboto' ? 'ttf' : 'otf'}',
          ).readAsBytes().then((v) => ByteData.view(v.buffer)),
        );
      }
      await loader.load();
    }
  });
  testWidgets(
    'Add profile and schedule, then record a dose and verify persistence',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = await databaseFactoryMemory.openDatabase('test');
      final alarms = _FakeAlarms();
      final repo = PlanRepository(PlanDao(db), alarms);
      await t.pumpWidget(
        ProviderScope(
          overrides: [repository.overrideWithValue(repo)],
          child: const RepaintBoundary(
            key: ValueKey('capture'),
            child: MedTime(),
          ),
        ),
      );
      await t.pumpAndSettle();
      await _capture(t, 'home');
      Finder key(String k) => find.byKey(ValueKey(k));
      Future<void> tap(String k) async {
        await t.ensureVisible(key(k));
        await t.pumpAndSettle();
        await t.tap(key(k));
        await t.pumpAndSettle();
      }

      await tap('tab_3');
      await tap('open_backups');
      await _capture(t, 'backups');
      await t.pageBack();
      await t.pumpAndSettle();
      await tap('new_profile');
      await t.enterText(key('profile_name'), 'Maya');
      await t.pumpAndSettle();
      await tap('save_profile');
      expect(find.text('Maya'), findsOneWidget);
      await tap('new_medicine');
      await t.enterText(key('medicine_name'), 'Vitamin D');
      await t.enterText(key('dose'), '1 tablet');
      await tap('Profile');
      await t.tap(find.text('Maya').last);
      await t.pumpAndSettle();
      await tap('Repeat schedule');
      await t.tap(find.text('2-day gap').last);
      await t.pumpAndSettle();
      await tap('save_medicine');
      expect(find.text('Vitamin D'), findsOneWidget);
      final plan = (await t.runAsync(repo.load))!;
      expect(plan.who(plan.meds.single.owner), 'Maya');
      expect(plan.meds.single.repeat, Repeat.gap2);
      expect(alarms.queue, isNotEmpty);
      await _capture(t, 'schedule');
      final entry = plan.doses(day(DateTime.now())).single;
      await tap('taken_${entry.key}');
      expect((await t.runAsync(repo.load))!.log[entry.key]?['status'], 'Taken');
      await tap('tab_2');
      expect(find.textContaining('Vitamin D'), findsOneWidget);
      t.view.physicalSize = const Size(320, 640);
      await tap('tab_0');
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await db.close();
    },
  );
  testWidgets(
    'cold and warm taps show grouped doses without marking them taken',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final events = StreamController<int>();
      final alarms = _FakeAlarms()..openings = events.stream;
      final storage = _RecordingDao();
      final repo = PlanRepository(storage, alarms);
      final now = day(DateTime.now());
      final instant = at(now, 5);
      final original = Medicine(
        id: 'first',
        owner: 'me',
        name: 'First medicine',
        dose: '1 tablet',
        notes: 'Reminder notes',
        times: [1435],
        start: day(now, -1),
      );
      final prior = Plan(meds: [original]).doses(day(now, -1)).single;
      final plan = Plan(
        people: const [(id: 'me', name: 'Me'), (id: 'other', name: 'Maya')],
        meds: [
          original,
          Medicine(
            id: 'second',
            owner: 'other',
            name: 'Second medicine',
            dose: '2 capsules',
            times: [5, 800],
            start: now,
          ),
        ],
        log: {
          prior.key: {'status': 'Snoozed', 'until': instant.toIso8601String()},
        },
      );
      // The platform can deliver a timestamp before the navigator exists.
      events.add(instant.millisecondsSinceEpoch);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            repository.overrideWithValue(repo),
            initialPlan.overrideWithValue(plan),
          ],
          child: const RepaintBoundary(
            key: ValueKey('capture'),
            child: MedTime(),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Medicine reminder'), findsOneWidget);
      expect(find.text('First medicine'), findsOneWidget);
      expect(find.text('Reminder notes'), findsOneWidget);
      expect(find.text('Second medicine'), findsOneWidget);
      expect(find.textContaining('Maya'), findsOneWidget);
      expect(find.text('2 capsules'), findsOneWidget);
      expect(
        ProviderScope.containerOf(
          t.element(find.text('Medicine reminder')),
        ).read(household).log,
        plan.log,
      );
      await _capture(t, 'alarm_details');
      await t.pageBack();
      await t.pumpAndSettle();
      events.add(-instant.millisecondsSinceEpoch);
      await t.pumpAndSettle();
      expect(find.text('Test alarm'), findsOneWidget);
      expect(find.text('Second medicine'), findsNothing);
      await t.pageBack();
      await t.pumpAndSettle();
      events.add(at(now, 500).millisecondsSinceEpoch);
      await t.pumpAndSettle();
      expect(find.textContaining('No matching dose'), findsOneWidget);
      expect(storage.writes, 0);
      await events.close();
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
