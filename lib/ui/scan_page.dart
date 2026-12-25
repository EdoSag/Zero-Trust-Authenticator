import 'package:flutter/material.dart';
import 'package:zt_qr_scan/zt_qr_scan.dart';

import '../l10n/l10n.dart';
import '../model/account.dart';
import '../otp/otpauth.dart';

/// Scans an account's QR code with the camera and pops the accounts in it:
/// one for a service's own code, several for a Google Authenticator export.
/// The suite's shared scan page (`ZtQrScanPage`) with Authenticator's own
/// check ([OtpAuth.parse]) and words: another code keeps the camera going
/// and says "That isn't an account code"; a refused camera says so, with a
/// way to ask again. The picture never leaves the phone.
class ScanPage extends StatelessWidget {
  const ScanPage({super.key, this.scanView});

  /// The camera view, for tests; the real camera otherwise.
  final ZtScanViewBuilder? scanView;

  /// The accounts in a scanned [code], or null (the page keeps scanning)
  /// when it isn't an account code.
  static List<Account>? accountsIn(ZtScannedCode code) {
    try {
      return OtpAuth.parse(code.text);
    } on FormatException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ZtQrScanPage<List<Account>>(
      accept: accountsIn,
      title: l.scanQr,
      hint: l.scanHint,
      wrongCode: l.notAccountQr,
      cameraRefused: l.cameraRefused,
      scanView: scanView,
    );
  }
}
