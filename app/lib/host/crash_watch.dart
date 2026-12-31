import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'host_log.dart';

/// On start: did this app crash since last time? macOS keeps a report per
/// crash; send a short summary (version, signal, top frames) to the
/// diagnostics log, once each. Nothing leaves the Mac unless the owner
/// turned diagnostics on.
abstract final class CrashWatch {
  static const _seenKey = 'hp.crash.seen.v1';

  static Future<void> check() async {
    if (!Platform.isMacOS) return;
    try {
      final home = Platform.environment['HOME'] ?? '';
      final dir = Directory('$home/Library/Logs/DiagnosticReports');
      if (!await dir.exists()) return;
      final prefs = await SharedPreferences.getInstance();
      final seen = prefs.getInt(_seenKey) ?? 0;
      var newest = seen;
      await for (final f in dir.list()) {
        final name = f.uri.pathSegments.last;
        if (f is! File || !RegExp(r'^(tether|Hostpocket)[-_].*\.ips$').hasMatch(name)) continue;
        final at = (await f.stat()).modified.millisecondsSinceEpoch;
        if (at <= seen) continue;
        if (at > newest) newest = at;
        HostLog.emit('crash', summarize(await f.readAsString()) ?? 'crash report $name');
      }
      if (newest > seen) await prefs.setInt(_seenKey, newest);
    } catch (_) {}
  }

  /// "0.26.4: EXC_BREAKPOINT SIGTRAP in TSMGetInputSourceProperty < …".
  static String? summarize(String ips) {
    try {
      final nl = ips.indexOf('\n');
      final head = jsonDecode(ips.substring(0, nl)) as Map;
      // The JSON is followed by a plain-text system profile: cut it off.
      var rest = ips.substring(nl + 1);
      final cut = rest.indexOf('\n\nSystem Profile:');
      if (cut > 0) rest = rest.substring(0, cut);
      final body = jsonDecode(rest) as Map;
      final ex = (body['exception'] as Map?) ?? const {};
      final ft = body['faultingThread'] as int? ?? 0;
      final frames = (((body['threads'] as List?)?[ft] as Map?)?['frames'] as List?) ?? const [];
      final top = [
        for (final f in frames.take(8))
          if ((f as Map)['symbol'] != null) '${f['symbol']}'
      ].take(5).join(' < ');
      return '${head['app_version']}: ${ex['type'] ?? '?'} ${ex['signal'] ?? ''} in $top';
    } catch (_) {
      return null;
    }
  }
}
