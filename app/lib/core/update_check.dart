import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';

/// The running app's version. Bump together with pubspec.yaml `version:` —
/// release tags are `v<this>`.
const kTetherVersion = '0.25.3';

/// Where updates live.
const kReleasesPage = 'https://github.com/ggaryaman12/tether-releases/releases/latest';

/// Checks GitHub for a newer release. Returns the newer version string
/// (e.g. "0.3.0") or null when up to date / offline / rate-limited.
///
/// Uses the public releases API — no auth, no server of ours, fails silent:
/// an update check must never break the app.
Future<String?> checkForUpdate() async {
  if (kIsWeb) return null; // PWA updates itself; skip the native HttpClient
  // Per-platform manifest first: platforms can ship on different versions
  // (e.g. Windows waits for CI while Mac is built locally). Without this a
  // Windows user would be told about a Mac-only release and download the
  // same build again.
  final perPlatform = await _platformLatest();
  if (perPlatform != null) {
    if (!_isNewer(perPlatform, kTetherVersion)) return null;
    return await _snoozed(perPlatform) ? null : perPlatform;
  }
  final body = await _getJson(
      'https://api.github.com/repos/ggaryaman12/tether-releases/releases/latest',
      headers: {'Accept': 'application/vnd.github+json'});
  if (body is! Map) return null;
  final tag = (body['tag_name'] as String? ?? '').replaceFirst('v', '');
  if (tag.isEmpty) return null;
  if (!_isNewer(tag, kTetherVersion)) return null;
  return await _snoozed(tag) ? null : tag;
}

const _snoozeKey = 'tether.update_snooze.v1';
const _snoozeFor = Duration(days: 3);

/// Hide the banner for [version] for 3 days (✕), or [forTime] (INSTALL). Before this, ✕ only lasted until the next launch, and INSTALL left
/// the banner up even when the updater had nothing newer to install (e.g. a
/// release that only shipped for another OS), so it nagged forever.
Future<void> snoozeUpdate(String version,
    [Duration forTime = _snoozeFor]) async {
  try {
    final p = await SharedPreferences.getInstance();
    await p.setString(
        _snoozeKey, '$version|${DateTime.now().subtract(_snoozeFor - forTime).millisecondsSinceEpoch}');
  } catch (_) {}
}

Future<bool> _snoozed(String version) async {
  try {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_snoozeKey);
    if (raw == null) return false;
    final parts = raw.split('|');
    if (parts.length != 2 || parts[0] != version) return false;
    final at = DateTime.fromMillisecondsSinceEpoch(int.tryParse(parts[1]) ?? 0);
    final age = DateTime.now().difference(at);
    // A timestamp in the future (clock changed) must not hide updates forever.
    return !age.isNegative && age < _snoozeFor;
  } catch (_) {
    return false;
  }
}

/// versions.json in tether-releases: {"macos":"0.24.5","windows":"0.23.3",...}
Future<String?> _platformLatest() async {
  final key = Platform.isMacOS
      ? 'macos'
      : Platform.isWindows
          ? 'windows'
          : Platform.isAndroid
              ? 'android'
              : Platform.isLinux
                  ? 'linux'
                  : null;
  if (key == null) return null;
  final body = await _getJson(
      'https://raw.githubusercontent.com/ggaryaman12/tether-releases/main/versions.json');
  final v = body is Map ? body[key] : null;
  return (v is String && v.isNotEmpty) ? v : null;
}

/// GET + decode JSON within 12 s and 1 MB; always closes the client. Null on
/// any failure.
Future<dynamic> _getJson(String url, {Map<String, String>? headers}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  Future<dynamic> get() async {
    final req = await client.getUrl(Uri.parse(url));
    headers?.forEach(req.headers.set);
    final res = await req.close();
    if (res.statusCode != 200) return null;
    final body = BytesBuilder(copy: false);
    await for (final chunk in res) {
      body.add(chunk);
      if (body.length > 1 << 20) return null;
    }
    return jsonDecode(utf8.decode(body.takeBytes()));
  }

  try {
    // connectionTimeout covers only the connection; a server that answers and
    // then stalls would hold us forever. Closing the client ends get().
    return await get().timeout(const Duration(seconds: 12));
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Simple semver compare: is [candidate] newer than [current]?
bool _isNewer(String candidate, String current) {
  List<int> parse(String v) => [
        for (final p in v.split('+').first.split('.'))
          int.tryParse(p.trim()) ?? 0,
      ];
  final a = parse(candidate), b = parse(current);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}
