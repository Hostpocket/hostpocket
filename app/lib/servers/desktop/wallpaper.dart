// Servers module — procedural desktop wallpapers. No shipped image assets:
// each wallpaper is layered gradients + slow-drifting aurora blobs + a vignette
// and fine grain, so every server gets a distinct, premium backdrop that
// stays crisp at any window size and costs almost nothing to render.

import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../core/app_activity.dart';

/// A named wallpaper preset: base gradient + a few colored light blobs.
class WallpaperPreset {
  const WallpaperPreset(this.key, this.base, this.blobs);
  final String key;
  final List<Color> base; // top-left -> bottom-right base gradient
  final List<Color> blobs; // drifting light sources

  static const _presets = <String, WallpaperPreset>{
    'aurora': WallpaperPreset('aurora',
        [Color(0xFF0A1A16), Color(0xFF070709)],
        [Color(0xFF62E88B), Color(0xFF5B8CFF), Color(0xFF9B62E8)]),
    'dusk': WallpaperPreset('dusk',
        [Color(0xFF1A1210), Color(0xFF07060A)],
        [Color(0xFFE8A062), Color(0xFFE86286), Color(0xFF6273E8)]),
    'ocean': WallpaperPreset('ocean',
        [Color(0xFF07141A), Color(0xFF05070C)],
        [Color(0xFF42C9E8), Color(0xFF5B8CFF), Color(0xFF62E8C9)]),
    'ember': WallpaperPreset('ember',
        [Color(0xFF19100C), Color(0xFF0A0706)],
        [Color(0xFFE87A42), Color(0xFFE8C662), Color(0xFFE85B5B)]),
    'mono': WallpaperPreset('mono',
        [Color(0xFF141418), Color(0xFF060608)],
        [Color(0xFF3A3A44), Color(0xFF52525E), Color(0xFF2A2A32)]),
    'nebula': WallpaperPreset('nebula',
        [Color(0xFF140A1E), Color(0xFF07060C)],
        [Color(0xFF9B62E8), Color(0xFFE862B0), Color(0xFF5B8CFF)]),
    'forest': WallpaperPreset('forest',
        [Color(0xFF0A1710), Color(0xFF060A07)],
        [Color(0xFF3DE88B), Color(0xFF62E8C9), Color(0xFF8CE862)]),
    'sunset': WallpaperPreset('sunset',
        [Color(0xFF1E0F0A), Color(0xFF0C0605)],
        [Color(0xFFE8804A), Color(0xFFE85B7A), Color(0xFFE8B662)]),
    'carbon': WallpaperPreset('carbon',
        [Color(0xFF101216), Color(0xFF060708)],
        [Color(0xFF3A4656), Color(0xFF2A3340), Color(0xFF465266)]),
    'tokyo': WallpaperPreset('tokyo',
        [Color(0xFF0D0F1E), Color(0xFF07070E)],
        [Color(0xFF7AA2F7), Color(0xFFBB9AF7), Color(0xFF2AC3DE)]),
    'sky': WallpaperPreset('sky',
        [Color(0xFF0A1420), Color(0xFF05080E)],
        [Color(0xFF62B0E8), Color(0xFF8CD0FF), Color(0xFF62E8E8)]),
    'crimson': WallpaperPreset('crimson',
        [Color(0xFF1A0A0C), Color(0xFF0A0506)],
        [Color(0xFFE85B5B), Color(0xFFE8804A), Color(0xFFB0426A)]),
  };

  static WallpaperPreset of(String key) => _presets[key] ?? _presets['aurora']!;
  static List<String> get keys => _presets.keys.toList();
}

/// Full-bleed animated wallpaper. Blobs drift on a slow loop; an optional
/// [parallax] (−1..1 each axis, usually from pointer position) shifts them a
/// few pixels for gentle depth. Cheap: one repainting CustomPaint.
class ServerWallpaper extends StatefulWidget {
  const ServerWallpaper({
    super.key,
    required this.wallpaper,
    this.parallax = Offset.zero,
    this.dimmed = false,
    this.animate = true,
  });

  final String wallpaper;
  final Offset parallax;

  /// Slightly darken + desaturate (used behind the boot/log-off overlays).
  final bool dimmed;

  /// When false, render a single static frame (previews/swatches) — no ticker,
  /// no idle repaint.
  final bool animate;

  @override
  State<ServerWallpaper> createState() => _ServerWallpaperState();
}

class _ServerWallpaperState extends State<ServerWallpaper>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 40));

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      AppActivity.instance.retain();
      AppActivity.instance.state.addListener(_syncAnim);
      _syncAnim();
    }
  }

  /// Only spin while the window is in the foreground — an idle/hidden desktop
  /// costs zero GPU.
  void _syncAnim() {
    if (!mounted) return;
    if (widget.animate && AppActivity.instance.isForeground) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      if (_c.isAnimating) _c.stop();
    }
  }

  @override
  void dispose() {
    if (widget.animate) {
      AppActivity.instance.state.removeListener(_syncAnim);
      AppActivity.instance.release();
    }
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preset = WallpaperPreset.of(widget.wallpaper);
    if (!widget.animate) {
      return CustomPaint(
        painter: _WallpaperPainter(
            preset: preset, t: 0, parallax: widget.parallax, dimmed: widget.dimmed),
        child: const SizedBox.expand(),
      );
    }
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => CustomPaint(
        painter: _WallpaperPainter(
          preset: preset,
          t: _c.value,
          parallax: widget.parallax,
          dimmed: widget.dimmed,
        ),
        isComplex: true,
        willChange: true,
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _WallpaperPainter extends CustomPainter {
  _WallpaperPainter({
    required this.preset,
    required this.t,
    required this.parallax,
    required this.dimmed,
  });

  final WallpaperPreset preset;
  final double t;
  final Offset parallax;
  final bool dimmed;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // Base diagonal gradient.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: preset.base,
        ).createShader(rect),
    );

    // Drifting light blobs. Each orbits on its own slow ellipse so the scene
    // never looks static but never distracts either.
    final tau = 2 * math.pi;
    for (var i = 0; i < preset.blobs.length; i++) {
      final phase = t * tau + i * (tau / preset.blobs.length);
      final cx = size.width *
          (0.3 + 0.34 * math.sin(phase + i) + 0.02 * parallax.dx * (i + 1));
      final cy = size.height *
          (0.32 + 0.30 * math.cos(phase * 0.8 + i) + 0.02 * parallax.dy * (i + 1));
      final radius = size.longestSide * (0.42 + 0.06 * math.sin(phase * 1.3));
      final alpha = (dimmed ? 0.10 : 0.20) + 0.05 * math.sin(phase);
      canvas.drawCircle(
        Offset(cx, cy),
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              preset.blobs[i].withValues(alpha: alpha.clamp(0.05, 0.30)),
              preset.blobs[i].withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: radius)),
      );
    }

    // Vignette — pull focus to the center, ground the edges.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: Alignment.center,
          radius: 1.1,
          colors: [
            Colors.transparent,
            Colors.black.withValues(alpha: dimmed ? 0.55 : 0.35),
          ],
          stops: const [0.6, 1.0],
        ).createShader(rect),
    );

    if (dimmed) {
      canvas.drawRect(rect, Paint()..color = Colors.black.withValues(alpha: 0.35));
    }
  }

  @override
  bool shouldRepaint(_WallpaperPainter old) =>
      old.t != t ||
      old.parallax != parallax ||
      old.dimmed != dimmed ||
      old.preset.key != preset.key;
}
