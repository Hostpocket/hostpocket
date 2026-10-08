// Servers module — SSH key vault (Termius-style). Stores labeled private keys:
// non-secret metadata (label, type) lives in prefs; the PEM + passphrase live
// ONLY in the OS keychain (flutter_secure_storage), never in prefs or profile
// JSON. Import your AWS .pem files (paste, or scan ~/.ssh, ~/Downloads, ~/.aws)
// and assign a key to a server. Purely local; no network.

import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Non-secret metadata for one stored key. The PEM + passphrase are secrets,
/// held in the keychain keyed by [id] — never serialized here.
class SshKey {
  const SshKey({
    required this.id,
    required this.label,
    required this.type,
    this.encrypted = false,
    this.source,
  });

  final String id;
  final String label;
  final String type; // RSA | ECDSA | ED25519 | OPENSSH | PKCS8 | key
  final bool encrypted; // PEM is passphrase-protected
  final String? source; // where it came from (filename), for display only

  SshKey copyWith({String? label}) => SshKey(
      id: id,
      label: label ?? this.label,
      type: type,
      encrypted: encrypted,
      source: source);

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'type': type,
        'encrypted': encrypted,
        if (source != null) 'source': source,
      };

  factory SshKey.fromJson(Map<String, dynamic> j) => SshKey(
        id: j['id'] as String,
        label: (j['label'] as String?)?.trim().isNotEmpty == true
            ? j['label'] as String
            : 'key',
        type: j['type'] as String? ?? 'key',
        encrypted: j['encrypted'] as bool? ?? false,
        source: j['source'] as String?,
      );
}

/// A private key found on disk during a scan — a candidate for import.
class DiscoveredKey {
  const DiscoveredKey({
    required this.path,
    required this.label,
    required this.type,
    required this.encrypted,
  });
  final String path;
  final String label;
  final String type;
  final bool encrypted;
}

/// The key vault. Singleton (loaded once at boot), matching the app's
/// OpsSettings/AlertEngine pattern.
class KeyStore extends ChangeNotifier {
  KeyStore._();
  static final KeyStore instance = KeyStore._();

  static const _prefsKey = 'tether.sshkeys.v1';
  static const _uuid = Uuid();
  static const _storage = FlutterSecureStorage();

  final List<SshKey> _keys = [];
  bool _loaded = false;

  List<SshKey> get keys => List.unmodifiable(_keys);
  bool get loaded => _loaded;
  bool get isEmpty => _keys.isEmpty;

  SshKey? byId(String id) {
    for (final k in _keys) {
      if (k.id == id) return k;
    }
    return null;
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(seconds: 3));
      final raw = prefs.getString(_prefsKey);
      _keys
        ..clear()
        ..addAll(_decode(raw ?? '[]'));
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  Future<void> _persist() async {
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _prefsKey, jsonEncode(_keys.map((k) => k.toJson()).toList()));
    } catch (_) {}
  }

  static List<SshKey> _decode(String raw) {
    try {
      final data = jsonDecode(raw);
      if (data is! List) return const [];
      return data
          .whereType<Map>()
          .map((m) => SshKey.fromJson(m.cast<String, dynamic>()))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  // --- secrets (keychain only) ----------------------------------------------
  String _pemKey(String id) => 'tether.sshkey.$id.pem';
  String _phraseKey(String id) => 'tether.sshkey.$id.passphrase';

  Future<String?> rawPem(String id) => _readSecret(_pemKey(id));
  Future<String?> passphrase(String id) => _readSecret(_phraseKey(id));
  Future<void> setPassphrase(String id, String v) =>
      _writeSecret(_phraseKey(id), v);
  Future<void> forgetPassphrase(String id) => _deleteSecret(_phraseKey(id));

  Future<String?> _readSecret(String k) async {
    try {
      return await _storage.read(key: k);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeSecret(String k, String v) async {
    try {
      await _storage.write(key: k, value: v);
    } catch (_) {}
  }

  Future<void> _deleteSecret(String k) async {
    try {
      await _storage.delete(key: k);
    } catch (_) {}
  }

  // --- CRUD -----------------------------------------------------------------

  /// Validate + store a key from PEM text. Throws [FormatException] when the
  /// text isn't a usable private key.
  Future<SshKey> addFromPem({
    required String label,
    required String pem,
    String? passphrase,
    String? source,
  }) async {
    final text = pem.trim();
    if (!text.contains('-----BEGIN') || !text.contains('PRIVATE KEY')) {
      throw const FormatException(
          'Not a private key — expected a PEM/OpenSSH private key (not a .pub).');
    }
    bool encrypted = false;
    try {
      encrypted = SSHKeyPair.isEncryptedPem(text);
      if (!encrypted) SSHKeyPair.fromPem(text); // validate unencrypted keys
    } catch (_) {
      throw const FormatException('Could not parse that key — invalid PEM.');
    }
    final key = SshKey(
      id: _uuid.v4(),
      label: label.trim().isEmpty ? (source ?? 'key') : label.trim(),
      type: _typeOf(text),
      encrypted: encrypted,
      source: source,
    );
    await _writeSecret(_pemKey(key.id), text);
    if (passphrase != null && passphrase.isNotEmpty) {
      await _writeSecret(_phraseKey(key.id), passphrase);
    }
    _keys.add(key);
    await _persist();
    return key;
  }

  Future<void> rename(String id, String label) async {
    final i = _keys.indexWhere((k) => k.id == id);
    if (i < 0) return;
    _keys[i] = _keys[i].copyWith(label: label.trim());
    await _persist();
  }

  Future<void> remove(String id) async {
    _keys.removeWhere((k) => k.id == id);
    await _deleteSecret(_pemKey(id));
    await _deleteSecret(_phraseKey(id));
    await _persist();
  }

  // --- import / migration ---------------------------------------------------

  /// Scan where AWS .pem and SSH keys usually land, returning private keys not
  /// already imported (matched loosely by filename). The one-click "bring my
  /// Termius keys over" path.
  Future<List<DiscoveredKey>> scanCommonLocations() async {
    final home = _home();
    if (home == null) return const [];
    final dirs = [
      '$home/.ssh',
      '$home/Downloads',
      '$home/.aws',
      '$home/keys',
      '$home/.termius',
    ];
    final existing = _keys.map((k) => (k.source ?? k.label).toLowerCase()).toSet();
    final out = <DiscoveredKey>[];
    final seen = <String>{};
    for (final d in dirs) {
      final dir = Directory(d);
      if (!await dir.exists()) continue;
      List<FileSystemEntity> entries;
      try {
        entries = await dir.list().toList();
      } catch (_) {
        continue;
      }
      for (final e in entries) {
        if (e is! File) continue;
        final name = e.path.split('/').last;
        if (name.endsWith('.pub') ||
            name == 'known_hosts' ||
            name == 'known_hosts.old' ||
            name == 'config' ||
            name == 'authorized_keys') {
          continue;
        }
        // Only small, regular files. ~/.ssh is full of control-master SOCKETS
        // (and agent pipes) that would hang or error on read — skip them.
        try {
          final st = await e.stat();
          if (st.type != FileSystemEntityType.file) continue;
          if (st.size <= 0 || st.size > 1024 * 1024) continue;
        } catch (_) {
          continue;
        }
        String raw;
        try {
          raw = await e.readAsString().timeout(const Duration(seconds: 2));
        } catch (_) {
          continue;
        }
        // Must actually look like a PEM private key, not merely contain the
        // words. isEncryptedPem throws on non-PEM text, so guard it and skip
        // anything that isn't a parseable key rather than aborting the scan.
        if (!raw.contains('-----BEGIN') || !raw.contains('PRIVATE KEY')) {
          continue;
        }
        if (!seen.add(e.path)) continue;
        if (existing.contains(name.toLowerCase())) continue;
        bool enc;
        try {
          enc = SSHKeyPair.isEncryptedPem(raw);
        } catch (_) {
          continue;
        }
        out.add(DiscoveredKey(
          path: e.path,
          label: name,
          type: _typeOf(raw),
          encrypted: enc,
        ));
      }
    }
    out.sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    return out;
  }

  /// Import a set of discovered key files (label = filename). Returns the count.
  Future<int> importPaths(Iterable<String> paths) async {
    var n = 0;
    for (final p in paths) {
      try {
        final pem = await File(p).readAsString();
        final name = p.split('/').last;
        await addFromPem(label: name, pem: pem, source: name);
        n++;
      } catch (_) {
        // Skip unreadable/invalid; keep importing the rest.
      }
    }
    return n;
  }

  static String _typeOf(String pem) {
    if (pem.contains('BEGIN RSA PRIVATE KEY')) return 'RSA';
    if (pem.contains('BEGIN EC PRIVATE KEY')) return 'ECDSA';
    if (pem.contains('BEGIN DSA PRIVATE KEY')) return 'DSA';
    if (pem.contains('BEGIN OPENSSH PRIVATE KEY')) return 'OPENSSH';
    if (pem.contains('BEGIN PRIVATE KEY')) return 'PKCS8';
    return 'key';
  }

  static String? _home() {
    final env = Platform.environment;
    return env['HOME'] ?? env['USERPROFILE'];
  }
}
