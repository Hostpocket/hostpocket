// Servers module — profile store: load/persist server profiles and import
// hosts from ~/.ssh/config. ChangeNotifier, matching the app's existing
// engine pattern (HostEngine/RemoteEngine). Purely local; no network.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'server_profile.dart';

class ServerStore extends ChangeNotifier {
  ServerStore();

  static const _prefsKey = 'tether.servers.v1';
  static const _uuid = Uuid();

  final List<ServerProfile> _profiles = [];
  bool _loaded = false;

  /// Unmodifiable snapshot — callers never mutate our backing list directly.
  List<ServerProfile> get profiles => List.unmodifiable(_profiles);
  bool get loaded => _loaded;
  bool get isEmpty => _profiles.isEmpty;

  ServerProfile? byId(String id) {
    for (final p in _profiles) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(seconds: 3));
      final raw = prefs.getString(_prefsKey);
      _profiles
        ..clear()
        ..addAll(ServerProfile.decodeList(raw ?? '[]'));
    } catch (_) {
      // Never let slow/broken storage block the picker.
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> _persist() async {
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, ServerProfile.encodeList(_profiles));
    } catch (_) {
      // A failed write is non-fatal: the in-memory list stays correct for the
      // session; we just couldn't persist. Surfaced by callers if needed.
    }
  }

  /// Create a new profile with a fresh id and persist it.
  Future<ServerProfile> add({
    required String label,
    required String host,
    required String username,
    int port = 22,
    ServerAuthMode authMode = ServerAuthMode.defaultKeys,
    String? identityFile,
    String wallpaper = 'aurora',
    int color = 0xFF62E88B,
    String? loginAs,
    String group = '',
    String? codeServerUrl,
  }) async {
    final profile = ServerProfile(
      id: _uuid.v4(),
      label: label.trim().isEmpty ? host : label.trim(),
      host: host.trim(),
      username: username.trim().isEmpty ? 'root' : username.trim(),
      port: port,
      authMode: authMode,
      identityFile: identityFile,
      wallpaper: wallpaper,
      color: color,
      loginAs: loginAs,
      group: group.trim(),
      codeServerUrl: codeServerUrl,
    );
    _profiles.add(profile);
    await _persist();
    return profile;
  }

  Future<void> update(ServerProfile profile) async {
    final i = _profiles.indexWhere((p) => p.id == profile.id);
    if (i < 0) return;
    // Immutable swap — replace the element, don't mutate it in place.
    _profiles[i] = profile;
    await _persist();
  }

  Future<void> remove(String id) async {
    _profiles.removeWhere((p) => p.id == id);
    await _persist();
  }

  /// Append imported profiles (e.g. from ~/.ssh/config) and persist.
  Future<void> importProfiles(List<ServerProfile> list) async {
    if (list.isEmpty) return;
    _profiles.addAll(list);
    await _persist();
  }

  /// Move [id] to the front (most-recently-connected first in the picker).
  Future<void> promote(String id) async {
    final i = _profiles.indexWhere((p) => p.id == id);
    if (i <= 0) return;
    final p = _profiles.removeAt(i);
    _profiles.insert(0, p);
    await _persist();
  }

  /// Parse `~/.ssh/config` and return importable hosts not already present.
  /// Non-secret: reads Host/HostName/User/Port/IdentityFile only. Wildcards
  /// and match-all `Host *` blocks are skipped (they aren't real targets).
  Future<List<ServerProfile>> discoverFromSshConfig() async {
    final home = _homeDir();
    if (home == null) return const [];
    final file = File('$home/.ssh/config');
    if (!await file.exists()) return const [];

    List<String> lines;
    try {
      lines = await file.readAsLines();
    } catch (_) {
      return const [];
    }

    final found = <ServerProfile>[];
    String? alias, hostName, user, identity;
    int port = 22;

    void flush() {
      final a = alias;
      if (a == null || a.contains('*') || a.contains('?')) return;
      final host = hostName ?? a;
      final existing = _profiles.any(
          (p) => p.host == host && p.username == (user ?? p.username));
      if (existing) return;
      final idf = identity;
      found.add(ServerProfile(
        id: _uuid.v4(),
        label: a,
        host: host,
        username: user ?? 'root',
        port: port,
        authMode:
            idf != null ? ServerAuthMode.keyFile : ServerAuthMode.defaultKeys,
        identityFile: idf == null ? null : _expand(idf, home),
      ));
    }

    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final sp = line.indexOf(RegExp(r'[\s=]'));
      if (sp < 0) continue;
      final key = line.substring(0, sp).toLowerCase();
      final value = line.substring(sp + 1).trim();
      switch (key) {
        case 'host':
          flush();
          alias = value.split(RegExp(r'\s+')).first;
          hostName = null;
          user = null;
          identity = null;
          port = 22;
        case 'hostname':
          hostName = value;
        case 'user':
          user = value;
        case 'port':
          port = int.tryParse(value) ?? 22;
        case 'identityfile':
          identity = value;
      }
    }
    flush();
    return found;
  }

  static String _expand(String path, String home) =>
      path.startsWith('~') ? path.replaceFirst('~', home) : path;

  static String? _homeDir() {
    final env = Platform.environment;
    return env['HOME'] ?? env['USERPROFILE'];
  }
}
