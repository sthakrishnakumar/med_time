part of 'main.dart';

// TODO: Include alarm detail copy in the generated localization resources.
const _alarmDetails = 'Medicine reminder';
const _testDetails = 'Test alarm';

/// Resolve the timestamp only after the private household is loaded. The OS
/// notification never needs to carry the profile name, medicine or dosage.
class _AlarmDetails extends ConsumerWidget {
  const _AlarmDetails(this.event);
  final int event;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plan = ref.watch(household);
    final d = context.dimens, c = context.color;
    final instant = DateTime.fromMillisecondsSinceEpoch(event.abs());
    final test = event < 0;
    final doses = test ? <Dose>[] : plan.alarmDoses(instant);
    return Scaffold(
      appBar: AppBar(title: Text(test ? _testDetails : _alarmDetails)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: d.limit),
            child: ListView(
              padding: EdgeInsets.all(d.xl),
              children: [
                _box(
                  context,
                  Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: c.teal,
                        child: Icon(Icons.alarm_rounded, color: c.paper),
                      ),
                      _gap(d.l),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: .start,
                          children: [
                            Text(
                              clock.format(instant),
                              style: _title(c.deep, 26),
                            ),
                            Text(
                              shortDate.format(instant),
                              style: TextStyle(color: c.muted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  tint: c.mint,
                ),
                _gap(d.xl),
                if (test)
                  const Text(
                    'This was a sound test. No medicine was scheduled by this alarm.',
                  )
                else if (doses.isEmpty)
                  const Text(
                    'No matching dose remains at this time. Check your current schedule.',
                  )
                else
                  for (final dose in doses) ...[
                    _DoseCard(
                      dose,
                      plan.who(dose.med.owner),
                      false,
                      key: ValueKey('alarm_${dose.key}'),
                    ),
                    _gap(d.m),
                  ],
                _gap(d.l),
                FilledButton(
                  key: const ValueKey('alarm_details_done'),
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Done'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
