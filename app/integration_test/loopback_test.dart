// Phase 0 gate (Dart edition). Run with a signaling server up:
//
//   cargo run -p tether-signaling &
//   cd app && flutter test integration_test/loopback_test.dart -d macos \
//     --dart-define=TETHER_SIGNALING=ws://127.0.0.1:8787
//
// (Any desktop or mobile device works; flutter_webrtc needs a real platform,
// so this is an integration test, not a plain widget test.)

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tether/dev/loopback.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('data channel echoes through the signaling server', (_) async {
    const server = String.fromEnvironment(
      'TETHER_SIGNALING',
      defaultValue: 'ws://127.0.0.1:8787',
    );

    final result = await runDataChannelLoopback(Uri.parse(server));

    expect(result.echo, 'echo:ping from tether remote');
    // Smoothness budget: loopback on one machine should be effectively instant.
    expect(result.roundTrip.inMilliseconds, lessThan(1000));
  });
}
