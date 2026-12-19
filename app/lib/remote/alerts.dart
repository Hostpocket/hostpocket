import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Threshold alerts ("tell me when CPU or RAM crosses X") — a user request.
///
/// Zero extra cost on the host: evaluated on the phone from the vitals the
/// host already sends every 30 s while connected (CPU, RAM, battery, thermal).
/// No new polling, no background service, no push server.
///
/// Rules: CPU ≥ threshold for about a minute (so a compile spike doesn't nag), RAM ≥ threshold, battery ≤ threshold while unplugged,
/// thermal "hot". Each kind fires at most once per 15 min.
class AlertSettings {
  const AlertSettings({
    this.enabled = true,
    this.cpu = 90,
    this.ram = defaultRam,
    this.battery = 15,
    this.hot = true,
    this.agents = true,
  });
  static const defaultRam = 90;
  final bool enabled;
  final int cpu, ram, battery;
  final bool hot;
  final bool agents; // "an agent needs you"


  AlertSettings copyWith(
          {bool? enabled,
          int? cpu,
          int? ram,
          int? battery,
          bool? hot,
          bool? agents}) =>
      AlertSettings(
        enabled: enabled ?? this.enabled,
        cpu: cpu ?? this.cpu,
        ram: ram ?? this.ram,
        battery: battery ?? this.battery,
        hot: hot ?? this.hot,
        agents: agents ?? this.agents,
      );

  Map<String, dynamic> toJson() => {
        'on': enabled,
        'cpu': cpu,
        'ram': ram,
        'bat': battery,
        'hot': hot,
        'agents': agents,
      };

  static AlertSettings fromJson(Object? j) {
    if (j is! Map) return const AlertSettings();
    int pct(Object? v, int d) => v is num ? v.round().clamp(1, 100) : d;
    return AlertSettings(
      enabled: j['on'] is bool ? j['on'] as bool : true,
      cpu: pct(j['cpu'], 90),
      ram: pct(j['ram'], 90),
      battery: pct(j['bat'], 15),
      hot: j['hot'] is bool ? j['hot'] as bool : true,
      agents: j['agents'] is bool ? j['agents'] as bool : true,
    );
  }
}

class HostAlert {
  const HostAlert(this.kind, this.title, this.body);
  final String kind; // cpu | ram | battery | hot | agent | script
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
  DateTime? _cpuSince, _cpuSeen; // start of the current high run, last sample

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

  String? _host;

  /// Called on every host-info (each reconnect and display switch). Only a
  /// DIFFERENT computer clears streaks and cooldowns.
  void useHost(String id) {
    if (id == _host) return;
    _host = id;
    _cpuSince = null;
    _lastFired.clear();
    _needing.clear();
  }

  /// Sent on purpose by a script (`hostpocket notify "…"`): no cooldown.
  HostAlert? script(String text, {required String host}) =>
      settings.value.enabled ? HostAlert('script', text, 'From $host') : null;

  /// Per source (terminals, Claude Code files): ids waiting for the user.
  /// No entry yet = nothing seen from that source since connecting.
  final _needing = <String, Set<String>>{};

  /// When each one stopped waiting. A redraw looks like "busy" for a moment
  /// and then "waiting" again; that is the same question, not a new one.
  final _leftAt = <String, DateTime>{};
  static const sameQuestion = Duration(seconds: 20);

  /// Answered from this app: whatever it asks next is new.
  void answered(String source, String id) => _leftAt.remove('$source:$id');

  /// Feed the full set of agents that need the user right now. Alerts once
  /// for each agent that NEWLY entered that state (not again until it leaves
  /// and comes back). The first snapshot after connecting is silent — you
  /// can already see those on the board.
  HostAlert? checkAgents(String source, Map<String, String> needing) {
    final before = _needing[source];
    for (final id in before ?? const <String>{}) {
      if (!needing.containsKey(id)) _leftAt['$source:$id'] = _now();
    }
    _needing[source] = needing.keys.toSet();
    if (before == null) return null;
    final fresh = needing.keys.where((id) {
      if (before.contains(id)) return false;
      final left = _leftAt['$source:$id'];
      return left == null || _now().difference(left) > sameQuestion;
    }).toList();
    final s = settings.value;
    if (!s.enabled || !s.agents || fresh.isEmpty) return null;
    final title = needing[fresh.first]!;
    final more = fresh.length > 1 ? ' (+${fresh.length - 1} more)' : '';
    return HostAlert('agent', 'An agent needs you',
        '${title.isEmpty ? 'A session' : title} is waiting for your answer$more.');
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
    final hot =
        const {'hot', 'critical', 'throttling'}.contains(v['thermal']);
    // macOS fills RAM on purpose, so at the default level only its own
    // pressure reading means trouble. A level the user chose is taken as is.
    final ramOk = v['pressure'] == 'normal' && s.ram == AlertSettings.defaultRam;

    // By the clock, not by counting samples: they can arrive close together,
    // or minutes apart after a lost connection.
    final now = _now();
    if (cpu == null || cpu < s.cpu) {
      _cpuSince = null;
    } else if (_cpuSince == null ||
        now.difference(_cpuSeen!) > const Duration(seconds: 75)) {
      _cpuSince = now;
    }
    _cpuSeen = now;
    final cpuHigh = _cpuSince != null &&
        now.difference(_cpuSince!) >= const Duration(seconds: 55);

    final candidates = <HostAlert>[
      if (cpuHigh)
        HostAlert('cpu', 'CPU at $cpu%',
            '$host has been above ${s.cpu}% CPU for a minute.'),
      if (ram != null && ram >= s.ram && !ramOk)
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
