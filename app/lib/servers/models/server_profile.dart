// Servers module — immutable server connection profile.
//
// Additive to Tether: nothing here touches the WebRTC/signaling host/remote
// flows. Secrets (passphrase/password) are NEVER stored in this model or its
// JSON — they live in flutter_secure_storage keyed by [id]. This model only
// holds non-secret connection metadata, safe to persist in shared_preferences.

import 'dart:convert';

/// How we authenticate to a server.
///
/// - [defaultKeys]: try the user's existing OpenSSH keys (~/.ssh/id_ed25519,
///   ~/.ssh/id_rsa) — the common case, mirrors plain `ssh user@host`.
/// - [keyFile]: an explicit private-key path ([identityFile]); an optional
///   passphrase is read from secure storage at connect time.
/// - [password]: interactive password auth; the password is read from secure
///   storage (or prompted) at connect time, never persisted in plaintext.
enum ServerAuthMode { defaultKeys, keyFile, vaultKey, password }

ServerAuthMode _authFromName(String? n) => switch (n) {
      'keyFile' => ServerAuthMode.keyFile,
      'vaultKey' => ServerAuthMode.vaultKey,
      'password' => ServerAuthMode.password,
      _ => ServerAuthMode.defaultKeys,
    };

/// Non-secret connection metadata for one server. Immutable — mutate via
/// [copyWith], which returns a new instance (see coding-style: immutability).
class ServerProfile {
  const ServerProfile({
    required this.id,
    required this.label,
    required this.host,
    required this.username,
    this.port = 22,
    this.authMode = ServerAuthMode.defaultKeys,
    this.identityFile,
    this.keyId,
    this.wallpaper = 'aurora',
    this.color = 0xFF62E88B,
    this.loginAs,
    this.group = '',
    this.codeServerUrl,
  });

  /// Stable id (uuid). Also the secure-storage key namespace for this server.
  final String id;

  /// Human label shown in the picker and top bar (e.g. "docs box").
  final String label;

  final String host;
  final String username;
  final int port;

  final ServerAuthMode authMode;

  /// Absolute path to a private key, used only when [authMode] is keyFile.
  final String? identityFile;

  /// Vault key id (see KeyStore), used only when [authMode] is vaultKey.
  final String? keyId;

  /// Desktop wallpaper key (see wallpaper.dart) — gives each server its own
  /// identity, the way ServerUI themes each machine's desktop.
  final String wallpaper;

  /// Accent color (ARGB int) for this server's chrome and status dots.
  final int color;

  /// Optional service user to work as (e.g. "YELO"): the Terminal offers a
  /// one-tap `sudo su - <loginAs>`, and Processes lists that user's PM2 apps.
  final String? loginAs;

  /// Group/tag for organizing the picker (e.g. "beta", "prod"). Empty = none.
  final String group;

  /// Optional code-server URL (VS Code in the browser running on/near this box)
  /// shown in the "Code" app, e.g. https://yelo-llama.yelo.solutions/code.
  final String? codeServerUrl;

  /// `user@host` — the canonical short display of a target.
  String get target => '$username@$host';

  /// `user@host:port` when non-standard, else `user@host`.
  String get endpoint => port == 22 ? target : '$target:$port';

  ServerProfile copyWith({
    String? label,
    String? host,
    String? username,
    int? port,
    ServerAuthMode? authMode,
    String? identityFile,
    bool clearIdentityFile = false,
    String? keyId,
    bool clearKeyId = false,
    String? wallpaper,
    int? color,
    String? loginAs,
    bool clearLoginAs = false,
    String? group,
    String? codeServerUrl,
    bool clearCodeServerUrl = false,
  }) {
    return ServerProfile(
      id: id,
      label: label ?? this.label,
      host: host ?? this.host,
      username: username ?? this.username,
      port: port ?? this.port,
      authMode: authMode ?? this.authMode,
      identityFile:
          clearIdentityFile ? null : (identityFile ?? this.identityFile),
      keyId: clearKeyId ? null : (keyId ?? this.keyId),
      wallpaper: wallpaper ?? this.wallpaper,
      color: color ?? this.color,
      loginAs: clearLoginAs ? null : (loginAs ?? this.loginAs),
      group: group ?? this.group,
      codeServerUrl: clearCodeServerUrl
          ? null
          : (codeServerUrl ?? this.codeServerUrl),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'host': host,
        'username': username,
        'port': port,
        'authMode': authMode.name,
        if (identityFile != null) 'identityFile': identityFile,
        if (keyId != null) 'keyId': keyId,
        'wallpaper': wallpaper,
        'color': color,
        if (loginAs != null) 'loginAs': loginAs,
        if (group.isNotEmpty) 'group': group,
        if (codeServerUrl != null) 'codeServerUrl': codeServerUrl,
      };

  factory ServerProfile.fromJson(Map<String, dynamic> j) => ServerProfile(
        id: j['id'] as String,
        label: (j['label'] as String?)?.trim().isNotEmpty == true
            ? j['label'] as String
            : (j['host'] as String? ?? 'server'),
        host: j['host'] as String,
        username: j['username'] as String? ?? 'root',
        port: (j['port'] as num?)?.toInt() ?? 22,
        authMode: _authFromName(j['authMode'] as String?),
        identityFile: j['identityFile'] as String?,
        keyId: j['keyId'] as String?,
        wallpaper: j['wallpaper'] as String? ?? 'aurora',
        color: (j['color'] as num?)?.toInt() ?? 0xFF62E88B,
        loginAs: (j['loginAs'] as String?)?.trim().isNotEmpty == true
            ? (j['loginAs'] as String).trim()
            : null,
        group: (j['group'] as String?)?.trim() ?? '',
        codeServerUrl: (j['codeServerUrl'] as String?)?.trim().isNotEmpty == true
            ? (j['codeServerUrl'] as String).trim()
            : null,
      );

  static String encodeList(List<ServerProfile> list) =>
      jsonEncode(list.map((p) => p.toJson()).toList());

  static List<ServerProfile> decodeList(String raw) {
    try {
      final data = jsonDecode(raw);
      if (data is! List) return const [];
      return data
          .whereType<Map>()
          .map((m) => ServerProfile.fromJson(m.cast<String, dynamic>()))
          .toList();
    } catch (_) {
      // Corrupt prefs must never crash launch — start from an empty list.
      return const [];
    }
  }

  @override
  bool operator ==(Object other) => other is ServerProfile && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
