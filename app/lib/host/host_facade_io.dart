// Native (io) host facade — pulls in the real host engine (flutter_pty,
// enigo bridge, screen capture). Selected on non-web platforms.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:macos_window_utils/macos_window_utils.dart';
import 'package:window_manager/window_manager.dart';

import 'host_engine.dart';
import 'menu_bar.dart' as mb;
import 'host_home.dart';
import '../onboarding/cinematic_intro.dart';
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
  if (Platform.isMacOS) _wireMenuBar(engine);
  return engine;
}

/// The Hostpocket item in the Mac menu bar: status, who is connected,
/// approvals, and the way back to the window.
void _wireMenuBar(HostEngine engine) {
  mb.MenuBar.init(onAction: (action, arg) async {
    switch (action) {
      case 'open':
        await windowManager.show();
        await windowManager.focus();
      case 'quit':
        await engine.stop();
        exit(0);
      case 'pause':
        await engine.stopSharing();
      case 'allow':
        engine.pendingApproval?.approve();
      case 'deny':
        engine.pendingApproval?.reject();
      case 'disconnect':
        if (arg != null) await engine.disconnectDevice(arg);
      case 'copyId':
        break; // copied natively
    }
  });
  void push() {
    final n = engine.deviceList.length;
    final status = !engine.serverOnline
        ? 'Offline'
        : n == 0
            ? 'Ready'
            : n == 1
                ? 'Connected: ${engine.deviceList.first.name}'
                : '$n devices connected';
    mb.MenuBar.update(
      status: status,
      computerId: engine.identity.deviceId,
      devices: engine.deviceList,
      pendingName: engine.pendingApproval?.deviceName,
      paused: false,
    );
  }

  engine.addListener(push);
  push();
}

Widget hostHome(HostHandle handle) =>
    HostHomePage(engine: handle as HostEngine);

Widget hostOnboarding(HostHandle? handle, VoidCallback onDone) => OnboardingFlow(
      isHost: true,
      hostEngine: handle as HostEngine?,
      onDone: onDone,
    );

/// Remote (phone/desktop-remote) onboarding — the cinematic intro (same
/// visual language as the macOS host intro: heartbeat score, aurora, glass
/// shatter on tap, haptics) followed by the setup story flow.
Widget remoteOnboarding(VoidCallback onDone) =>
    _CinematicThenFlow(onDone: onDone);

class _CinematicThenFlow extends StatefulWidget {
  const _CinematicThenFlow({required this.onDone});
  final VoidCallback onDone;
  @override
  State<_CinematicThenFlow> createState() => _CinematicThenFlowState();
}

class _CinematicThenFlowState extends State<_CinematicThenFlow> {
  bool _introDone = false;
  @override
  Widget build(BuildContext context) => _introDone
      ? OnboardingFlow(isHost: false, hostEngine: null, onDone: widget.onDone)
      : CinematicIntro(onDone: () => setState(() => _introDone = true));
}

/// Initialize window_manager (desktop) so onboarding can float the window
/// above System Settings while permissions are being granted. Mobile: no-op.
Future<void> initWindowManager() async {
  if (!Platform.isMacOS && !Platform.isWindows && !Platform.isLinux) return;
  await windowManager.ensureInitialized();
  // macos_window_utils: real window transparency for the onboarding overlay.
  if (Platform.isMacOS) await WindowManipulator.initialize();
  // Borderless look: content extends under a hidden titlebar; the traffic
  // lights float over our own dark surface. Window stays draggable via the
  // DragToMoveArea wrapping the home hero.
  if (Platform.isMacOS || Platform.isWindows) {
    await windowManager.setTitleBarStyle(TitleBarStyle.hidden,
        windowButtonVisibility: true);
  }
}
