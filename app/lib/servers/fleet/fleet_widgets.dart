// Servers module — Fleet Monitor shared widgets: a constant-memory Sparkline
// (CustomPainter over a ring buffer), a labeled StatBar, per-core Bars, and a
// blurred page route for the smooth glass drill-down transitions.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';

/// A tiny live sparkline. [values] are plotted left→right; [max] fixes the
/// vertical scale (e.g. 100 for a percentage) or auto-scales when null.
class Sparkline extends StatelessWidget {
  const Sparkline({
    super.key,
    required this.values,
    this.color = T.signal,
    this.max,
    this.height = 32,
    this.fill = true,
  });

  final List<double> values;
  final Color color;
  final double? max;
  final double height;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(painter: _SparkPainter(values, color, max, fill)),
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values, this.color, this.max, this.fill);
  final List<double> values;
  final Color color;
  final double? max;
  final bool fill;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    var peak = max ?? 1;
    if (max == null) {
      for (final v in values) {
        peak = math.max(peak, v);
      }
    }
    if (peak <= 0) peak = 1;

    final n = values.length;
    final dx = size.width / (n - 1);
    Offset at(int i) {
      final v = values[i].clamp(0, peak).toDouble();
      return Offset(i * dx, size.height - (v / peak) * size.height);
    }

    final line = Path()..moveTo(0, at(0).dy);
    for (var i = 1; i < n; i++) {
      line.lineTo(at(i).dx, at(i).dy);
    }

    if (fill) {
      final area = Path.from(line)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(0, 0),
            Offset(0, size.height),
            [color.withValues(alpha: 0.28), color.withValues(alpha: 0.0)],
          ),
      );
    }

    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_SparkPainter old) =>
      old.values != values || old.color != color || old.max != max;
}

/// Green → amber → red by load, used across gauges and bars.
Color loadColor(double? pct) {
  final v = pct ?? 0;
  if (v >= 85) return T.danger;
  if (v >= 60) return T.amber;
  return T.signal;
}

/// A slim rounded percentage bar (mem, disk, swap…).
class StatBar extends StatelessWidget {
  const StatBar({
    super.key,
    required this.percent,
    this.color = T.signal,
    this.height = 6,
    this.track,
  });

  final double? percent; // 0..100
  final Color color;
  final double height;
  final Color? track;

  @override
  Widget build(BuildContext context) {
    final p = ((percent ?? 0) / 100).clamp(0.0, 1.0);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: Stack(children: [
          Positioned.fill(child: ColoredBox(color: track ?? T.line)),
          FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: p,
            child: Container(color: color),
          ),
        ]),
      ),
    );
  }
}

/// Row of per-core vertical bars — the htop core meter, in miniature.
class CoreBars extends StatelessWidget {
  const CoreBars({super.key, required this.cores, this.height = 44});
  final List<double> cores; // percents, one per core
  final double height;

  @override
  Widget build(BuildContext context) {
    if (cores.isEmpty) return SizedBox(height: height);
    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final c in cores)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.2),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: FractionallySizedBox(
                    heightFactor: (c / 100).clamp(0.04, 1.0),
                    child: Container(
                      decoration: BoxDecoration(
                        color: loadColor(c),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A push that blurs the screen behind it as the glass panel rises — used for
/// the fleet → server → process drill-down. Back reverses it instantly.
Route<R> blurRoute<R>(Widget page) {
  return PageRouteBuilder<R>(
    opaque: false,
    barrierColor: Colors.black.withValues(alpha: 0.18),
    transitionDuration: const Duration(milliseconds: 340),
    reverseTransitionDuration: const Duration(milliseconds: 250),
    pageBuilder: (_, __, ___) => page,
    transitionsBuilder: (_, anim, __, child) {
      final curved =
          CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return AnimatedBuilder(
        animation: curved,
        builder: (_, __) => BackdropFilter(
          filter: ui.ImageFilter.blur(
              sigmaX: 16 * curved.value, sigmaY: 16 * curved.value),
          child: Opacity(
            opacity: curved.value,
            child: Transform.scale(
              scale: 0.985 + 0.015 * curved.value,
              child: child,
            ),
          ),
        ),
      );
    },
  );
}
