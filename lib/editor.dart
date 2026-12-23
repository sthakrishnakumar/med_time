part of 'main.dart';

class _PersonEditor extends StatefulWidget {
  const _PersonEditor(this.person);
  final Person? person;
  @override
  State<_PersonEditor> createState() => _PersonEditorState();
}

class _PersonEditorState extends State<_PersonEditor> {
  late String name = widget.person?.name ?? '';
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.person == null ? _addProfile : 'Rename profile'),
    content: TextFormField(
      key: const ValueKey('profile_name'),
      initialValue: name,
      autofocus: true,
      textCapitalization: .words,
      maxLength: 40,
      decoration: const InputDecoration(labelText: 'Name'),
      onChanged: (v) => setState(() => name = v),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('save_profile'),
        onPressed: name.trim().isEmpty
            ? null
            : () => Navigator.pop(context, (
                id: widget.person?.id ?? const Uuid().v4(),
                name: name.trim(),
              )),
        child: const Text('Save'),
      ),
    ],
  );
}

/// Edits a private draft. System back or cancel never changes active alarms.
class _Editor extends ConsumerStatefulWidget {
  const _Editor(this.existing, this.owner);
  final Medicine? existing;
  final String? owner;
  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  late final Medicine? old = widget.existing;
  late final String id = old?.id ?? const Uuid().v4();
  late String owner =
      old?.owner ?? widget.owner ?? ref.read(household).people.first.id;
  late String name = old?.name ?? '',
      dose = old?.dose ?? '',
      notes = old?.notes ?? '';
  late DateTime start = old?.start ?? day(DateTime.now());
  late DateTime? end = old?.end;
  late Repeat repeat = old?.repeat ?? Repeat.daily;
  late List<int> times = [...?old?.times, if (old == null) 480];
  late int weekday = old?.weekday ?? start.weekday,
      first = old?.first ?? 1,
      second = old?.second ?? 15;
  late bool clamp = old?.clamp ?? true,
      active = old?.active ?? true,
      alarm = old?.alarm ?? true;
  bool busy = false;
  final form = GlobalKey<FormState>();

  Medicine get draft => Medicine(
    id: id,
    name: name.trim(),
    owner: owner,
    dose: dose.trim(),
    notes: notes.trim(),
    times: times.toList()..sort(),
    start: start,
    end: end,
    repeat: repeat,
    weekday: weekday,
    first: first,
    second: second,
    clamp: clamp,
    active: active,
    alarm: alarm,
  );

  Future<void> save({bool remove = false}) async {
    if (busy) return;
    final vm = ref.read(household.notifier);
    final m = draft;
    if (remove) {
      if (!await _confirm(context, 'Remove ${old!.name}?') || !mounted) return;
    } else {
      if (!form.currentState!.validate()) {
        _message(context, 'Enter a medicine name and dosage.');
        return;
      }
      if (times.toSet().length != times.length) {
        _message(context, 'Choose a different time for each dose.');
        return;
      }
      if (repeat == Repeat.twice && first == second) {
        _message(context, 'Select two different dates.');
        return;
      }
      if (m.preview(start).isEmpty) {
        _message(context, 'No matching day in this date range.');
        return;
      }
    }
    setState(() => busy = true);
    if (!remove && active) await vm.setting(alarm ? 'authorize' : 'notify');
    if (!mounted) return;
    final ok = await _persist(context, vm.medicine(m, remove: remove));
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => busy = false);
    }
  }

  Future<void> pick(bool last) async {
    final chosen = await showDatePicker(
      context: context,
      initialDate: last ? end ?? start : start,
      firstDate: last ? start : DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      if (last) {
        end = chosen;
      } else {
        start = chosen;
        if (end?.isBefore(start) ?? false) end = null;
      }
    });
  }

  Future<void> time(int i) async {
    final value = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(at(start, times[i])),
    );
    if (value != null && mounted) {
      setState(() => times[i] = value.hour * 60 + value.minute);
    }
  }

  Widget select<T>(
    String label,
    T value,
    Map<T, String> options,
    ValueChanged<T> change,
  ) {
    return DropdownButtonFormField<T>(
      key: ValueKey(label),
      isExpanded: true,
      initialValue: value,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final e in options.entries)
          DropdownMenuItem(
            value: e.key,
            child: Text(e.value, overflow: .ellipsis),
          ),
      ],
      onChanged: (v) {
        if (v != null) setState(() => change(v));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(household), c = context.color, d = context.dimens;
    final dates = {for (int i = 1; i <= 31; i++) i: 'Day $i'};
    final preview = draft
        .preview(day(DateTime.now()))
        .take(5)
        .map(shortDate.format);
    // A single scrollable form keeps the fields mounted during validation.
    return Scaffold(
      appBar: AppBar(title: Text(old == null ? _addMedicine : 'Edit medicine')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: d.limit),
            child: Form(
              key: form,
              child: ListView(
                padding: EdgeInsets.all(d.xl),
                children: [
                  Column(
                    crossAxisAlignment: .stretch,
                    children: [
                      select('Profile', owner, {
                        for (final p in s.people) p.id: p.name,
                      }, (v) => owner = v),
                      _gap(d.l),
                      TextFormField(
                        key: const ValueKey('medicine_name'),
                        initialValue: name,
                        textCapitalization: .words,
                        decoration: const InputDecoration(
                          labelText: 'Medicine name',
                          prefixIcon: Icon(Icons.medication_outlined),
                        ),
                        onChanged: (v) => name = v,
                        validator: (v) =>
                            v!.trim().isEmpty ? 'Enter a name' : null,
                      ),
                      _gap(d.l),
                      TextFormField(
                        key: const ValueKey('dose'),
                        initialValue: dose,
                        decoration: const InputDecoration(
                          labelText: 'Dosage',
                          hintText: 'Enter amount and units',
                        ),
                        onChanged: (v) => dose = v,
                        validator: (v) =>
                            v!.trim().isEmpty ? 'Enter dosage' : null,
                      ),
                      _gap(d.l),
                      TextFormField(
                        key: const ValueKey('notes'),
                        initialValue: notes,
                        decoration: const InputDecoration(
                          labelText: 'Instructions (optional)',
                        ),
                        onChanged: (v) => notes = v,
                      ),
                      _gap(d.xxl),
                      Text('Schedule', style: _title(c.ink, 22)),
                      _gap(d.l),
                      select('Repeat schedule', repeat, {
                        for (final r in Repeat.values) r: r.label,
                      }, (v) => repeat = v),
                      if (repeat == Repeat.weekly) ...[
                        _gap(d.l),
                        select('Weekday', weekday, {
                          for (int i = 1; i <= 7; i++)
                            i: DateFormat.EEEE().format(
                              DateTime(2026, 1, 4 + i),
                            ),
                        }, (v) => weekday = v),
                      ],
                      if (repeat == Repeat.twice ||
                          repeat == Repeat.monthly) ...[
                        _gap(d.l),
                        select('Day of month', first, dates, (v) => first = v),
                        if (repeat == Repeat.twice) ...[
                          _gap(d.l),
                          select(
                            'Second date',
                            second,
                            dates,
                            (v) => second = v,
                          ),
                        ],
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Use last day of shorter months'),
                          subtitle: Text(
                            clamp
                                ? 'Overlapping dates count once.'
                                : 'Unavailable dates will be skipped.',
                          ),
                          value: clamp,
                          onChanged: (v) => setState(() => clamp = v),
                        ),
                      ],
                      _gap(d.l),
                      _box(
                        context,
                        Column(
                          children: [
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Start date'),
                              subtitle: Text(DateFormat.yMMMd().format(start)),
                              trailing: const Icon(
                                Icons.calendar_today_outlined,
                              ),
                              onTap: () => pick(false),
                            ),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('End date'),
                              subtitle: Text(
                                end == null
                                    ? 'No end date'
                                    : DateFormat.yMMMd().format(end!),
                              ),
                              trailing: end == null
                                  ? const Icon(Icons.calendar_today_outlined)
                                  : IconButton(
                                      tooltip: 'Clear end date',
                                      onPressed: () =>
                                          setState(() => end = null),
                                      icon: const Icon(Icons.close),
                                    ),
                              onTap: () => pick(true),
                            ),
                          ],
                        ),
                      ),
                      _gap(d.xl),
                      Text(
                        'Times per day · ${times.length}',
                        style: _title(c.ink),
                      ),
                      _gap(d.s),
                      Wrap(
                        spacing: d.s,
                        runSpacing: d.xs,
                        children: [
                          for (int i = 0; i < times.length; i++)
                            InputChip(
                              key: ValueKey('time_$i'),
                              avatar: const Icon(Icons.schedule, size: 18),
                              label: Text(clock.format(at(start, times[i]))),
                              onPressed: () => time(i),
                              onDeleted: times.length == 1
                                  ? null
                                  : () => setState(() => times.removeAt(i)),
                            ),
                          ActionChip(
                            key: const ValueKey('add_time'),
                            avatar: const Icon(Icons.add),
                            label: const Text('Add time'),
                            onPressed: () async {
                              final t = await showTimePicker(
                                context: context,
                                initialTime: const TimeOfDay(
                                  hour: 20,
                                  minute: 0,
                                ),
                              );
                              if (t != null && mounted) {
                                setState(
                                  () => times.add(t.hour * 60 + t.minute),
                                );
                              }
                            },
                          ),
                        ],
                      ),
                      _gap(d.l),
                      _box(
                        context,
                        Column(
                          crossAxisAlignment: .start,
                          children: [
                            Text('Upcoming dates', style: _title(c.deep, 16)),
                            _gap(d.s),
                            Text(
                              preview.isEmpty
                                  ? 'No upcoming dates'
                                  : preview.join('   ·   '),
                            ),
                            _gap(d.s),
                            Text(
                              draft.times
                                  .map((t) => clock.format(at(start, t)))
                                  .join('   ·   '),
                              style: _title(c.teal, 15),
                            ),
                          ],
                        ),
                        tint: c.mint,
                      ),
                      SwitchListTile(
                        key: const ValueKey('alarm_mode'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Alarm mode'),
                        subtitle: Text(
                          alarm
                              ? 'Play a ringing alarm where the device allows it.'
                              : 'Use a standard notification.',
                        ),
                        value: alarm,
                        onChanged: (v) => setState(() => alarm = v),
                      ),
                      if (old != null)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Active schedule'),
                          value: active,
                          onChanged: (v) => setState(() => active = v),
                        ),
                      _gap(d.m),
                      FilledButton(
                        key: const ValueKey('save_medicine'),
                        onPressed: busy ? null : () => save(),
                        child: Text(old == null ? 'Save medicine' : _save),
                      ),
                      if (old != null)
                        TextButton(
                          onPressed: busy ? null : () => save(remove: true),
                          child: Text(
                            'Remove medicine',
                            style: TextStyle(color: c.danger),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Settings extends ConsumerWidget {
  const _Settings();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.dimens, c = context.color, status = ref.watch(readiness);
    final vm = ref.read(household.notifier);
    final android = Theme.of(context).platform == TargetPlatform.android;
    return Scaffold(
      appBar: AppBar(title: const Text(_alarms)),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.all(d.xl),
          children: [
            _box(
              context,
              Column(
                crossAxisAlignment: .start,
                children: [
                  Text('Reminder readiness', style: _title(c.ink)),
                  _gap(d.s),
                  Text(
                    status.isEmpty
                        ? 'No scheduling errors reported. Use a test alarm to check the sound.'
                        : status,
                  ),
                  _gap(d.s),
                  TextButton(
                    onPressed: vm.refresh,
                    child: const Text('Check again'),
                  ),
                ],
              ),
              tint: status.isEmpty ? c.mint : c.peach,
            ),
            _gap(d.l),
            Text(
              android
                  ? 'Allow full-screen alarms to wake the lock screen. Snooze repeats the alarm in five minutes. Stop silences it without recording a dose.'
                  : 'On iOS 26 or later, allow Alarms for ringing through Silent mode and Focus. Without alarm access, only a notification chime is available.',
            ),
            _gap(d.l),
            for (final e in {
              'authorize': 'Allow alarm reminders',
              'notify': 'Allow notifications',
              if (android) ...{
                'exact': 'Alarms & reminders',
                'fullscreen': 'Full-screen alarms',
                'dnd': 'Do Not Disturb settings',
                'sound': 'Sound & volume',
              },
              'settings': 'App settings',
            }.entries)
              ListTile(
                key: ValueKey(e.key),
                title: Text(e.value),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final msg = await vm.setting(e.key);
                  if (context.mounted) {
                    _message(context, msg);
                    vm.refresh();
                  }
                },
              ),
            _gap(d.l),
            FilledButton.icon(
              key: const ValueKey('test_alarm'),
              onPressed: () async {
                // First-run tests need visible Stop controls before Android
                // starts a player. iOS requests AlarmKit access in its host.
                if (android) {
                  final access = await vm.setting('authorize');
                  if (!context.mounted) return;
                  if (access.isNotEmpty) {
                    _message(context, access);
                    return;
                  }
                }
                final msg = await vm.setting('test');
                if (context.mounted) _message(context, msg);
              },
              icon: const Icon(Icons.alarm),
              label: const Text('Test alarm in 10 seconds'),
            ),
          ],
        ),
      ),
    );
  }
}
