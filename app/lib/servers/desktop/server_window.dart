// Servers module — a single draggable/resizable desktop window: macOS-style
// traffic lights, a grab-anywhere title bar, a soft depth shadow, and a
// bottom-right resize grip. Focus state brightens the border. Pure chrome —
// the app's content is passed in as [child].

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import 'windowing.dart';

class ServerWindowFrame extends StatelessWidget {
  const ServerWindowFrame({
    super.key,
    required this.window,
    required this.manager,
    required this.focused,
    required this.child,
  });

  final DesktopWindow window;
  final DesktopWindowManager manager;
  final bool focused;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final r = window.rect;
    return Positioned(
      left: r.left,
      top: r.top,
      width: r.width,
      height: r.height,
      // Springy open: scale + fade in once when the window first mounts.
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.0, end: 1.0),
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        builder: (context, t, child) {
          final s = 0.96 + 0.04 * t;
          return Opacity(
            opacity: t.clamp(0.0, 1.0),
            // Unfold from the top with a touch of perspective — a real 3D open.
            child: Transform(
              alignment: Alignment.topCenter,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0012)
                ..rotateX((1 - t) * -0.18)
                ..scaleByDouble(s, s, 1.0, 1.0),
              child: child,
            ),
          );
        },
        child: GestureDetector(
          onTapDown: (_) => manager.focus(window.wid),
          behavior: HitTestBehavior.deferToChild,
          child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: focused ? Colors.white24 : Colors.white10,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: focused ? 0.55 : 0.40),
                blurRadius: focused ? 48 : 30,
                spreadRadius: 2,
                offset: Offset(0, focused ? 26 : 16),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Column(
              children: [
                _titleBar(context),
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: ColoredBox(color: T.surface, child: child),
                      ),
                      _resizeGrip(),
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
  }

  Widget _titleBar(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => manager.focus(window.wid),
      onPanUpdate: (d) => manager.moveBy(window.wid, d.delta),
      onDoubleTap: () => manager.toggleMaximize(window.wid),
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF1B1B22), Color(0xFF141419)],
          ),
          border: Border(bottom: BorderSide(color: Colors.white10)),
        ),
        child: Row(
          children: [
            _TrafficLight(
              color: const Color(0xFFFF5F57),
              glyph: Icons.close,
              onTap: () => manager.close(window.wid),
            ),
            const SizedBox(width: 8),
            _TrafficLight(
              color: const Color(0xFFFEBC2E),
              glyph: Icons.remove,
              onTap: () => manager.toggleMinimize(window.wid),
            ),
            const SizedBox(width: 8),
            _TrafficLight(
              color: const Color(0xFF28C840),
              glyph: window.maximized
                  ? Icons.fullscreen_exit
                  : Icons.fullscreen,
              onTap: () => manager.toggleMaximize(window.wid),
            ),
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(window.app.icon, size: 13, color: T.inkFaint),
                  const SizedBox(width: 6),
                  Text(
                    window.app.title,
                    style: T.label.copyWith(
                        color: focused ? T.inkDim : T.inkFaint,
                        letterSpacing: 1.5),
                  ),
                  const SizedBox(width: 8),
                  _SafetyBadge(window.app.safety),
                ],
              ),
            ),
            const SizedBox(width: 66), // balance the traffic lights
          ],
        ),
      ),
    );
  }

  Widget _resizeGrip() {
    return Positioned(
      right: 0,
      bottom: 0,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => manager.focus(window.wid),
        onPanUpdate: (d) => manager.resizeBy(window.wid, d.delta),
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeDownRight,
          child: SizedBox(
            width: 20,
            height: 20,
            child: CustomPaint(painter: _GripPainter()),
          ),
        ),
      ),
    );
  }
}

/// A macOS traffic-light button: colored dot that reveals its glyph on hover.
class _TrafficLight extends StatefulWidget {
  const _TrafficLight(
      {required this.color, required this.glyph, required this.onTap});
  final Color color;
  final IconData glyph;
  final VoidCallback onTap;

  @override
  State<_TrafficLight> createState() => _TrafficLightState();
}

class _TrafficLightState extends State<_TrafficLight> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 13,
          height: 13,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: widget.color,
            border: Border.all(color: Colors.black.withValues(alpha: 0.20)),
          ),
          child: _hover
              ? Icon(widget.glyph,
                  size: 9, color: Colors.black.withValues(alpha: 0.6))
              : null,
        ),
      ),
    );
  }
}

class _GripPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white24
      ..strokeWidth = 1.2;
    for (var i = 1; i <= 3; i++) {
      final o = i * 4.5;
      canvas.drawLine(
          Offset(size.width - o, size.height - 2), Offset(size.width - 2, size.height - o), p);
    }
  }

  @override
  bool shouldRepaint(_GripPainter old) => false;
}

/// Small pill in the title bar telling you what this app can do to the server.
class _SafetyBadge extends StatelessWidget {
  const _SafetyBadge(this.safety);
  final AppSafety safety;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (safety) {
      AppSafety.readOnly => ('READ-ONLY', T.signal),
      AppSafety.changesServer => ('CHANGES SERVER', T.amber),
      AppSafety.localOnly => ('LOCAL', const Color(0xFF5B8CFF)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(label,
          style: TextStyle(
              color: color,
              fontSize: 8,
              letterSpacing: 1,
              fontWeight: FontWeight.w700)),
    );
  }
}
