import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'platform_bits.dart';

/// The web app moved from web-gold-three-59.vercel.app to
/// hostpocket-app.vercel.app. Both keep serving the same build; the old one
/// shows a nudge whose button carries the saved computers across in the URL
/// fragment (never sent to any server). Passwords and device keys are NOT
/// carried — the browser keeps those per-address on purpose.
class DomainMove {
  static const appUrl = 'https://hostpocket-app.vercel.app';
  static const legacyHosts = {'web-gold-three-59.vercel.app'};

  /// `?src=` the app was opened with (instagram, landing, moved …), captured
  /// before the address bar is cleaned. Null when opened plainly.
  static String? launchSrc;

  /// First-touch source carried from the landing page (`via=instagram`).
  static String? launchVia;

  /// Computer ID from a pairing-QR link (`?pair=THR-…`), if opened via one.
  static String? launchPair;

  /// `?team=1` / `?team=0` (mark/unmark this browser as a team device).
  static String? launchTeam;

  static bool get onLegacyDomain =>
      kIsWeb && legacyHosts.contains(currentHost());

  static const _keys = [
    'tether.recent_hosts',
    'tether.last_host',
    'tether.signaling_url',
    'tether.analytics.aid.v1', // same device keeps one anonymous id
    'tether.analytics.team.v1',
  ];

  /// Call once at startup, BEFORE Telemetry.init and before any page reads
  /// prefs. Imports a `#import=` payload and captures `?src=`.
  static Future<void> consumeLaunchUrl() async {
    if (!kIsWeb) return;
    final base = Uri.base;
    final src = base.queryParameters['src'] ?? base.queryParameters['utm_source'];
    if (src != null && src.isNotEmpty) {
      launchSrc = src.length > 24 ? src.substring(0, 24) : src;
    }
    launchTeam = base.queryParameters['team'];
    final frag = base.fragment;
    var consumed = launchSrc != null || base.queryParameters.containsKey('team');
    if (base.queryParameters.containsKey('via')) {
      final v = base.queryParameters['via']!;
      launchVia = v.length > 24 ? v.substring(0, 24) : v;
    }
    final pair = base.queryParameters['pair']?.trim().toUpperCase();
    if (pair != null && RegExp(r'^[A-Z0-9-]{4,24}$').hasMatch(pair)) {
      launchPair = pair;
      consumed = true;
      try {
        final p = await SharedPreferences.getInstance()
            .timeout(const Duration(seconds: 3));
        // Prefill the connect page. A custom relay (`s`) is deliberately NOT
        // taken from a link — only from an in-app QR scan.
        await p.setString('tether.last_host', pair);
        // They're mid-task (pairing): go straight to connect, no intro.
        await p.setBool('tether.onboarded.v2', true);
      } catch (_) {}
    }
    if (frag.startsWith('import=')) {
      consumed = true;
      try {
        final raw = utf8.decode(base64Url.decode(base64Url.normalize(frag.substring(7))));
        final data = (jsonDecode(raw) as Map).cast<String, dynamic>();
        final p = await SharedPreferences.getInstance()
            .timeout(const Duration(seconds: 3));
        for (final k in _keys) {
          final v = data[k];
          if (v is! String || v.isEmpty) continue;
          if (k == 'tether.recent_hosts') {
            p.setString(k, _mergeRecents(p.getString(k), v));
          } else {
            p.setString(k, v);
          }
        }
        // They've been through onboarding on the old address already.
        p.setBool('tether.onboarded.v2', true);
        p.setBool('tether.analytics.notice_shown.v1', true);
      } catch (_) {/* bad payload: start fresh, never crash */}
    }
    if (consumed) clearUrlFragmentAndQuery();
  }

  static String _mergeRecents(String? mine, String theirs) {
    try {
      final a = mine == null ? <dynamic>[] : jsonDecode(mine) as List;
      final b = jsonDecode(theirs) as List;
      final seen = <String>{};
      final out = <dynamic>[];
      for (final e in [...b, ...a]) {
        final id = (e as Map)['id']?.toString();
        if (id == null || !seen.add(id)) continue;
        out.add(e);
      }
      return jsonEncode(out.take(8).toList());
    } catch (_) {
      return theirs;
    }
  }

  /// The new address with this browser's saved computers attached.
  static Future<String> moveUrl() async {
    final data = <String, String>{};
    try {
      final p = await SharedPreferences.getInstance()
          .timeout(const Duration(seconds: 3));
      for (final k in _keys) {
        final v = p.get(k);
        if (v is String && v.isNotEmpty) data[k] = v;
        if (v is bool) data[k] = v.toString();
      }
    } catch (_) {}
    final payload = base64Url.encode(utf8.encode(jsonEncode(data)));
    return '$appUrl/?src=moved#import=$payload';
  }

  static Future<void> go() async => goTo(await moveUrl());
}
