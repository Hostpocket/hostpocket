// The phone's and the computer's halves of a tunnel through a real signaling
// server, with the real sign-in on top.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/core/auth.dart';
import 'package:tether/core/device_identity.dart';
import 'package:tether/core/protocol.dart';
import 'package:tether/core/trust_store.dart';
import 'package:tether/session/peer_session.dart';
import 'package:tether/session/tunnel_session.dart';
import 'package:tether/signaling/signaling_client.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('signs in and carries small, large and many messages', (_) async {
    SharedPreferences.setMockInitialValues({});
    final server = Uri.parse(const String.fromEnvironment('TETHER_SIGNALING'));
    final room = 'THR-TUNNEL-${DateTime.now().millisecondsSinceEpoch}';
    final trust = await TrustStore.load();
    final salt = MasterPassword.randomBytes(16);
    await trust.setMasterVerifier(
        saltB64: base64Encode(salt),
        keyB64: base64Encode(await MasterPassword.deriveKey('pw', salt)));
    final hostSignal = await SignalingClient.connect(server, room, 'host');
    final hostReady = Completer<(TunnelSession, HostAuthResult)>();
    hostSignal.messages.firstWhere((m) => m['type'] == 'peer-joined').then((_) async {
      final early = <Map<String, dynamic>>[];
      final sub = hostSignal.signals.listen(early.add);
      final direct = await PeerSession.asHost(hostSignal, replay: early);
      await sub.cancel();
      final t = await TunnelSession.asHost(hostSignal, await direct.tunnelAsked);
      await direct.close();
      hostReady.complete((
        t,
        await HostAuth(trust: trust, onApprovalNeeded: (a, b) async => true).run(t)
      ));
    });
    final signal = await SignalingClient.connect(server, room, 'remote');
    final direct = await PeerSession.asRemote(signal);
    final phone = (await TunnelSession.asRemote(signal, direct.attempt!))!;
    await direct.close();
    final auth = RemoteAuth(identity: await DeviceIdentity.load(), deviceName: 'QA');
    final r = await auth.run(phone, 'pw');
    final (host, hr) = await hostReady.future;
    expect((r['ok'], hr.ok, auth.provedHost), (true, true, true));

    final w = Stopwatch()..start();
    final got = phone.on(Channels.terminal).take(301).toList();
    for (var i = 0; i < 300; i++) {
      host.send(Channels.terminal, {'t': 'data', 'i': i});
    }
    host.send(Channels.terminal, {'t': 'data', 'big': 'é' * 300000});
    final all = await got.timeout(const Duration(seconds: 20));
    expect([for (final m in all.take(300)) m['i']], [for (var i = 0; i < 300; i++) i]);
    expect((all.last['big'] as String).length, 300000);
    // ignore: avoid_print
    print('600 KB and 300 messages in ${w.elapsedMilliseconds} ms');

    final times = <int>[];
    host.on(Channels.control).where((m) => m['t'] == 'ping').listen((m) => host.send(Channels.control, {'t': 'pong'}));
    for (var i = 0; i < 5; i++) {
      final s = Stopwatch()..start();
      final pong = phone.on(Channels.control).firstWhere((m) => m['t'] == 'pong');
      phone.send(Channels.control, {'t': 'ping'});
      await pong;
      times.add(s.elapsedMilliseconds);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    // ignore: avoid_print
    print('round trips: $times ms');
    await phone.close();
    await host.done.timeout(const Duration(seconds: 3));
    await signal.close();
    await hostSignal.close();
  }, timeout: const Timeout(Duration(minutes: 2)));
}
