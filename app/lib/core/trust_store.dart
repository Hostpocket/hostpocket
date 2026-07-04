import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// A remote device the host has approved.
class TrustedDevice {
  TrustedDevice({required this.publicKeyB64, required this.name, required this.approvedAt});

  final String publicKeyB64;
  final String name;
  final DateTime approvedAt;

  Map<String, dynamic> toJson() =>
      {'pub': publicKeyB64, 'name': name, 'at': approvedAt.toIso8601String()};

  static TrustedDevice fromJson(Map<String, dynamic> j) => TrustedDevice(
        publicKeyB64: j['pub'] as String,
        name: j['name'] as String,
        approvedAt: DateTime.parse(j['at'] as String),
      );
}

/// Host-side allow-list + master-password verifier storage.
///
/// NOTE(hardening, Phase 8): move the verifier key into the OS keychain
/// (flutter_secure_storage); shared_preferences is fine for the allow-list.
class TrustStore {
  TrustStore(this._prefs);

  final SharedPreferences _prefs;
  static const _devicesKey = 'tether.trusted_devices.v1';
  static const _verifierKey = 'tether.master_verifier.v1';

  static Future<TrustStore> load() async =>
      TrustStore(await SharedPreferences.getInstance());

  List<TrustedDevice> get devices {
    final raw = _prefs.getString(_devicesKey);
    if (raw == null) return const [];
    return [
      for (final e in (jsonDecode(raw) as List))
        TrustedDevice.fromJson((e as Map).cast<String, dynamic>()),
    ];
  }

  bool isTrusted(String publicKeyB64) =>
      devices.any((d) => d.publicKeyB64 == publicKeyB64);

  Future<void> trust(TrustedDevice device) async {
    final list = devices.where((d) => d.publicKeyB64 != device.publicKeyB64).toList()
      ..add(device);
    await _prefs.setString(_devicesKey, jsonEncode([for (final d in list) d.toJson()]));
  }

  Future<void> revoke(String publicKeyB64) async {
    final list = devices.where((d) => d.publicKeyB64 != publicKeyB64).toList();
    await _prefs.setString(_devicesKey, jsonEncode([for (final d in list) d.toJson()]));
  }

  /// {saltB64, keyB64} — argon2id-derived verifier for the master password.
  Map<String, String>? get masterVerifier {
    final raw = _prefs.getString(_verifierKey);
    if (raw == null) return null;
    return (jsonDecode(raw) as Map).cast<String, String>();
  }

  Future<void> setMasterVerifier({required String saltB64, required String keyB64}) =>
      _prefs.setString(_verifierKey, jsonEncode({'salt': saltB64, 'key': keyB64}));

  bool get hasMasterPassword => masterVerifier != null;
}
