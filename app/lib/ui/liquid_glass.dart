import 'dart:ui';

import 'package:flutter/foundation.dart';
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
    // Web (incl. the iOS PWA): every BackdropFilter is an extra offscreen
    // layer re-blurred each frame — ~50 of these across the remote UI made
    // Safari stutter and drain battery. There we draw the same frosted fill,
    // slightly denser, without the live blur. Native keeps the real glass.
    final realBlur = !kIsWeb && blur > 0;
    final fill = DecoratedBox(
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
            alignment: Alignment.center, // content centers; rows with
            // Expanded still take full width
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
        );
    Widget core = ClipRRect(
      borderRadius: br,
      child: realBlur
          ? BackdropFilter(
              filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
              child: fill,
            )
          : ColoredBox(color: const Color(0x0DFFFFFF), child: fill),
    );

    if (border) {
      core = CustomPaint(
        foregroundPainter: _GlassBorderPainter(radius: radius),
        child: core,
      );
    }

    if (onTap != null || onDoubleTap != null || onLongPress != null) {
      core = _Pressable(
        onTap: onTap,
        onDoubleTap: onDoubleTap,
        onLongPress: onLongPress,
        child: core,
      );
    }
    return core;
  }
}

/// Springy press feedback: the tile dips to 94% while touched and pops back.
class _Pressable extends StatefulWidget {
  const _Pressable(
      {required this.child, this.onTap, this.onDoubleTap, this.onLongPress});
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onLongPress;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: widget.onTap,
      onDoubleTap: widget.onDoubleTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down ? 0.94 : 1.0,
        duration: const Duration(milliseconds: 130),
        curve: Curves.easeOutBack,
        child: widget.child,
      ),
    );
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
