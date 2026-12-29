import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/logger.dart';
import 'package:local_auth/local_auth.dart';

/// False while the app waits behind its lock.
final appUnlocked = ValueNotifier<bool>(false);

/// Completes once the app is unlocked. Widgets, shortcuts and links have to wait
/// for it, otherwise they would open a sheet above the lock.
Future<void> whenUnlocked() async {
  if (appUnlocked.value) return;
  final unlocked = Completer<void>();
  void listener() {
    if (appUnlocked.value && !unlocked.isCompleted) unlocked.complete();
  }

  appUnlocked.addListener(listener);
  await unlocked.future;
  appUnlocked.removeListener(listener);
}

/// Whether the user has unlocked the device's own protection. A device without
/// any counts as unlocked, otherwise nobody could ever get in. Everything else,
/// like cancelling or too many attempts, does not.
Future<bool> confirmIdentity() async {
  // local_auth does not exist on Linux
  if (Platform.isLinux) return true;
  final auth = LocalAuthentication();
  try {
    if (!await auth.isDeviceSupported() && !await auth.canCheckBiometrics) return true;
    return await auth.authenticate(localizedReason: I18n.translate("authRequired"), persistAcrossBackgrounding: true);
  } on LocalAuthException catch (e) {
    Logger().warning("User authentication failed: ${e.code}", tag: "auth");
    return const [
      LocalAuthExceptionCode.noCredentialsSet,
      LocalAuthExceptionCode.noBiometricHardware,
      LocalAuthExceptionCode.noBiometricsEnrolled,
    ].contains(e.code);
  } catch (e) {
    Logger().warning("User authentication failed: $e", tag: "auth");
    return false;
  }
}
