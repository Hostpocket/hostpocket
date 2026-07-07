import 'dart:ui';

import 'package:flutter/material.dart';

/// Liquid-glass surface (iOS 26 design language): real backdrop blur, a
/// translucent gradient fill, a specular top highlight, and a hairline
/// gradient border. Reads as "glass" anywhere there is content behind it —
/// video, the ambient backdrop blobs, other layers.
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    this.radius = 22,
    this.padding,
    this.onTap,
    this.onDoubleTap,
    this.onLongPress,
    this.tint,
    this.blur = 24,
    this.border = true,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onLongPress;

  /// Optional color wash (e.g. green for "on", red for recording).
  final Color? tint;
  final double blur;
  final bool border;

  @override
  Widget build(BuildContext context) {
    final br = BorderRadius.circular(radius);
    Widget core = ClipRRect(
      borderRadius: br,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: br,
            // Frosted fill: brighter at the top, like light entering glass.
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                (tint ?? Colors.white).withValues(alpha: tint == null ? 0.14 : 0.22),
                (tint ?? Colors.white).withValues(alpha: tint == null ? 0.05 : 0.10),
              ],
            ),
          ),
          child: Stack(
            children: [
              // Specular sheen top-left — the "liquid" glint.
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: br,
                      gradient: RadialGradient(
                        center: const Alignment(-0.9, -1.2),
                        radius: 1.6,
                        colors: [
                          Colors.white.withValues(alpha: 0.12),
                          Colors.white.withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(padding: padding ?? EdgeInsets.zero, child: child),
            ],
          ),
        ),
      ),
    );

    if (border) {
      core = CustomPaint(
        foregroundPainter: _GlassBorderPainter(radius: radius),
        child: core,
      );
    }

    if (onTap != null || onDoubleTap != null || onLongPress != null) {
      core = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onDoubleTap: onDoubleTap,
        onLongPress: onLongPress,
        child: core,
      );
    }
    return core;
  }
}

/// Hairline border that catches light at the top and fades out at the
/// bottom — glass edge, not a flat stroke.
class _GlassBorderPainter extends CustomPainter {
  _GlassBorderPainter({required this.radius});
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    ).deflate(0.5);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: 0.38),
          Colors.white.withValues(alpha: 0.10),
          Colors.white.withValues(alpha: 0.04),
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(_GlassBorderPainter old) => old.radius != radius;
}

/// Ambient backdrop for full pages: soft colored light blobs behind the
/// content so the glass panels above have something real to refract.
/// Purely decorative and cheap — three radial gradients, no animation ticker.
class LiquidBackdrop extends StatelessWidget {
  const LiquidBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: const BoxDecoration(color: Color(0xFF070709)),
              child: Stack(children: [
                _blob(const Alignment(-1.2, -0.9), const Color(0xFF62E88B), 0.16),
                _blob(const Alignment(1.3, -0.2), const Color(0xFF5B8CFF), 0.13),
                _blob(const Alignment(-0.4, 1.3), const Color(0xFF9B62E8), 0.11),
              ]),
            ),
          ),
        ),
        child,
      ],
    );
  }

  Widget _blob(Alignment center, Color color, double alpha) => Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: center,
              radius: 0.9,
              colors: [
                color.withValues(alpha: alpha),
                color.withValues(alpha: 0.0),
              ],
            ),
          ),
        ),
      );
}
