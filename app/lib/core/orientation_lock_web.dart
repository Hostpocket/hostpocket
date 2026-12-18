import 'dart:js_interop';

import 'package:web/web.dart' as web;

Future<bool> lockLandscape(bool on) async {
  try {
    if (on) {
      // Android Chrome only allows an orientation lock in fullscreen.
      if (web.document.fullscreenElement == null) {
        await web.document.documentElement?.requestFullscreen().toDart;
      }
      await web.window.screen.orientation.lock('landscape').toDart;
    } else {
      web.window.screen.orientation.unlock();
      if (web.document.fullscreenElement != null) {
        await web.document.exitFullscreen().toDart;
      }
    }
    return true;
  } catch (_) {
    return false; // iOS Safari, desktop, or auto-rotate off
  }
}
