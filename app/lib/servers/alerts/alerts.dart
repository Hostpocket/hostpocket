// Servers module — Alerts. Threshold rules evaluated against the fleet's live
// samples with hysteresis (must stay breached for N seconds before firing, and
// clear when it recovers) so you don't get flapping. Firing raises an in-app
// alert (bell + history) and a best-effort native notification. Generic — the
// user defines the rules; nothing tenant-specific.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// What a rule watches. `down` = the server became unreachable.
enum AlertMetric { cpu, mem, load, down }

extension AlertMetricLabel on AlertMetric {
  String get label => switch (this) {
        AlertMetric.cpu => 'CPU %',
        AlertMetric.mem => 'Memory %',
        AlertMetric.load => 'Load (1m)',
        AlertMetric.down => 'Unreachable',
      };
  String get id => name;
  static AlertMetric fromId(String s) =>
      AlertMetric.values.firstWhere((m) => m.name == s,
          orElse: () => AlertMetric.cpu);
}

class AlertRule {
  const AlertRule({
    required this.id,
    required this.metric,
    this.threshold = 90,
    this.forSeconds = 60,
    this.enabled = true,
  });

  final String id;
  final AlertMetric metric;
  final double threshold; // ignored for `down`
  final int forSeconds;
  final bool enabled;

  String get description => metric == AlertMetric.down
      ? 'Server unreachable for ${forSeconds}s'
      : '${metric.label} above ${threshold.round()} for ${forSeconds}s';

  AlertRule copyWith(
          {AlertMetric? metric, double? threshold, int? forSeconds, bool? enabled}) =>
      AlertRule(
        id: id,
        metric: metric ?? this.metric,
        threshold: threshold ?? this.threshold,
        forSeconds: forSeconds ?? this.forSeconds,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'metric': metric.name,
        'threshold': threshold,
        'forSeconds': forSeconds,
        'enabled': enabled,
      };

  factory AlertRule.fromJson(Map<String, dynamic> j) => AlertRule(
        id: j['id'] as String,
        metric: AlertMetricLabel.fromId(j['metric'] as String? ?? 'cpu'),
        threshold: (j['threshold'] as num?)?.toDouble() ?? 90,
        forSeconds: (j['forSeconds'] as num?)?.toInt() ?? 60,
        enabled: j['enabled'] as bool? ?? true,
      );
}

class AlertEvent {
  const AlertEvent({
    required this.at,
    required this.server,
    required this.text,
    required this.firing,
  });
  final DateTime at;
  final String server;
  final String text;
  final bool firing; // true = fired, false = resolved

  Map<String, dynamic> toJson() =>
      {'at': at.toIso8601String(), 'server': server, 'text': text, 'firing': firing};
  factory AlertEvent.fromJson(Map<String, dynamic> j) => AlertEvent(
        at: DateTime.tryParse(j['at'] as String? ?? '') ?? DateTime.now(),
        server: j['server'] as String? ?? '',
        text: j['text'] as String? ?? '',
        firing: j['firing'] as bool? ?? true,
      );
}

/// Rules + event log + the evaluation engine, all in one singleton.
class AlertEngine extends ChangeNotifier {
  AlertEngine._();
  static final AlertEngine instance = AlertEngine._();

  static const _rulesKey = 'tether.alerts.rules.v1';
  static const _eventsKey = 'tether.alerts.events.v1';
  static const _uuid = Uuid();

  final List<AlertRule> _rules = [];
  final List<AlertEvent> _events = [];
  bool _loaded = false;
  int _unread = 0;

  // in-memory breach/fire state, keyed "serverId|ruleId"
  final Map<String, DateTime> _breachSince = {};
  final Set<String> _firing = {};

  List<AlertRule> get rules => List.unmodifiable(_rules);
  List<AlertEvent> get events => List.unmodifiable(_events);
  int get unread => _unread;
  int get firingCount => _firing.length;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final r = prefs.getString(_rulesKey);
      if (r != null && jsonDecode(r) is List) {
        _rules.addAll((jsonDecode(r) as List)
            .whereType<Map>()
            .map((m) => AlertRule.fromJson(m.cast<String, dynamic>())));
      }
      final e = prefs.getString(_eventsKey);
      if (e != null && jsonDecode(e) is List) {
        _events.addAll((jsonDecode(e) as List)
            .whereType<Map>()
            .map((m) => AlertEvent.fromJson(m.cast<String, dynamic>())));
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  void markRead() {
    _unread = 0;
    notifyListeners();
  }

  Future<void> addRule(AlertMetric metric, double threshold, int forSeconds) async {
    _rules.add(AlertRule(
        id: _uuid.v4(),
        metric: metric,
        threshold: threshold,
        forSeconds: forSeconds));
    await _persistRules();
  }

  Future<void> updateRule(AlertRule r) async {
    final i = _rules.indexWhere((e) => e.id == r.id);
    if (i >= 0) _rules[i] = r;
    await _persistRules();
  }

  Future<void> removeRule(String id) async {
    _rules.removeWhere((r) => r.id == id);
    _breachSince.removeWhere((k, _) => k.endsWith('|$id'));
    _firing.removeWhere((k) => k.endsWith('|$id'));
    await _persistRules();
  }

  /// Feed a live reading for one server. [reachable] false ⇒ `down` rules.
  void check(String serverId, String label,
      {double? cpu, double? mem, double? load, required bool reachable}) {
    if (!_loaded || _rules.isEmpty) return;
    final now = DateTime.now();
    for (final rule in _rules) {
      if (!rule.enabled) continue;
      final key = '$serverId|${rule.id}';
      final breached = switch (rule.metric) {
        AlertMetric.down => !reachable,
        AlertMetric.cpu => cpu != null && cpu > rule.threshold,
        AlertMetric.mem => mem != null && mem > rule.threshold,
        AlertMetric.load => load != null && load > rule.threshold,
      };
      if (breached) {
        final since = _breachSince[key] ??= now;
        if (!_firing.contains(key) &&
            now.difference(since).inSeconds >= rule.forSeconds) {
          _firing.add(key);
          _fire(label, '${rule.description} on $label', firing: true);
        }
      } else {
        _breachSince.remove(key);
        if (_firing.remove(key)) {
          _fire(label, '${rule.metric.label} recovered on $label', firing: false);
        }
      }
    }
  }

  void _fire(String server, String text, {required bool firing}) {
    _events.insert(0, AlertEvent(at: DateTime.now(), server: server, text: text, firing: firing));
    if (_events.length > 300) _events.removeRange(300, _events.length);
    if (firing) {
      _unread++;
      _notifyOs(text);
    }
    notifyListeners();
    _persistEvents();
  }

  /// Best-effort native macOS notification; silently ignored elsewhere.
  void _notifyOs(String text) {
    if (!Platform.isMacOS) return;
    try {
      final safe = text.replaceAll('"', "'");
      Process.run('osascript',
          ['-e', 'display notification "$safe" with title "Hostpocket alert"']);
    } catch (_) {}
  }

  Future<void> _persistRules() async {
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _rulesKey, jsonEncode(_rules.map((r) => r.toJson()).toList()));
    } catch (_) {}
  }

  Future<void> _persistEvents() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _eventsKey, jsonEncode(_events.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }
}
