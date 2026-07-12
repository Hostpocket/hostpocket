// Native (io) host facade — pulls in the real host engine (flutter_pty,
// enigo bridge, screen capture). Selected on non-web platforms.
import 'package:flutter/widgets.dart';

import 'host_engine.dart';
import 'host_home.dart';
import '../onboarding/onboarding_flow.dart';

/// Opaque handle to the host engine (typed as Object? so main.dart never
/// imports host_engine directly — that import is what dragged dart:ffi into
/// the web build).
typedef HostHandle = Object;

/// Start the always-on host on this machine. Returns a handle, or null if the
/// platform can't host.
Future<HostHandle?> startHostIfSupported(Uri signalingUrl) async {
  final engine = HostEngine(signalingUrl: signalingUrl);
  await engine.start();
  return engine;
}

Widget hostHome(HostHandle handle) =>
    HostHomePage(engine: handle as HostEngine);

Widget hostOnboarding(HostHandle? handle, VoidCallback onDone) => OnboardingFlow(
      isHost: true,
      hostEngine: handle as HostEngine?,
      onDone: onDone,
    );

/// Remote (phone/desktop-remote) onboarding — the story flow, no host engine.
Widget remoteOnboarding(VoidCallback onDone) =>
    OnboardingFlow(isHost: false, hostEngine: null, onDone: onDone);
