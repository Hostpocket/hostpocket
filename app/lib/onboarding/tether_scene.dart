import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../ui/tether_style.dart';
import 'parallax.dart';

/// What the scene is saying at this story beat.
enum TetherSceneState {
  /// The agent works alone on the computer — machine node alive, phone ghost.
  working,

  /// You left — the thread is severed, the machine dims.
  apart,

  /// Phone and computer joined by the live thread.
  linked,

  /// Same, drawn with the encryption braid.
  sealed,
}

/// The signature visual: a computer node and a phone node joined by a glowing
/// thread. Minimal, typographic-era clean — no starships. Animates packets
/// along the thread; respects reduced motion via [animate] = false.
class TetherScene extends StatefulWidget {
  const TetherScene(this.state, {super.key, this.animate = true});

  final TetherSceneState state;
  final bool animate;

  @override
  State<TetherScene> createState() => _TetherSceneState();
}

class _TetherSceneState extends State<TetherScene>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
      vsync: this, duration: const Duration(seconds: 4));

  @override
  void initState() {
    super.initState();
    if (widget.animate) _c.repeat();
  }

  @override
  void didUpdateWidget(covariant TetherScene old) {
    super.didUpdateWidget(old);
    if (widget.animate && !_c.isAnimating) _c.repeat();
    if (!widget.animate && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => CustomPaint(
        size: const Size(double.infinity, 220),
        painter: _TetherPainter(widget.state, widget.animate ? _c.value : 0.35),
      ),
    );
  }
}

class _TetherPainter extends CustomPainter {
  _TetherPainter(this.state, this.t);

  final TetherSceneState state;
  final double t; // 0..1 loop

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final machine = Offset(w * 0.24, h * 0.42);
    final phone = Offset(w * 0.76, h * 0.58);

    final linked =
        state == TetherSceneState.linked || state == TetherSceneState.sealed;
    final apart = state == TetherSceneState.apart;

    // --- thread ------------------------------------------------------------
    final path = Path()
      ..moveTo(machine.dx, machine.dy)
      ..cubicTo(w * 0.42, h * 0.18, w * 0.58, h * 0.82, phone.dx, phone.dy);

    if (linked) {
      // Glow underlay.
      canvas.drawPath(
        path,
        Paint()
          ..color = T.signal.withValues(alpha: 0.28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = T.signal
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round,
      );

      final metric = path.computeMetrics().first;

      // Encryption braid: short ticks crossing the thread.
      if (state == TetherSceneState.sealed) {
        final tick = Paint()
          ..color = T.ink.withValues(alpha: 0.65)
          ..strokeWidth = 1.2
          ..strokeCap = StrokeCap.round;
        for (var d = 0.08; d < 0.95; d += 0.06) {
          final tan = metric.getTangentForOffset(metric.length * d)!;
          final n = Offset(-tan.vector.dy, tan.vector.dx) /
              tan.vector.distance *
              5.0;
          canvas.drawLine(tan.position - n, tan.position + n, tick);
        }
      }

      // Packets traveling both directions.
      for (final (phase, dir) in [(t, 1.0), ((t + 0.5) % 1.0, -1.0)]) {
        final d = dir > 0 ? phase : 1 - phase;
        final pos = metric.getTangentForOffset(metric.length * d)!.position;
        canvas.drawCircle(
            pos,
            3.2,
            Paint()
              ..color = T.ink
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
      }
    } else if (apart) {
      // Severed thread: two fading stubs.
      final metric = path.computeMetrics().first;
      final stub = Paint()
        ..color = T.inkFaint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(
          metric.extractPath(0, metric.length * 0.18), stub);
      canvas.drawPath(
          metric.extractPath(metric.length * 0.82, metric.length), stub);
    }

    // --- machine node --------------------------------------------------------
    final machineAlive = state != TetherSceneState.apart;
    _node(
      canvas,
      center: machine,
      size: 44,
      radius: 10,
      alive: machineAlive,
      pulse: state == TetherSceneState.working ? t : null,
    );

    // --- phone node ----------------------------------------------------------
    final phoneGhost = state == TetherSceneState.working || apart;
    _phone(canvas, center: phone, ghost: phoneGhost);
  }

  void _node(Canvas canvas,
      {required Offset center,
      required double size,
      required double radius,
      required bool alive,
      double? pulse}) {
    final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: center, width: size, height: size),
        Radius.circular(radius));

    // Working pulse: expanding rings.
    if (pulse != null) {
      for (final p in [pulse, (pulse + 0.5) % 1.0]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(
                  center: center,
                  width: size + 40 * p,
                  height: size + 40 * p),
              Radius.circular(radius + 8 * p)),
          Paint()
            ..color = T.signal.withValues(alpha: 0.35 * (1 - p))
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
    }

    canvas.drawRRect(
        rect,
        Paint()
          ..color = alive ? T.surfaceRaised : T.surface
          ..style = PaintingStyle.fill);
    canvas.drawRRect(
        rect,
        Paint()
          ..color = alive ? T.ink : T.inkFaint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4);

    // Agent heartbeat square.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromCenter(center: center, width: 12, height: 12),
          const Radius.circular(3)),
      Paint()..color = alive ? T.signal : T.inkFaint,
    );
  }

  void _phone(Canvas canvas, {required Offset center, required bool ghost}) {
    final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: center, width: 30, height: 54),
        const Radius.circular(9));
    canvas.drawRRect(
        rect,
        Paint()
          ..color = ghost ? T.surface.withValues(alpha: 0.4) : T.surfaceRaised
          ..style = PaintingStyle.fill);
    canvas.drawRRect(
        rect,
        Paint()
          ..color = ghost ? T.inkFaint.withValues(alpha: 0.5) : T.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4);
    if (!ghost) {
      canvas.drawCircle(
          Offset(center.dx, center.dy + 19), 1.8, Paint()..color = T.inkDim);
    }
  }

  @override
  bool shouldRepaint(_TetherPainter old) =>
      old.t != t || old.state != state;
}

/// Soft depth backdrop: two huge blurred color fields drifting very slowly,
/// shifted by parallax. Quiet — the type carries the design.
class AuroraBackdrop extends StatelessWidget {
  const AuroraBackdrop({super.key, required this.controller});

  final ParallaxController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (_, __) {
        final o = controller.offset; // pixel-ish, roughly ±24
        return Stack(children: [
          Container(color: T.bg),
          Positioned(
            left: -140 + o.dx * 1.4,
            top: -120 + o.dy * 1.1,
            child: _blob(const Color(0xFF122A1C), 420),
          ),
          Positioned(
            right: -160 - o.dx * 1.4,
            bottom: -140 - o.dy * 1.1,
            child: _blob(const Color(0xFF101423), 460),
          ),
        ]);
      },
    );
  }

  Widget _blob(Color color, double size) => ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 90, sigmaY: 90),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
      );
}

/// Convenience: scene sized + centered for a beat, with a slow float.
class FloatingScene extends StatefulWidget {
  const FloatingScene({super.key, required this.child, this.animate = true});
  final Widget child;
  final bool animate;

  @override
  State<FloatingScene> createState() => _FloatingSceneState();
}

class _FloatingSceneState extends State<FloatingScene>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
      vsync: this, duration: const Duration(seconds: 6));

  @override
  void initState() {
    super.initState();
    if (widget.animate) _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) => Transform.translate(
        offset: Offset(0, widget.animate ? 5 * math.sin(_c.value * 2 * math.pi) : 0),
        child: child,
      ),
      child: widget.child,
    );
  }
}
