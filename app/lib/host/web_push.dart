import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'host_log.dart';

/// Lock-screen notifications on the owner's phones when no Hostpocket app is
/// open: an agent waits for a yes, or has news. Standard Web Push: this
/// computer signs and encrypts (native side); the phone's push service only
/// carries bytes it can't read. No Hostpocket server involved.
class WebPushBook {
  static const _ch = MethodChannel('tether/push');
  static const _key = 'hp.push.subs.v1';

  String? _vapid;

  /// Public key the phone subscribes with; null where pushes can't be sent.
  Future<String?> vapidKey() async {
    if (!Platform.isMacOS) return null;
    try {
      return _vapid ??= await _ch.invokeMethod<String>('vapidKey');
    } catch (_) {
      return null;
    }
  }

  static final _hosts = RegExp(
      r'^https://(web\.push\.apple\.com|[\w.-]+\.push\.apple\.com|fcm\.googleapis\.com|[\w.-]*push\.services\.mozilla\.com|[\w.-]+\.notify\.windows\.com)/');

  /// A signed-in phone's subscription. One per device key, at most 8.
  Future<void> add(String device, Map<String, dynamic> m) async {
    final endpoint = '${m['endpoint'] ?? ''}';
    final p256dh = '${m['p256dh'] ?? ''}', auth = '${m['auth'] ?? ''}';
    if (!_hosts.hasMatch(endpoint) || p256dh.length < 80 || auth.length < 16) return;
    final all = await _load()
      ..removeWhere((s) => s['device'] == device || s['endpoint'] == endpoint)
      ..add({'device': device, 'endpoint': endpoint, 'p256dh': p256dh, 'auth': auth});
    while (all.length > 8) {
      all.removeAt(0);
    }
    await _save(all);
  }

  Future<bool> get any async => (await _load()).isNotEmpty;

  /// To every phone. [tag]: a newer push with the same tag replaces it.
  Future<void> send(String title, String body, {String tag = 'hp'}) async {
    if (!Platform.isMacOS) return;
    final all = await _load();
    if (all.isEmpty) return;
    final payload = jsonEncode({'title': title, 'body': body, 'tag': tag});
    final gone = <String>{};
    await Future.wait([
      for (final s in all)
        _ch.invokeMethod<int>('send', {...s, 'payload': payload}).then((code) {
          if (code == 404 || code == 410) gone.add('${s['endpoint']}');
          if (code == null || code < 200 || code >= 300) {
            HostLog.emit('push', 'push to ${Uri.parse('${s['endpoint']}').host}: $code');
          }
        }).catchError((Object e) {
          HostLog.emit('push', 'push failed: $e');
        }),
    ]);
    if (gone.isNotEmpty) {
      await _save(all.where((s) => !gone.contains(s['endpoint'])).toList());
    }
  }

  Future<List<Map<String, dynamic>>> _load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return [];
      return [for (final m in (jsonDecode(raw) as List).whereType<Map>()) m.cast<String, dynamic>()];
    } catch (_) {
      return [];
    }
  }

  Future<void> _save(List<Map<String, dynamic>> all) async =>
      (await SharedPreferences.getInstance()).setString(_key, jsonEncode(all));
}
