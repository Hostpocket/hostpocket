import 'dart:async';
import 'dart:js_interop';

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

/// Web Notification when the tab/PWA is in the background and the user
/// granted permission (asked when they turn alerts on). Silent otherwise.
void showSystemNotification(String title, String body) {
  try {
    if (web.Notification.permission != 'granted') return;
    if (web.document.visibilityState == 'visible') return; // banner shows
    web.Notification(title, web.NotificationOptions(body: body, tag: 'hp-alert'));
  } catch (_) {}
}

Future<bool> requestNotificationPermission() async {
  try {
    final r = await web.Notification.requestPermission().toDart;
    return r.toDart == 'granted';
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
