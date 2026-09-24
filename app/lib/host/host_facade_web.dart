// Web host facade — a stub. The browser can never be a host (no PTY, no
// screen capture, no input injection), so hosting is a no-op and the app
// always runs the remote experience. Crucially this file imports NOTHING
// host-native, so the web build never pulls in flutter_pty / dart:ffi.
import 'package:flutter/material.dart';

import '../onboarding/cinematic_intro.dart';

typedef HostHandle = Object;

Future<HostHandle?> startHostIfSupported(Uri signalingUrl) async => null;

Widget hostHome(HostHandle handle) => const SizedBox.shrink();

Widget hostOnboarding(HostHandle? handle, VoidCallback onDone) =>
    const SizedBox.shrink();

/// Web onboarding: a lightweight welcome, then straight to connect. The
/// gyroscope/3D story flow is skipped on the web build (no sensors, keep the
/// bundle lean and the first paint instant).
/// The cinematic intro IS the web onboarding — its Skip/complete goes
/// straight to the connect page. (The old _WebWelcome middle screen added a
/// second "Get Started" button that froze in standalone PWAs; removed.)
Widget remoteOnboarding(VoidCallback onDone) => CinematicIntro(onDone: onDone);

/// Web: no native window to manage.
Future<void> initWindowManager() async {}
