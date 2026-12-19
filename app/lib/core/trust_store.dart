import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// A remote device the host has approved.
class TrustedDevice {
  TrustedDevice({
    required this.publicKeyB64,
    required this.name,
    required this.approvedAt,
    this.customName,
    this.os,
    this.model,
    this.lastSeenAt,
    this.bound = false,
  });

  final String publicKeyB64;

  /// Has signed in with a proof tied to the connection. From then on nothing
  /// weaker is accepted from it: a fallback would be what an attacker forces.
  final bool bound;

  /// Name the device reported at approval time ("Safari on iPhone").
  final String name;

  /// Owner-assigned name; wins over [name] everywhere it's shown.
  final String? customName;

  /// Structured meta reported by the device ('ios', 'web', …) + model.
  final String? os;
  final String? model;

  final DateTime approvedAt;
  final DateTime? lastSeenAt;

  String get displayName =>
      (customName?.trim().isNotEmpty ?? false) ? customName!.trim() : name;

  /// Short key fingerprint for the details view — enough to eyeball-match.
  String get fingerprint {
    final flat = publicKeyB64.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    return flat.length <= 12
        ? flat
        : '${flat.substring(0, 6)}…${flat.substring(flat.length - 6)}';
  }

  TrustedDevice copyWith({
    String? customName,
    String? os,
    String? model,
    DateTime? lastSeenAt,
    bool? bound,
  }) =>
      TrustedDevice(
        bound: bound ?? this.bound,
        publicKeyB64: publicKeyB64,
        name: name,
        approvedAt: approvedAt,
        customName: customName ?? this.customName,
        os: os ?? this.os,
        model: model ?? this.model,
        lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      );

  Map<String, dynamic> toJson() => {
        'pub': publicKeyB64,
        'name': name,
        'at': approvedAt.toIso8601String(),
        if (customName != null) 'rename': customName,
        if (os != null) 'os': os,
        if (model != null) 'model': model,
        if (lastSeenAt != null) 'seen': lastSeenAt!.toIso8601String(),
        if (bound) 'bound': true,
      };

  static TrustedDevice fromJson(Map<String, dynamic> j) => TrustedDevice(
        publicKeyB64: j['pub'] as String,
        name: j['name'] as String,
        approvedAt: DateTime.parse(j['at'] as String),
        customName: j['rename'] as String?,
        bound: j['bound'] == true,
        os: j['os'] as String?,
        model: j['model'] as String?,
        lastSeenAt:
            j['seen'] != null ? DateTime.tryParse(j['seen'] as String) : null,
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

  TrustedDevice? byKey(String publicKeyB64) {
    for (final d in devices) {
      if (d.publicKeyB64 == publicKeyB64) return d;
    }
    return null;
  }

  Future<void> _save(List<TrustedDevice> list) => _prefs.setString(
      _devicesKey, jsonEncode([for (final d in list) d.toJson()]));

  Future<void> trust(TrustedDevice device) async {
    final list = devices.where((d) => d.publicKeyB64 != device.publicKeyB64).toList()
      ..add(device);
    await _save(list);
  }

  /// Owner-assigned rename; empty/null clears back to the reported name.
  Future<void> rename(String publicKeyB64, String? customName) async {
    final trimmed = customName?.trim();
    await _save([
      for (final d in devices)
        d.publicKeyB64 == publicKeyB64
            ? TrustedDevice(
                publicKeyB64: d.publicKeyB64,
                name: d.name,
                approvedAt: d.approvedAt,
                customName: (trimmed?.isEmpty ?? true) ? null : trimmed,
                os: d.os,
                model: d.model,
                lastSeenAt: d.lastSeenAt,
                bound: d.bound,
              )
            : d,
    ]);
  }

  /// Update last-seen + refresh reported meta on every successful auth.
  Future<void> touch(String publicKeyB64,
      {String? os, String? model, bool bound = false}) async {
    await _save([
      for (final d in devices)
        d.publicKeyB64 == publicKeyB64
            ? d.copyWith(
                lastSeenAt: DateTime.now(),
                os: os,
                model: model,
                bound: d.bound || bound)
            : d,
    ]);
  }

  Future<void> revoke(String publicKeyB64) async {
    final list = devices.where((d) => d.publicKeyB64 != publicKeyB64).toList();
    await _save(list);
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
