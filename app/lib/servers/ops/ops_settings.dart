// Servers module — global ops settings. Right now: a read-only ("safe") mode
// that hides/blocks every mutating action (deploy, kill, restart, grant access…)
// so the tool can be handed to juniors, used on prod, or demoed without risk.
// Singleton ChangeNotifier backed by SharedPreferences.

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class OpsSettings extends ChangeNotifier {
  OpsSettings._();
  static final OpsSettings instance = OpsSettings._();

  static const _roKey = 'tether.ops.readonly.v1';

  bool _readOnly = false;
  bool _loaded = false;

  bool get readOnly => _readOnly;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _readOnly = prefs.getBool(_roKey) ?? false;
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  Future<void> setReadOnly(bool v) async {
    _readOnly = v;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_roKey, v);
    } catch (_) {}
  }
}
