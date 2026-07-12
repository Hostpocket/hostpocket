import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

/// The running app's version. Bump together with pubspec.yaml `version:` —
/// release tags are `v<this>`.
const kTetherVersion = '0.14.2';

/// Where updates live.
const kReleasesPage = 'https://github.com/ggaryaman12/tether-releases/releases/latest';

/// Checks GitHub for a newer release. Returns the newer version string
/// (e.g. "0.3.0") or null when up to date / offline / rate-limited.
///
/// Uses the public releases API — no auth, no server of ours, fails silent:
/// an update check must never break the app.
Future<String?> checkForUpdate() async {
  if (kIsWeb) return null; // PWA updates itself; skip the native HttpClient
  try {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    final req = await client.getUrl(Uri.parse(
        'https://api.github.com/repos/ggaryaman12/tether-releases/releases/latest'));
    req.headers.set('Accept', 'application/vnd.github+json');
    final res = await req.close();
    if (res.statusCode != 200) return null;
    final body = jsonDecode(await res.transform(utf8.decoder).join());
    client.close();
    final tag = (body['tag_name'] as String? ?? '').replaceFirst('v', '');
    if (tag.isEmpty) return null;
    return _isNewer(tag, kTetherVersion) ? tag : null;
  } catch (_) {
    return null;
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
