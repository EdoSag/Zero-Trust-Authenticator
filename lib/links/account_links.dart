import 'package:flutter/foundation.dart';

import '../otp/otpauth.dart';

/// Account links that open the app (`otpauth://…`, `otpauth-migration://…`,
/// `steam://…`): tapped on a setup page instead of scanned when signing up
/// on the same phone, or Google Authenticator's export. The core's
/// listener (`ZtEmailLinks`, started by `ztRunApp`) hands them to
/// [handle]; they wait here until the vault is unlocked, and the home
/// screen asks before adding.
abstract final class AccountLinks {
  /// The links waiting to be added.
  static final waiting = ValueNotifier<List<String>>(const []);

  /// Takes the waiting links.
  static List<String> take() {
    final links = waiting.value;
    if (links.isNotEmpty) waiting.value = const [];
    return links;
  }

  /// A link handler for `ZtEmailLinks`: true when [link] is an account
  /// link, which then waits here. The same link can arrive twice (the link
  /// that started the app, and the stream); it waits once.
  static bool handle(Uri link) {
    final text = link.toString();
    if (!OtpAuth.looksLikeLink(text)) return false;
    if (!waiting.value.contains(text)) waiting.value = [...waiting.value, text];
    return true;
  }
}
