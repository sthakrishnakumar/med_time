part of 'main.dart';

// TODO: Move backup copy into the generated localization resources.
const _backupTitle = 'Backup & restore';
const _exportTitle = 'Export backup';
const _importTitle = 'Import backup';
const _privacy =
    'The JSON file includes names and medicine details. It is unencrypted. Save it in a private location.';
const _invalidFile = 'Invalid MedTime backup. Your data is unchanged.';
const _sizeError = 'MedTime supports backup files up to 16 MB.';

/// Full-household backup ignores the currently selected profile filter.
class _Backups extends ConsumerStatefulWidget {
  const _Backups();

  @override
  ConsumerState<_Backups> createState() => _BackupState();
}

class _BackupState extends ConsumerState<_Backups> {
  bool busy = false;

  /// This is the only destructive action. Show the counts of both snapshots
  /// so that a valid but empty export is recognizable before replacing data.
  ///
  /// Closing the dialog with Back or a tap outside resolves to false. Only
  /// the explicit replacement button authorizes the subsequent write.
  Future<bool> confirm(Backup candidate) async {
    final current = ref.read(household);
    final c = context.color, d = context.dimens;
    final stamp = DateFormat.yMMMd().add_jm().format(
      candidate.created.toLocal(),
    );
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            title: const Text('Replace all data?'),
            content: Column(
              crossAxisAlignment: .stretch,
              children: [
                Text('Backup from $stamp', style: _title(c.teal, 16)),
                _gap(d.s),
                Text(_summary(candidate.plan)),
                _gap(d.l),
                Text('Currently on this phone', style: _title(c.ink, 16)),
                _gap(d.s),
                Text(_summary(current)),
                _gap(d.l),
                const Text(
                  'Importing replaces every profile, medicine and dose record on this phone. Export your current data first to keep a copy.',
                ),
              ],
            ),
            actions: [
              TextButton(
                key: const ValueKey('cancel_restore'),
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('confirm_restore'),
                style: FilledButton.styleFrom(backgroundColor: c.danger),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Replace all data'),
              ),
            ],
          ),
        ) ??
        false;
  }

  /// Keep one transfer active while the system picker or preview is open.
  /// Both actions share the busy flag because each native host holds a single
  /// pending picker callback. The finally block also covers cancellation.
  ///
  /// The picker and confirmation dialog can each outlive this route. Check
  /// the widget lifetime after both waits before starting a destructive write.
  Future<void> transfer({required bool importing}) async {
    if (busy) return;
    setState(() => busy = true);
    final vm = ref.read(household.notifier);
    try {
      if (!importing) {
        if (await vm.exportBackup() && mounted) {
          _message(context, 'Backup exported.');
        }
        return;
      }
      final candidate = await vm.previewBackup();
      if (!mounted ||
          candidate == null ||
          !await confirm(candidate) ||
          !mounted) {
        return;
      }
      // Commit the exact snapshot the user reviewed. Opening the file again
      // could pick up a newer version from a syncing document provider.
      await vm.restore(candidate);
      if (mounted) Navigator.pop(context, true);
    } on FormatException catch (error) {
      // Parser errors can include the original file contents. Show only
      // predefined messages so personal details stay out of the snackbar.
      if (mounted) {
        _message(context, switch (error.message) {
          'version' => 'Unsupported backup version. Your data is unchanged.',
          'too_large' => _sizeError,
          _ => _invalidFile,
        });
      }
    } on MissingPluginException {
      // Flutter can hot reload this screen into an older app binary. The
      // document picker is registered by native code during engine startup.
      // This failure happens before a file can be selected or written.
      if (mounted) {
        _message(
          context,
          'File picker unavailable. Install the latest build of MedTime and reopen it.',
        );
      }
    } on PlatformException catch (error) {
      if (mounted) {
        _message(
          context,
          error.code == 'too_large'
              ? _sizeError
              : 'Could not access this file. Choose another location and try again.',
        );
      }
    } catch (_) {
      if (mounted) {
        _message(
          context,
          importing
              ? 'Import failed. Your data is unchanged.'
              : 'Could not export the backup. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = ref.watch(household), d = context.dimens, c = context.color;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text(_backupTitle)),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: d.limit),
              child: ListView(
                padding: EdgeInsets.all(d.xl),
                children: [
                  _box(
                    context,
                    Column(
                      crossAxisAlignment: .start,
                      children: [
                        Icon(
                          Icons.folder_copy_outlined,
                          color: c.teal,
                          size: d.lg,
                        ),
                        _gap(d.m),
                        Text('All profiles', style: _title(c.deep, 21)),
                        _gap(d.s),
                        Text(_summary(plan)),
                      ],
                    ),
                    tint: c.mint,
                  ),
                  _gap(d.xl),
                  _box(
                    context,
                    Column(
                      crossAxisAlignment: .stretch,
                      children: [
                        Text('Save a copy', style: _title(c.ink)),
                        _gap(d.s),
                        const Text(_privacy),
                        _gap(d.l),
                        FilledButton.icon(
                          key: const ValueKey('export_backup'),
                          onPressed: busy
                              ? null
                              : () => transfer(importing: false),
                          icon: const Icon(Icons.file_download_outlined),
                          label: const Text(_exportTitle),
                        ),
                      ],
                    ),
                  ),
                  _gap(d.l),
                  _box(
                    context,
                    Column(
                      crossAxisAlignment: .stretch,
                      children: [
                        Text('Restore from a file', style: _title(c.ink)),
                        _gap(d.s),
                        const Text(
                          'Choose a MedTime JSON backup. Review it before replacing your data. Reminders will be scheduled again on this phone.',
                        ),
                        _gap(d.l),
                        OutlinedButton.icon(
                          key: const ValueKey('import_backup'),
                          onPressed: busy
                              ? null
                              : () => transfer(importing: true),
                          icon: const Icon(Icons.file_upload_outlined),
                          label: const Text(_importTitle),
                        ),
                      ],
                    ),
                  ),
                  if (busy) ...[_gap(d.xl), const LinearProgressIndicator()],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Count stored entries, including paused schedules and historical actions
/// for deleted medicines. These totals describe what a restore will replace.
String _summary(Plan p) {
  String count(int n, String label) => '$n $label${n == 1 ? '' : 's'}';
  return [
    count(p.people.length, 'profile'),
    count(p.meds.length, 'medicine'),
    count(p.log.length, 'dose record'),
  ].join(' · ');
}
