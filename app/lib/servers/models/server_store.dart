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
    String? keyId,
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
      keyId: keyId,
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

  /// Parse `~/.ssh/known_hosts` and return importable hosts not already
  /// present. Many people never create a `~/.ssh/config` (they just run
  /// `ssh user@host`), so known_hosts is where their servers actually live.
  /// Hashed entries (HashKnownHosts `|1|...`) can't be reversed and are
  /// skipped. known_hosts carries no username, so default to the local login
  /// name — exactly what a bare `ssh <host>` would use.
  Future<List<ServerProfile>> discoverFromKnownHosts() async {
    final home = _homeDir();
    if (home == null) return const [];
    final userByHost = await _inferHostUsers();
    final found = <ServerProfile>[];
    final seen = <String>{};
    for (final name in const ['known_hosts', 'known_hosts2']) {
      final file = File('$home/.ssh/$name');
      if (!await file.exists()) continue;
      List<String> lines;
      try {
        lines = await file.readAsLines();
      } catch (_) {
        continue;
      }
      for (final raw in lines) {
        final line = raw.trim();
        // Skip blanks, comments, hashed (|1|…) and @marker (cert/revoked) lines.
        if (line.isEmpty ||
            line.startsWith('#') ||
            line.startsWith('|') ||
            line.startsWith('@')) {
          continue;
        }
        final firstField = line.split(RegExp(r'\s+')).first;
        for (final token in firstField.split(',')) {
          final parsed = _parseHostToken(token);
          if (parsed == null) continue;
          final host = parsed.$1;
          final port = parsed.$2;
          if (host.isEmpty || host.contains('*') || host.contains('?')) {
            continue;
          }
          final key = '$host:$port';
          if (!seen.add(key)) continue;
          found.add(ServerProfile(
            id: _uuid.v4(),
            label: host,
            host: host,
            username: userByHost[host] ?? _loginName(),
            port: port,
            authMode: ServerAuthMode.defaultKeys,
          ));
        }
      }
    }
    return found;
  }

  /// All importable hosts from the user's SSH setup: `~/.ssh/config` first
  /// (richest — aliases + users), then anything in `known_hosts` not already
  /// covered. Deduped by host:port.
  Future<List<ServerProfile>> discoverImportableHosts() async {
    final fromConfig = await discoverFromSshConfig();
    final merged = <ServerProfile>[...fromConfig];
    final seen = <String>{for (final p in fromConfig) '${p.host}:${p.port}'};
    for (final p in await discoverFromKnownHosts()) {
      if (seen.add('${p.host}:${p.port}')) merged.add(p);
    }
    return merged;
  }

  /// Best-guess login user per host from local, non-secret sources: your
  /// existing saved servers (authoritative) and your shell history (`ssh
  /// user@host`, scp, rsync — most recent wins). known_hosts has no username,
  /// so this is what lets Import pre-fill the right user per server instead of
  /// a blanket default. Never leaves the machine.
  Future<Map<String, String>> _inferHostUsers() async {
    final map = <String, String>{};
    final home = _homeDir();
    if (home != null) {
      final re = RegExp(
          r'\b(?:ssh|scp|rsync|sftp)\b[^|&;>]*?([A-Za-z0-9._-]+)@([A-Za-z0-9._-]+)');
      for (final name in const ['.zsh_history', '.bash_history', '.sh_history']) {
        final f = File('$home/$name');
        if (!await f.exists()) continue;
        List<String> lines;
        try {
          lines = await f.readAsLines();
        } catch (_) {
          continue;
        }
        for (final line in lines) {
          for (final m in re.allMatches(line)) {
            map[m.group(2)!] = m.group(1)!; // later line = more recent, wins
          }
        }
      }
    }
    // Existing saved servers are authoritative — the user already set these.
    for (final p in _profiles) {
      map[p.host] = p.username;
    }
    return map;
  }

  /// Parse a known_hosts host token: plain `host`, or `[host]:port` for a
  /// non-standard port. Returns (host, port) or null when unusable.
  static (String, int)? _parseHostToken(String token) {
    final t = token.trim();
    if (t.isEmpty) return null;
    final m = RegExp(r'^\[(.+)\]:(\d+)$').firstMatch(t);
    if (m != null) return (m.group(1)!, int.tryParse(m.group(2)!) ?? 22);
    return (t, 22);
  }

  /// Local login name — the default SSH user when none is specified.
  static String _loginName() {
    final env = Platform.environment;
    final u = env['USER'] ?? env['LOGNAME'] ?? env['USERNAME'];
    return (u == null || u.trim().isEmpty) ? 'root' : u.trim();
  }

  static String _expand(String path, String home) =>
      path.startsWith('~') ? path.replaceFirst('~', home) : path;

  static String? _homeDir() {
    final env = Platform.environment;
    return env['HOME'] ?? env['USERPROFILE'];
  }
}
