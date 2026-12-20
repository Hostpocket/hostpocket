// Real WebRTC: a second phone in the same room must not disturb the first.
//   PORT=8971 tether-signaling &
//   flutter test integration_test/two_phones_test.dart -d macos \
//     --dart-define=TETHER_SIGNALING=ws://127.0.0.1:8971/ws
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/core/auth.dart';
import 'package:tether/core/device_identity.dart';
import 'package:tether/core/protocol.dart';
import 'package:tether/core/trust_store.dart';
import 'package:tether/session/peer_session.dart';
import 'package:tether/signaling/signaling_client.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('strangers come and go, the first phone stays connected',
      (_) async {
    SharedPreferences.setMockInitialValues({});
    final server = Uri.parse(const String.fromEnvironment('TETHER_SIGNALING'));
    const room = 'THR-TWO-PHONES';
    final trust = await TrustStore.load();
    final salt = MasterPassword.randomBytes(16);
    await trust.setMasterVerifier(
        saltB64: base64Encode(salt),
        keyB64: base64Encode(await MasterPassword.deriveKey('pw', salt)));

    // The computer, as HostEngine does it: every newcomer gets its own
    // session, whoever signs in is the one in use.
    final signal = await SignalingClient.connect(server, room, 'host');
    final taken = <String>{};
    final signedIn = <PeerSession>[];
    final refused = <PeerSession>[];
    signal.messages.where((m) => m['type'] == 'peer-joined').listen((_) async {
      final early = <Map<String, dynamic>>[];
      final sub = signal.signals.listen(early.add);
      final p = await PeerSession.asHost(signal, replay: early, taken: taken);
      await sub.cancel();
      final r = await HostAuth(trust: trust, onApprovalNeeded: (a, b) async => true)
          .run(p)
          .catchError((_) => HostAuthResult(ok: false));
      (r.ok ? signedIn : refused).add(p);
      if (!r.ok) await p.close();
    });

    final identity = await DeviceIdentity.load();
    Future<(PeerSession, Map<String, dynamic>)> phone(String password) async {
      final p = await PeerSession.asRemote(
          await SignalingClient.connect(server, room, 'remote'));
      final r = await RemoteAuth(identity: identity, deviceName: 'QA')
          .run(p, password)
          .timeout(const Duration(seconds: 40));
      return (p, r);
    }

    final (a, ra) = await phone('pw');
    expect(ra['ok'], isTrue);
    final host = signedIn.single;
    final heard = <int>[];
    a.on(Channels.control).where((m) => m['t'] == 'beat').listen((m) => heard.add(m['n'] as int));
    var n = 0;
    final beat = Timer.periodic(const Duration(milliseconds: 100),
        (_) => host.send(Channels.control, {'t': 'beat', 'n': n++}));

    // Two strangers at once, then one more.
    final tries = await Future.wait([phone('wrong'), phone('guess')]);
    expect([for (final (_, r) in tries) r['ok']], [false, false]);
    for (final (p, _) in tries) {
      await p.close();
      await p.signal.close();
    }
    // One that joins and says nothing.
    final silent = await SignalingClient.connect(server, room, 'remote');
    await Future<void>.delayed(const Duration(seconds: 1));
    // The first phone's connection can still be changed (screen starting).
    await host.renegotiate();
    await host.negotiationComplete.timeout(const Duration(seconds: 8));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    beat.cancel();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(a.isClosed, isFalse);
    expect(heard, [for (var i = 0; i < n; i++) i], reason: 'nothing lost meanwhile');

    // The owner's other phone gets in as before.
    final (b, rb) = await phone('pw');
    expect(rb['ok'], isTrue);
    expect(signedIn, hasLength(2));
    for (final p in [a, b, ...signedIn]) {
      await p.close();
    }
    await silent.close();
    await signal.close();
  }, timeout: const Timeout(Duration(minutes: 3)));

  // Only one of two waiting sessions may answer an app that sends no names:
  // it used to take the first answer and wait for the other's sign-in.
  testWidgets('an old app gets one answer when two devices arrive together',
      (_) async {
    final server = Uri.parse(const String.fromEnvironment('TETHER_SIGNALING'));
    final room = 'THR-OLD-${DateTime.now().millisecondsSinceEpoch}';
    final host = await SignalingClient.connect(server, room, 'host');
    final taken = <String>{};
    final a = await PeerSession.asHost(host, taken: taken);
    final b = await PeerSession.asHost(host, taken: taken);
    final old = await SignalingClient.connect(server, room, 'remote');
    final kinds = <Object?>[];
    old.signals.listen((p) => kinds.add(p['kind']));
    final pc = await createPeerConnection({});
    await pc.createDataChannel('control', RTCDataChannelInit());
    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    old.sendSignal({'kind': 'offer', 'sdp': offer.sdp});
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(kinds.where((k) => k == 'answer'), hasLength(1));
    for (final close in [a.close, b.close, pc.close, old.close, host.close]) {
      await close();
    }
  }, timeout: const Timeout(Duration(minutes: 1)));
}
