import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Threshold alerts ("tell me when CPU or RAM crosses X") — a user request.
///
/// Zero extra cost on the host: evaluated on the phone from the vitals the
/// host already sends every 30 s while connected (CPU, RAM, battery, thermal).
/// No new polling, no background service, no push server.
///
/// Rules: CPU ≥ threshold on 2 consecutive samples (~1 min, so a compile
/// spike doesn't nag), RAM ≥ threshold, battery ≤ threshold while unplugged,
/// thermal "hot". Each kind fires at most once per 15 min.
class AlertSettings {
  const AlertSettings({
    this.enabled = true,
    this.cpu = 90,
    this.ram = 90,
    this.battery = 15,
    this.hot = true,
  });
  final bool enabled;
  final int cpu, ram, battery;
  final bool hot;

  AlertSettings copyWith(
          {bool? enabled, int? cpu, int? ram, int? battery, bool? hot}) =>
      AlertSettings(
        enabled: enabled ?? this.enabled,
        cpu: cpu ?? this.cpu,
        ram: ram ?? this.ram,
        battery: battery ?? this.battery,
        hot: hot ?? this.hot,
      );

  Map<String, dynamic> toJson() =>
      {'on': enabled, 'cpu': cpu, 'ram': ram, 'bat': battery, 'hot': hot};

  static AlertSettings fromJson(Object? j) {
    if (j is! Map) return const AlertSettings();
    int pct(Object? v, int d) => v is num ? v.round().clamp(1, 100) : d;
    return AlertSettings(
      enabled: j['on'] is bool ? j['on'] as bool : true,
      cpu: pct(j['cpu'], 90),
      ram: pct(j['ram'], 90),
      battery: pct(j['bat'], 15),
      hot: j['hot'] is bool ? j['hot'] as bool : true,
    );
  }
}

class HostAlert {
  const HostAlert(this.kind, this.title, this.body);
  final String kind; // cpu | ram | battery | hot
  final String title, body;
}

class HostAlerts {
  HostAlerts({DateTime Function()? now}) : _now = now ?? DateTime.now;
  static final instance = HostAlerts();
  static const _key = 'tether.alerts.v1';
  static const cooldown = Duration(minutes: 15);

  final DateTime Function() _now;
  final ValueNotifier<AlertSettings> settings =
      ValueNotifier(const AlertSettings());
  final _lastFired = <String, DateTime>{};
  int _cpuHigh = 0;

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key);
      if (raw != null) settings.value = AlertSettings.fromJson(jsonDecode(raw));
    } catch (_) {}
  }

  Future<void> save(AlertSettings s) async {
    settings.value = s;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_key, jsonEncode(s.toJson()));
    } catch (_) {}
  }

  /// New session: forget streaks and cooldowns from another computer.
  void reset() {
    _cpuHigh = 0;
    _lastFired.clear();
  }

  /// Feed one vitals sample; returns at most one alert to show.
  HostAlert? check(Map<String, dynamic> v, {String host = 'Your computer'}) {
    final s = settings.value;
    if (!s.enabled) return null;
    // Vitals come over the wire: wrong types are ignored, never thrown on.
    num? n(Object? x) => x is num && x.isFinite ? x : null;
    final cpu = n(v['cpu'])?.round();
    final used = n(v['ramUsed'])?.toDouble();
    final total = n(v['ramTotal'])?.toDouble();
    final ram = (used != null && total != null && total > 0)
        ? (used / total * 100).round()
        : null;
    final bat = n(v['battery'])?.round();
    final unplugged = v['charging'] != true;
    final hot = v['thermal'] == 'hot' || v['thermal'] == 'critical';

    _cpuHigh = (cpu != null && cpu >= s.cpu) ? _cpuHigh + 1 : 0;

    final candidates = <HostAlert>[
      if (_cpuHigh >= 2)
        HostAlert('cpu', 'CPU at $cpu%',
            '$host has been above ${s.cpu}% CPU for a minute.'),
      if (ram != null && ram >= s.ram)
        HostAlert('ram', 'Memory at $ram%',
            '$host is above ${s.ram}% RAM. Relief can free some up.'),
      if (bat != null && unplugged && bat <= s.battery)
        HostAlert('battery', 'Battery at $bat%',
            '$host is unplugged and running low.'),
      if (s.hot && hot)
        HostAlert('hot', 'Running hot', '$host is thermally throttling.'),
    ];
    for (final a in candidates) {
      final last = _lastFired[a.kind];
      if (last != null && _now().difference(last) < cooldown) continue;
      _lastFired[a.kind] = _now();
      return a;
    }
    return null;
  }
}
