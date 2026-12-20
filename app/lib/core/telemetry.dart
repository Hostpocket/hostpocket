import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'domain_move.dart';
import 'platform_bits.dart';

/// Anonymous, content-free usage analytics — the single choke-point every
/// event flows through. See docs/ANALYTICS-PLAN.md.
///
/// Guarantees enforced HERE so no call site can violate them:
///  - never sends content (only the whitelisted event names + tiny props);
///  - identity is a random install UUID, NOT the THR- pairing id, so this
///    data can never be joined to relay traffic;
///  - a single consent flag gates everything; off = zero network calls;
///  - fully fire-and-forget: telemetry can never delay or break the app.
class Telemetry {
  static const _endpoint = 'https://hostpocket-stats.vercel.app/api/t';
  static const _teamKey = 'tether.analytics.team.v1';
  static bool _team = false;
  static const _aidKey = 'tether.analytics.aid.v1';
  static const _consentKey = 'tether.analytics.consent.v1';
  static const _noticeKey = 'tether.analytics.notice_shown.v1';
  static const _lastVersionKey = 'tether.analytics.last_version.v1';

  static String? _aid;
  static bool _consent = true; // default on; first-run notice explains it
  static bool _ready = false;
  static final _queue = <Map<String, dynamic>>[];
  static String _platform = 'unknown';
  static String _version = '';

  static Future<void> init(
      {required String platform, required String version}) async {
    _platform = platform;
    _version = version;
    try {
      final p = await SharedPreferences.getInstance();
      _consent = p.getBool(_consentKey) ?? true;
      _aid = p.getString(_aidKey);
      if (_aid == null) {
        _aid = const Uuid().v4();
        await p.setString(_aidKey, _aid!);
      }
      // Team devices (ours + friends testing) are tagged so the dashboard can
      // exclude them: web via ?team=1 (team=0 clears), native via the
      // ~/.hostpocket-team marker file.
      final q = DomainMove.launchTeam;
      if (q == '1') await p.setString(_teamKey, '1');
      if (q == '0') await p.remove(_teamKey);
      _team = p.getString(_teamKey) == '1' || teamMarkerPresent();
      // Version change since last launch = an update was installed (Sparkle,
      // WinSparkle, APK, or a fresh PWA bundle). Queued; flushed below.
      final last = p.getString(_lastVersionKey);
      if (last != version) {
        await p.setString(_lastVersionKey, version);
        if (last != null && last.isNotEmpty) updateInstalled(last, version);
      }
    } catch (_) {
      _aid ??= const Uuid().v4();
    }
    _ready = true;
    // flush anything logged during startup — unless the user has opted out
    // (consent is only known now; events were queued before it loaded).
    final pending = List.of(_queue);
    _queue.clear();
    if (_consent && !_disabled) {
      for (final e in pending) {
        _post(e);
      }
    }
  }

  /// A coin flip that always lands the same way on this device (A/B tests).
  static bool get coin {
    final id = _aid;
    if (id == null || id.isEmpty) return Random().nextBool();
    return id.codeUnitAt(id.length - 1).isEven;
  }

  /// Consent controls. UI (settings toggle) calls setConsent.
  static bool get consent => _consent;
  static Future<void> setConsent(bool on) async {
    _consent = on;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_consentKey, on);
    } catch (_) {}
  }

  /// First-run notice gate: true the first time only.
  static Future<bool> shouldShowNotice() async {
    try {
      final p = await SharedPreferences.getInstance();
      return !(p.getBool(_noticeKey) ?? false);
    } catch (_) {
      return false;
    }
  }

  static Future<void> markNoticeShown() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_noticeKey, true);
    } catch (_) {}
  }

  /// The ONLY event names the ingest accepts (mirrors api/t.js).
  static const _allowed = {
    'app_open', 'host_online', 'session_start', 'session_end',
    'feature_open', 'feature_action', 'pairing_completed',
    'update_installed', 'error_surfaced', 'intro_completed', 'intro_skipped',
    'intro_started', 'session_beat', 'connect_attempt', 'app_background',
    'connect_path', 'conn_drop',
  };

  /// Test/QA builds: `--dart-define=TETHER_NO_TELEMETRY=true` compiles every
  /// event out, so automated testers (CI, review bots) can never pollute the
  /// real numbers.
  static const _disabled = bool.fromEnvironment('TETHER_NO_TELEMETRY');

  static void track(String event, [Map<String, dynamic>? props]) {
    if (_disabled || !_consent) return;
    if (!_allowed.contains(event)) {
      assert(false, 'unknown telemetry event: $event');
      return;
    }
    final e = {
      'aid': _aid,
      'event': event,
      'platform': _platform,
      'app_version': _version,
      if (props != null && props.isNotEmpty) 'props': props,
    };
    if (!_ready) {
      _queue.add(e);
      return;
    }
    _post(e);
  }

  // ---- convenience wrappers for the common events ----
  /// Launch context: where they came from (?src=), installed PWA vs tab,
  /// phone/tablet/desktop, and whether they're still on the old address.
  static void appOpen() => track('app_open', {
        ...webContext(),
        if (DomainMove.launchSrc != null) 'src': DomainMove.launchSrc!,
        if (DomainMove.launchVia != null) 'via': DomainMove.launchVia!,
        if (DomainMove.onLegacyDomain) 'legacy_domain': true,
      });
  static void appBackground() => track('app_background');
  /// How the P2P connection got through + measured round-trip time.
  static void connectPath(
          {required String local, required String remote, int? rttMs}) =>
      track('connect_path', {
        'local': local,
        'remote': remote,
        if (rttMs != null) 'rtt_ms': rttMs,
      });
  /// A live connection dropped and had to reconnect.
  static void connDrop(String reason) =>
      track('conn_drop', {'reason': reason});
  static void connectAttempt(String via) =>
      track('connect_attempt', {'via': via});
  static void hostOnline(String os) => track('host_online', {'os': os});
  static void featureOpen(String feature) =>
      track('feature_open', {'feature': feature});
  static void featureAction(String feature, String action) =>
      track('feature_action', {'feature': feature, 'action': action});
  static void sessionStart(String transport, String sid) =>
      track('session_start', {'transport': transport, 'sid': sid});
  /// Sent every minute while connected (and when the app is backgrounded):
  /// how long a session lasted even when it never "ends" cleanly — closing
  /// the tab or swiping the PWA away sends nothing else.
  static void sessionBeat(String sid, Duration d) =>
      track('session_beat', {'sid': sid, 'min': d.inMinutes});
  static void sessionEnd(Duration d, {required bool clean, String? sid}) =>
      track('session_end', {
        'duration_bucket': _bucket(d),
        'clean_disconnect': clean,
        if (sid != null) 'sid': sid,
      });
  static void pairingCompleted(String method) =>
      track('pairing_completed', {'method': method});
  static void updateInstalled(String from, String to) =>
      track('update_installed', {'from_version': from, 'to_version': to});
  static void error(String code) => track('error_surfaced', {'code': code});

  /// Maps a free-text failure (which may contain host names or server text)
  /// to a fixed enum code, so no content ever leaves the device.
  static void errorFromReason(String? reason) {
    final r = (reason ?? '').toLowerCase();
    final code = r.contains('password') ||
            r.contains('credential') || r.contains('auth')
        ? 'auth_failed'
        : r.contains('denied') || r.contains('reject') || r.contains('declin')
            ? 'host_denied'
            : r.contains('timeout') || r.contains('timed out')
                ? 'timeout'
                : r.contains('full')
                    ? 'room_full'
                    : r.contains('offline') || r.contains('not online')
                        ? 'host_offline'
                        : r.contains('ice') || r.contains('network')
                            ? 'network'
                            : 'connect_failed';
    error(code);
  }
  static final _crashSeen = <String>{};

  /// Uncaught errors (Flutter framework + async). Privacy: only the error
  /// TYPE and the first frame inside our own code (file:line) — never the
  /// message, which can contain on-screen text, paths or hostnames. Deduped
  /// and capped at 5 per launch so a crash loop can't flood the ingest.
  static void crash(String where, Object error, StackTrace? stack) {
    try {
      final type = error.runtimeType.toString();
      String frame = '';
      for (final line in (stack?.toString() ?? '').split('\n')) {
        final m = RegExp(r'package:tether/([^\s)]+)').firstMatch(line);
        if (m != null) {
          frame = m.group(1)!;
          break;
        }
      }
      final key = '$type|$frame';
      if (_crashSeen.length >= 5 || !_crashSeen.add(key)) return;
      track('error_surfaced', {
        'code': 'crash',
        'where': where,
        'type': type.length > 48 ? type.substring(0, 48) : type,
        if (frame.isNotEmpty)
          'frame': frame.length > 80 ? frame.substring(frame.length - 80) : frame,
      });
    } catch (_) {}
  }

  static void introStarted(String variant) =>
      track('intro_started', {'variant': variant});
  static void introCompleted(String variant) =>
      track('intro_completed', {'variant': variant});
  /// `scene` = how far they got before skipping (0-based).
  static void introSkipped(int scene, int of, String variant) =>
      track('intro_skipped', {'scene': scene, 'of': of, 'variant': variant});

  static String _bucket(Duration d) {
    final m = d.inMinutes;
    if (m < 1) return '<1m';
    if (m < 5) return '1-5m';
    if (m < 30) return '5-30m';
    if (m < 120) return '30m-2h';
    return '>2h';
  }

  static void _post(Map<String, dynamic> e) {
    // Events logged before init() finished were queued without an id/flag.
    e['aid'] ??= _aid;
    if (_team) e['props'] = {...?(e['props'] as Map<String, dynamic>?), 'team': true};
    // Web: sendBeacon is delivered even if the tab is closing (a plain XHR
    // is cancelled — that is why session_end never arrived). Falls back to a
    // normal POST natively or if the browser refuses the beacon.
    if (kIsWeb && sendBeacon(_endpoint, jsonEncode(e))) return;
    unawaited(_send(e));
  }

  static Future<void> _send(Map<String, dynamic> e) async {
    try {
      await http
          .post(Uri.parse(_endpoint),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(e))
          .timeout(const Duration(seconds: 6));
    } catch (_) {/* telemetry must never surface an error */}
  }
}
