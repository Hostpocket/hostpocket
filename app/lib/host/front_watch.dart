import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Tells watching phones which app is in front and whether a text field has
/// focus — drives the app-aware toolbar and the auto-opening keyboard.
///
/// Idle-cheap: polls ~2x/s only while [active] says someone is watching,
/// and [onChange] fires only when something actually changed.
class FrontWatch {
  FrontWatch({required this.active, required this.onChange});

  final bool Function() active;
  final void Function(Map<String, dynamic> fx) onChange;

  static const _ch = MethodChannel('tether/windows');
  Timer? _t;
  String _last = '';
  bool _busy = false;

  /// Start/stop the poll to match [active]. Safe to call often.
  void sync() {
    if (!Platform.isMacOS) return;
    if (active()) {
      _t ??= Timer.periodic(const Duration(milliseconds: 450), (_) => _tick());
    } else {
      _t?.cancel();
      _t = null;
      _last = '';
    }
  }

  /// Latest state, for a phone that just started watching.
  Map<String, dynamic>? current;

  Future<void> _tick() async {
    if (_busy) return;
    if (!active()) return sync();
    _busy = true;
    try {
      final r = await _ch.invokeMapMethod<String, dynamic>('front');
      if (r == null) return;
      final fx = <String, dynamic>{
        't': 'fx',
        'bid': r['bid'] ?? '',
        'name': r['name'] ?? '',
        'text': r['text'] == true,
      };
      final key = '${fx['bid']}|${fx['text']}';
      if (key == _last) return;
      _last = key;
      current = fx;
      onChange(fx);
    } catch (_) {
      // Older native side without "front": stop quietly.
      _t?.cancel();
    } finally {
      _busy = false;
    }
  }

  void dispose() => _t?.cancel();
}
