import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zero_trust_core/zero_trust_core.dart';

import '../links/code_matcher.dart';
import '../platform/device_bridge.dart';
import '../ui/home_page.dart';
import '../ui/pick_code_page.dart';
import 'authenticator_config.dart';

/// The shared account gate ([ZtAccountGate]) around the Authenticator.
///
/// With an account: sign in, unlock with the password or biometrics,
/// recovery key first. Without one ("Use without an account"): the codes
/// stay on this device under a key made on the device, and unlock with the
/// phone's screen lock or the app passcode. Signing in later offers to move
/// them into the account.
class AppGate extends StatelessWidget {
  const AppGate({super.key});

  @override
  Widget build(BuildContext context) => ZtAccountGate(
        // The links in account emails (the core's ZtEmailLinks, started by
        // ztRunApp): https://zerotrust.bz/auth/confirmed/ and
        // https://zerotrust.bz/auth/authenticator/, as before.
        emailRedirectTo: ZtEmailLinks.confirmed,
        passwordResetRedirectTo: ZtEmailLinks.passwordResetFor(
          authenticatorAppConfig.appId,
        ),
        home: (_) => const AuthenticatorHome(),
      );
}

/// The Authenticator once unlocked: the account list, or, when ZT Keyboard
/// or another Zero-Trust app opened this screen for a code, the picker that
/// hands one back.
class AuthenticatorHome extends ConsumerStatefulWidget {
  const AuthenticatorHome({super.key});

  @override
  ConsumerState<AuthenticatorHome> createState() => _AuthenticatorHomeState();
}

class _AuthenticatorHomeState extends ConsumerState<AuthenticatorHome> {
  late final Future<CodeRequest?> _request = ref
      .read(deviceBridgeProvider)
      .pendingCodeRequest()
      .catchError((Object _) => null);

  @override
  Widget build(BuildContext context) => FutureBuilder<CodeRequest?>(
        future: _request,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Scaffold(
                body: Center(child: CircularProgressIndicator()));
          }
          final request = snapshot.data;
          return request == null
              ? const HomePage()
              : PickCodePage(request: request);
        },
      );
}
