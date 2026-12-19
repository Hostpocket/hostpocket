// The computer's side of agent access with real WebRTC. Leaves the link in
// $HP_DIR/link and answers requests as $HP_DIR/answer says, until
// $HP_DIR/stop appears. agent/e2e.sh drives it with the real client.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/bridge/input_shim.dart';
import 'package:tether/core/agent_access.dart';
import 'package:tether/host/agent_access_service.dart';
import 'package:tether/host/claude_sessions.dart';

class _NoInput implements InputShim {
  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('serve', (_) async {
    SharedPreferences.setMockInitialValues({});
    const dir = String.fromEnvironment('HP_DIR');
    final access = AgentAccess(
        server: Uri.parse(const String.fromEnvironment('TETHER_SIGNALING')),
        reach: AgentReach(
            shim: _NoInput(),
            display: () async => const DisplayRect(0, 0, 1440, 900),
            sessions: ClaudeSessions(),
            notify: (_) => true,
            about: () async => {'name': 'Test Mac', 'os': 'macos'}));
    await access.start();
    final link = await access.create(
        name: 'E2E', level: AgentLevel.ask, lasts: const Duration(hours: 1));
    File('$dir/link').writeAsStringSync(link);
    for (var i = 0; i < 3000 && !File('$dir/stop').existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      for (final a in access.state.asks) {
        access.answer(a.id, yes: !a.detail.contains('NO'));
      }
      if (File('$dir/end').existsSync()) {
        for (final p in access.state.passes) {
          access.stop(p.id);
        }
      }
    }
    await access.shutdown();
  }, timeout: const Timeout(Duration(minutes: 6)));
}
