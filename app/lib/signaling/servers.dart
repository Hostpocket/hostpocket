import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'signaling_client.dart';

/// The public introduction (signaling) servers.
///
/// Any one of them can bring two devices together. A computer stays on all of
/// them; a phone uses the first one that has its computer. The list lives in
/// the web app (web/servers.json), so a server can be added, or one that comes
/// back can be put first again, without a release.
abstract final class Servers {
  static const listUrl = 'https://hostpocket-app.vercel.app/servers.json';
  static const _cacheKey = 'hostpocket.servers';
  static const _lastKey = 'hostpocket.servers.last';

  static List<Uri> _all = [Uri.parse(kDefaultSignalingUrl)];
  static Uri? _last;

  /// Bumped when the list changes, so a computer joins a new server at once.
  static final changed = ValueNotifier<int>(0);

  static List<Uri> get all => List.unmodifiable(_all);

  /// True for the built-in server and every listed one: those are tried as a
  /// group. A server someone typed in is used alone, as before.
  static bool isPublic(Uri u) =>
      u.toString() == kDefaultSignalingUrl || _all.contains(u);

  /// The one that worked last time first, then the rest in list order.
  static List<Uri> get order =>
      [if (_last != null && _all.contains(_last)) _last!, ..._all.where((u) => u != _last)];

  /// Last known list at once, then the current one from the web app.
  static Future<void> load({Duration wait = const Duration(seconds: 3)}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _use(parse(prefs.getString(_cacheKey)));
      final last = prefs.getString(_lastKey);
      _last = last == null ? null : Uri.tryParse(last);
    } catch (_) {}
    final fresh = refresh();
    try {
      await fresh.timeout(wait);
    } catch (_) {/* keep going with what we have; it lands later */}
  }

  /// Fetch the list again. Never throws.
  static Future<void> refresh() async {
    try {
      final r = await http
          .get(Uri.parse(kIsWeb ? '/servers.json' : listUrl))
          .timeout(const Duration(seconds: 8));
      if (r.statusCode != 200) return;
      final list = parse(r.body);
      if (list == null) return;
      _use(list);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, r.body);
    } catch (_) {}
  }

  /// Remember the server that had the computer.
  static void worked(Uri u) {
    if (_last == u) return;
    _last = u;
    SharedPreferences.getInstance()
        .then((p) => p.setString(_lastKey, '$u'))
        .catchError((_) => false);
  }

  static void _use(List<Uri>? list) {
    if (list == null || listEquals(list, _all)) return;
    _all = list;
    changed.value++;
  }

  /// The servers in a servers.json, or null when it isn't one. Only wss://:
  /// nobody can then point the apps at a server without encryption.
  @visibleForTesting
  static List<Uri>? parse(String? body) {
    if (body == null) return null;
    try {
      final j = jsonDecode(body);
      final raw = j is Map ? j['servers'] : null;
      if (raw is! List) return null;
      final out = <Uri>[];
      for (final s in raw) {
        final u = s is String ? Uri.tryParse(s.trim()) : null;
        if (u != null && u.scheme == 'wss' && u.host.isNotEmpty && !out.contains(u)) {
          out.add(u);
        }
      }
      return out.isEmpty ? null : out.take(6).toList();
    } catch (_) {
      return null;
    }
  }

  /// Its health check: wss://x/tether/ws -> https://x/tether/healthz.
  static Uri healthOf(Uri ws) {
    final p = ws.path.endsWith('/ws')
        ? '${ws.path.substring(0, ws.path.length - 3)}/healthz'
        : '/healthz';
    return ws.replace(scheme: ws.scheme == 'wss' ? 'https' : 'http', path: p);
  }

  /// A free server sleeps when nobody calls it. Never throws.
  static Future<void> wake(Uri ws) async {
    try {
      await http.get(healthOf(ws)).timeout(const Duration(seconds: 90));
    } catch (_) {}
  }

  /// Tries [order] in turn and keeps the first server where the computer is
  /// ([present]). When none has it, the first that answered, so the caller
  /// can wait there. Throws the last error when none answered at all.
  static Future<(T, Uri)> pick<T>(
    List<Uri> order,
    Future<T> Function(Uri) join,
    bool Function(T) present,
    Future<void> Function(T) close,
  ) async {
    (T, Uri)? first;
    Object? error;
    for (final u in order) {
      try {
        final s = await join(u);
        if (present(s)) {
          if (first != null) await close(first.$1);
          return (s, u);
        }
        if (first == null) {
          first = (s, u);
        } else {
          await close(s);
        }
      } catch (e) {
        error = e;
      }
    }
    if (first != null) return first;
    throw error ?? StateError('no server');
  }
}
