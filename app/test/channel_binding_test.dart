import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/core/auth.dart';
import 'package:tether/core/channel_binding.dart';
import 'package:tether/core/device_identity.dart';
import 'package:tether/core/protocol.dart';
import 'package:tether/core/trust_store.dart';

import 'power_user_2/fakes.dart';

/// One end of a wire; [edit] lets a test tamper with what it sends.
class Wire extends FakePeer {
  Wire(this.view);
  ChannelBinding? view;
  late Wire other;
  Map<String, dynamic> Function(Map<String, dynamic>)? edit;

  @override
  Future<ChannelBinding?> binding() async => view;
  @override
  void send(String channel, Map<String, dynamic> msg) {
    super.send(channel, msg);
    final m = (jsonDecode(jsonEncode(msg)) as Map).cast<String, dynamic>();
    Timer.run(() => other.receive(channel, edit?.call(m) ?? m));
  }
}

const honest = ChannelBinding(host: 'sha-256 AA', remote: 'sha-256 BB');

void main() {
  late TrustStore trust;
  late DeviceIdentity phone;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    trust = await TrustStore.load();
    phone = await DeviceIdentity.load();
    final salt = MasterPassword.randomBytes(16);
    await trust.setMasterVerifier(
        saltB64: base64Encode(salt),
        keyB64: base64Encode(await MasterPassword.deriveKey('pw', salt)));
  });

  Future<(HostAuthResult, Map<String, dynamic>, RemoteAuth)> meet({
    ChannelBinding? host = honest,
    ChannelBinding? remote = honest,
    bool requireBound = false,
    Map<String, dynamic> Function(Map<String, dynamic>)? fromHost,
    Map<String, dynamic> Function(Map<String, dynamic>)? fromPhone,
  }) async {
    final h = Wire(host)..edit = fromHost, r = Wire(remote)..edit = fromPhone;
    h.other = r;
    r.other = h;
    final ra = RemoteAuth(
        identity: phone, deviceName: 'QA', requireBound: requireBound);
    final phoneSide = ra.run(r, 'pw');
    final hostSide = HostAuth(trust: trust, onApprovalNeeded: (name, pub) async => true)
        .run(h)
        .timeout(const Duration(seconds: 2),
            onTimeout: () => HostAuthResult(ok: false));
    return (await hostSide, await phoneSide, ra);
  }

  Map<String, dynamic> strip(Map<String, dynamic> m) => {...m}..remove('b');

  test('both prove themselves over the same connection', () async {
    final (h, r, auth) = await meet();
    expect(h.ok, isTrue);
    expect(r['ok'], isTrue);
    expect(auth.provedHost, isTrue);
    expect(trust.devices.single.bound, isTrue);
  });

  test('a server in the middle sees two connections: refused', () async {
    final (h, r, _) = await meet(
        host: const ChannelBinding(host: 'sha-256 AA', remote: 'sha-256 EVIL'),
        remote:
            const ChannelBinding(host: 'sha-256 EVIL', remote: 'sha-256 BB'));
    expect(h.ok, isFalse);
    expect(r['ok'], isFalse);
  });

  test('someone who says yes without knowing the password is refused',
      () async {
    final (_, r, auth) = await meet(
        fromHost: (m) => m['t'] == 'auth-result' ? ({...m}..remove('hp')) : m);
    expect(r['ok'], isFalse);
    expect(auth.provedHost, isFalse);
  });

  test('apps from before still connect, in both directions', () async {
    var (h, r, auth) = await meet(host: null); // old computer
    expect((h.ok, r['ok'], auth.provedHost), (true, true, false));
    (h, r, auth) = await meet(remote: null); // old phone app
    expect((h.ok, r['ok'], auth.provedHost), (true, true, false));
  });

  test('after one proper sign-in, stripping the check does not work', () async {
    await meet();
    final (h, r, _) = await meet(fromHost: strip);
    expect(h.ok, isFalse, reason: 'the computer remembers this phone');
    expect(r['ok'], isFalse);
    final (_, r2, _) = await meet(host: null, requireBound: true);
    expect(r2['ok'], isFalse, reason: 'the phone remembers this computer');
  });

  test('fingerprints: order, case and line ends do not matter; extras do', () {
    const a = 'v=0\r\na=fingerprint:sha-256 ab:CD\r\nm=x\r\na=fingerprint:SHA-256 AB:cd\r\n';
    expect(ChannelBinding.fingerprints(a), 'sha-256 AB:CD');
    expect(ChannelBinding.fingerprints('$a\na=fingerprint:sha-256 99:99'),
        isNot(ChannelBinding.fingerprints(a)));
    expect(ChannelBinding.fingerprints(null), isEmpty);
    expect(Channels.control, isNotEmpty);
  });
}
