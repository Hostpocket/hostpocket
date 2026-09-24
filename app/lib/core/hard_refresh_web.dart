import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Wipe the PWA's Cache Storage + unregister the service worker, then reload
/// so the browser fetches the freshest deploy. Returns true (web always can).
Future<bool> hardRefresh() async {
  try {
    final keys = (await web.window.caches.keys().toDart).toDart;
    for (final k in keys) {
      await web.window.caches.delete(k.toDart).toDart;
    }
  } catch (_) {}
  try {
    final regs =
        (await web.window.navigator.serviceWorker.getRegistrations().toDart)
            .toDart;
    for (final r in regs) {
      r.unregister();
    }
  } catch (_) {}
  web.window.location.reload();
  return true;
}
