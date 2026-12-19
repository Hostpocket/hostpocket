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

  // NOT 'tether.signaling_url': a link must never be able to switch the relay
  // a device talks to (review #3). Custom-relay users re-enter it once.
  static const _keys = [
    'tether.recent_hosts',
    'tether.last_host',
    'tether.analytics.aid.v1', // same device keeps one anonymous id
    'tether.analytics.team.v1',
  ];
  static const _consentKey = 'tether.analytics.consent.v1';
  static const _noticeKey = 'tether.analytics.notice_shown.v1';
  static const _maxImport = 24000; // 8 computers fit many times over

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
        if (frag.length > _maxImport) throw const FormatException('too big');
        final raw = utf8.decode(base64Url.decode(base64Url.normalize(frag.substring(7))));
        final data = (jsonDecode(raw) as Map).cast<String, dynamic>();
        final p = await SharedPreferences.getInstance()
            .timeout(const Duration(seconds: 3));
        final fresh = p.getString('tether.recent_hosts') == null;
        for (final k in _keys) {
          if (!fresh) break;
          final v = data[k];
          if (v is! String || v.isEmpty || v.length > 4000) continue;
          if (k == 'tether.recent_hosts') {
            final merged = _mergeRecents(p.getString(k), v);
            if (merged != null) p.setString(k, merged);
          } else if (k == 'tether.last_host') {
            if (RegExp(r'^[A-Z0-9-]{4,24}$').hasMatch(v)) p.setString(k, v);
          } else if (k == 'tether.analytics.aid.v1') {
            if (RegExp(r'^[0-9a-f-]{36}$').hasMatch(v)) p.setString(k, v);
          } else {
            p.setString(k, v);
          }
        }
        // Someone who turned analytics OFF stays off after moving (review #5).
        if (data[_consentKey] == 'false') p.setBool(_consentKey, false);
        // Only someone who really used the old address has been through
        // onboarding and seen the analytics notice there. An arbitrary link
        // must not hide the notice from a first-time visitor.
        if (p.getString('tether.recent_hosts') != null) {
          p.setBool('tether.onboarded.v2', true);
        }
        if (data[_noticeKey] == 'true') p.setBool(_noticeKey, true);
      } catch (_) {/* bad payload: start fresh, never crash */}
    }
    if (consumed) clearUrlFragmentAndQuery();
  }

  @visibleForTesting
  static String? debugMergeRecents(String? mine, String theirs) =>
      _mergeRecents(mine, theirs);

  /// Merge imported saved computers into ours. Malformed input never
  /// overwrites healthy local data (review #3): invalid entries are dropped and
  /// a wholly invalid import returns null (= keep what we have).
  static String? _mergeRecents(String? mine, String theirs) {
    List<Map<String, dynamic>> clean(String? raw) {
      if (raw == null) return [];
      try {
        final l = jsonDecode(raw);
        if (l is! List) return [];
        return [
          for (final e in l)
            if (e is Map &&
                e['id'] is String &&
                RegExp(r'^[A-Z0-9-]{4,24}$').hasMatch(e['id'] as String))
              {
                'id': e['id'],
                if (e['name'] is String)
                  'name': (e['name'] as String).length > 80
                      ? (e['name'] as String).substring(0, 80)
                      : e['name'],
              },
        ];
      } catch (_) {
        return [];
      }
    }
    // A move lands in an empty browser. If computers are already saved here,
    // a link must not add to, reorder or replace them (review 2).
    if (clean(mine).isNotEmpty) return null;
    final b = clean(theirs);
    if (b.isEmpty) return null;
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final e in b) {
      if (seen.add(e['id'] as String)) out.add(e);
    }
    return jsonEncode(out.take(8).toList());
  }

  /// The new address with this browser's saved computers attached.
  static Future<String> moveUrl() async {
    final data = <String, String>{};
    try {
      final p = await SharedPreferences.getInstance()
          .timeout(const Duration(seconds: 3));
      for (final k in [..._keys, _consentKey, _noticeKey]) {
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
