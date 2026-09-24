import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// One completed remote session: which host, when, and for how long.
class SessionRecord {
  const SessionRecord(
      {required this.hostId, required this.start, required this.end});

  final String hostId;
  final DateTime start;
  final DateTime end;

  Duration get duration => end.difference(start);

  Map<String, dynamic> toJson() => {
        'h': hostId,
        's': start.toIso8601String(),
        'e': end.toIso8601String(),
      };

  static SessionRecord? fromJson(Map<String, dynamic> j) {
    final s = DateTime.tryParse(j['s'] as String? ?? '');
    final e = DateTime.tryParse(j['e'] as String? ?? '');
    if (s == null || e == null) return null;
    return SessionRecord(hostId: j['h'] as String? ?? '?', start: s, end: e);
  }
}

/// Local, on-device log of connection time. PRIVACY BY DESIGN: this never
/// leaves the phone. It exists so the user can see how long they've been
/// tethered to each machine. Any aggregate analytics (docs/ANALYTICS-PLAN.md)
/// carry only anonymized duration buckets, never these records.
class SessionLog {
  static const _key = 'tether.session.log.v1';
  static const _cap = 300; // oldest rotate out

  static Future<void> record(
      String hostId, DateTime start, DateTime end) async {
    // Ignore sub-5s blips (failed connects, instant retries) — they'd
    // pollute the stats without representing real usage.
    if (end.difference(start).inSeconds < 5) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _decode(prefs.getString(_key));
      list.add(SessionRecord(hostId: hostId, start: start, end: end));
      final trimmed =
          list.length > _cap ? list.sublist(list.length - _cap) : list;
      await prefs.setString(
          _key, jsonEncode([for (final r in trimmed) r.toJson()]));
    } catch (_) {/* logging must never break the app */}
  }

  static Future<List<SessionRecord>> all() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return _decode(prefs.getString(_key)).reversed.toList(); // newest first
    } catch (_) {
      return const [];
    }
  }

  /// (today, last 7 days) connected time.
  static Future<(Duration, Duration)> totals() async {
    final now = DateTime.now();
    final startOfDay = DateTime(now.year, now.month, now.day);
    final weekAgo = now.subtract(const Duration(days: 7));
    var day = Duration.zero, week = Duration.zero;
    for (final r in await all()) {
      if (r.end.isAfter(weekAgo)) week += r.duration;
      if (r.end.isAfter(startOfDay)) day += r.duration;
    }
    return (day, week);
  }

  static List<SessionRecord> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return [
        for (final e in list)
          if (e is Map<String, dynamic>)
            if (SessionRecord.fromJson(e) case final r?) r
      ];
    } catch (_) {
      return [];
    }
  }
}
