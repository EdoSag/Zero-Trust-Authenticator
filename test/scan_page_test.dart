import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zero_trust_core/zero_trust_core.dart';
import 'package:zerotrust_authenticator/l10n/l10n.dart';
import 'package:zerotrust_authenticator/model/account.dart';
import 'package:zerotrust_authenticator/ui/scan_page.dart';
import 'package:zt_qr_scan/zt_qr_scan.dart';

import 'support/app.dart';

/// A camera view with no camera: the test reads the codes itself.
class _Camera implements ZtScanCamera {
  ZtScanViewRequest? request;

  Widget build(BuildContext context, ZtScanViewRequest r) {
    request = r;
    return const ColoredBox(key: Key('fake-camera'), color: Colors.black);
  }

  void read(String text) => request!.onCode(ZtScannedCode(text));

  @override
  Future<void> pause() async {}

  @override
  Future<bool> hasLight() async => false;

  @override
  Future<void> toggleLight() async {}
}

void main() {
  testWidgets('a code that is not an account keeps scanning and says so; '
      'an account code pops its account', (tester) async {
    final camera = _Camera();
    List<Account>? scanned;
    var popped = false;
    await tester.pumpWidget(
      MaterialApp(
        supportedLocales: ZtLanguages.supported,
        localizationsDelegates: const [
          AppL10n.delegate,
          ...ZtLanguages.delegates,
        ],
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                scanned = await Navigator.of(context).push<List<Account>>(
                  MaterialPageRoute(
                    builder: (_) => ScanPage(scanView: camera.build),
                  ),
                );
                popped = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Scan a QR code'), findsOneWidget);
    expect(find.text('Point the camera at the QR code the service shows'),
        findsOneWidget);
    expect(find.byKey(const Key('fake-camera')), findsOneWidget);

    camera.read('https://example.com');
    await tester.pump();
    expect(find.text("That isn't an account code"), findsOneWidget);
    expect(popped, isFalse);

    camera.read(
      'otpauth://totp/GitHub:me@example.com?secret=$testSecret&issuer=GitHub',
    );
    await tester.pumpAndSettle();
    expect(popped, isTrue);
    expect(scanned, hasLength(1));
    expect(scanned!.single.issuer, 'GitHub');
    expect(scanned!.single.secret, testSecret);
  });

  test('only account codes are taken', () {
    expect(
      ScanPage.accountsIn(
        const ZtScannedCode('otpauth://totp/Bank:me?secret=$testSecret'),
      ),
      hasLength(1),
    );
    expect(ScanPage.accountsIn(const ZtScannedCode('hello')), isNull);
  });
}
