import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'file_transfer.dart';

/// navigator.sendBeacon survives the tab closing / the PWA being swiped away,
/// and as text/plain it is a CORS "simple" request (no preflight).
bool sendBeacon(String url, String body) {
  try {
    return web.window.navigator.sendBeacon(url, body.toJS);
  } catch (_) {
    return false;
  }
}

bool teamMarkerPresent() => false;

/// How this PWA was opened: installed (home-screen) vs a browser tab, and a
/// rough form factor. No identifiers.
Map<String, Object> webContext() {
  try {
    final standalone =
        web.window.matchMedia('(display-mode: standalone)').matches;
    final w = web.window.screen.width;
    final h = web.window.screen.height;
    final short = w < h ? w : h;
    return {
      'display': standalone ? 'installed' : 'browser',
      'ff': short < 600 ? 'phone' : (short < 1000 ? 'tablet' : 'desktop'),
    };
  } catch (_) {
    return const {};
  }
}

String currentHost() => web.window.location.host;

/// Drop `?src=…` / `#import=…` from the address bar once consumed, so a
/// reload or a shared link doesn't replay them.
void clearUrlFragmentAndQuery() {
  try {
    web.window.history.replaceState(null, '', web.window.location.pathname);
  } catch (_) {}
}

void goTo(String url) => web.window.location.href = url;

/// Web Share API (phones): opens the system share sheet. False when the
/// browser has none (most desktops) or the user cancels.
Future<bool> shareText(String title, String text, String url) async {
  try {
    final nav = web.window.navigator;
    final data = web.ShareData(title: title, text: text, url: url);
    if (!nav.canShare(data)) return false;
    await nav.share(data).toDart;
    return true;
  } catch (_) {
    return false;
  }
}

/// A system notification while this tab or installed app is in the background,
/// if the user allowed it. Repeats of one message replace each other; different
/// ones stack. In the foreground the in-app banner is enough.
void showSystemNotification(String title, String body) {
  if (web.document.visibilityState == 'visible') return;
  unawaited(() async {
    try {
      if (web.Notification.permission != 'granted') return;
      final reg = await _notifyWorker();
      await reg
          .showNotification(title,
              web.NotificationOptions(body: body, tag: 'hp-${Object.hash(title, body)}', icon: 'icons/Icon-192.png'))
          .toDart;
    } catch (_) {}
  }());
}

Future<web.ServiceWorkerRegistration> _notifyWorker() async {
  final sw = web.window.navigator.serviceWorker;
  // Own scope: it never controls (or caches) the app's pages.
  final reg = await sw
      .register('notify-sw.js'.toJS, web.RegistrationOptions(scope: 'notify/'))
      .toDart;
  for (var i = 0; reg.active == null && i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return reg;
}

/// Lock-screen notifications from the computer while this app is closed
/// (Web Push). Needs notification permission already. Returns the
/// subscription {endpoint, p256dh, auth}, or null where unsupported.
Future<Map<String, String>?> pushSubscribe(String vapidB64Url) async {
  try {
    if (web.Notification.permission != 'granted') return null;
    final reg = await _notifyWorker();
    final pm = (reg as JSObject)['pushManager'] as JSObject?;
    if (pm == null) return null;
    var pad = vapidB64Url.replaceAll('-', '+').replaceAll('_', '/');
    while (pad.length % 4 != 0) {
      pad += '=';
    }
    final key = Uint8List.fromList(base64Decode(pad));
    JSObject? sub = await (pm.callMethod<JSPromise<JSObject?>>('getSubscription'.toJS)).toDart;
    if (sub != null) {
      // Made for another computer's key: replace it.
      final opts = sub['options'] as JSObject?;
      final had = opts?['applicationServerKey'];
      if (had != null && had.isA<JSArrayBuffer>()) {
        final old = (had as JSArrayBuffer).toDart.asUint8List();
        if (old.length != key.length || !Iterable.generate(key.length).every((i) => old[i] == key[i])) {
          await (sub.callMethod<JSPromise<JSAny?>>('unsubscribe'.toJS)).toDart;
          sub = null;
        }
      }
    }
    sub ??= await (pm.callMethod<JSPromise<JSObject>>('subscribe'.toJS,
            {'userVisibleOnly': true, 'applicationServerKey': key.toJS}.jsify()))
        .toDart;
    final j = (sub.callMethod<JSObject>('toJSON'.toJS)).dartify() as Map;
    final keys = (j['keys'] as Map?) ?? const {};
    return {
      'endpoint': '${j['endpoint']}',
      'p256dh': '${keys['p256dh']}',
      'auth': '${keys['auth']}',
    };
  } catch (_) {
    return null;
  }
}

/// 'granted', 'denied', 'default' (not asked yet) or 'unsupported'.
String notificationPermission() {
  try {
    return web.Notification.permission;
  } catch (_) {
    return 'unsupported'; // iPhone Safari before Add to Home Screen
  }
}

Future<bool> requestNotificationPermission() async {
  try {
    final r = await web.Notification.requestPermission().toDart;
    if (r.toDart != 'granted') return false;
    await _notifyWorker();
    return true;
  } catch (_) {
    return false;
  }
}

const bool canPickFiles = true;

/// Opens the phone's own picker (Photos, Camera or Files). Must be called
/// directly from a tap. Null if the user backs out.
Future<PickedFile?> pickFile() {
  final done = Completer<PickedFile?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..style.display = 'none';
  web.document.body?.append(input); // iOS ignores a detached input
  void finish(PickedFile? f) {
    input.remove();
    if (!done.isCompleted) done.complete(f);
  }

  input.onchange = ((web.Event _) {
    final f = input.files?.item(0);
    finish(f == null
        ? null
        : PickedFile(f.name, f.size, (start, end) async {
            final buf = await f.slice(start, end).arrayBuffer().toDart;
            return buf.toDart.asUint8List();
          }));
  }).toJS;
  input.addEventListener('cancel', ((web.Event _) => finish(null)).toJS);
  input.click();
  return done.future;
}

/// A finger is the main pointer (phone, tablet). False for desktop browsers
/// and the cloud browsers AI agents drive, so they keep direct clicks.
bool touchScreen() =>
    web.window.matchMedia('(pointer: coarse)').matches &&
    web.window.navigator.maxTouchPoints > 0;
