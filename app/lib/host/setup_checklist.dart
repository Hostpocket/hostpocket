import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../ui/tether_style.dart';
import 'overlay_mode.dart';
import 'screen_permission.dart';

/// Guided permission onboarding for the macOS host — the "beautiful sea"
/// journey: instead of dumping the user into System Settings, each required
/// permission is a live card that (a) deep-links to the EXACT settings pane,
/// (b) tells them precisely what to toggle, and (c) flips to a green tick BY
/// ITSELF the moment macOS reports the grant (2s polling — no restart needed
/// to see progress). When Screen Recording was just granted, the final step
/// offers the required relaunch as one button.
///
/// Renders nothing once everything is granted, so it costs zero pixels for
/// set-up machines.
class SetupChecklist extends StatefulWidget {
  const SetupChecklist({super.key});

  @override
  State<SetupChecklist> createState() => _SetupChecklistState();
}

class _SetupChecklistState extends State<SetupChecklist> {
  Timer? _poll;

  /// Which permission the user is granting right now ('screen' | 'ax') —
  /// set when Open Settings is clicked, drives the instant window restore.
  String? _pending;
  bool _screen = true;
  bool _ax = true;

  /// Screen Recording was false at app start: even after the grant flips
  /// true, THIS process can't capture until relaunch — keep the card up and
  /// offer the relaunch button.
  bool _screenWasMissingAtLaunch = false;

  @override
  void initState() {
    super.initState();
    if (!Platform.isMacOS) return;
    _screen = ScreenPermission.preflight();
    _ax = ScreenPermission.accessibilityGranted();
    _screenWasMissingAtLaunch = !_screen;
    _poll = Timer.periodic(const Duration(seconds: 2), (_) {
      final s = ScreenPermission.preflight();
      final a = ScreenPermission.accessibilityGranted();
      if (s != _screen || a != _ax) {
        // The permission the user is CURRENTLY granting flipped → snap the
        // window back to the app immediately (they dropped/toggled it; the
        // floating icon's job is done). Don't wait for the other one.
        final justGranted = (_pending == 'screen' && s && !_screen) ||
            (_pending == 'ax' && a && !_ax);
        setState(() {
          _screen = s;
          _ax = a;
        });
        if (justGranted || (s && a)) {
          _pending = null;
          OverlayMode.exit();
        }
      }
      // Both granted and no relaunch pending → nothing left to watch; stop
      // the 2s TCC probe instead of running it for the app's whole lifetime.
      if (_allDone) {
        _poll?.cancel();
        _poll = null;
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  bool get _allDone => _screen && _ax && !_screenWasMissingAtLaunch;

  @override
  Widget build(BuildContext context) {
    if (!Platform.isMacOS || _allDone) return const SizedBox.shrink();
    final steps = <Widget>[
      _step(
        done: _screen,
        icon: Icons.desktop_windows_outlined,
        title: 'Screen Recording',
        why: 'Lets your phone see this screen. Without it the viewer is black.',
        instruction:
            'Toggle ON “tether” in the list that opens, then come back here.',
        onOpen: () async {
          _pending = 'screen';
          // Register tether in the Screen Recording list FIRST (shows the
          // system prompt + adds the toggle, off) — otherwise the user lands
          // on a list with nothing to enable.
          ScreenPermission.request();
          await ScreenPermission.openScreenRecordingSettings();
        },
      ),
      _step(
        done: _ax,
        icon: Icons.touch_app_outlined,
        title: 'Accessibility',
        why: 'Lets your phone move the cursor, tap, and type on this Mac.',
        instruction: 'Toggle ON “tether” under Accessibility, then come back.',
        onOpen: () async {
          _pending = 'ax';
          ScreenPermission.requestAccessibility(); // register + system prompt
          await ScreenPermission.openAccessibilitySettings();
        },
      ),
      if (_screen && _screenWasMissingAtLaunch)
        _relaunchStep(), // grant applies only to a restarted process
    ];
    final doneCount = (_screen ? 1 : 0) + (_ax ? 1 : 0);
    return Container(
      margin: const EdgeInsets.only(bottom: 22),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(T.radius + 4),
        border: Border.all(color: T.line),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            T.signal.withValues(alpha: 0.10),
            T.surface.withValues(alpha: 0.55),
            T.surfaceRaised.withValues(alpha: 0.35),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Text('FINISH SETUP', style: T.label),
            const Spacer(),
            Text('$doneCount / 2',
                style: T.mono.copyWith(fontSize: 12, color: T.inkDim)),
          ]),
          const SizedBox(height: 4),
          Text(
            'Two macOS permissions and Hostpocket is fully remote-controllable. '
            'Each button opens the exact settings pane — this card updates '
            'by itself as you grant them.',
            style: T.body.copyWith(fontSize: 12.5, height: 1.45),
          ),
          const SizedBox(height: 14),
          ...steps,
        ],
      ),
    );
  }

  Widget _step({
    required bool done,
    required IconData icon,
    required String title,
    required String why,
    required String instruction,
    required Future<void> Function() onOpen,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 350),
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done
                  ? T.signal.withValues(alpha: 0.18)
                  : T.ink.withValues(alpha: 0.06),
              border: Border.all(
                  color: done ? T.signal : T.line, width: done ? 1.4 : 1),
            ),
            child: Icon(done ? Icons.check_rounded : icon,
                size: 15, color: done ? T.signal : T.inkDim),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: T.bodyInk.copyWith(
                        fontSize: 13.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(done ? 'Granted.' : why,
                    style: T.body.copyWith(fontSize: 11.5, height: 1.4)),
                if (!done) ...[
                  const SizedBox(height: 3),
                  Text(instruction,
                      style: T.body.copyWith(
                          fontSize: 11.5,
                          height: 1.4,
                          color: T.inkFaint)),
                ],
              ],
            ),
          ),
          if (!done)
            TextButton(
              onPressed: () {
                // float over Settings; the overlay watches THIS permission
                // itself and snaps back the moment it's granted.
                OverlayMode.enter(
                    pending: title == 'Screen Recording' ? 'screen' : 'ax');
                onOpen();
              },
              style: TextButton.styleFrom(
                foregroundColor: T.ink,
                backgroundColor: T.ink.withValues(alpha: 0.08),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              ),
              child: const Text('Open Settings',
                  style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }

  Widget _relaunchStep() => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          const Icon(Icons.restart_alt_rounded, size: 20, color: T.amber),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Screen Recording granted — macOS applies it after a relaunch.',
              style: T.body.copyWith(fontSize: 12, height: 1.4),
            ),
          ),
          FilledButton(
            onPressed: ScreenPermission.relaunch,
            style: FilledButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8)),
            child:
                const Text('Relaunch Hostpocket', style: TextStyle(fontSize: 12)),
          ),
        ]),
      );
}
