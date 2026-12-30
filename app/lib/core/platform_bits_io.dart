import 'dart:io';

import 'file_transfer.dart';

/// Native: no beacon API; the caller falls back to a normal POST.
bool sendBeacon(String url, String body) => false;

/// Native team-device marker: `touch ~/.hostpocket-team` on a dev machine and
/// its events are tagged as team (excluded from the public numbers).
bool teamMarkerPresent() {
  try {
    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home == null) return false;
    return File('$home${Platform.pathSeparator}.hostpocket-team').existsSync();
  } catch (_) {
    return false;
  }
}

/// Launch context that only exists on the web.
Map<String, Object> webContext() => const {};

String currentHost() => '';
void clearUrlFragmentAndQuery() {}
void goTo(String url) {}

/// Native: no share sheet wired here; caller copies to the clipboard.
Future<bool> shareText(String title, String text, String url) async => false;

/// Native: no OS notification here (would need a plugin + permissions);
/// the in-app alert banner + haptic covers it.
void showSystemNotification(String title, String body) {}
Future<bool> requestNotificationPermission() async => false;

/// Native builds have no file picker yet (it would add a plugin).
const bool canPickFiles = false;
Future<PickedFile?> pickFile() async => null;

String notificationPermission() => 'unsupported';

Future<Map<String, String>?> pushSubscribe(String vapidB64Url) async => null;

/// A finger is the main pointer (phone, tablet).
bool touchScreen() => Platform.isIOS || Platform.isAndroid;
