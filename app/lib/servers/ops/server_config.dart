// Servers module — generic per-server config store. The persistence backbone
// for the whole platform: any feature saves its setup here keyed by (serverId,
// section) so a user configures once and it stays. Nothing tenant-specific;
// values are arbitrary JSON. Use serverId '' for global/app-wide settings.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ServerConfig extends ChangeNotifier {
  ServerConfig._();
  static final ServerConfig instance = ServerConfig._();

  static const _key = 'tether.serverconfig.v1';

  // serverId -> section -> JSON value
  final Map<String, Map<String, dynamic>> _data = {};
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final data = jsonDecode(raw);
        if (data is Map) {
          data.forEach((k, v) {
            if (v is Map) {
              _data[k as String] = v.cast<String, dynamic>();
            }
          });
        }
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  /// Read a section for a server (or '' for global). Returns null if unset.
  dynamic get(String serverId, String section) => _data[serverId]?[section];

  /// Read a section as a List of maps (common for lists of things).
  List<Map<String, dynamic>> getList(String serverId, String section) {
    final v = get(serverId, section);
    if (v is List) {
      return v.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    }
    return const [];
  }

  /// Read a string setting.
  String? getString(String serverId, String section) {
    final v = get(serverId, section);
    return v is String ? v : null;
  }

  /// Write (and persist) a section. [value] must be JSON-encodable.
  Future<void> put(String serverId, String section, dynamic value) async {
    (_data[serverId] ??= {})[section] = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(_data));
    } catch (_) {}
  }
}
