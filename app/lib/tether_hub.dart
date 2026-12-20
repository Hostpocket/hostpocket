// Tether desktop landing hub — the first thing you see on macOS/Windows: two
// branded doors. "Screen" opens the existing phone-remote host home (unchanged,
// pushed as a route). "Servers" opens the SSH server-management experience.
// Animated depth + hover tilt give it a premium, 3D feel without heavy assets.
//
// Additive: this only fronts the desktop home. The web/mobile remote path and
// the host home widget itself are untouched.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'core/live_update.dart';
import 'core/update_check.dart';
import 'servers/core/app_activity.dart';
import 'ui/liquid_glass.dart';
import 'ui/tether_style.dart';

class TetherHub extends StatelessWidget {
  const TetherHub({
    super.key,
    required this.openScreen,
    required this.openServers,
    this.hostMode = true,
  });

  /// Host platforms (macOS/Windows): the first door opens the host home (be
  /// controlled from your phone). Non-host desktop (Linux): it opens the remote
  /// client (control one of your machines from here).
  final bool hostMode;

  /// Returns the host-home widget (hostMode) or the remote connect page.
  final Widget Function() openScreen;

  /// Returns the Servers picker.
  final Widget Function() openServers;

  void _push(BuildContext context, Widget Function() builder,
      {bool floatingBack = false}) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          floatingBack ? _RouteWithBack(child: builder()) : builder(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      body: LiquidBackdrop(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('HOSTPOCKET', style: T.label.copyWith(letterSpacing: 4)),
                const SizedBox(height: 8),
                Text('Reach your machines.',
                    style: T.display(context, size: 40)),
                const SizedBox(height: 6),
                Text('Pick a door — reach any computer from anywhere, or bring '
                    'your whole Termius setup over SSH.',
                    style: T.body.copyWith(fontSize: 15)),
                const _UpdateBanner(),
                const SizedBox(height: 26),
                Expanded(
                  child: LayoutBuilder(builder: (context, c) {
                    final wide = c.maxWidth > 720;
                    final screen = _HubDoor(
                      title: hostMode ? 'Screen' : 'Remote',
                      tagline: hostMode
                          ? 'Let your phone drive this Mac — live screen, '
                              'terminal and touch control, even on a non-touch '
                              'Mac. Like AnyDesk, but end-to-end encrypted.'
                          : 'Reach any computer from here — live screen, '
                              'terminal and touch control. Like AnyDesk, but '
                              'end-to-end encrypted.',
                      cta: hostMode ? 'Open remote' : 'Connect',
                      accent: const Color(0xFF5B8CFF),
                      motif: _HubMotif.screen,
                      onTap: () => _push(context, openScreen, floatingBack: true),
                    );
                    final servers = _HubDoor(
                      title: 'Servers',
                      tagline: 'Switch from Termius in one click — bring your '
                          'hosts and keys, then monitor, deploy and manage over '
                          'SSH with a key vault and one-click deploys.',
                      cta: 'Open servers',
                      accent: T.signal,
                      motif: _HubMotif.servers,
                      onTap: () => _push(context, openServers),
                    );
                    return wide
                        ? Row(children: [
                            Expanded(child: screen),
                            const SizedBox(width: 20),
                            Expanded(child: servers),
                          ])
                        : ListView(children: [
                            SizedBox(height: 220, child: screen),
                            const SizedBox(height: 20),
                            SizedBox(height: 220, child: servers),
                          ]);
                  }),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _HubMotif { screen, servers }

/// Checks for a newer release on launch and offers a one-click install. The
/// app also updates itself silently in the background (Sparkle); this is the
/// visible, immediate path.
class _UpdateBanner extends StatefulWidget {
  const _UpdateBanner();
  @override
  State<_UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends State<_UpdateBanner> {
  String? _version;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    checkForUpdate().then((v) {
      if (mounted && v != null) setState(() => _version = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_version == null || _dismissed) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
        decoration: BoxDecoration(
          color: const Color(0xFF0F231A),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: T.signal.withValues(alpha: 0.35)),
        ),
        child: Row(children: [
          const Icon(Icons.rocket_launch_rounded, size: 16, color: T.signal),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Hostpocket $_version is available (you have $kTetherVersion).',
                style: T.bodyInk.copyWith(fontSize: 13)),
          ),
          if (LiveUpdate.canSelfUpdate)
            TextButton(
              onPressed: () {
                // Out of the way while the updater works. If it fails, the
                // reminder is back tomorrow, not in three days.
                snoozeUpdate(_version!, const Duration(days: 1));
                setState(() => _dismissed = true);
                LiveUpdate.installDesktop();
              },
              child: Text('INSTALL',
                  style: T.label.copyWith(color: T.signal, fontSize: 11)),
            ),
          IconButton(
            tooltip: 'Dismiss',
            iconSize: 15,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            color: T.inkFaint,
            onPressed: () {
              snoozeUpdate(_version!);
              setState(() => _dismissed = true);
            },
            icon: const Icon(Icons.close_rounded),
          ),
        ]),
      ),
    );
  }
}

/// Wraps a full-bleed pushed page (the borderless host home) with a floating
/// "‹ Menu" chip so there's always a way back to the hub.
class _RouteWithBack extends StatelessWidget {
  const _RouteWithBack({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      body: Stack(
        children: [
          Positioned.fill(child: child),
          Positioned(
            top: 10,
            left: 10,
            child: SafeArea(
              child: Semantics(
                button: true,
                excludeSemantics: true,
                label: 'Back to the menu',
                onTap: () => Navigator.of(context).maybePop(),
                child: Material(
                color: Colors.black.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => Navigator.of(context).maybePop(),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.chevron_left_rounded,
                          size: 18, color: Colors.white),
                      const SizedBox(width: 2),
                      Text('Menu',
                          style: T.label.copyWith(color: Colors.white, fontSize: 10)),
                    ]),
                  ),
                  ),
                ),
              )),
            ),
          ),
        ],
      ),
    );
  }
}

/// A large branded door with an animated motif and a hover tilt (pseudo-3D).
class _HubDoor extends StatefulWidget {
  const _HubDoor({
    required this.title,
    required this.tagline,
    required this.cta,
    required this.accent,
    required this.motif,
    required this.onTap,
  });

  final String title;
  final String tagline;
  final String cta;
  final Color accent;
  final _HubMotif motif;
  final VoidCallback onTap;

  @override
  State<_HubDoor> createState() => _HubDoorState();
}

class _HubDoorState extends State<_HubDoor> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 12));
  Offset _tilt = Offset.zero; // -1..1 each axis
  bool _hover = false;

  @override
  void initState() {
    super.initState();
    AppActivity.instance.retain();
    AppActivity.instance.state.addListener(_syncAnim);
    _syncAnim();
  }

  void _syncAnim() {
    if (!mounted) return;
    if (AppActivity.instance.isForeground) {
      if (!_c.isAnimating) _c.repeat();
    } else if (_c.isAnimating) {
      _c.stop();
    }
  }

  @override
  void dispose() {
    AppActivity.instance.state.removeListener(_syncAnim);
    AppActivity.instance.release();
    _c.dispose();
    super.dispose();
  }

  void _onHover(PointerHoverEvent e, Size size) {
    if (size.isEmpty) return;
    setState(() {
      _tilt = Offset(
        (e.localPosition.dx / size.width - 0.5) * 2,
        (e.localPosition.dy / size.height - 0.5) * 2,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final size = Size(c.maxWidth, c.maxHeight);
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() {
          _hover = false;
          _tilt = Offset.zero;
        }),
        onHover: (e) => _onHover(e, size),
        child: Semantics(
          button: true,
          excludeSemantics: true,
          label: '${widget.title}. ${widget.tagline}',
          hint: widget.cta,
          onTap: widget.onTap,
          child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.001)
              ..rotateX(-_tilt.dy * 0.05)
              ..rotateY(_tilt.dx * 0.05)
              ..scaleByDouble(_hover ? 1.02 : 1.0, _hover ? 1.02 : 1.0,
                  _hover ? 1.02 : 1.0, 1.0),
            transformAlignment: Alignment.center,
            child: LiquidGlass(
              radius: 22,
              blur: 20,
              tint: _hover ? widget.accent : null,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: AnimatedBuilder(
                        animation: _c,
                        builder: (_, __) => CustomPaint(
                          painter: _MotifPainter(
                            motif: widget.motif,
                            accent: widget.accent,
                            t: _c.value,
                            tilt: _tilt,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(widget.title.toUpperCase(),
                            style: T.display(context, size: 34)
                                .copyWith(color: widget.accent)),
                        const SizedBox(height: 10),
                        Text(widget.tagline,
                            style: T.body.copyWith(fontSize: 14, height: 1.4)),
                        const SizedBox(height: 16),
                        Row(children: [
                          Text(widget.cta.toUpperCase(),
                              style: T.label.copyWith(color: T.ink, letterSpacing: 1.5)),
                          const SizedBox(width: 8),
                          Icon(Icons.arrow_forward_rounded,
                              size: 16, color: widget.accent),
                        ]),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        ),
      );
    });
  }
}

/// Animated background motif for a door — an isometric server stack, or a
/// device with signal rings. Accent-tinted, low-alpha, parallax on tilt.
class _MotifPainter extends CustomPainter {
  _MotifPainter({
    required this.motif,
    required this.accent,
    required this.t,
    required this.tilt,
  });

  final _HubMotif motif;
  final Color accent;
  final double t;
  final Offset tilt;

  @override
  void paint(Canvas canvas, Size size) {
    // Parallax: motif drifts opposite the tilt for depth.
    final px = -tilt.dx * 10;
    final py = -tilt.dy * 10;
    final center = Offset(size.width * 0.68 + px, size.height * 0.36 + py);
    if (motif == _HubMotif.servers) {
      _paintServers(canvas, center);
    } else {
      _paintScreen(canvas, center);
    }
  }

  void _paintServers(Canvas canvas, Offset c) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = accent.withValues(alpha: 0.35);
    final fill = Paint()..color = accent.withValues(alpha: 0.10);
    // Three stacked isometric slabs.
    for (var i = 0; i < 3; i++) {
      final dy = i * 34.0;
      final path = Path();
      final top = c.dy - 40 + dy;
      path.moveTo(c.dx, top);
      path.lineTo(c.dx + 60, top + 22);
      path.lineTo(c.dx, top + 44);
      path.lineTo(c.dx - 60, top + 22);
      path.close();
      canvas.drawPath(path, fill);
      canvas.drawPath(path, stroke);
      // Status light that blinks per layer.
      final on = ((t * 3 + i) % 1) < 0.6;
      canvas.drawCircle(
        Offset(c.dx - 44, top + 22),
        3,
        Paint()..color = accent.withValues(alpha: on ? 0.9 : 0.2),
      );
    }
  }

  void _paintScreen(Canvas canvas, Offset c) {
    // Expanding signal rings.
    for (var i = 0; i < 3; i++) {
      final phase = (t + i / 3) % 1;
      canvas.drawCircle(
        c,
        20 + phase * 70,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = accent.withValues(alpha: (1 - phase) * 0.30),
      );
    }
    // A device frame.
    final r = RRect.fromRectAndRadius(
        Rect.fromCenter(center: c, width: 64, height: 96),
        const Radius.circular(12));
    canvas.drawRRect(r, Paint()..color = accent.withValues(alpha: 0.10));
    canvas.drawRRect(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = accent.withValues(alpha: 0.4));
    canvas.drawCircle(Offset(c.dx, c.dy + 36), 3,
        Paint()..color = accent.withValues(alpha: 0.5));
  }

  @override
  bool shouldRepaint(_MotifPainter old) =>
      old.t != t || old.tilt != tilt || old.accent != accent;
}
