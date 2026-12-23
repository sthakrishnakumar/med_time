import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import 'backup.dart';
import 'domain.dart';
import 'repository.dart';

part 'alarm_details.dart';
part 'backup_page.dart';
part 'design.dart';
part 'editor.dart';
part 'dashboard.dart';

/// Load the private database before presenting editable state. Never replace
/// unreadable data with a blank plan after an initialization error.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final repo = await PlanRepository.open();
    final plan = await repo.load();
    runApp(
      ProviderScope(
        overrides: [
          repository.overrideWithValue(repo),
          initialPlan.overrideWithValue(plan),
        ],
        child: const MedTime(),
      ),
    );
  } catch (_) {
    runApp(
      MaterialApp(
        theme: _theme(),
        home: Scaffold(
          body: Center(
            child: FilledButton(
              key: const ValueKey('retry_load'),
              onPressed: main,
              child: const Text('Could not load medicines. Retry'),
            ),
          ),
        ),
      ),
    );
  }
}

/// Root application. Tests can inject an isolated Sembast store and fake alarms.
class MedTime extends StatelessWidget {
  /// Mount below a configured ProviderScope.
  const MedTime({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'MedTime',
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: _theme(),
    home: const _Home(),
  );
}

void _message(BuildContext context, String text) {
  if (context.mounted && text.isNotEmpty) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }
}

Future<bool> _persist(BuildContext context, Future<void> action) async {
  try {
    await action;
    return true;
  } catch (_) {
    if (context.mounted) {
      _message(context, 'Could not save changes. Please retry.');
    }
    return false;
  }
}

Future<bool> _confirm(BuildContext context, String title) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: const Text('Past dose records will stay in History.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('confirm_remove'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    ) ??
    false;

class _Home extends ConsumerStatefulWidget {
  const _Home();
  @override
  ConsumerState<_Home> createState() => _HomeState();
}

class _HomeState extends ConsumerState<_Home> {
  int tab = 0;
  String? person;
  DateTime date = day(DateTime.now());
  DateTime today = day(DateTime.now());
  late final AppLifecycleListener lifecycle;
  late final Timer ticker;
  StreamSubscription<int>? _alarmOpens;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: refresh);
    ticker = Timer.periodic(const Duration(minutes: 1), (_) => tick());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Subscribe once, after MaterialApp has built its navigator. Native
      // hosts retain a cold-start tap until this listener becomes available.
      _alarmOpens = ref.read(household.notifier).openings.listen((event) {
        if (!mounted || event == 0) return;
        Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => _AlarmDetails(event)));
      });
      refresh();
    });
  }

  void tick() {
    final next = day(DateTime.now());
    setState(() {
      if (date == today) date = next;
      today = next;
    });
  }

  void refresh() {
    tick();
    ref.read(household.notifier).refresh();
  }

  @override
  void dispose() {
    _alarmOpens?.cancel();
    lifecycle.dispose();
    ticker.cancel();
    super.dispose();
  }

  Future<void> edit([Medicine? m]) async {
    final saved = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => _Editor(m, person)));
    if (saved == true && mounted) {
      setState(() {
        person = null;
        tab = 0;
        date = today;
      });
      if (ref.read(readiness).isNotEmpty) settings();
    }
  }

  /// Return to today's schedule only after a committed restore. Exporting,
  /// cancelling or dismissing the page preserves the current tab and filter.
  /// Alarm readiness is reported separately because the restored data can be
  /// saved even when the receiving device still needs notification access.
  Future<void> backups() async {
    final restored = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const _Backups()));
    if (!mounted || restored != true) return;
    // A previously selected profile may not exist in the replacement plan.
    setState(() {
      person = null;
      tab = 0;
      date = today;
    });
    final warning = ref.read(readiness);
    _message(
      context,
      warning.isEmpty
          ? 'Backup restored.'
          : 'Backup restored. Check your alarm settings.',
    );
  }

  void settings() => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const _Settings()));
  Future<void> profile([Person? p]) async {
    final result = await showDialog<Person>(
      context: context,
      builder: (_) => _PersonEditor(p),
    );
    if (result != null && mounted) {
      await _persist(context, ref.read(household.notifier).person(result));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(household),
        status = ref.watch(readiness),
        c = context.color,
        d = context.dimens;
    final filter = tab == 3 ? null : person;
    final meds = s.meds.where((m) => filter == null || m.owner == filter);
    final entries =
        s.log.values
            .where((e) => filter == null || e['owner'] == filter)
            .toList()
          ..sort((a, b) => (b['at'] as String).compareTo(a['at']));
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: d.limit),
            child: ListView(
              key: ValueKey('page_$tab'),
              padding: EdgeInsets.fromLTRB(d.xl, d.l, d.xl, d.lg),
              children: [
                Row(
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: c.teal,
                        borderRadius: BorderRadius.circular(d.m),
                      ),
                      child: CustomPaint(
                        painter: const _Mark(),
                        size: Size.square(d.icon + 2 * d.s),
                      ),
                    ),
                    _gap(d.m),
                    Expanded(
                      child: Text(
                        ['MedTime', _medicine, 'History', _profiles][tab],
                        style: _title(c.ink, 26),
                      ),
                    ),
                    IconButton.filledTonal(
                      key: const ValueKey('alarm_settings'),
                      tooltip: _alarms,
                      onPressed: settings,
                      icon: Icon(
                        status.isEmpty
                            ? Icons.notifications_none_rounded
                            : Icons.notification_important_outlined,
                        color: c.teal,
                      ),
                    ),
                  ],
                ),
                _gap(d.xl),
                if (tab != 3 && s.people.length > 1) ...[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final p in [(id: '', name: _all), ...s.people])
                          Padding(
                            padding: EdgeInsets.only(right: d.s),
                            child: ChoiceChip(
                              key: ValueKey('filter_${p.id}'),
                              label: Text(p.name),
                              selected: (person ?? '') == p.id,
                              onSelected: (_) => setState(
                                () => person = p.id.isEmpty ? null : p.id,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  _gap(d.l),
                ],
                if (tab == 0) ...[
                  _Dashboard(
                    plan: s,
                    date: date,
                    today: today,
                    filter: filter,
                    onDay: (v) => setState(() => date = v),
                    onAdd: () => edit(),
                    onProfile: () => profile(),
                    onAlarm: settings,
                    status: status,
                  ),
                ] else if (tab == 1) ...[
                  if (meds.isEmpty)
                    _empty(
                      context,
                      'Your medicine cabinet is empty',
                      _addMedicine,
                      () => edit(),
                    ),
                  for (final m in meds) ...[
                    _box(
                      context,
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        key: ValueKey('med_${m.id}'),
                        onTap: () => edit(m),
                        leading: _avatar(context, s.who(m.owner)),
                        title: Text(m.name, style: _title(c.ink)),
                        subtitle: Text(
                          '${s.who(m.owner)} · ${m.dose}\n${m.active ? m.repeat.label : "Paused"} · ${m.times.map((t) => clock.format(at(today, t))).join(", ")}',
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                      ),
                    ),
                    _gap(d.m),
                  ],
                ] else if (tab == 2) ...[
                  if (entries.isEmpty)
                    _empty(
                      context,
                      'No dose records yet',
                      'View schedule',
                      () => setState(() => tab = 0),
                    ),
                  for (final e in entries) ...[
                    _box(
                      context,
                      Column(
                        crossAxisAlignment: .start,
                        children: [
                          Text(
                            '${e["status"]}  ·  ${DateFormat("MMM d, y · h:mm a").format(DateTime.parse(e["at"]))}',
                            style: _title(c.teal, 14),
                          ),
                          _gap(d.s),
                          Text(
                            '${e["name"]} · ${e["dose"]}',
                            style: _title(c.ink),
                          ),
                          Text(
                            '${e["person"]}  ·  Due ${DateFormat("MMM d, h:mm a").format(DateTime.parse(e["due"]))}',
                          ),
                        ],
                      ),
                    ),
                    _gap(d.m),
                  ],
                ] else ...[
                  Text(
                    'Manage everyone on this phone.',
                    style: TextStyle(color: c.muted),
                  ),
                  _gap(d.l),
                  for (final p in s.people) ...[
                    _box(
                      context,
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        key: ValueKey('person_${p.id}'),
                        leading: _avatar(context, p.name),
                        title: Text(p.name, style: _title(c.ink)),
                        onTap: () => profile(p),
                        subtitle: Text(
                          'Medicines: ${s.meds.where((m) => m.owner == p.id).length}',
                        ),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) async {
                            if (v == 'edit') {
                              profile(p);
                              return;
                            }
                            if (s.meds.any((m) => m.owner == p.id)) {
                              _message(
                                context,
                                'Remove this profile’s medicines first.',
                              );
                              return;
                            }
                            if (await _confirm(context, 'Remove ${p.name}?') &&
                                context.mounted) {
                              setState(() => person = null);
                              await _persist(
                                context,
                                ref
                                    .read(household.notifier)
                                    .person(p, remove: true),
                              );
                            }
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 'edit',
                              child: Text('Rename'),
                            ),
                            if (s.people.length > 1)
                              const PopupMenuItem(
                                value: 'remove',
                                child: Text('Remove'),
                              ),
                          ],
                        ),
                      ),
                    ),
                    _gap(d.m),
                  ],
                  FilledButton.icon(
                    key: const ValueKey('new_profile'),
                    onPressed: () => profile(),
                    icon: const Icon(Icons.person_add_alt),
                    label: const Text(_addProfile),
                  ),
                  _gap(d.xxl),
                  _box(
                    context,
                    ListTile(
                      key: const ValueKey('open_backups'),
                      leading: CircleAvatar(
                        backgroundColor: c.mint,
                        child: Icon(Icons.folder_copy_outlined, color: c.teal),
                      ),
                      title: Text(_backupTitle, style: _title(c.ink, 17)),
                      subtitle: const Text('Export or import all profiles'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      contentPadding: EdgeInsets.zero,
                      onTap: backups,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: Material(
        color: c.paper,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: d.s),
            child: Row(
              children: [
                for (int i = 0; i < 4; i++) ...[
                  if (i == 2)
                    SizedBox.square(
                      dimension: d.button,
                      child: FloatingActionButton(
                        key: const ValueKey('new_medicine'),
                        heroTag: null,
                        tooltip: _addMedicine,
                        backgroundColor: c.teal,
                        foregroundColor: c.paper,
                        elevation: 0,
                        shape: const CircleBorder(),
                        onPressed: () => edit(),
                        child: Icon(Icons.add_rounded, size: d.lg),
                      ),
                    ),
                  Expanded(
                    child: InkWell(
                      key: ValueKey('tab_$i'),
                      onTap: () => setState(() => tab = i),
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: d.s),
                        child: Column(
                          mainAxisSize: .min,
                          children: [
                            Icon(
                              [
                                Icons.home_rounded,
                                Icons.medication_outlined,
                                Icons.history_rounded,
                                Icons.people_outline_rounded,
                              ][i],
                              color: i == tab ? c.teal : c.muted,
                            ),
                            FittedBox(
                              child: Text(
                                ['Home', _medicine, 'History', _profiles][i],
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: i == tab ? .w700 : .w500,
                                  color: i == tab ? c.teal : c.muted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _empty(
  BuildContext context,
  String title,
  String action,
  VoidCallback onTap,
) => _box(
  context,
  Column(
    children: [
      Text(title, style: _title(context.color.ink), textAlign: .center),
      _gap(context.dimens.m),
      TextButton(onPressed: onTap, child: Text(action)),
    ],
  ),
);
