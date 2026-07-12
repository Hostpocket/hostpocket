// Web host facade — a stub. The browser can never be a host (no PTY, no
// screen capture, no input injection), so hosting is a no-op and the app
// always runs the remote experience. Crucially this file imports NOTHING
// host-native, so the web build never pulls in flutter_pty / dart:ffi.
import 'package:flutter/material.dart';

typedef HostHandle = Object;

Future<HostHandle?> startHostIfSupported(Uri signalingUrl) async => null;

Widget hostHome(HostHandle handle) => const SizedBox.shrink();

Widget hostOnboarding(HostHandle? handle, VoidCallback onDone) =>
    const SizedBox.shrink();

/// Web onboarding: a lightweight welcome, then straight to connect. The
/// gyroscope/3D story flow is skipped on the web build (no sensors, keep the
/// bundle lean and the first paint instant).
Widget remoteOnboarding(VoidCallback onDone) =>
    _WebWelcome(onDone: onDone);

class _WebWelcome extends StatelessWidget {
  const _WebWelcome({required this.onDone});
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF070709),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('TETHER',
                    style: TextStyle(
                        color: Color(0xFFF4F2EE),
                        fontSize: 40,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 2)),
                const SizedBox(height: 14),
                const Text(
                  'Your phone-remote for coding agents — now in the browser. '
                  'Connect to your Mac to watch, steer and control it from here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: Color(0xFF9AA2AD), fontSize: 15, height: 1.5),
                ),
                const SizedBox(height: 32),
                FilledButton(
                  onPressed: onDone,
                  style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF62E88B),
                      foregroundColor: const Color(0xFF070709)),
                  child: const Padding(
                    padding:
                        EdgeInsets.symmetric(horizontal: 22, vertical: 6),
                    child: Text('GET STARTED',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, letterSpacing: 1)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
