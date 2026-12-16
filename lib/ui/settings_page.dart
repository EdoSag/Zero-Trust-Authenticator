import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:zero_trust_core/zero_trust_core.dart';

import '../app/authenticator_settings.dart';
import '../data/accounts_store.dart';
import '../l10n/l10n.dart';
import '../platform/clock_check.dart';
import '../platform/device_bridge.dart';
import 'adding.dart';
import 'common.dart';
import 'groups_page.dart';
import 'import_page.dart';
import 'trash_page.dart';

/// The shared Zero-Trust settings screen, with the Authenticator's own rows.
class AuthenticatorSettingsPage extends ConsumerWidget {
  const AuthenticatorSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return ZtSettingsPage(
      showSyncStatus: true,
      onSignedOut: () => Navigator.of(context).popUntil((r) => r.isFirst),
      privacyPolicyUrl: Uri.parse('https://zerotrust.bz/privacy'),
      termsUrl: Uri.parse('https://zerotrust.bz/terms'),
      supportUrl: Uri.parse('https://zerotrust.bz/support'),
      // "Export my data": every account as readable files, after a warning
      // and the fingerprint or password. For leaving, not for backups.
      onDataExported: (file, _) =>
          ref.read(vaultControllerProvider.notifier).whileShowingSystemUi(
                () => SharePlus.instance.share(
                  ShareParams(files: [XFile(file.path)]),
                ),
              ),
      // The app's own rows stay on the settings home under the app's name,
      // as before, and search finds them.
      groups: [
        ZtSettingsGroup(
          id: 'authenticator',
          icon: Icons.pin_outlined,
          title: l.appTitle,
          inline: true,
          rows: [
            ZtSettingsRow(
              title: l.hideCodes,
              subtitle: l.hideCodesHint,
              child: const HideCodesRow(),
            ),
            ZtSettingsRow(
              title: l.clearClipboard,
              child: const ClearClipboardRow(),
            ),
            // Hides itself on a phone without autofill, so search leaves
            // it out.
            const ZtSettingsRow.plain(AutofillSettingRow()),
            ZtSettingsRow(
              title: l.groups,
              subtitle: l.groupsHint,
              child: const GroupsRow(),
            ),
            ZtSettingsRow(
              title: l.checkClock,
              subtitle: l.checkClockHint,
              child: const ClockCheckRow(),
            ),
            ZtSettingsRow(title: l.trash, child: const TrashRow()),
          ],
        ),
      ],
      backupRows: [
        ZtSettingsRow(
          title: l.exportTitle,
          subtitle: l.exportHint,
          child: const ExportBackupRow(),
        ),
        ZtSettingsRow(
          title: l.importTitle,
          subtitle: l.importHint,
          child: const ImportRow(),
        ),
      ],
    );
  }
}

/// The Authenticator's own rows, in the order the settings home shows
/// them: hide codes, clear the clipboard, codes in other apps (autofill),
/// groups, the clock check, trash.
class AppSettingsRows extends StatelessWidget {
  const AppSettingsRows({super.key});

  @override
  Widget build(BuildContext context) => const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          HideCodesRow(),
          ClearClipboardRow(),
          AutofillSettingRow(),
          GroupsRow(),
          ClockCheckRow(),
          TrashRow(),
        ],
      );
}

/// Codes show as dots until one is tapped.
class HideCodesRow extends ConsumerWidget {
  const HideCodesRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final settings = ref.watch(authenticatorSettingsProvider);
    return SwitchListTile(
      key: const Key('setting-hide-codes'),
      secondary: const Icon(Icons.visibility_off_outlined),
      title: Text(l.hideCodes),
      subtitle: Text(l.hideCodesHint),
      value: settings.hideCodes,
      onChanged: (on) =>
          ref.read(authenticatorSettingsProvider.notifier).setHideCodes(on),
    );
  }
}

/// How soon a copied code is cleared from the clipboard.
class ClearClipboardRow extends ConsumerWidget {
  const ClearClipboardRow({super.key});

  Future<void> _pickClipboard(BuildContext context, WidgetRef ref) async {
    final l = context.l10n;
    final current = ref.read(authenticatorSettingsProvider).clipboardSeconds;
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(l.clearClipboard),
        children: [
          for (final s in AuthenticatorSettings.clipboardChoices)
            ListTile(
              leading: Icon(
                s == current
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              title: Text(s == 0 ? l.never : l.afterSeconds(s)),
              onTap: () => Navigator.pop(ctx, s),
            ),
        ],
      ),
    );
    if (picked != null) {
      await ref
          .read(authenticatorSettingsProvider.notifier)
          .setClipboardSeconds(picked);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final seconds = ref.watch(authenticatorSettingsProvider).clipboardSeconds;
    return ListTile(
      key: const Key('setting-clipboard'),
      leading: const Icon(Icons.content_paste_off_outlined),
      title: Text(l.clearClipboard),
      subtitle: Text(seconds == 0 ? l.never : l.afterSeconds(seconds)),
      onTap: () => _pickClipboard(context, ref),
    );
  }
}

/// The groups the accounts are sorted into.
class GroupsRow extends ConsumerWidget {
  const GroupsRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final groups = ref.watch(groupsProvider).value?.length ?? 0;
    return ListTile(
      key: const Key('setting-groups'),
      leading: const Icon(Icons.folder_outlined),
      title: Text(l.groups),
      subtitle: Text(groups == 0 ? l.groupsHint : l.groupsCount(groups)),
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const GroupsPage())),
    );
  }
}

/// The accounts put in the trash.
class TrashRow extends ConsumerWidget {
  const TrashRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final trashed = ref.watch(trashedAccountsProvider).length;
    return ListTile(
      key: const Key('setting-trash'),
      leading: const Icon(Icons.delete_outline),
      title: Text(l.trash),
      subtitle: Text(trashed == 0 ? l.trashEmpty : l.trashCount(trashed)),
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const TrashPage())),
    );
  }
}

/// The switch that makes ZT Authenticator the phone's autofill app, so
/// Android offers a code on fields that ask for one. Android owns the
/// choice: turning it on opens Android's screen, and the switch shows what
/// Android says once the app is back in front. Not shown on a phone
/// without autofill.
class AutofillSettingRow extends ConsumerStatefulWidget {
  const AutofillSettingRow({super.key});

  @override
  ConsumerState<AutofillSettingRow> createState() => _AutofillSettingRowState();
}

class _AutofillSettingRowState extends ConsumerState<AutofillSettingRow> {
  AutofillState _state = AutofillState.unsupported;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Back from Android's screen: see what was chosen there.
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    _refresh();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    AutofillState state;
    try {
      state = await ref.read(deviceBridgeProvider).autofillState();
    } on Object {
      state = AutofillState.unsupported;
    }
    if (mounted) setState(() => _state = state);
  }

  Future<void> _set(bool on) async {
    final unavailable = context.l10n.autofillUnavailable;
    try {
      await ref.read(deviceBridgeProvider).setAutofill(on);
    } on Object {
      if (mounted) showSnack(context, unavailable);
    }
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    if (!_state.supported) return const SizedBox.shrink();
    final l = context.l10n;
    return SwitchListTile(
      key: const Key('setting-autofill'),
      secondary: const Icon(Icons.password_outlined),
      title: Text(l.autofillTitle),
      subtitle: Text(_state.enabled ? l.autofillOnHint : l.autofillOffHint),
      value: _state.enabled,
      onChanged: _set,
    );
  }
}

/// "Check this phone's clock": codes are made from the time, so a clock
/// that is off is the usual reason a service refuses a code that looks
/// right.
class ClockCheckRow extends ConsumerStatefulWidget {
  const ClockCheckRow({super.key});

  @override
  ConsumerState<ClockCheckRow> createState() => _ClockCheckRowState();
}

class _ClockCheckRowState extends ConsumerState<ClockCheckRow> {
  bool _checking = false;

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    Duration? offset;
    try {
      offset = await ref.read(clockCheckProvider)();
    } on Object {
      offset = null;
    }
    if (!mounted) return;
    setState(() => _checking = false);
    final l = context.l10n;
    final String message;
    if (offset == null) {
      message = l.clockUnknown;
    } else if (offset.abs() < clockTolerance) {
      message = l.clockRight;
    } else {
      message = l.clockOff(offset.abs().inSeconds);
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('clock-result'),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.ok)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListTile(
      key: const Key('setting-clock'),
      leading: const Icon(Icons.schedule),
      title: Text(l.checkClock),
      subtitle: Text(l.checkClockHint),
      trailing: _checking
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
      onTap: _check,
    );
  }
}

/// The Authenticator's rows under Backup, in the order the Backup page
/// shows them: its own encrypted backup file, and import from other
/// authenticator apps.
class BackupSettingsRows extends StatelessWidget {
  const BackupSettingsRows({super.key});

  @override
  Widget build(BuildContext context) => const Column(
        mainAxisSize: MainAxisSize.min,
        children: [ExportBackupRow(), ImportRow()],
      );
}

/// The Authenticator's own encrypted backup file.
class ExportBackupRow extends ConsumerWidget {
  const ExportBackupRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return ListTile(
      key: const Key('setting-export'),
      leading: const Icon(Icons.lock_outline),
      title: Text(l.exportTitle),
      subtitle: Text(l.exportHint),
      onTap: () => exportBackup(context, ref),
    );
  }
}

/// Import from other authenticator apps.
class ImportRow extends StatelessWidget {
  const ImportRow({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListTile(
      key: const Key('setting-import'),
      leading: const Icon(Icons.move_down_outlined),
      title: Text(l.importTitle),
      subtitle: Text(l.importHint),
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const ImportPage())),
    );
  }
}
