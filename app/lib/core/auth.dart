import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../core/protocol.dart';
import '../session/peer_session.dart';
import 'device_identity.dart';
import 'trust_store.dart';

/// P2P master-password verification (defense-in-depth layer 2; layer 1 is the
/// device allow-list, layer 0 is DTLS itself).
///
/// The password NEVER touches the signaling server and never crosses the wire,
/// even encrypted:
///   host  -> remote : argon2id params + salt + fresh nonce
///   remote          : k = argon2id(password, salt); proof = HMAC-SHA256(k, nonce)
///   remote -> host  : proof + device pubkey + ed25519 sig over nonce
///   host            : recompute HMAC from stored k; constant-time compare;
///                     check pubkey against allow-list (or queue for approval)
abstract final class MasterPassword {
  static Argon2id kdf({int memoryKib = 65536, int iterations = 3, int parallelism = 1}) =>
      Argon2id(
        memory: memoryKib,
        iterations: iterations,
        parallelism: parallelism,
        hashLength: 32,
      );

  static Uint8List randomBytes(int n) {
    final rng = Random.secure();
    return Uint8List.fromList(List.generate(n, (_) => rng.nextInt(256)));
  }

  /// In-memory memo of the last derivation. Argon2id (64 MiB) is pure Dart
  /// on the web build and takes many seconds on a phone; a reconnect to the
  /// same host (same salt + params + password) must not pay that again.
  /// Memory only — never persisted; the password itself is already held in
  /// memory by RemoteEngine for silent re-auth.
  static String? _memoKey;
  static Uint8List? _memoVal;

  static Future<Uint8List> deriveKey(String password, List<int> salt,
      {int memoryKib = 65536, int iterations = 3, int parallelism = 1}) async {
    final id = '${base64Encode(salt)}|$memoryKib|$iterations|$parallelism|'
        '${base64Encode(utf8.encode(password))}';
    if (_memoKey == id && _memoVal != null) return _memoVal!;
    final k = await kdf(
      memoryKib: memoryKib,
      iterations: iterations,
      parallelism: parallelism,
    ).deriveKeyFromPassword(password: password, nonce: salt);
    final bytes = Uint8List.fromList(await k.extractBytes());
    _memoKey = id;
    _memoVal = bytes;
    return bytes;
  }

  static Future<Uint8List> proof(List<int> key, List<int> nonce) async {
    final mac = await Hmac.sha256().calculateMac(nonce, secretKey: SecretKey(key));
    return Uint8List.fromList(mac.bytes);
  }

  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

/// Result of a completed host-side handshake.
class HostAuthResult {
  HostAuthResult({required this.ok, this.devicePubKeyB64, this.deviceName, this.pendingApproval = false});
  final bool ok;
  final String? devicePubKeyB64;
  final String? deviceName;
  final bool pendingApproval;
}

/// Host side of the handshake. Runs on the `control` channel as soon as it
/// opens; every other service waits for [run] to return ok.
class HostAuth {
  HostAuth({required this.trust, required this.onApprovalNeeded});

  final TrustStore trust;

  /// UI hook: show "device X wants to connect — approve?" Returns the verdict.
  final Future<bool> Function(String deviceName, String pubKeyB64) onApprovalNeeded;

  // Brute-force guard: master-password failures are counted across all
  // sessions; 5 within 10 minutes locks auth for 10 minutes (the attacker
  // pays the Argon2 cost per guess, but the host check alone is cheap).
  static final _failures = <DateTime>[];
  static DateTime? _lockedUntil;

  static bool get _locked {
    final l = _lockedUntil;
    return l != null && DateTime.now().isBefore(l);
  }

  static void _recordFailure() {
    final now = DateTime.now();
    _failures
      ..add(now)
      ..removeWhere((t) => now.difference(t) > const Duration(minutes: 10));
    if (_failures.length >= 5) {
      _lockedUntil = now.add(const Duration(minutes: 10));
      _failures.clear();
    }
  }

  Future<HostAuthResult> run(PeerSession peer) async {
    if (_locked) {
      await peer.ready(Channels.control).timeout(const Duration(seconds: 30));
      peer.send(Channels.control, ControlMsg.authResult(
          ok: false, reason: 'too many wrong passwords — try again in 10 minutes'));
      return HostAuthResult(ok: false);
    }
    final verifier = trust.masterVerifier;
    if (verifier == null) {
      // Not set up yet — refuse remotes until the host finishes onboarding.
      peer.send(Channels.control,
          ControlMsg.authResult(ok: false, reason: 'host not set up'));
      return HostAuthResult(ok: false);
    }

    // Bounded: if ICE never comes up the channel never opens, and an
    // un-timed await here once wedged the host's whole accept loop.
    await peer
        .ready(Channels.control)
        .timeout(const Duration(seconds: 30));
    final nonce = MasterPassword.randomBytes(32);
    peer.send(
      Channels.control,
      ControlMsg.authChallenge(
        saltB64: verifier['salt']!,
        nonceB64: base64Encode(nonce),
      ),
    );

    final reply = await peer
        .on(Channels.control)
        .firstWhere((m) => m['t'] == 'auth-proof')
        .timeout(const Duration(seconds: 60));

    final expected =
        await MasterPassword.proof(base64Decode(verifier['key']!), nonce);
    final proofOk = MasterPassword.constantTimeEquals(
        base64Decode(reply['proof'] as String), expected);

    final pubB64 = reply['pub'] as String;
    final sigOk = await DeviceIdentity.verify(
        nonce, base64Decode(reply['sig'] as String), base64Decode(pubB64));

    if (!proofOk || !sigOk) {
      _recordFailure();
      peer.send(Channels.control,
          ControlMsg.authResult(ok: false, reason: 'bad credentials'));
      return HostAuthResult(ok: false);
    }

    final name = (reply['name'] as String?) ?? 'unknown device';
    final meta = (reply['meta'] as Map?)?.cast<String, String>();
    if (!trust.isTrusted(pubB64)) {
      peer.send(Channels.control,
          ControlMsg.authResult(ok: false, pendingApproval: true));
      final approved = await onApprovalNeeded(name, pubB64);
      if (!approved) {
        peer.send(Channels.control,
            ControlMsg.authResult(ok: false, reason: 'device rejected'));
        return HostAuthResult(ok: false);
      }
      await trust.trust(TrustedDevice(
        publicKeyB64: pubB64,
        name: name,
        approvedAt: DateTime.now(),
        os: meta?['os'],
        model: meta?['model'],
        lastSeenAt: DateTime.now(),
      ));
    } else {
      // Known device back again: bump last-seen + refresh reported meta.
      await trust.touch(pubB64, os: meta?['os'], model: meta?['model']);
    }

    peer.send(Channels.control, ControlMsg.authResult(ok: true));
    // Prefer the owner's rename for the host status line.
    final display = trust.byKey(pubB64)?.displayName ?? name;
    return HostAuthResult(
        ok: true, devicePubKeyB64: pubB64, deviceName: display);
  }
}

/// Remote side of the handshake.
class RemoteAuth {
  RemoteAuth({required this.identity, required this.deviceName, this.meta});

  final DeviceIdentity identity;
  final String deviceName;

  static bool acceptableKdf(int m, int i, int p) =>
      m >= 65536 && m <= 262144 && i >= 3 && i <= 10 && p >= 1 && p <= 4;

  /// Structured device info ({os, model}) shown in the host's trust list.
  final Map<String, String>? meta;

  /// Answers the host's challenge with [password]. Resolves with the final
  /// auth-result message (ok / pending approval / rejected).
  Future<Map<String, dynamic>> run(PeerSession peer, String password) async {
    await peer
        .ready(Channels.control)
        .timeout(const Duration(seconds: 30));
    final challenge = await peer
        .on(Channels.control)
        .firstWhere((m) => m['t'] == 'auth-challenge')
        .timeout(const Duration(seconds: 30));

    final salt = base64Decode(challenge['salt'] as String);
    final nonce = base64Decode(challenge['nonce'] as String);
    final m = challenge['m'] as int? ?? 65536;
    final i = challenge['i'] as int? ?? 3;
    final par = challenge['p'] as int? ?? 1;
    // Every Hostpocket host has always used 64 MiB × 3. A weaker challenge
    // means something is impersonating the computer to get a proof it can
    // brute-force; a huge one would just hang the phone. Answer neither.
    if (!acceptableKdf(m, i, par) || salt.length < 16 || nonce.length < 16) {
      throw StateError('unsafe password challenge');
    }
    final key = await MasterPassword.deriveKey(
      password,
      salt,
      memoryKib: m,
      iterations: i,
      parallelism: par,
    );
    final proof = await MasterPassword.proof(key, nonce);
    final sig = await identity.sign(nonce);

    peer.send(
      Channels.control,
      ControlMsg.authProof(
        proofB64: base64Encode(proof),
        devicePubKeyB64: base64Encode(identity.publicKeyBytes),
        deviceName: deviceName,
        signatureB64: base64Encode(sig),
        meta: meta,
      ),
    );

    // May see a pending-approval result first, then the real verdict.
    return peer
        .on(Channels.control)
        .firstWhere((m) => m['t'] == 'auth-result' && m['pending'] != true)
        .timeout(const Duration(minutes: 3));
  }
}
