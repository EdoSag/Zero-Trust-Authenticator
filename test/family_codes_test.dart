import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zero_trust_core/zero_trust_core.dart';
import 'package:zerotrust_authenticator/data/accounts_store.dart';
import 'package:zerotrust_authenticator/data/family_codes.dart';
import 'package:zerotrust_authenticator/links/code_matcher.dart';
import 'package:zerotrust_authenticator/model/account.dart';
import 'package:zerotrust_authenticator/otp/otp.dart';
import 'package:zerotrust_authenticator/ui/home_page.dart';
import 'package:zerotrust_authenticator/ui/pick_code_page.dart';

import 'support/app.dart';

const alice = testMe;
const bob = '00000000-0000-4000-8000-00000000000b';

const netflix = Account(
  id: 'nf',
  issuer: 'Netflix',
  name: 'family@example.com',
  secret: testSecret,
  note: 'Mine only',
  recoveryCodes: ['aaaa-bbbb'],
  groupId: 'g1',
  pinned: true,
  domains: ['netflix.com'],
  order: 1,
);
const bank = Account(
  id: 'bank',
  issuer: 'Bank',
  name: 'me',
  secret: 'GEZDGNBVGY3TQOJQ',
  type: OtpType.hotp,
  counter: 2,
  order: 2,
);

/// An unlocked vault, without a key store: the circles and the shared
/// publisher write only while unlocked.
class _UnlockedVault extends VaultController {
  @override
  VaultState build() => VaultUnlocked(appKey: Uint8List(32));
}

/// A locked vault, without the app's settings behind it.
class _LockedVault extends VaultController {
  @override
  VaultState build() => const VaultLocked();
}

Uint8List _dek(int seed) =>
    Uint8List.fromList(List<int>.generate(32, (i) => (seed * 7 + i) & 0xff));

/// A phone with the family circles as every app sees them (S-10).
class _Phone {
  _Phone(this.server, this.userId, this.seed);
  final InMemorySpaceServer server;
  final String userId;
  final int seed;
  final Map<String, InMemoryItemStore> stores = {};
  late final SharedSpaces circles;

  Future<_Phone> start() async {
    circles = SharedSpaces(
      app: ZtFamilySpace.app,
      myUserId: userId,
      identity: await ZtIdentity.fromDek(_dek(seed)),
      backend: server.backendFor(userId),
      privateStore: InMemorySpacePrivateStore(),
      openStore: (id) async => stores.putIfAbsent(id, InMemoryItemStore.new),
      deleteStore: (id) async => stores.remove(id),
      deviceId: 'phone-$userId',
      policy: ZtFamilySpace.policy,
    );
    return this;
  }

  /// What this phone's ZT Authenticator shows for the circle.
  Future<FamilyCircle> read(String spaceId) async {
    final space = await circles.open(spaceId);
    await circles.sync(space);
    return readFamilyCircle(
      spaceId,
      await space.store.all(),
      memberNames: {for (final m in space.members) m.userId: m.name},
      isAdmin: space.isAdmin,
    );
  }
}

/// Alice's circle with Bob in it.
Future<(_Phone, _Phone, String)> _family() async {
  final server = InMemorySpaceServer();
  final a = await _Phone(server, alice, 1).start();
  final b = await _Phone(server, bob, 2).start();
  final circle = await a.circles.create(myName: 'Alice');
  await circle.save('family.circle', {
    'kind': 'family.circle',
    'name': 'Sagron family',
  });
  await a.circles.sync(circle);
  final link = await a.circles.invite(circle.id);
  await b.circles.answer(SpaceInviteLink.parse(link.toString()), myName: 'Bob');
  await a.circles.confirm((await a.circles.pendingJoins(circle.id)).single);
  return (a, b, circle.id);
}

FamilyCircle circleWith(List<Account> shared, {bool isAdmin = false}) =>
    readFamilyCircle(
      's1',
      [
        LocalItem(
          itemId: 'family.circle',
          updatedAt: testNow,
          json: const {'kind': 'family.circle', 'name': 'Sagron family'},
        ),
        for (final a in shared)
          LocalItem(
            itemId: familyCodeItemId(a.id),
            updatedAt: testNow,
            json: familyCodeJson(a, sharedBy: bob),
          ),
      ],
      memberNames: const {alice: 'Alice', bob: 'Dana'},
      isAdmin: isAdmin,
    );

void phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 3, 740 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  test('the circle item: what makes the codes, nothing personal', () {
    expect(familyCodeItemId('nf'), 'authenticator/account/nf');
    expect(
      ZtFamilySpace.belongsTo(familyCodeItemId('nf'), 'authenticator'),
      isTrue,
    );
    final json = familyCodeJson(netflix, sharedBy: alice);
    expect(json['kind'], 'authenticator.account');
    expect(json['secret'], testSecret);
    expect(json['domains'], ['netflix.com']);
    expect(json['by'], alice);
    for (final personal in [
      'note',
      'recoveryCodes',
      'groupId',
      'pinned',
      'order',
      'counter',
      'trashedAt',
    ]) {
      expect(json.containsKey(personal), isFalse, reason: personal);
    }
    // ZT Family's hub shows the name only: no key, no code.
    final summary = ZtFamilySummary.of(json)!;
    expect(summary.title, 'Netflix');
    expect(summary.kind, 'authenticator.account');
    expect(summary.toJson().toString().contains(testSecret), isFalse);

    expect(canShareWithFamily(netflix), isTrue);
    expect(canShareWithFamily(bank), isFalse); // counter codes
    expect(
      canShareWithFamily(netflix.copyWith(trashedAt: () => testNow)),
      isFalse,
    );

    expect(familyCodeUpToDate(json, netflix), isTrue);
    expect(familyCodeUpToDate(json, netflix.copyWith(pinned: false)), isTrue);
    expect(
      familyCodeUpToDate(json, netflix.copyWith(issuer: 'Netflix IL')),
      isFalse,
    );
    expect(
      familyCodeUpToDate(
        json,
        netflix.copyWith(domains: ['netflix.com', 'netflix.co.il']),
      ),
      isFalse,
    );
  });

  test('reading a circle: only time-based codes of this app', () {
    final circle = readFamilyCircle(
      's1',
      [
        LocalItem(
          itemId: 'family.circle',
          updatedAt: testNow,
          json: const {'kind': 'family.circle', 'name': ' Sagron family '},
        ),
        LocalItem(
          itemId: familyCodeItemId('nf'),
          updatedAt: testNow,
          json: familyCodeJson(netflix, sharedBy: bob),
        ),
        // Another app's item, a counter code, a deleted one, one with no
        // key and one with the wrong kind.
        LocalItem(
          itemId: 'tasks/item/t1',
          updatedAt: testNow,
          json: const {'kind': 'tasks.item', 'secret': testSecret},
        ),
        LocalItem(
          itemId: familyCodeItemId('bank'),
          updatedAt: testNow,
          json: {...bank.toJson(), 'kind': familyCodeKind},
        ),
        LocalItem(
          itemId: familyCodeItemId('gone'),
          updatedAt: testNow,
          deleted: true,
        ),
        LocalItem(
          itemId: familyCodeItemId('empty'),
          updatedAt: testNow,
          json: const {'kind': familyCodeKind, 'issuer': 'X'},
        ),
        LocalItem(
          itemId: familyCodeItemId('other'),
          updatedAt: testNow,
          json: {...netflix.toJson(), 'kind': 'authenticator.group'},
        ),
      ],
      memberNames: const {alice: 'Alice', bob: 'Dana'},
    );
    expect(circle.name, 'Sagron family');
    expect(circle.memberNames, ['Alice', 'Dana']);
    final code = circle.codes.single;
    expect(code.id, 'nf');
    expect(code.codeAt(testNow), '324550');
    expect(code.family!.spaceId, 's1');
    expect(code.family!.circleName, 'Sagron family');
    expect(code.family!.sharedBy, bob);
    expect(code.family!.sharedByName, 'Dana');
    expect(code.pinned, isFalse);
    expect(code.note, isEmpty);
  });

  test('shared from one phone, the same code on the other, '
      'and gone again when sharing stops', () async {
    final (a, b, spaceId) = await _family();

    final mine = await a.circles.open(spaceId);
    await mine.save(
      familyCodeItemId(netflix.id),
      familyCodeJson(netflix, sharedBy: alice),
    );
    await a.circles.sync(mine);

    final seen = await b.read(spaceId);
    expect(seen.name, 'Sagron family');
    expect(seen.isAdmin, isFalse);
    final code = seen.codes.single;
    expect(code.title, 'Netflix');
    expect(code.codeAt(testNow), netflix.codeAt(testNow));
    expect(code.family!.sharedByName, 'Alice');

    await mine.delete(familyCodeItemId(netflix.id));
    await a.circles.sync(mine);
    expect((await b.read(spaceId)).codes, isEmpty);
  });

  test(
    'the app keeps the circle\'s copy in step: share, rename, trash',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final (a, b, spaceId) = await _family();
      final container = ProviderContainer(
        overrides: [
          ztFamilySharedSpacesProvider.overrideWith((ref) async => a.circles),
          familyMyUserIdProvider.overrideWithValue(alice),
          vaultControllerProvider.overrideWith(_UnlockedVault.new),
        ],
      );
      addTearDown(container.dispose);
      // Keeps the circles open, as the home screen does.
      container.listen(ztFamilySpacesProvider, (_, _) {});
      await container.read(ztFamilySharedSpacesProvider.future);
      await container.read(ztFamilySpacesProvider.notifier).refresh();
      expect(container.read(ztFamilySpacesProvider).entries, hasLength(1));
      final codes = container.read(familyCodesProvider);
      Future<void> sync() async =>
          a.circles.sync(await a.circles.open(spaceId));

      // Nothing shared yet: saving an account writes nothing to the circle.
      await codes.accountSaved(netflix);
      await sync();
      expect((await b.read(spaceId)).codes, isEmpty);

      await expectLater(codes.share(bank, spaceId), throwsArgumentError);
      await expectLater(codes.share(netflix, 'nowhere'), throwsStateError);

      await codes.share(netflix, spaceId);
      await sync();
      expect((await b.read(spaceId)).codes.single.title, 'Netflix');

      // Pinning changes nothing the family sees; renaming does.
      final before = await (await a.circles.open(
        spaceId,
      )).store.get(familyCodeItemId('nf'));
      await codes.accountSaved(netflix.copyWith(pinned: false));
      final after = await (await a.circles.open(
        spaceId,
      )).store.get(familyCodeItemId('nf'));
      expect(after!.updatedAt, before!.updatedAt);
      await codes.accountSaved(netflix.copyWith(issuer: 'Netflix IL'));
      await sync();
      final renamed = (await b.read(spaceId)).codes.single;
      expect(renamed.title, 'Netflix IL');
      expect(renamed.family!.sharedByName, 'Alice');

      // In the trash: no longer shared.
      await codes.accountSaved(netflix.copyWith(trashedAt: () => testNow));
      await sync();
      expect((await b.read(spaceId)).codes, isEmpty);
    },
  );

  test('this phone\'s list shows a share at once, and a locked vault '
      'shows and writes nothing', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final (a, _, spaceId) = await _family();
    ProviderContainer phone({required bool unlocked}) {
      final container = ProviderContainer(
        overrides: [
          ztFamilySharedSpacesProvider.overrideWith((ref) async => a.circles),
          familyMyUserIdProvider.overrideWithValue(alice),
          vaultControllerProvider.overrideWith(
            unlocked ? _UnlockedVault.new : _LockedVault.new,
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(ztFamilySpacesProvider, (_, _) {});
      container.listen(familyCirclesProvider, (_, _) {});
      return container;
    }

    final open = phone(unlocked: true);
    await open.read(ztFamilySharedSpacesProvider.future);
    await open.read(ztFamilySpacesProvider.notifier).refresh();
    final before = await open.read(familyCirclesProvider.future);
    expect(before.single.codes, isEmpty);
    await open.read(familyCodesProvider).share(netflix, spaceId);
    // Read again after the write, without waiting for a sync.
    final circles = await open.read(familyCirclesProvider.future);
    expect(circles.single.name, 'Sagron family');
    expect(circles.single.codes.single.title, 'Netflix');

    final locked = phone(unlocked: false);
    expect(await locked.read(familyCirclesProvider.future), isEmpty);
    expect(locked.read(familyLoadingProvider), isFalse);
    await expectLater(
      locked
          .read(familyCodesProvider)
          .share(bank.copyWith(type: OtpType.totp), spaceId),
      throwsStateError,
    );
    await locked.read(familyCodesProvider).stopSharing(netflix.id);
    final store = (await a.circles.open(spaceId)).store;
    expect((await store.get(familyCodeItemId('nf')))?.deleted, isFalse);
    expect(await store.get(familyCodeItemId('bank')), isNull);
  });

  testWidgets('home: the family\'s codes under their circle, after my own', (
    tester,
  ) async {
    phone(tester);
    const github = Account(id: 'gh', issuer: 'GitHub', secret: testSecret);
    await tester.pumpWidget(
      app(
        const HomePage(),
        accounts: const [github],
        circles: [
          circleWith([netflix]),
        ],
      ),
    );
    await tester.pumpAndSettle();

    final header = tester.getRect(find.text('Shared in Sagron family'));
    final own = tester.getRect(find.text('GitHub'));
    final shared = tester.getRect(find.text('Netflix'));
    expect(own.bottom, lessThan(header.top));
    expect(header.bottom, lessThan(shared.top));
    expect(header.left, greaterThanOrEqualTo(16));
    expect(header.right, lessThanOrEqualTo(344));
    expect(find.text('family@example.com · Shared by Dana'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('code-nf'))).data,
      '324 550',
    );
    // Not pinned here, whatever its owner did.
    expect(find.bySemanticsLabel('Pinned'), findsNothing);

    // A tap copies it like any other code.
    await tester.tap(find.text('Netflix'));
    await tester.pump();
    expect(bridge.copied.single.$1, hasLength(6));
    await tester.pumpAndSettle(const Duration(seconds: 5));

    // A member who didn't share it can't remove it.
    await tester.longPress(find.text('Netflix'));
    await tester.pumpAndSettle();
    expect(find.text('Shared by Dana'), findsOneWidget);
    expect(find.byKey(const Key('menu-remove-family')), findsNothing);
    expect(find.byKey(const Key('menu-edit')), findsNothing);
    expect(find.textContaining('Only the person who shared'), findsOneWidget);
    expect(repo.accounts, hasLength(1));
  });

  testWidgets('home: only family codes still shows the list, and an owner '
      'of the circle can remove one', (tester) async {
    phone(tester);
    await tester.pumpWidget(
      app(
        const HomePage(),
        circles: [
          circleWith([netflix], isAdmin: true),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No accounts yet'), findsNothing);
    await tester.longPress(find.text('Netflix'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu-remove-family')));
    await tester.pumpAndSettle();
    expect(find.text('Remove Netflix from the family?'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(family.stopped, [('nf', 's1')]);
    expect(find.text('Netflix'), findsNothing);
    expect(find.text('No accounts yet'), findsOneWidget);
  });

  testWidgets('share with family: says who will see it, then marks it', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(
      app(
        const HomePage(),
        accounts: const [netflix, bank],
        circles: [circleWith(const [])],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shared-nf')), findsNothing);

    // A counter code can't be shared.
    await tester.longPress(find.text('Bank'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('menu-share-family')), findsNothing);
    await tester.tapAt(const Offset(180, 40));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Netflix'));
    await tester.pumpAndSettle();
    // The whole menu fits a small phone.
    final trash = tester.getRect(find.byKey(const Key('menu-trash')));
    expect(trash.bottom, lessThanOrEqualTo(740));
    await tester.tap(find.byKey(const Key('menu-share-family')));
    await tester.pumpAndSettle();

    expect(find.text('Share Netflix with your family?'), findsOneWidget);
    expect(find.textContaining('Everyone in Sagron family'), findsOneWidget);
    expect(find.text('In this circle: Alice, Dana'), findsOneWidget);
    final dialog = tester.getRect(find.byKey(const Key('share-family-dialog')));
    expect(dialog.left, greaterThanOrEqualTo(0));
    expect(dialog.right, lessThanOrEqualTo(360));
    final share = tester.getRect(find.byKey(const Key('share-family-confirm')));
    expect(share.right, lessThanOrEqualTo(dialog.right));
    expect(share.bottom, lessThanOrEqualTo(dialog.bottom));
    // One circle: nothing to pick.
    expect(find.text('Share with'), findsNothing);

    await tester.tap(find.byKey(const Key('share-family-confirm')));
    await tester.pumpAndSettle();
    expect(family.shared, [('nf', 's1')]);
    expect(find.text('Shared with Sagron family'), findsOneWidget);
    // Marked in my list, and not repeated under the circle.
    expect(find.byKey(const Key('shared-nf')), findsOneWidget);
    expect(find.text('Netflix'), findsOneWidget);
    expect(find.text('Shared in Sagron family'), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 5));

    // And back again.
    await tester.longPress(find.text('Netflix'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('menu-share-family')), findsNothing);
    await tester.tap(find.byKey(const Key('menu-stop-sharing')));
    await tester.pumpAndSettle();
    expect(find.text('Stop sharing Netflix?'), findsOneWidget);
    await tester.tap(find.text('Stop sharing'));
    await tester.pumpAndSettle();
    expect(family.stopped, [('nf', null)]);
    expect(find.byKey(const Key('shared-nf')), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  test(
    'caught up after the circle was out of reach: rename, then trash',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final (a, b, spaceId) = await _family();
      final container = ProviderContainer(
        overrides: [
          ztFamilySharedSpacesProvider.overrideWith((ref) async => a.circles),
          familyMyUserIdProvider.overrideWithValue(alice),
          vaultControllerProvider.overrideWith(_UnlockedVault.new),
        ],
      );
      addTearDown(container.dispose);
      container.listen(ztFamilySpacesProvider, (_, _) {});
      await container.read(ztFamilySharedSpacesProvider.future);
      await container.read(ztFamilySpacesProvider.notifier).refresh();
      final codes = container.read(familyCodesProvider);
      Future<void> sync() async =>
          a.circles.sync(await a.circles.open(spaceId));

      await codes.share(netflix, spaceId);
      await codes.reconcile([netflix.copyWith(issuer: 'Netflix IL'), bank]);
      await sync();
      expect((await b.read(spaceId)).codes.single.title, 'Netflix IL');
      await codes.reconcile([netflix.copyWith(trashedAt: () => testNow)]);
      await sync();
      expect((await b.read(spaceId)).codes, isEmpty);
    },
  );

  test('the picker waits for the family before it trusts its list', () async {
    final gate = Completer<List<FamilyCircle>>();
    final container = ProviderContainer(
      overrides: [
        allAccountsProvider.overrideWith((ref) => Stream.value([netflix])),
        familyCirclesProvider.overrideWith((ref) => gate.future),
        familyLoadingProvider.overrideWith(
          (ref) => !ref.watch(familyCirclesProvider).hasValue,
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(codeSourcesProvider, (_, _) {});
    await container.read(allAccountsProvider.future);
    expect(container.read(accountsProvider).value, hasLength(1));
    // My own accounts are in, the family's are not: still loading.
    expect(container.read(codeSourcesProvider).isLoading, isTrue);
    expect(container.read(codeSourcesProvider).value, isNull);
    gate.complete([
      circleWith([netflix]),
    ]);
    await container.read(familyCirclesProvider.future);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(codeSourcesProvider).value, hasLength(1));
  });

  testWidgets('home: my own shared accounts are brought in step on load', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(
      app(
        const HomePage(),
        accounts: [
          netflix.copyWith(trashedAt: () => testNow),
          bank,
        ],
        circles: [
          circleWith([netflix]),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(family.reconciled.toSet(), {'nf'});
  });

  testWidgets('share with family: two circles ask which one', (tester) async {
    phone(tester);
    await tester.pumpWidget(
      app(
        const HomePage(),
        accounts: const [netflix],
        circles: const [
          FamilyCircle(spaceId: 's1', name: 'Sagron family'),
          FamilyCircle(spaceId: 's2'),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Netflix'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu-share-family')));
    await tester.pumpAndSettle();
    expect(find.text('Share with'), findsOneWidget);
    // A circle ZT Family hasn't named yet.
    await tester.tap(find.text('Family circle'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Everyone in Family circle'), findsOneWidget);
    await tester.tap(find.byKey(const Key('share-family-confirm')));
    await tester.pumpAndSettle();
    expect(family.shared, [('nf', 's2')]);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('share with family: no circle says where to make one', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(app(const HomePage(), accounts: const [netflix]));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Netflix'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu-share-family')));
    await tester.pumpAndSettle();
    expect(find.text('No family circle yet'), findsOneWidget);
    expect(find.textContaining('ZT Family'), findsWidgets);
    final box = tester.getRect(find.byKey(const Key('no-family-circle')));
    expect(box.right, lessThanOrEqualTo(360));
    expect(
      tester.getRect(find.text('Get ZT Family')).right,
      lessThanOrEqualTo(box.right),
    );
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(family.shared, isEmpty);
  });

  testWidgets('a family code goes to the keyboard too, and the pick is not '
      'saved in my own list', (tester) async {
    phone(tester);
    await tester.pumpWidget(
      app(
        const PickCodePage(
          request: CodeRequest(package: 'com.example.tv', appLabel: 'TV'),
        ),
        request: const CodeRequest(package: 'com.example.tv', appLabel: 'TV'),
        circles: [
          circleWith([netflix.copyWith(domains: const [])]),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('family@example.com · Shared by Dana'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pick-nf')));
    await tester.pump();
    // A code in its last seconds waits for the next one before it goes.
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(bridge.answers.single.$1, isNotNull);
    expect(bridge.answers.single.$1, hasLength(6));
    expect(repo.accounts, isEmpty);
  });

  testWidgets('Hebrew: the circle header and who shared', (tester) async {
    phone(tester);
    await tester.pumpWidget(
      app(
        const HomePage(),
        locale: ZtLanguages.hebrew,
        circles: [
          circleWith([netflix]),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final header = tester.getRect(find.text('משותף בSagron family'));
    expect(header.right, lessThanOrEqualTo(344));
    expect(header.left, greaterThanOrEqualTo(0));
    expect(find.text('family@example.com · שותף על ידי Dana'), findsOneWidget);
    final code = tester.widget<Text>(find.byKey(const Key('code-nf')));
    expect(code.textDirection, TextDirection.ltr);
  });
}
