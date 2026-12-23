part of 'main.dart';

class _Dashboard extends StatelessWidget {
  const _Dashboard({
    required this.plan,
    required this.date,
    required this.today,
    required this.filter,
    required this.onDay,
    required this.onAdd,
    required this.onProfile,
    required this.onAlarm,
    required this.status,
  });
  final Plan plan;
  final DateTime date, today;
  final String? filter;
  final ValueChanged<DateTime> onDay;
  final VoidCallback onAdd, onProfile, onAlarm;
  final String status;

  @override
  Widget build(BuildContext context) {
    final c = context.color, d = context.dimens;
    final days = List.generate(7, (i) => day(date, i + 1 - date.weekday));
    final empty = plan.meds.isEmpty;
    final doses = plan.doses(date, filter);
    // A snooze past midnight belongs to yesterday's original occurrence but
    // must also be actionable on today's screen until acknowledged.
    if (date == today) {
      doses.insertAll(
        0,
        plan
            .doses(day(date, -1), filter)
            .where((a) => a.status == 'Snoozed' && day(a.fire) == date),
      );
    }
    final count = doses.where((a) => a.status == 'Taken').length;
    final now = DateTime.now();
    final pending = doses.where(
      (a) => a.status == null || a.status == 'Snoozed',
    );
    final next = pending.where((a) => !a.fire.isBefore(now)).firstOrNull;
    final remaining = next != null
        ? 'Next dose · ${clock.format(next.fire)}'
        : pending.isNotEmpty
        ? 'Overdue · ${clock.format(pending.first.fire)}'
        : 'No pending doses';
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [c.deep, c.teal],
              begin: .bottomLeft,
              end: .topRight,
            ),
            borderRadius: BorderRadius.circular(d.xxl),
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final art = box.maxWidth * .42;
              return Stack(
                alignment: Alignment.centerRight,
                children: [
                  Positioned(
                    right: 0,
                    child: CustomPaint(
                      painter: _Bottle(c),
                      size: Size(art, art * .94),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(d.xl, d.xxl, art, d.xxl),
                    child: Column(
                      crossAxisAlignment: .start,
                      children: [
                        Text(
                          empty ? 'WELCOME' : 'DAILY PROGRESS',
                          style: TextStyle(
                            color: c.aqua,
                            fontSize: 11,
                            fontWeight: .w800,
                            letterSpacing: 1.4,
                          ),
                        ),
                        _gap(d.s),
                        Text(
                          empty
                              ? 'Your medicine\nroutine'
                              : doses.isEmpty
                              ? 'A clear day'
                              : '$count of ${doses.length} taken',
                          style: _title(c.paper, 25).copyWith(height: 1.12),
                        ),
                        _gap(d.m),
                        if (!empty && doses.isNotEmpty) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(d.s),
                            child: LinearProgressIndicator(
                              minHeight: d.s,
                              value: count / doses.length,
                              backgroundColor: c.paper.withValues(alpha: .19),
                              color: c.aqua,
                            ),
                          ),
                          _gap(d.m),
                        ],
                        Text(
                          empty
                              ? 'Set reminders for you and your family.'
                              : remaining,
                          style: TextStyle(
                            fontSize: 14,
                            color: c.mint,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        if (status.isNotEmpty && !empty) ...[
          _gap(d.m),
          _box(
            context,
            ListTile(
              key: const ValueKey('alert_status'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.info_outline),
              title: Text(status),
              trailing: const Icon(Icons.chevron_right),
              onTap: onAlarm,
            ),
            tint: c.peach,
          ),
        ],
        _gap(d.l),
        Row(
          children: [
            Expanded(
              child: InkWell(
                key: const ValueKey('month'),
                onTap: () async {
                  final v = await showDatePicker(
                    context: context,
                    initialDate: date,
                    firstDate: DateTime(1900),
                    lastDate: DateTime(2200),
                  );
                  if (v != null) onDay(v);
                },
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        DateFormat.yMMMM().format(date),
                        style: _title(c.ink, 19),
                      ),
                    ),
                    const Icon(Icons.keyboard_arrow_down_rounded),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: 'Previous week',
              onPressed: () => onDay(day(date, -7)),
              icon: const Icon(Icons.chevron_left),
            ),
            IconButton(
              tooltip: 'Next week',
              onPressed: () => onDay(day(date, 7)),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        _gap(d.s),
        Row(
          children: [
            for (final dt in days)
              Expanded(
                child: Semantics(
                  selected: dt == date,
                  button: true,
                  label: shortDate.format(dt),
                  child: InkWell(
                    key: ValueKey('day_${dt.weekday}'),
                    onTap: () => onDay(dt),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      margin: EdgeInsets.symmetric(horizontal: d.xs / 2),
                      padding: EdgeInsets.symmetric(vertical: d.m),
                      decoration: BoxDecoration(
                        color: dt == date
                            ? c.teal
                            : dt == today
                            ? c.mint
                            : c.paper,
                        borderRadius: BorderRadius.circular(d.l),
                      ),
                      child: Column(
                        children: [
                          FittedBox(
                            child: Text(
                              DateFormat.E().format(dt),
                              style: TextStyle(
                                color: dt == date ? c.paper : c.muted,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          _gap(d.xs),
                          FittedBox(
                            child: Text(
                              '${dt.day}',
                              style: _title(dt == date ? c.paper : c.ink, 17),
                            ),
                          ),
                          _gap(d.xs),
                          SizedBox.square(
                            dimension: d.xs,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: plan.doses(dt, filter).isEmpty
                                    ? null
                                    : dt == date
                                    ? c.aqua
                                    : c.teal,
                                shape: .circle,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        _gap(d.xxl),
        Row(
          children: [
            Expanded(
              child: Text(
                date == today ? 'Today’s schedule' : shortDate.format(date),
                style: _title(c.ink, 21),
              ),
            ),
            if (date != today)
              TextButton(
                onPressed: () => onDay(today),
                child: const Text('Today'),
              ),
          ],
        ),
        _gap(d.m),
        if (empty) ...[
          _box(
            context,
            Column(
              crossAxisAlignment: .stretch,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: c.peach,
                      child: Icon(Icons.add_alarm_rounded, color: c.danger),
                    ),
                    _gap(d.m),
                    Expanded(
                      child: Text(
                        'Set your first reminder',
                        style: _title(c.ink, 17),
                      ),
                    ),
                  ],
                ),
                _gap(d.l),
                FilledButton.icon(
                  key: const ValueKey('start'),
                  onPressed: onAdd,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text(_addMedicine),
                ),
              ],
            ),
          ),
          _gap(d.m),
          TextButton.icon(
            onPressed: onProfile,
            icon: const Icon(Icons.person_add_alt_rounded),
            label: const Text('Add a family member'),
          ),
        ] else if (doses.isEmpty)
          _empty(context, 'No doses scheduled', _addMedicine, onAdd),
        for (final a in doses) ...[
          _DoseCard(
            a,
            plan.who(a.med.owner),
            date.isAfter(today),
            key: ValueKey(a.key),
          ),
          _gap(d.m),
        ],
      ],
    );
  }
}

class _DoseCard extends ConsumerWidget {
  const _DoseCard(this.dose, this.person, this.future, {super.key});
  final Dose dose;
  final String person;
  final bool future;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.color, d = context.dimens, a = dose;
    final done = a.status == 'Taken' || a.status == 'Skipped';
    final late = !done && a.fire.isBefore(DateTime.now());
    void action(String? status, [int minutes = 5]) {
      _persist(
        context,
        ref.read(household.notifier).record(a, status, minutes: minutes),
      );
    }

    return _box(
      context,
      Column(
        crossAxisAlignment: .stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: done ? c.mint : c.lavender,
                child: Icon(
                  done ? Icons.check_rounded : Icons.medication_outlined,
                  color: done ? c.teal : c.violet,
                ),
              ),
              _gap(d.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: .start,
                  children: [
                    Text(
                      '${clock.format(a.fire)}  ·  $person',
                      style: _title(c.teal, 14),
                    ),
                    Text(a.med.name, style: _title(c.ink, 19)),
                    Text(a.med.dose, style: TextStyle(color: c.muted)),
                    if (a.med.notes.isNotEmpty) Text(a.med.notes),
                  ],
                ),
              ),
            ],
          ),
          if (!future) ...[
            _gap(d.s),
            Wrap(
              alignment: .spaceBetween,
              crossAxisAlignment: .center,
              children: [
                if (done) ...[
                  Text(a.status!, style: _title(c.teal, 15)),
                  TextButton(
                    onPressed: () => action(null),
                    child: const Text('Undo'),
                  ),
                ] else ...[
                  if (late || a.status != null)
                    Text(
                      late ? 'Overdue' : 'Snoozed',
                      style: _title(late ? c.danger : c.muted, 14),
                    ),
                  TextButton.icon(
                    key: ValueKey('taken_${a.key}'),
                    onPressed: () => action('Taken'),
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('Taken'),
                  ),
                  PopupMenuButton<int>(
                    key: ValueKey('more_${a.key}'),
                    tooltip: 'Snooze or skip',
                    onSelected: (n) =>
                        n == 0 ? action('Skipped') : action('Snoozed', n),
                    itemBuilder: (_) => [
                      if (day(a.fire) == day(DateTime.now()))
                        for (final n in [5, 10, 15, 30])
                          PopupMenuItem(value: n, child: Text('Snooze $n min')),
                      const PopupMenuItem(value: 0, child: Text('Skip dose')),
                    ],
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}
