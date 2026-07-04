import 'dart:math';

import 'package:flutter/material.dart';

/// The hero object: a pulsing "agent core" — layered glow orb with an
/// orbiting particle ring, drawn procedurally (no assets, 60fps-cheap).
///
/// ASSET HOOK: when real 3D lands, swap the CustomPaint for a
/// flutter_3d_controller GLB viewer (assets/3d/agent_core.glb) behind the
/// same [AgentCore] API; callers won't change. See assets/3d/README.md.
class AgentCore extends StatefulWidget {
  const AgentCore({
    super.key,
    this.size = 220,
    this.intensity = 1.0,
    this.reducedMotion = false,
  });

  final double size;

  /// 0..1 — story beats crank this up as the narrative peaks.
  final double intensity;
  final bool reducedMotion;

  @override
  State<AgentCore> createState() => _AgentCoreState();
}

class _AgentCoreState extends State<AgentCore>
    with SingleTickerProviderStateMixin {
  late final AnimationController _t;

  @override
  void initState() {
    super.initState();
    _t = AnimationController(vsync: this, duration: const Duration(seconds: 6));
    if (!widget.reducedMotion) _t.repeat();
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: widget.size,
      child: AnimatedBuilder(
        animation: _t,
        builder: (_, __) => CustomPaint(
          painter: _CorePainter(
            phase: widget.reducedMotion ? 0.25 : _t.value,
            intensity: widget.intensity,
          ),
        ),
      ),
    );
  }
}

class _CorePainter extends CustomPainter {
  _CorePainter({required this.phase, required this.intensity});

  final double phase;
  final double intensity;

  static const _accent = Color(0xFF6C8CFF);
  static const _hot = Color(0xFFB388FF);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final pulse = 1 + 0.05 * sin(phase * 2 * pi) * intensity;

    // Outer bloom.
    canvas.drawCircle(
      c,
      r * 0.95 * pulse,
      Paint()
        ..shader = RadialGradient(colors: [
          _accent.withValues(alpha: 0.35 * intensity),
          _accent.withValues(alpha: 0.0),
        ]).createShader(Rect.fromCircle(center: c, radius: r)),
    );

    // Core sphere with a fake specular offset — reads as 3D.
    canvas.drawCircle(
      c,
      r * 0.42 * pulse,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.4),
          colors: [
            Colors.white.withValues(alpha: 0.95),
            _hot.withValues(alpha: 0.85),
            _accent.withValues(alpha: 0.9),
            const Color(0xFF1A2350),
          ],
          stops: const [0.0, 0.25, 0.6, 1.0],
        ).createShader(Rect.fromCircle(center: c, radius: r * 0.42)),
    );

    // Orbiting particles on two inclined rings.
    for (final (tilt, n, speed) in const [(0.35, 9, 1.0), (-0.55, 6, -0.7)]) {
      for (var i = 0; i < n; i++) {
        final a = phase * 2 * pi * speed + i * 2 * pi / n;
        final x = cos(a) * r * 0.72;
        final y = sin(a) * r * 0.72 * tilt;
        final depth = (sin(a) + 1) / 2; // 0 behind .. 1 front
        canvas.drawCircle(
          c + Offset(x, y),
          1.4 + 1.8 * depth,
          Paint()
            ..color = Color.lerp(_accent, Colors.white, depth)!
                .withValues(alpha: (0.25 + 0.75 * depth) * intensity),
        );
      }
    }

    // Thin ring.
    canvas.drawOval(
      Rect.fromCenter(center: c, width: r * 1.44, height: r * 1.44 * 0.35),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = _accent.withValues(alpha: 0.4 * intensity),
    );
  }

  @override
  bool shouldRepaint(_CorePainter old) =>
      old.phase != phase || old.intensity != intensity;
}

/// The "tether" — a glowing P2P thread between two device glyphs, with a
/// pulse traveling along it. Used in the promise/privacy beats.
class TetherThread extends StatelessWidget {
  const TetherThread({
    super.key,
    required this.progress, // 0..1 pulse position
    this.encrypted = false,
    this.width = 280,
  });

  final double progress;
  final bool encrypted;
  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: 120,
      child: CustomPaint(
        painter: _ThreadPainter(progress: progress, encrypted: encrypted),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: const [
            Icon(Icons.laptop_mac, size: 44, color: Colors.white70),
            Icon(Icons.phone_iphone, size: 40, color: Colors.white70),
          ],
        ),
      ),
    );
  }
}

class _ThreadPainter extends CustomPainter {
  _ThreadPainter({required this.progress, required this.encrypted});

  final double progress;
  final bool encrypted;

  @override
  void paint(Canvas canvas, Size size) {
    final start = Offset(52, size.height / 2);
    final end = Offset(size.width - 48, size.height / 2);
    final mid = Offset(size.width / 2, size.height / 2 - 24);

    final path = Path()
      ..moveTo(start.dx, start.dy)
      ..quadraticBezierTo(mid.dx, mid.dy, end.dx, end.dy);

    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0xFF6C8CFF).withValues(alpha: 0.7)
        ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 3),
    );

    // Traveling pulse.
    final metrics = path.computeMetrics().first;
    final pos = metrics.getTangentForOffset(metrics.length * progress)?.position;
    if (pos != null) {
      canvas.drawCircle(
          pos, 5, Paint()..color = Colors.white.withValues(alpha: 0.9));
      canvas.drawCircle(
          pos,
          10,
          Paint()..color = const Color(0xFF6C8CFF).withValues(alpha: 0.4));
    }

    if (encrypted) {
      // Lock at the midpoint of the thread.
      final lockPos = metrics.getTangentForOffset(metrics.length * 0.5)!.position;
      final icon = Icons.lock;
      final painter = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(
            fontFamily: icon.fontFamily,
            fontSize: 18,
            color: Colors.greenAccent.withValues(alpha: 0.95),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, lockPos - const Offset(9, 26));
    }
  }

  @override
  bool shouldRepaint(_ThreadPainter old) =>
      old.progress != progress || old.encrypted != encrypted;
}
