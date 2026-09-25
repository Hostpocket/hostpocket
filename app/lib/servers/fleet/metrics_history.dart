// Servers module — lightweight local metrics history. The fleet's compact loop
// feeds CPU/mem here; it keeps a capped, persisted series per server so the
// server view can show a longer trend than the live window. Zero server load /
// egress — the data is already being pulled; we just remember it locally.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MetricsHistory extends ChangeNotifier {
  MetricsHistory._();
  static final MetricsHistory instance = MetricsHistory._();

  static const _key = 'tether.metrics.history.v1';
  static const _cap = 360; // ~30 min at one point / 5s
  static const _minGapMs = 5000; // throttle: at most one point / 5s / server

  final Map<String, List<double>> _cpu = {};
  final Map<String, List<double>> _mem = {};
  final Map<String, int> _lastMs = {};
  bool _loaded = false;
  int _lastPersistMs = 0;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final data = jsonDecode(raw);
        if (data is Map) {
          _read(data['cpu'], _cpu);
          _read(data['mem'], _mem);
        }
      }
    } catch (_) {}
    _loaded = true;
  }

  void _read(dynamic src, Map<String, List<double>> into) {
    if (src is Map) {
      src.forEach((k, v) {
        if (v is List) {
          into[k as String] =
              v.whereType<num>().map((n) => n.toDouble()).toList();
        }
      });
    }
  }

  List<double> cpu(String serverId) => _cpu[serverId] ?? const [];
  List<double> mem(String serverId) => _mem[serverId] ?? const [];

  void add(String serverId, double? cpu, double? mem) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - (_lastMs[serverId] ?? 0) < _minGapMs) return;
    _lastMs[serverId] = now;
    if (cpu != null) _push(_cpu, serverId, cpu);
    if (mem != null) _push(_mem, serverId, mem);
    notifyListeners();
    if (now - _lastPersistMs > 30000) {
      _lastPersistMs = now;
      _persist();
    }
  }

  void _push(Map<String, List<double>> map, String id, double v) {
    final list = map[id] ??= [];
    list.add(v);
    if (list.length > _cap) list.removeRange(0, list.length - _cap);
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode({'cpu': _cpu, 'mem': _mem}));
    } catch (_) {}
  }
}
