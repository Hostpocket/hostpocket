import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';

/// Feeds a smoothed parallax offset from the gyroscope (mobile) or pointer
/// hover (desktop). Children shift by `offset * depth` — the "hovering over
/// the screen" feel. Honors reduced motion by pinning to zero.
class ParallaxController extends ChangeNotifier {
  ParallaxController({required this.enabled}) {
    if (enabled && _gyroSupported) _listen();
  }

  final bool enabled;
  Offset _target = Offset.zero;
  Offset offset = Offset.zero;
  StreamSubscription? _gyroSub;

  /// The gyroscope exists only on mobile. On desktop (incl. Linux) and web,
  /// sensors_plus has no implementation and calling it throws a noisy
  /// MissingPluginException — so skip it entirely and let pointer hover drive
  /// the parallax instead.
  static bool get _gyroSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  void _listen() {
    _gyroSub = gyroscopeEventStream().listen((e) {
      // Integrate a touch of rotation rate; clamp so it stays subtle.
      _target = Offset(
        (_target.dx - e.y * 4).clamp(-24.0, 24.0),
        (_target.dy - e.x * 4).clamp(-24.0, 24.0),
      );
    }, onError: (_) {/* no gyroscope (desktop) — pointer drives it instead */});
  }

  /// Desktop: call from a MouseRegion with the local position.
  void pointer(Offset local, Size size) {
    if (!enabled) return;
    _target = Offset(
      (local.dx / size.width - 0.5) * 40,
      (local.dy / size.height - 0.5) * 40,
    );
  }

  /// Called every frame by the scene to ease toward the target (springy).
  void tick() {
    final next = Offset.lerp(offset, _target, 0.08)!;
    if ((next - offset).distance > 0.01) {
      offset = next;
      notifyListeners();
    }
    // Gyro target decays back to center so it doesn't drift.
    _target = Offset.lerp(_target, Offset.zero, 0.02)!;
  }

  @override
  void dispose() {
    _gyroSub?.cancel();
    super.dispose();
  }
}

/// Positions [child] with a parallax shift proportional to [depth]
/// (0 = pinned, 1 = full shift). Wrap scene layers in these.
class ParallaxLayer extends StatelessWidget {
  const ParallaxLayer({
    super.key,
    required this.controller,
    required this.depth,
    required this.child,
  });

  final ParallaxController controller;
  final double depth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (_, __) => Transform.translate(
        offset: controller.offset * depth,
        child: child,
      ),
    );
  }
}

/// Deep-space backdrop: layered star field drawn procedurally, cheap enough
/// for 60fps on old phones. Depth comes from three layers at different
/// parallax factors + sizes.
class Starfield extends StatelessWidget {
  const Starfield({super.key, required this.controller, this.seed = 7});

  final ParallaxController controller;
  final int seed;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.4),
              radius: 1.4,
              colors: [Color(0xFF141B33), Color(0xFF0A0E1A)],
            ),
          ),
        ),
        for (final (depth, count, size) in const [
          (0.15, 70, 1.0),
          (0.35, 40, 1.6),
          (0.7, 18, 2.4),
        ])
          ParallaxLayer(
            controller: controller,
            depth: depth,
            child: CustomPaint(
              painter: _StarsPainter(seed: seed + (depth * 100).round(),
                  count: count, size: size),
            ),
          ),
      ],
    );
  }
}

class _StarsPainter extends CustomPainter {
  _StarsPainter({required this.seed, required this.count, required this.size});

  final int seed;
  final int count;
  final double size;

  @override
  void paint(Canvas canvas, Size canvasSize) {
    final rng = Random(seed);
    final paint = Paint();
    for (var i = 0; i < count; i++) {
      final opacity = 0.25 + rng.nextDouble() * 0.6;
      paint.color = Colors.white.withValues(alpha: opacity);
      canvas.drawCircle(
        Offset(rng.nextDouble() * canvasSize.width,
            rng.nextDouble() * canvasSize.height),
        size * (0.6 + rng.nextDouble() * 0.6),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_StarsPainter old) => false;
}
