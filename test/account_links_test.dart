import 'package:flutter_test/flutter_test.dart';
import 'package:zerotrust_authenticator/links/account_links.dart';
import 'package:zerotrust_authenticator/otp/otpauth.dart';

void main() {
  tearDown(AccountLinks.take);

  test('account links wait for the home screen, once each', () {
    final link = Uri.parse(
      'otpauth://totp/Mail:me?secret=GEZDGNBVGY3TQOJQ&issuer=Mail',
    );
    expect(AccountLinks.handle(link), isTrue);
    // The link that started the app comes again on the stream.
    expect(AccountLinks.handle(link), isTrue);
    final waiting = AccountLinks.take();
    expect(waiting, hasLength(1));
    final account = OtpAuth.parse(waiting.single).single;
    expect(account.issuer, 'Mail');
    expect(account.name, 'me');
    expect(account.secret, 'GEZDGNBVGY3TQOJQ');
    expect(AccountLinks.take(), isEmpty);
  });

  test('other links are left to the core', () {
    expect(
      AccountLinks.handle(
        Uri.parse('https://zerotrust.bz/auth/authenticator/#type=recovery'),
      ),
      isFalse,
    );
    expect(AccountLinks.handle(Uri.parse('https://example.com/')), isFalse);
    expect(AccountLinks.take(), isEmpty);
  });

  test('a Steam key keeps its letters through the parsed link', () {
    // The listener hands links over parsed, which lowers the case of what
    // comes after steam://; a base32 key reads the same either way.
    expect(AccountLinks.handle(Uri.parse('steam://ABCDEFGH234567')), isTrue);
    expect(
      AccountLinks.handle(
        Uri.parse('otpauth-migration://offline?data=AAAA'),
      ),
      isTrue,
    );
    final waiting = AccountLinks.take();
    expect(waiting, hasLength(2));
    expect(OtpAuth.parse(waiting.first).single.secret, 'ABCDEFGH234567');
  });
}
