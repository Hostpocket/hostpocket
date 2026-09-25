// Servers module — ops audit log. Every action taken through Tether that
// changes a server (grant/revoke access, kill, container/service restart,
// deploy…) is recorded locally with who/what/where/when so there's an
// accountable trail. Append-only, capped, persisted in SharedPreferences.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AuditEntry {
  const AuditEntry({
    required this.at,
    required this.action,
    required this.target,
    this.detail = '',
    this.ok = true,
  });

  final DateTime at;
  final String action; // 'grant-access', 'kill', 'container-restart', …
  final String target; // server label / host / scope
  final String detail;
  final bool ok;

  Map<String, dynamic> toJson() => {
        'at': at.toIso8601String(),
        'action': action,
        'target': target,
        'detail': detail,
        'ok': ok,
      };

  factory AuditEntry.fromJson(Map<String, dynamic> j) => AuditEntry(
        at: DateTime.tryParse(j['at'] as String? ?? '') ?? DateTime.now(),
        action: j['action'] as String? ?? '',
        target: j['target'] as String? ?? '',
        detail: j['detail'] as String? ?? '',
        ok: j['ok'] as bool? ?? true,
      );
}

class OpsAudit extends ChangeNotifier {
  OpsAudit._();
  static final OpsAudit instance = OpsAudit._();

  static const _key = 'tether.ops.audit.v1';
  static const _cap = 500;

  final List<AuditEntry> _entries = [];
  bool _loaded = false;

  List<AuditEntry> get entries => List.unmodifiable(_entries);

  Future<void> load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final data = jsonDecode(raw);
        if (data is List) {
          _entries.addAll(data
              .whereType<Map>()
              .map((m) => AuditEntry.fromJson(m.cast<String, dynamic>())));
        }
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  Future<void> record(String action, String target,
      {String detail = '', bool ok = true}) async {
    await load();
    _entries.insert(0,
        AuditEntry(at: DateTime.now(), action: action, target: target, detail: detail, ok: ok));
    if (_entries.length > _cap) _entries.removeRange(_cap, _entries.length);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _key, jsonEncode(_entries.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }
}
