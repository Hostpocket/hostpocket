// The whole computer side with its own identity and password, for driving the
// web app against it. Build with another bundle id so it never touches the
// installed app's settings or permissions:
//   FLUTTER_XCODE_PRODUCT_BUNDLE_IDENTIFIER=dev.tether.qa flutter test \
//     integration_test/full_host_test.dart -d macos --dart-define=HP_DIR=/dir …
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/core/auth.dart';
import 'package:tether/host/host_engine.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('serve', (_) async {
    SharedPreferences.setMockInitialValues({});
    const dir = String.fromEnvironment('HP_DIR');
    final e = HostEngine(signalingUrl: Uri.parse(const String.fromEnvironment('TETHER_SIGNALING')));
    await e.start();
    final salt = MasterPassword.randomBytes(16);
    await e.trust.setMasterVerifier(
        saltB64: base64Encode(salt),
        keyB64: base64Encode(await MasterPassword.deriveKey('qa-password', salt)));
    File('$dir/id').writeAsStringSync(e.identity.deviceId);
    for (var i = 0; i < 2400 && !File('$dir/stop').existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      e.pendingApproval?.approve();
      File('$dir/status').writeAsStringSync(e.status);
    }
    await e.stop();
  }, timeout: const Timeout(Duration(minutes: 6)));
}
