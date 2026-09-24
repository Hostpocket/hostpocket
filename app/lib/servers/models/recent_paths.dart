// Servers module — remembers recently-used values (project paths, web dirs,
// local zips, branches) per server so the deploy flows are one-tap next time.
// Backed by shared_preferences; most-recent-first, capped.

import 'package:shared_preferences/shared_preferences.dart';

/// Keys are namespaced per server id + kind so different servers/fields don't
/// mix. Kinds used: 'backend', 'webdir', 'localzip', 'branch'.
class RecentPaths {
  const RecentPaths._();

  static const _max = 8;

  static String _key(String serverId, String kind) =>
      'tether.recent.$serverId.$kind';

  static Future<List<String>> get(String serverId, String kind) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getStringList(_key(serverId, kind)) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  /// Add [value] to the front (dedup), cap the list, persist, and return it.
  static Future<List<String>> add(
      String serverId, String kind, String value) async {
    final v = value.trim();
    if (v.isEmpty) return get(serverId, kind);
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _key(serverId, kind);
      final list = prefs.getStringList(key) ?? <String>[];
      list.removeWhere((e) => e == v);
      list.insert(0, v);
      final capped = list.take(_max).toList();
      await prefs.setStringList(key, capped);
      return capped;
    } catch (_) {
      return get(serverId, kind);
    }
  }

  static Future<void> remove(String serverId, String kind, String value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _key(serverId, kind);
      final list = prefs.getStringList(key) ?? <String>[];
      list.removeWhere((e) => e == value.trim());
      await prefs.setStringList(key, list);
    } catch (_) {}
  }
}
