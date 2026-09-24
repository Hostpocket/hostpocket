import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import 'hard_refresh.dart';
import 'update_check.dart';

/// PWA self-heal: an installed Flutter PWA can keep serving a stale cached
/// bundle for a long time (the service worker updates lazily), so tap fixes
/// etc. "don't work" even though they're deployed. On launch we fetch a tiny,
/// cache-busted version.json written at deploy time; if it doesn't match the
/// bundled version, we hard-refresh once to pull the newest build.
Future<void> checkWebVersion() async {
  try {
    final resp = await http
        .get(Uri.parse('/version.json?t=${DateTime.now().millisecondsSinceEpoch}'))
        .timeout(const Duration(seconds: 5));
    if (resp.statusCode != 200) return;
    final deployed = (jsonDecode(resp.body) as Map)['version'] as String?;
    if (deployed == null || deployed == kTetherVersion) return;
    // A newer build is live but we're running an old cached one — bust it.
    // Loop guard: sessionStorage flag set to the deployed version we already
    // tried, so a genuinely stuck cache doesn't reload forever.
    const key = 'tether.autorefresh.tried';
    final tried = web.window.sessionStorage.getItem(key);
    if (tried == deployed) return;
    web.window.sessionStorage.setItem(key, deployed);
    await hardRefresh();
  } catch (_) {/* offline / no file — never block startup */}
}
