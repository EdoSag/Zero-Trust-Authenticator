import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zero_trust_core/zero_trust_core.dart';

import '../model/account.dart';
import 'accounts_store.dart';

/// Codes shared with a family circle (AU5).
///
/// The family circle ZT Family manages is every app's family space (S-10).
/// An account shared with it stays in its owner's own list, and a copy of
/// what makes its codes lives in the circle as the item
/// `authenticator/account/<account id>` with kind `authenticator.account`,
/// sealed with the circle's key like everything else there. Every member's
/// ZT Authenticator shows that copy under the circle's name and makes the
/// same codes from it. Members and invites stay in ZT Family.
///
/// Only what makes the codes and says where they belong is shared: the
/// name, the key, its settings and the apps and sites the code is for. The
/// owner's note, recovery codes, group, pin and order stay their own.
const familyCodeKind = 'authenticator.account';

const _itemPrefix = 'authenticator/account/';

/// The circle item of the account [accountId].
String familyCodeItemId(String accountId) =>
    ZtFamilySpace.itemId('authenticator', 'account', accountId);

/// Whether [account] can be shared: codes made from a counter move on with
/// every use, so two phones would soon disagree.
bool canShareWithFamily(Account account) =>
    account.timeBased && !account.trashed && account.family == null;

/// The fields of [account] that go to the circle.
Map<String, Object?> _sharedFields(Account account) => {
  'issuer': account.issuer,
  'name': account.name,
  'secret': account.secret,
  'type': account.type.name,
  'algorithm': account.algorithm.name,
  'digits': account.digits,
  'period': account.period,
  'packages': account.packages,
  'domains': account.domains,
};

/// [account] as an item of the circle, shared by the member [sharedBy],
/// with the summary ZT Family's hub reads (the name only, never a code).
Map<String, Object?> familyCodeJson(
  Account account, {
  required String sharedBy,
}) => ZtFamilySummary(
  title: account.title.isEmpty ? account.name : account.title,
  kind: familyCodeKind,
).addTo({..._sharedFields(account), 'kind': familyCodeKind, 'by': sharedBy});

/// Whether the circle's copy [json] already says what [account] says now.
bool familyCodeUpToDate(Map<String, Object?> json, Account account) {
  final now = _sharedFields(account);
  return now.entries.every((e) => _same(json[e.key], e.value));
}

bool _same(Object? a, Object? b) =>
    a is List && b is List ? listEquals(a, b) : a == b;

/// One family circle and the codes shared with it.
@immutable
class FamilyCircle {
  const FamilyCircle({
    required this.spaceId,
    this.name = '',
    this.isAdmin = false,
    this.memberNames = const [],
    this.codes = const [],
  });

  final String spaceId;

  /// The circle's name as ZT Family keeps it ('' until it has synced).
  final String name;

  /// Whether this account is one of the circle's owners.
  final bool isAdmin;

  /// Everyone in the circle, this account included.
  final List<String> memberNames;

  /// Every code in the circle, this account's own included, by name. Each
  /// has the id of the account it was shared from.
  final List<Account> codes;
}

/// Reads the codes and the circle's name from a circle's items. Other
/// apps' items and ZT Family's own are left alone. Pure.
FamilyCircle readFamilyCircle(
  String spaceId,
  Iterable<LocalItem> items, {
  Map<String, String> memberNames = const {},
  bool isAdmin = false,
}) {
  var name = '';
  final found = <(Account, String)>[];
  for (final item in items) {
    final json = item.json;
    if (item.deleted || json == null) continue;
    if (item.itemId == 'family.circle' && json['kind'] == 'family.circle') {
      name = (json['name'] as String? ?? '').trim();
      continue;
    }
    if (!ZtFamilySpace.belongsTo(item.itemId, 'authenticator') ||
        !item.itemId.startsWith(_itemPrefix) ||
        json['kind'] != familyCodeKind) {
      continue;
    }
    final account = Account.fromJson(
      item.itemId.substring(_itemPrefix.length),
      json,
    );
    // A counter code, or no key: nothing every phone could agree on.
    if (!account.timeBased || account.secret.isEmpty) continue;
    found.add((account, json['by'] as String? ?? ''));
  }
  final codes = [
    for (final (account, by) in found)
      Account(
        id: account.id,
        issuer: account.issuer,
        name: account.name,
        secret: account.secret,
        type: account.type,
        algorithm: account.algorithm,
        digits: account.digits,
        period: account.period,
        packages: account.packages,
        domains: account.domains,
        family: FamilyOrigin(
          spaceId: spaceId,
          circleName: name,
          sharedBy: by,
          sharedByName: memberNames[by] ?? '',
        ),
      ),
  ]..sort(compareAccounts);
  return FamilyCircle(
    spaceId: spaceId,
    name: name,
    isAdmin: isAdmin,
    memberNames: memberNames.values.toList(),
    codes: codes,
  );
}

/// Bumped after every local write to a family circle, so screens update at
/// once even offline.
final familyRevisionProvider = NotifierProvider<FamilyRevision, int>(
  FamilyRevision.new,
);

class FamilyRevision extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

/// The account's family circles this phone can open, with their codes.
/// Empty while locked, in a vault kept on this device only, or with no
/// circle (or no ZT Family) on the account.
final familyCirclesProvider = FutureProvider<List<FamilyCircle>>((ref) async {
  ref.watch(familyRevisionProvider);
  // Locked: nothing to open (and no family spaces to start watching).
  if (ref.watch(vaultControllerProvider) is! VaultUnlocked) return const [];
  final circles = ref.watch(ztFamilySpacesProvider);
  return [
    for (final e in circles.entries)
      if (e.space case final space?)
        readFamilyCircle(
          e.info.id,
          await space.store.all(),
          memberNames: {for (final m in space.members) m.userId: m.name},
          isAdmin: space.isAdmin,
        ),
  ];
});

/// This account's id in the circles, to tell its own shared codes apart.
final familyMyUserIdProvider = Provider<String?>(
  (ref) => ref.watch(accountServiceProvider).currentUserId,
);

/// Where each of this account's own accounts is shared, by account id.
final sharedAccountsProvider = Provider<Map<String, FamilyOrigin>>((ref) {
  final own = {
    for (final a in ref.watch(allAccountsProvider).value ?? const <Account>[])
      a.id,
  };
  return {
    for (final c
        in ref.watch(familyCirclesProvider).value ?? const <FamilyCircle>[])
      for (final code in c.codes)
        if (own.contains(code.id)) code.id: code.family!,
  };
});

/// The codes other members share with this account's circles, by circle
/// and then by name. A code this account shared itself is in its own list
/// and is not repeated here.
final familyAccountsProvider = Provider<List<Account>>((ref) {
  final own = {
    for (final a in ref.watch(allAccountsProvider).value ?? const <Account>[])
      a.id,
  };
  return [
    for (final c
        in ref.watch(familyCirclesProvider).value ?? const <FamilyCircle>[])
      for (final code in c.codes)
        if (!own.contains(code.id)) code,
  ];
});

/// Whether the family circles are still being opened: until they are,
/// nobody can tell which codes the family shares.
final familyLoadingProvider = Provider<bool>((ref) {
  if (ref.watch(vaultControllerProvider) is! VaultUnlocked) return false;
  if (ref.watch(ztFamilySpacesProvider.select((s) => s.loading))) return true;
  final circles = ref.watch(familyCirclesProvider);
  return !circles.hasValue && !circles.hasError;
});

/// Every code this phone can hand to a keyboard or to autofill: the
/// account's own, then the family's. Loading until both are known, so a
/// code is never picked by itself from half the list.
final codeSourcesProvider = Provider<AsyncValue<List<Account>>>((ref) {
  final own = ref.watch(accountsProvider);
  if (ref.watch(familyLoadingProvider)) return const AsyncLoading();
  return own.whenData((own) => [...own, ...ref.watch(familyAccountsProvider)]);
});

final familyCodesProvider = Provider<FamilyCodes>((ref) => FamilyCodes(ref));

/// Shares accounts with a family circle and keeps the circle's copies in
/// step with the accounts they came from.
class FamilyCodes {
  FamilyCodes(this._ref);
  final Ref _ref;

  /// The open circles, by space id. Empty while locked or with no circle.
  Map<String, SharedSpace> get _circles => {
    for (final e in _ref.read(ztFamilySpacesProvider).entries)
      if (e.space case final space?) e.info.id: space,
  };

  /// The circles holding a copy of the account [accountId].
  Future<List<(String, Map<String, Object?>)>> _copies(String accountId) async {
    final itemId = familyCodeItemId(accountId);
    final out = <(String, Map<String, Object?>)>[];
    for (final MapEntry(:key, :value) in _circles.entries) {
      final item = await value.store.get(itemId);
      final json = item?.json;
      if (item != null && !item.deleted && json != null) out.add((key, json));
    }
    return out;
  }

  /// Shares [account] with the circle [spaceId]: every member sees it and
  /// makes its codes from then on.
  Future<void> share(Account account, String spaceId) async {
    if (!canShareWithFamily(account)) {
      throw ArgumentError.value(account.type, 'account', 'cannot be shared');
    }
    final me = _ref.read(familyMyUserIdProvider);
    if (me == null || !_circles.containsKey(spaceId)) {
      throw StateError('Family circle not open');
    }
    await _ref
        .read(ztFamilySpacesProvider.notifier)
        .save(
          spaceId,
          familyCodeItemId(account.id),
          familyCodeJson(account, sharedBy: me),
        );
    _ref.read(familyRevisionProvider.notifier).bump();
  }

  /// Takes the code [accountId] out of [spaceId], or out of every circle
  /// it is in. The other members stop seeing it at their next sync.
  Future<void> stopSharing(String accountId, {String? spaceId}) async {
    var changed = false;
    for (final (circle, _) in await _copies(accountId)) {
      if (spaceId != null && circle != spaceId) continue;
      await _ref
          .read(ztFamilySpacesProvider.notifier)
          .delete(circle, familyCodeItemId(accountId));
      changed = true;
    }
    if (changed) _ref.read(familyRevisionProvider.notifier).bump();
  }

  /// Brings the circles in step with this account's own [accounts]: a
  /// shared account that was changed, trashed or deleted while its circle
  /// could not be reached (not open yet, another phone) is caught up here,
  /// each time the circles or the accounts load.
  Future<void> reconcile(List<Account> accounts) async {
    final circles = _circles;
    if (circles.isEmpty) return;
    for (final account in accounts) {
      await accountSaved(account);
    }
  }

  /// Called after one of this account's own accounts was saved: a shared
  /// one's copy follows its name, key and links, and a trashed one stops
  /// being shared.
  Future<void> accountSaved(Account account) async {
    if (account.family != null) return;
    final copies = await _copies(account.id);
    if (copies.isEmpty) return;
    if (!canShareWithFamily(account)) return stopSharing(account.id);
    var changed = false;
    for (final (circle, json) in copies) {
      if (familyCodeUpToDate(json, account)) continue;
      final by = json['by'];
      await _ref
          .read(ztFamilySpacesProvider.notifier)
          .save(
            circle,
            familyCodeItemId(account.id),
            familyCodeJson(
              account,
              sharedBy: by is String && by.isNotEmpty
                  ? by
                  : _ref.read(familyMyUserIdProvider) ?? '',
            ),
          );
      changed = true;
    }
    if (changed) _ref.read(familyRevisionProvider.notifier).bump();
  }
}
