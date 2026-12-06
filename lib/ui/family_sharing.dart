import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:zero_trust_core/zero_trust_core.dart';

import '../data/family_codes.dart';
import '../l10n/l10n.dart';
import '../model/account.dart';
import 'common.dart';

String _title(BuildContext context, Account account) =>
    account.title.isEmpty ? context.l10n.unnamedAccount : account.title;

String _circleName(BuildContext context, String name) =>
    name.isEmpty ? context.l10n.familyCircleUnnamed : name;

/// The circle's name for a header or a message, "Family circle" until ZT
/// Family has given it one.
String familyCircleName(BuildContext context, FamilyOrigin origin) =>
    _circleName(context, origin.circleName);

/// "Shared by Dana", or without the name when they left the circle.
String sharedByText(BuildContext context, FamilyOrigin origin) =>
    origin.sharedByName.isEmpty
    ? context.l10n.sharedByMember
    : context.l10n.sharedByName(origin.sharedByName);

/// Asks, then shares [account] with a family circle. With no circle on the
/// account it says where one is made instead.
Future<void> shareWithFamily(
  BuildContext context,
  WidgetRef ref,
  Account account,
) async {
  final l = context.l10n;
  if (!account.timeBased) {
    showSnack(context, l.cantShareCounter);
    return;
  }
  final List<FamilyCircle> circles;
  try {
    circles = await ref.read(familyCirclesProvider.future);
  } on Object {
    if (context.mounted) showSnack(context, l.couldNotShare);
    return;
  }
  if (!context.mounted) return;
  if (circles.isEmpty) {
    await _explainNoCircle(context, local: ref.read(ztLocalVaultOpenProvider));
    return;
  }
  final circle = await showDialog<FamilyCircle>(
    context: context,
    builder: (_) => _ShareDialog(account: account, circles: circles),
  );
  if (circle == null || !context.mounted) return;
  try {
    await ref.read(familyCodesProvider).share(account, circle.spaceId);
  } on Object {
    if (context.mounted) showSnack(context, l.couldNotShare);
    return;
  }
  if (context.mounted) {
    showSnack(context, l.sharedWith(_circleName(context, circle.name)));
  }
}

Future<void> _explainNoCircle(BuildContext context, {required bool local}) {
  final l = context.l10n;
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('no-family-circle'),
      title: Text(l.noFamilyTitle),
      content: Text(local ? l.noFamilyLocalBody : l.noFamilyBody),
      actions: [
        if (!local)
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              launchUrl(
                ZtSuite.family.installUrl,
                mode: LaunchMode.externalApplication,
              ).ignore();
            },
            child: Text(l.getFamilyApp),
          ),
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.ok)),
      ],
    ),
  );
}

/// Says who will see the code, lets the user pick the circle when there
/// are several, and pops the one to share with.
class _ShareDialog extends StatefulWidget {
  const _ShareDialog({required this.account, required this.circles});

  final Account account;
  final List<FamilyCircle> circles;

  @override
  State<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<_ShareDialog> {
  late FamilyCircle _circle = widget.circles.first;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final names = [
      for (final n in _circle.memberNames)
        if (n.trim().isNotEmpty) n.trim(),
    ];
    return AlertDialog(
      key: const Key('share-family-dialog'),
      title: Text(l.shareFamilyTitle(_title(context, widget.account))),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.circles.length > 1) ...[
              Text(l.shareFamilyPick, style: theme.textTheme.labelLarge),
              RadioGroup<String>(
                groupValue: _circle.spaceId,
                onChanged: (id) => setState(
                  () => _circle = widget.circles.firstWhere(
                    (c) => c.spaceId == id,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final c in widget.circles)
                      RadioListTile<String>(
                        key: Key('share-circle-${c.spaceId}'),
                        value: c.spaceId,
                        contentPadding: EdgeInsets.zero,
                        title: Text(_circleName(context, c.name)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
            Text(l.shareFamilyBody(_circleName(context, _circle.name))),
            if (names.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                l.shareFamilyMembers(names.join(', ')),
                key: const Key('share-family-members'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        TextButton(
          key: const Key('share-family-confirm'),
          onPressed: () => Navigator.pop(context, _circle),
          child: Text(l.share),
        ),
      ],
    );
  }
}

/// Asks, then takes one of this account's own accounts out of the family
/// circle.
Future<void> stopSharingWithFamily(
  BuildContext context,
  WidgetRef ref,
  Account account,
) async {
  final l = context.l10n;
  final ok = await confirm(
    context,
    title: l.stopSharingTitle(_title(context, account)),
    body: l.stopSharingBody,
    action: l.stopSharing,
    destructive: true,
  );
  if (!ok || !context.mounted) return;
  try {
    await ref.read(familyCodesProvider).stopSharing(account.id);
  } on Object {
    if (context.mounted) showSnack(context, l.couldNotShare);
    return;
  }
  if (context.mounted) showSnack(context, l.stoppedSharing);
}

/// The sheet behind a long press on a family code: who shared it and
/// where, and, for the person who shared it or an owner of the circle, the
/// way to remove it.
void openFamilyCodeMenu(BuildContext context, WidgetRef ref, Account code) {
  final origin = code.family;
  if (origin == null) return;
  final l = context.l10n;
  final circles =
      ref.read(familyCirclesProvider).value ?? const <FamilyCircle>[];
  final mayRemove =
      origin.sharedBy == ref.read(familyMyUserIdProvider) ||
      circles.any((c) => c.spaceId == origin.spaceId && c.isAdmin);
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: AccountAvatar(code),
              title: Text(_title(context, code)),
              subtitle: code.subtitle.isEmpty ? null : Text(code.subtitle),
            ),
            const Divider(height: 1),
            ListTile(
              key: const Key('family-code-origin'),
              leading: const Icon(Icons.family_restroom),
              title: Text(sharedByText(context, origin)),
              subtitle: Text(familyCircleName(context, origin)),
            ),
            if (mayRemove)
              ListTile(
                key: const Key('menu-remove-family'),
                leading: const Icon(Icons.person_remove_outlined),
                title: Text(l.removeFromFamily),
                onTap: () async {
                  Navigator.pop(sheet);
                  final ok = await confirm(
                    context,
                    title: l.removeFromFamilyTitle(_title(context, code)),
                    body: l.removeFromFamilyBody,
                    action: l.remove,
                    destructive: true,
                  );
                  if (!ok) return;
                  try {
                    await ref
                        .read(familyCodesProvider)
                        .stopSharing(code.id, spaceId: origin.spaceId);
                  } on Object {
                    if (context.mounted) showSnack(context, l.couldNotShare);
                  }
                },
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Text(
                  l.familyCodeWhoRemoves,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
