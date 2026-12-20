// Real WebRTC, real handshake, both ends in one process:
//   PORT=8971 tether-signaling &
//   flutter test integration_test/auth_test.dart -d macos \
//     --dart-define=TETHER_SIGNALING=ws://127.0.0.1:8971
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/core/auth.dart';
import 'package:tether/core/device_identity.dart';
import 'package:tether/core/trust_store.dart';
import 'package:tether/session/peer_session.dart';
import 'package:tether/signaling/signaling_client.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('both ends see the same certificates and prove themselves',
      (_) async {
    SharedPreferences.setMockInitialValues({}); // never this user's real data
    final server = Uri.parse(const String.fromEnvironment('TETHER_SIGNALING',
        defaultValue: 'ws://127.0.0.1:8971'));
    const room = 'THR-AUTH-TEST';
    final trust = await TrustStore.load();
    final salt = MasterPassword.randomBytes(16);
    await trust.setMasterVerifier(
        saltB64: base64Encode(salt),
        keyB64: base64Encode(await MasterPassword.deriveKey('pw', salt)));

    final hostSignal = await SignalingClient.connect(server, room, 'host');
    final host = await PeerSession.asHost(hostSignal);
    final remote = await PeerSession.asRemote(
        await SignalingClient.connect(server, room, 'remote'));
    final clock = Stopwatch()..start();
    for (final (name, p) in [('host', host), ('remote', remote)]) {
      p.connectionState.listen((s) {
        // ignore: avoid_print
        print('$name ${clock.elapsedMilliseconds} ms: ${s.name}');
      });
    }
    final hostSide =
        HostAuth(trust: trust, onApprovalNeeded: (name, pub) async => true)
            .run(host);
    final auth =
        RemoteAuth(identity: await DeviceIdentity.load(), deviceName: 'QA');
    final stuck = Timer(const Duration(seconds: 8), () async {
      for (final (name, p) in [('host', host), ('remote', remote)]) {
        for (final r in await p.pc.getStats()) {
          if (!const {'candidate-pair', 'local-candidate', 'remote-candidate', 'transport'}.contains(r.type)) continue;
          final v = r.values;
          // ignore: avoid_print
          print('$name ${r.type} ${r.id} ${[
            for (final k in const ['state', 'nominated', 'candidateType', 'address', 'ip', 'port', 'protocol', 'localCandidateId', 'remoteCandidateId', 'requestsSent', 'responsesReceived', 'requestsReceived', 'responsesSent', 'dtlsState', 'iceState', 'bytesSent', 'bytesReceived'])
              if (v[k] != null) '$k=${v[k]}'
          ].join(' ')}');
        }
      }
    });
    final result = await auth.run(remote, 'pw');
    stuck.cancel();

    final a = (await host.binding())!;
    final b = (await remote.binding())!;
    // ignore: avoid_print
    print('host sees   ${a.host.substring(0, 30)}… / ${a.remote.substring(0, 30)}…');
    expect((b.host, b.remote), (a.host, a.remote));
    expect(a.host, isNot(a.remote));
    expect((await hostSide).ok, isTrue);
    expect(result['ok'], isTrue);
    expect(auth.provedHost, isTrue);
    await remote.close();
    await host.close();
  });
}
