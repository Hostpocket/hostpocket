import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

class Dictation {
  static JSObject? _rec;

  static JSFunction? get _ctor {
    final w = web.window as JSObject;
    final c = w['SpeechRecognition'] ?? w['webkitSpeechRecognition'];
    return c.isA<JSFunction>() ? c as JSFunction : null;
  }

  static bool get supported => _ctor != null;

  static bool start({
    required void Function(String finalText) onFinal,
    void Function(String partial)? onPartial,
    void Function()? onEnd,
    void Function(String error)? onError,
  }) {
    final ctor = _ctor;
    if (ctor == null) return false;
    stop();
    try {
      final rec = ctor.callAsConstructor<JSObject>();
      rec['continuous'] = true.toJS;
      rec['interimResults'] = true.toJS;
      final lang = web.window.navigator.language;
      if (lang.isNotEmpty) rec['lang'] = lang.toJS;
      rec['onresult'] = ((JSObject e) {
        final results = e['results'] as JSObject;
        final start = (e['resultIndex'] as JSNumber).toDartInt;
        final n = (results['length'] as JSNumber).toDartInt;
        var partial = '';
        for (var i = start; i < n; i++) {
          final r = results[i.toString()] as JSObject;
          final alt = r['0'] as JSObject;
          final text = (alt['transcript'] as JSString).toDart;
          if ((r['isFinal'] as JSBoolean).toDart) {
            onFinal(text);
          } else {
            partial += text;
          }
        }
        onPartial?.call(partial);
      }).toJS;
      rec['onerror'] = ((JSObject e) {
        final err = e['error'];
        onError?.call(err.isA<JSString>() ? (err as JSString).toDart : 'error');
      }).toJS;
      rec['onend'] = ((JSAny? _) {
        if (identical(_rec, rec)) _rec = null;
        onEnd?.call();
      }).toJS;
      rec.callMethod('start'.toJS);
      _rec = rec;
      return true;
    } catch (e) {
      onError?.call('$e');
      return false;
    }
  }

  static void stop() {
    final r = _rec;
    _rec = null;
    try {
      r?.callMethod('stop'.toJS);
    } catch (_) {}
  }
}
