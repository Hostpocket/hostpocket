import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persistent ed25519 device identity. The public key IS the device's
/// identity; the human-readable device ID (and signaling room name) is a
/// truncated hash of it, formatted like `THR-4F2K-9QMD`.
class DeviceIdentity {
  DeviceIdentity._(this._keyPair, this.publicKeyBytes, this.deviceId);

  final SimpleKeyPair _keyPair;
  final Uint8List publicKeyBytes;
  final String deviceId;

  static const _prefsKey = 'tether.device_identity.v1';
  static final _ed25519 = Ed25519();

  static Future<DeviceIdentity> load() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_prefsKey);
    if (stored != null) {
      final seed = base64Decode(stored);
      final kp = await _ed25519.newKeyPairFromSeed(seed);
      return _from(kp);
    }
    final kp = await _ed25519.newKeyPair();
    final seed = await kp.extractPrivateKeyBytes();
    await prefs.setString(_prefsKey, base64Encode(seed));
    return _from(kp);
  }

  static Future<DeviceIdentity> _from(SimpleKeyPair kp) async {
    final pub = Uint8List.fromList((await kp.extractPublicKey()).bytes);
    final digest = await Sha256().hash(pub);
    return DeviceIdentity._(kp, pub, formatDeviceId(digest.bytes));
  }

  /// `THR-XXXX-XXXX` from the first 5 bytes of the pubkey hash (Crockford
  /// base32: no 0/O/1/I confusion when read over the phone).
  static String formatDeviceId(List<int> hashBytes) {
    const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
    var bits = 0, acc = 0;
    final chars = <String>[];
    for (final b in hashBytes.take(5)) {
      acc = (acc << 8) | b;
      bits += 8;
      while (bits >= 5) {
        bits -= 5;
        chars.add(alphabet[(acc >> bits) & 31]);
      }
    }
    final s = chars.join();
    return 'THR-${s.substring(0, 4)}-${s.substring(4, 8)}';
  }

  Future<Uint8List> sign(List<int> message) async {
    final sig = await _ed25519.sign(message, keyPair: _keyPair);
    return Uint8List.fromList(sig.bytes);
  }

  static Future<bool> verify(
      List<int> message, List<int> signature, List<int> publicKey) {
    return _ed25519.verify(
      message,
      signature: Signature(signature,
          publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519)),
    );
  }
}

/// 6-character pairing short code (spoken/typed once, then devices trust keys).
String generateShortCode() {
  const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  final rng = Random.secure();
  return List.generate(6, (_) => alphabet[rng.nextInt(alphabet.length)]).join();
}
