import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/telemetry.dart';
import '../ui/tappable.dart';

/// Platform-neutral cinematic intro — the phone/web/Windows twin of the macOS
/// host intro. Same language: heartbeat score, aurora halo, drifting
/// particles, word-cascade serif text, always-moving 3D scenes, and an
/// interactive beat (TAP the glowing icon → glass shatter + haptic) instead
/// of ⌘K. No window tricks needed: on mobile/web the app already owns the
/// whole screen, so the "glass" is a dark gradient instead of the desktop.
class CinematicIntro extends StatefulWidget {
  const CinematicIntro({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<CinematicIntro> createState() => _CinematicIntroState();
}

class _Scene {
  const _Scene(this.build,
      {this.hold = const Duration(milliseconds: 3100),
      this.interactive = false});
  final Widget Function(BuildContext) build;
  final Duration hold;
  final bool interactive;
}

class _CinematicIntroState extends State<CinematicIntro>
    with TickerProviderStateMixin {
  final _music = AudioPlayer();
  final _fx = AudioPlayer();
  int _index = 0;
  Timer? _advance;
  bool _tapDone = false;

  late final AnimationController _in = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 800));
  late final AnimationController _burst = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 3400));
  late final AnimationController _breath = AnimationController(
      vsync: this, duration: const Duration(seconds: 4))
    ..repeat(reverse: true);
  late final AnimationController _spin = AnimationController(
      vsync: this, duration: const Duration(seconds: 11))
    ..repeat();

  static const _accent = Color(0xFF62E88B);

  /// A/B test (all 7 early viewers skipped the full intro): half of new
  /// devices get a 4-scene cut (~10 s) instead of 9 (~30 s). Fixed per device,
  /// reported with every intro event so the dashboard compares the two.
  static final String variant = Telemetry.coin ? 'short' : 'full';

  late final List<_Scene> _scenes =
      variant == 'short' ? _shortScenes : _fullScenes;

  late final List<_Scene> _shortScenes = [
    _Scene(_logoScene, hold: const Duration(milliseconds: 2400)),
    _Scene((_) => _line([_n('Your computer, '), _i('in your pocket.')]),
        hold: const Duration(milliseconds: 2600)),
    _Scene((_) => _tapScene(), interactive: true),
    _Scene((_) => _line([_n("Now let's make it "), _i('yours.')]),
        hold: const Duration(milliseconds: 2000)),
  ];

  late final List<_Scene> _fullScenes = [
    _Scene(_logoScene, hold: const Duration(milliseconds: 3200)),
    _Scene((_) => _line([_n('Your Mac, '), _i('in your pocket.')])),
    _Scene((_) => _vignette(
          caption: [_n('One tap and they\'re '), _i('tethered.')],
          child: const _LinkScene(),
        ), hold: const Duration(milliseconds: 4200)),
    _Scene((_) => _vignette(
          caption: [_n('Watch your screen — '), _i('live.')],
          child: _pill(Icons.desktop_windows_outlined, _accent, 'Screen',
              'streaming · 60 fps'),
        )),
    _Scene((_) => _vignette(
          caption: [_i('Resume '), _n('Claude & Codex from anywhere.')],
          child: _pill(Icons.terminal_rounded, const Color(0xFFE8C662),
              'claude --resume', 'running · Thinking…',
              pulse: true),
        )),
    _Scene((_) => _vignette(
          caption: [_n('Open apps, watch CPU & RAM — '), _i('kill hogs in a tap.')],
          child: _pill(Icons.monitor_heart_rounded, const Color(0xFF5BC8E8),
              'Activity Monitor', 'CPU 12% · RAM 9.8 GB',
              pulse: true),
        )),
    _Scene((_) => _vignette(
          caption: [_i('Any machine to any machine.')],
          child: _crossPlatformRow(),
        )),
    _Scene((_) => _tapScene(), interactive: true),
    _Scene((_) => _line([_n("Now let's make it "), _i('yours.')]),
        hold: const Duration(milliseconds: 2600)),
  ];

  /// Web: browsers refuse audio without a user gesture, so the intro waits
  /// behind a single "tap to begin" — that tap unlocks the soundtrack.
  /// Native apps start straight away.
  bool _started = !kIsWeb;

  @override
  void initState() {
    super.initState();
    Telemetry.introStarted(variant); // shown — before any "tap to begin" gate
    if (_started) _begin();
  }

  void _begin() {
    _music.setReleaseMode(ReleaseMode.loop);
    _music
        .play(AssetSource('sounds/ambient.mp3'), volume: 1.0)
        .catchError((_) {});
    _in.forward();
    _schedule();
  }

  void _tapToBegin() {
    Telemetry.featureAction('intro', 'tap_begin');
    setState(() => _started = true);
    _begin();
  }

  void _schedule() {
    _advance?.cancel();
    if (_scenes[_index].interactive) return;
    _advance = Timer(_scenes[_index].hold, _next);
  }

  Future<void> _next() async {
    if (!mounted) return;
    if (_index >= _scenes.length - 1) {
      Telemetry.introCompleted(variant);
      unawaited(_music.stop().catchError((_) {}));
      widget.onDone();
      return;
    }
    setState(() => _index++);
    _in
      ..reset()
      ..forward();
    _schedule();
  }

  void _skip() {
    _advance?.cancel();
    Telemetry.introSkipped(_index, _scenes.length, variant);
    unawaited(_music.stop().catchError((_) {}));
    widget.onDone();
  }

  void _tapSuccess() {
    if (_tapDone) return;
    _tapDone = true;
    HapticFeedback.heavyImpact(); // real vibration on the phone
    _fx.play(AssetSource('sounds/shatter.mp3'), volume: 0.9).catchError((_) {});
    _burst.forward(from: 0);
    setState(() {});
    _advance?.cancel();
    _advance = Timer(const Duration(milliseconds: 3800), _next);
  }

  @override
  void dispose() {
    _advance?.cancel();
    _in.dispose();
    _burst.dispose();
    _breath.dispose();
    _spin.dispose();
    _music.dispose();
    _fx.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_started) {
      return Scaffold(
        backgroundColor: const Color(0xFF070709),
        body: Stack(children: [
          Positioned.fill(
              child: Tappable(
          label: 'Play the intro, with sound',
          onTap: _tapToBegin,
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 92,
                height: 92,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(23),
                  boxShadow: [
                    BoxShadow(
                        color: _accent.withValues(alpha: 0.35),
                        blurRadius: 50,
                        spreadRadius: 5),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(23),
                  child: Image.asset('assets/brand/tether-logo.png',
                      fit: BoxFit.cover),
                ),
              ),
              const SizedBox(height: 26),
              Text('Tap to begin',
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: 20,
                      fontFamily: 'Georgia')),
              const SizedBox(height: 8),
              Text('with sound on',
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.45),
                      fontSize: 12.5)),
            ]),
          ),
        )),
          _skipButton(),
        ]),
      );
    }
    return Scaffold(
      backgroundColor: const Color(0xFF070709),
      body: Stack(children: [
        // deep-space gradient (mobile owns the screen; this is the "glass")
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0, -0.3),
                radius: 1.4,
                colors: [Color(0xFF0D1117), Color(0xFF070709)],
              ),
            ),
          ),
        ),
        const Positioned.fill(child: IgnorePointer(child: _Particles())),
        // glass shatter on tap
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _burst,
              builder: (_, __) => _burst.value == 0 || _burst.isCompleted
                  ? const SizedBox.shrink()
                  : CustomPaint(painter: _ShatterPainter(_burst.value)),
            ),
          ),
        ),
        Center(
          child: AnimatedBuilder(
            animation: Listenable.merge([_in, _burst]),
            builder: (context, child) {
              final t = Curves.easeOutCubic.transform(_in.value);
              final b = _burst.isAnimating
                  ? (1 - _burst.value / 0.35).clamp(0.0, 1.0)
                  : 0.0;
              final rnd = math.Random(_burst.value.hashCode);
              final shake = b == 0
                  ? Offset.zero
                  : Offset((rnd.nextDouble() - .5) * 14 * b,
                      (rnd.nextDouble() - .5) * 14 * b);
              return Opacity(
                opacity: t,
                child: Transform.translate(
                  offset: Offset(0, 26 * (1 - t)) + shake,
                  child: Transform.scale(scale: 0.98 + 0.02 * t, child: child),
                ),
              );
            },
            child: _halo(
              child: KeyedSubtree(
                  key: ValueKey(_index),
                  // FittedBox: fixed-width scenes (the 360px connection
                  // canvas, wide pills) scale down instead of overflowing
                  // on narrow phone viewports. The 3D _Ambient drift is
                  // decorative only — DISABLED on the interactive scene,
                  // whose perspective transform otherwise warps the tap
                  // target so it only registers when the rotation is flat.
                  child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _scenes[_index].interactive
                          ? _scenes[_index].build(context)
                          : _Ambient(child: _scenes[_index].build(context)))),
            ),
          ),
        ),
        // Interactive scene: a FLAT, full-screen, untransformed catcher so a
        // tap ANYWHERE breaks in — no dependence on the small icon's (warped)
        // hit region, and immune to the dropped-tap jank of the animated
        // subtree above. Sits below Skip so Skip still wins where they overlap.
        if (_scenes[_index].interactive && !_tapDone)
          Positioned.fill(
            child: Tappable(
                label: 'Break in',
                onTap: _tapSuccess,
                child: const SizedBox.expand()),
          ),
        _skipButton(),
      ]),
    );
  }

  Widget _skipButton() => Positioned(
          right: 12,
          bottom: 12,
          child: SafeArea(
            // Listener.onPointerUp (via Tappable) — never cancels on finger
            // jitter the way GestureDetector.onTap does on touchscreens.
            child: Tappable(
              label: 'Skip intro',
              onTap: _skip,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                decoration: BoxDecoration(
                  color: Colors.white12,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: const Text('Skip intro',
                    style: TextStyle(color: Colors.white70, fontSize: 13)),
              ),
            ),
          ),
        );

  // ---- aurora halo ----------------------------------------------------------

  Widget _halo({required Widget child}) => AnimatedBuilder(
        animation: Listenable.merge([_breath, _spin, _burst]),
        builder: (_, inner) {
          final b = Curves.easeInOut.transform(_breath.value);
          final flare =
              _burst.isAnimating ? (1 - _burst.value) * 0.6 : 0.0;
          return CustomPaint(
            painter:
                _AuroraPainter(breath: b, spin: _spin.value, flare: flare),
            child: Padding(padding: const EdgeInsets.all(70), child: inner),
          );
        },
        child: child,
      );

  // ---- scenes ----------------------------------------------------------------

  Widget _logoScene(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Spin3D(
              child: Container(
            width: 100,
            height: 100,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(25),
              boxShadow: [
                BoxShadow(
                    color: _accent.withValues(alpha: 0.35),
                    blurRadius: 60,
                    spreadRadius: 6),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(25),
              child: Image.asset('assets/brand/tether-logo.png',
                  fit: BoxFit.cover),
            ),
          )),
          const SizedBox(height: 24),
          Text('tether',
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.96),
                  fontSize: 40,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 9)),
        ],
      );

  /// Interactive: TAP the icon. Shatter + haptic on success.
  Widget _tapScene() => Column(mainAxisSize: MainAxisSize.min, children: [
        _line([_n('Tap the icon to '), _i('break in.')]),
        const SizedBox(height: 28),
        Tappable(
          onTap: _tapSuccess,
          child: AnimatedBuilder(
            animation: _breath,
            builder: (_, __) {
              final t = Curves.easeInOut.transform(_breath.value);
              return Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                        color: _accent.withValues(
                            alpha: _tapDone ? 0.7 : 0.30 + 0.30 * t),
                        blurRadius: 46 + 20 * t,
                        spreadRadius: 4 + 4 * t),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: Image.asset('assets/brand/tether-logo.png',
                      fit: BoxFit.cover),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 22),
        Text(_tapDone ? 'Connected to the grid.' : 'Go on — tap it.',
            style: TextStyle(
                color: Colors.white.withValues(alpha: 0.7), fontSize: 14)),
      ]);

  // ---- shared pieces (text, pills, rows) -------------------------------------

  Widget _line(List<TextSpan> spans) {
    final words = <(String, TextStyle)>[];
    for (final s in spans) {
      for (final w in (s.text ?? '').split(' ')) {
        if (w.isNotEmpty) words.add((w, s.style!));
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 34),
      child: Wrap(
        alignment: WrapAlignment.center,
        children: [
          for (final (i, w) in words.indexed)
            _StaggerIn(
              delay: Duration(milliseconds: 90 * i),
              child: Text('${w.$1} ', style: w.$2),
            ),
        ],
      ),
    );
  }

  TextSpan _n(String s) => TextSpan(
      text: s,
      style: TextStyle(
          color: Colors.white.withValues(alpha: 0.95),
          fontSize: 26,
          height: 1.35,
          fontFamily: 'Georgia',
          fontWeight: FontWeight.w400));

  TextSpan _i(String s) => TextSpan(
      text: s,
      style: TextStyle(
          color: Colors.white.withValues(alpha: 0.95),
          fontSize: 26,
          height: 1.35,
          fontFamily: 'Georgia',
          fontStyle: FontStyle.italic,
          fontWeight: FontWeight.w400));

  Widget _vignette({required List<TextSpan> caption, required Widget child}) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        child,
        const SizedBox(height: 28),
        _line(caption),
      ]);

  Widget _pill(IconData icon, Color tint, String title, String sub,
      {bool pulse = false}) {
    final core = Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(36),
        border: Border.all(color: Colors.white.withValues(alpha: 0.13)),
        boxShadow: [
          BoxShadow(
              color: tint.withValues(alpha: 0.22),
              blurRadius: 40,
              spreadRadius: 2),
        ],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.16), shape: BoxShape.circle),
          child: Icon(icon, color: tint, size: 20),
        ),
        const SizedBox(width: 14),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(sub,
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: 11.5)),
        ]),
      ]),
    );
    return pulse ? _Pulse(child: core) : core;
  }

  Widget _crossPlatformRow() {
    Widget node(IconData icon, String label, int i) => _StaggerIn(
          delay: Duration(milliseconds: 150 * i),
          child: Column(children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(15),
                border:
                    Border.all(color: Colors.white.withValues(alpha: 0.14)),
              ),
              child: Icon(icon, color: Colors.white, size: 21),
            ),
            const SizedBox(height: 7),
            Text(label,
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6), fontSize: 10)),
          ]),
        );
    Widget link() => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7),
          child: Icon(Icons.sync_alt_rounded,
              color: _accent.withValues(alpha: 0.8), size: 17),
        );
    return Row(mainAxisSize: MainAxisSize.min, children: [
      node(Icons.laptop_mac_rounded, 'Mac', 0),
      link(),
      node(Icons.desktop_windows_rounded, 'Windows', 1),
      link(),
      node(Icons.smartphone_rounded, 'Phone', 2),
      link(),
      node(Icons.language_rounded, 'Web', 3),
    ]);
  }
}

// ---- effects (shared visual language with the macOS intro) -------------------

class _AuroraPainter extends CustomPainter {
  _AuroraPainter(
      {required this.breath, required this.spin, required this.flare});
  final double breath;
  final double spin;
  final double flare;

  static const _green = Color(0xFF62E88B);
  static const _cyan = Color(0xFF5BC8E8);

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide * (0.55 + 0.03 * breath + 0.08 * flare);
    _arc(canvas, c, r * (0.92 + 0.05 * breath), spin * 2 * math.pi, _green,
        0.34 + 0.5 * flare, 36);
    _arc(canvas, c, r * (1.05 - 0.04 * breath),
        -spin * 2 * math.pi * 0.7 + 2.1, _cyan, 0.20 + 0.4 * flare, 46);
    canvas.drawCircle(
        c,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..color = Colors.white
              .withValues(alpha: 0.08 + 0.08 * breath + 0.3 * flare)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
  }

  void _arc(Canvas canvas, Offset c, double radius, double phase, Color color,
      double alpha, double blur) {
    final rect = Rect.fromCircle(center: c, radius: radius);
    canvas.drawArc(
        rect,
        0,
        2 * math.pi,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 22
          ..strokeCap = StrokeCap.round
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur)
          ..shader = SweepGradient(
            transform: GradientRotation(phase),
            colors: [
              Colors.transparent,
              color.withValues(alpha: alpha),
              color.withValues(alpha: alpha * 0.35),
              Colors.transparent,
              Colors.transparent,
            ],
            stops: const [0.0, 0.18, 0.34, 0.5, 1.0],
          ).createShader(rect));
  }

  @override
  bool shouldRepaint(_AuroraPainter old) =>
      old.breath != breath || old.spin != spin || old.flare != flare;
}

class _Particles extends StatefulWidget {
  const _Particles();
  @override
  State<_Particles> createState() => _ParticlesState();
}

class _ParticlesState extends State<_Particles>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(seconds: 14))
    ..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, __) => CustomPaint(painter: _ParticlePainter(_c.value)),
      );
}

class _ParticlePainter extends CustomPainter {
  _ParticlePainter(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < 24; i++) {
      final r = math.Random(i * 991);
      final x = r.nextDouble() * size.width +
          16 * math.sin(2 * math.pi * (t + r.nextDouble()));
      final y = size.height * ((r.nextDouble() + 1 - t) % 1.0);
      canvas.drawCircle(
          Offset(x, y),
          1.0 + r.nextDouble() * 1.6,
          Paint()
            ..color = const Color(0xFF62E88B)
                .withValues(alpha: 0.04 + 0.09 * r.nextDouble())
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
    }
  }

  @override
  bool shouldRepaint(_ParticlePainter old) => old.t != t;
}

/// Falling-pane glass shatter (same construction as the macOS intro).
class _ShatterPainter extends CustomPainter {
  _ShatterPainter(this.t);
  final double t;

  static const _spokes = 10;
  static const _rings = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final maxR = size.longestSide * 0.8;
    final verts = List.generate(_rings + 1, (ri) {
      return List.generate(_spokes, (si) {
        final r = math.Random(ri * 131 + si * 977);
        final baseA = si / _spokes * 2 * math.pi;
        final a = baseA + (r.nextDouble() - .5) * 0.22;
        final rad = maxR * (ri / _rings) * (0.86 + 0.28 * r.nextDouble());
        return Offset(c.dx + rad * math.cos(a), c.dy + rad * math.sin(a));
      });
    });

    final crackT = (t / 0.25).clamp(0.0, 1.0);
    final fade = (1 - (t - 0.7) / 0.3).clamp(0.0, 1.0);
    if (crackT < 1 || t < 0.35) {
      final crack = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = Colors.white.withValues(alpha: 0.6 * fade);
      final glow = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..color = const Color(0xFF62E88B).withValues(alpha: 0.28 * fade)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
      for (var si = 0; si < _spokes; si++) {
        final path = Path()..moveTo(c.dx, c.dy);
        for (var ri = 1; ri <= (crackT * _rings).floor(); ri++) {
          path.lineTo(verts[ri][si].dx, verts[ri][si].dy);
        }
        canvas.drawPath(path, glow);
        canvas.drawPath(path, crack);
      }
    }

    if (t < 0.18) return;
    for (var ri = 0; ri < _rings; ri++) {
      for (var si = 0; si < _spokes; si++) {
        final r = math.Random(ri * 449 + si * 61);
        final a0 = verts[ri][si];
        final a1 = verts[ri][(si + 1) % _spokes];
        final b0 = verts[ri + 1][si];
        final b1 = verts[ri + 1][(si + 1) % _spokes];
        final center = Offset((a0.dx + a1.dx + b0.dx + b1.dx) / 4,
            (a0.dy + a1.dy + b0.dy + b1.dy) / 4);
        final release = 0.18 + ri * 0.07 + r.nextDouble() * 0.08;
        final local = ((t - release) / (1 - release)).clamp(0.0, 1.0);
        if (local <= 0) continue;
        final fallY = size.height * 1.35 * local * local;
        final driftX = (center.dx - c.dx) * 0.22 * local +
            (r.nextDouble() - .5) * 50 * local;
        final spinZ = (r.nextDouble() - .5) * 6 * local;
        final alpha = (1 - local) * 0.9;
        if (alpha <= 0.01) continue;
        canvas.save();
        canvas.translate(center.dx + driftX, center.dy + fallY);
        canvas.rotate(spinZ);
        canvas.scale(1.0 - 0.6 * local * r.nextDouble(), 1.0);
        canvas.translate(-center.dx, -center.dy);
        final shard = Path()
          ..moveTo(a0.dx, a0.dy)
          ..lineTo(a1.dx, a1.dy)
          ..lineTo(b1.dx, b1.dy)
          ..lineTo(b0.dx, b0.dy)
          ..close();
        canvas.drawPath(
            shard,
            Paint()
              ..color =
                  const Color(0xFFBFE8FF).withValues(alpha: alpha * 0.10));
        final glint = (math.sin(spinZ * 2 + ri + si) * 0.5 + 0.5) * alpha;
        canvas.drawPath(
            shard,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.0
              ..color =
                  Colors.white.withValues(alpha: 0.25 + 0.55 * glint));
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_ShatterPainter old) => old.t != t;
}

class _Ambient extends StatefulWidget {
  const _Ambient({required this.child});
  final Widget child;
  @override
  State<_Ambient> createState() => _AmbientState();
}

class _AmbientState extends State<_Ambient>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(seconds: 6))
    ..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, child) {
          final t = _c.value * 2 * math.pi;
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.0012)
              ..rotateX(0.02 * math.sin(t))
              ..rotateY(0.03 * math.cos(t * 0.8))
              ..translateByDouble(0, 5 * math.sin(t * 0.9), 0, 1),
            child: child,
          );
        },
        child: widget.child,
      );
}

class _Spin3D extends StatefulWidget {
  const _Spin3D({required this.child});
  final Widget child;
  @override
  State<_Spin3D> createState() => _Spin3DState();
}

class _Spin3DState extends State<_Spin3D> with TickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1200))
    ..forward();
  late final AnimationController _sway = AnimationController(
      vsync: this, duration: const Duration(seconds: 5))
    ..repeat();
  @override
  void dispose() {
    _enter.dispose();
    _sway.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([_enter, _sway]),
        builder: (_, child) {
          final e = Curves.easeOutCubic.transform(_enter.value);
          final t = _sway.value * 2 * math.pi;
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.0018)
              ..rotateX(0.55 * (1 - e) + 0.03 * math.sin(t))
              ..rotateY(0.22 * math.sin(t * 0.7))
              ..scaleByDouble(0.7 + 0.3 * e, 0.7 + 0.3 * e, 1, 1),
            child: child,
          );
        },
        child: widget.child,
      );
}

class _Pulse extends StatefulWidget {
  const _Pulse({required this.child});
  final Widget child;
  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900))
    ..repeat(reverse: true);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, child) => Transform.scale(
            scale: 1.0 + 0.02 * Curves.easeInOut.transform(_c.value),
            child: child),
        child: widget.child,
      );
}

class _StaggerIn extends StatefulWidget {
  const _StaggerIn({required this.child, required this.delay});
  final Widget child;
  final Duration delay;
  @override
  State<_StaggerIn> createState() => _StaggerInState();
}

class _StaggerInState extends State<_StaggerIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 500));
  @override
  void initState() {
    super.initState();
    Timer(widget.delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, child) {
          final t = Curves.easeOutBack.transform(_c.value);
          return Opacity(
              opacity: _c.value,
              child: Transform.translate(
                  offset: Offset(0, 18 * (1 - t)), child: child));
        },
        child: widget.child,
      );
}


/// 3D "connection" vignette: an iPhone and a MacBook floating in perspective,
/// linked through a relay server by curved light-strings with PACKETS racing
/// along them in both directions. The link pulses alive as packets arrive.
class _LinkScene extends StatefulWidget {
  const _LinkScene();
  @override
  State<_LinkScene> createState() => _LinkSceneState();
}

class _LinkSceneState extends State<_LinkScene>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 2600))
    ..repeat();

  /// "tuk" on every packet arrival. Packets are phased k/3 apart, so
  /// arrivals land as a steady tuk·tuk·tuk rhythm under the scene.
  final _tick = AudioPlayer();
  double _lastT = 0;

  @override
  void initState() {
    super.initState();
    _c.addListener(() {
      final t = _c.value;
      // 3 packets/loop → arrival whenever (t*3) crosses an integer
      if ((t * 3).floor() != (_lastT * 3).floor()) {
        _tick
            .play(AssetSource('sounds/tick.wav'), volume: 0.35)
            .catchError((_) {});
      }
      _lastT = t;
    });
  }

  @override
  void dispose() {
    _tick.dispose();
    _c.dispose();
    super.dispose();
  }

  static const _w = 360.0, _h = 170.0;
  // node anchor points inside the canvas
  static const _phone = Offset(40, 118);
  static const _server = Offset(180, 34);
  static const _mac = Offset(320, 118);

  @override
  Widget build(BuildContext context) => SizedBox(
        width: _w,
        height: _h,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, __) {
            final t = _c.value;
            return Stack(clipBehavior: Clip.none, children: [
              // strings + packets
              Positioned.fill(
                  child: CustomPaint(painter: _LinkPainter(t))),
              // nodes float with a slight 3D bob, phase-shifted
              _node(_phone, Icons.smartphone_rounded, 'iPhone', t, 0.0),
              _node(_server, Icons.dns_rounded, 'relay', t, 0.33,
                  small: true),
              _node(_mac, Icons.laptop_mac_rounded, 'MacBook', t, 0.66),
            ]);
          },
        ),
      );

  Widget _node(Offset at, IconData icon, String label, double t, double phase,
      {bool small = false}) {
    final s = small ? 44.0 : 56.0;
    final bob = 4 * math.sin(2 * math.pi * (t + phase));
    final tilt = 0.10 * math.sin(2 * math.pi * (t + phase) * 0.8);
    // recoil: a sharp little kick each time a packet lands (t*3 wraps),
    // decaying instantly — the visual "tuk" to match the sound.
    final arr = (t * 3) % 1.0;
    final kick = math.exp(-arr * 14);
    return Positioned(
      left: at.dx - s / 2,
      top: at.dy - s / 2 + bob,
      child: Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()
          ..setEntry(3, 2, 0.002)
          ..rotateY(tilt)
          ..scaleByDouble(
              1 + 0.05 * kick, 1 + 0.05 * kick, 1, 1),
        child: Column(children: [
          Container(
            width: s,
            height: s,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(s * 0.28),
              border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
              boxShadow: [
                BoxShadow(
                    color: const Color(0xFF62E88B).withValues(alpha: 0.18),
                    blurRadius: 24,
                    spreadRadius: 1),
              ],
            ),
            child: Icon(icon, color: Colors.white, size: s * 0.46),
          ),
          const SizedBox(height: 5),
          Text(label,
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 10,
                  shadows: const [
                    Shadow(color: Colors.black87, blurRadius: 8)
                  ])),
        ]),
      ),
    );
  }
}

class _LinkPainter extends CustomPainter {
  _LinkPainter(this.t);
  final double t;

  static const _green = Color(0xFF62E88B);
  static const _cyan = Color(0xFF5BC8E8);

  Offset _bezier(Offset a, Offset ctrl, Offset b, double u) {
    final inv = 1 - u;
    return Offset(
      inv * inv * a.dx + 2 * inv * u * ctrl.dx + u * u * b.dx,
      inv * inv * a.dy + 2 * inv * u * ctrl.dy + u * u * b.dy,
    );
  }

  void _link(Canvas canvas, Offset a, Offset b, Offset ctrl, Color color,
      bool reverse) {
    // string: soft glowing curve
    final path = Path()
      ..moveTo(a.dx, a.dy)
      ..quadraticBezierTo(ctrl.dx, ctrl.dy, b.dx, b.dy);
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..color = color.withValues(alpha: 0.10)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..color = color.withValues(alpha: 0.35));
    // packets: 3 per string, evenly phased, with comet trails
    for (var k = 0; k < 3; k++) {
      var u = ((t + k / 3) % 1.0);
      if (reverse) u = 1 - u;
      final p = _bezier(a, ctrl, b, u);
      // trail
      for (var j = 1; j <= 4; j++) {
        var ut = u + (reverse ? 1 : -1) * j * 0.03;
        if (ut < 0 || ut > 1) continue;
        final tp = _bezier(a, ctrl, b, ut);
        canvas.drawCircle(
            tp,
            2.4 - j * 0.4,
            Paint()..color = color.withValues(alpha: 0.30 - j * 0.06));
      }
      // pseudo-3D: packets swell mid-flight (closer to the viewer) and
      // shrink near the endpoints, with a slight perpendicular wobble.
      final depth = math.sin(u * math.pi); // 0 at ends, 1 mid-flight
      final wobble = 3 * math.sin(2 * math.pi * (u * 2 + k / 3));
      final pp = Offset(p.dx, p.dy + wobble * depth);
      canvas.drawCircle(
          pp,
          2.2 + 2.6 * depth,
          Paint()
            ..color = color
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
      canvas.drawCircle(
          pp, 1.1 + 1.2 * depth, Paint()..color = Colors.white);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    const phone = _LinkSceneState._phone;
    const server = _LinkSceneState._server;
    const mac = _LinkSceneState._mac;
    // control points arc the strings gently
    _link(canvas, phone, server, const Offset(95, 55), _green, false);
    _link(canvas, server, mac, const Offset(265, 55), _green, false);
    // return path (cyan, reversed): mac -> server -> phone, arcing lower
    _link(canvas, mac, server, const Offset(258, 92), _cyan, false);
    _link(canvas, server, phone, const Offset(102, 92), _cyan, false);
    // handshake pulse at the server on each packet arrival
    final pulse = (math.sin(2 * math.pi * t * 3) * 0.5 + 0.5);
    canvas.drawCircle(
        server,
        14 + 8 * pulse,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = _green.withValues(alpha: 0.35 * (1 - pulse)));
  }

  @override
  bool shouldRepaint(_LinkPainter old) => old.t != t;
}





/// Control-center showcase, Perplexity-style: ONE hero pill at a time.
/// "Brightness" rises to 80% with a growing glow, swaps out, "Volume"
/// slides in and climbs, then Apps / Lock / Sleep — each entry lands with
/// a "tuk". No bars, no grids: a single cinematic element per beat.
class _ControlsDemo extends StatefulWidget {
  const _ControlsDemo();
  @override
  State<_ControlsDemo> createState() => _ControlsDemoState();
}

class _ControlsDemoState extends State<_ControlsDemo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 6500))
    ..repeat();
  final _tick = AudioPlayer();
  int _lastTurn = -1;

  static const _items = [
    (Icons.light_mode_outlined, 'Brightness', 82, '%'),
    (Icons.volume_up_rounded, 'Volume', 64, '%'),
    (Icons.apps_rounded, 'Opening Chrome', -1, ''),
    (Icons.lock_outline_rounded, 'Locked', -1, ''),
    (Icons.bedtime_outlined, 'Sleeping in 3…', -1, ''),
  ];

  @override
  void initState() {
    super.initState();
    _c.addListener(() {
      final turn = (_c.value * _items.length).floor() % _items.length;
      if (turn != _lastTurn) {
        _lastTurn = turn;
        _tick
            .play(AssetSource('sounds/tick.wav'), volume: 0.4)
            .catchError((_) {});
      }
    });
  }

  @override
  void dispose() {
    _tick.dispose();
    _c.dispose();
    super.dispose();
  }

  static const _accent = Color(0xFF62E88B);

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 96,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, __) {
            final n = _items.length;
            final pos = _c.value * n;
            final turn = pos.floor() % n;
            final local = pos - pos.floor(); // 0..1 within this control's beat
            final item = _items[turn];

            // entrance: rise + settle (first 20%); exit: sink + fade (last 15%)
            final enter = Curves.easeOutBack
                .transform((local / 0.2).clamp(0.0, 1.0));
            final exit = ((local - 0.85) / 0.15).clamp(0.0, 1.0);
            // the value counts up through the middle of the beat
            final sweep =
                Curves.easeOutCubic.transform(((local - 0.15) / 0.5).clamp(0.0, 1.0));
            final kick = math.exp(-local * 9);

            final hasValue = item.$3 >= 0;
            final value = hasValue ? (item.$3 * sweep).round() : 0;
            final glow = 0.18 + 0.30 * sweep + 0.25 * kick;

            return Opacity(
              opacity: (enter * (1 - exit)).clamp(0.0, 1.0),
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.0016)
                  ..rotateX(-0.28 * (1 - enter) + 0.06 * kick)
                  ..translateByDouble(0, 26 * (1 - enter) + 14 * exit, 0, 1)
                  ..scaleByDouble(0.94 + 0.06 * enter + 0.04 * kick,
                      0.94 + 0.06 * enter + 0.04 * kick, 1, 1),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 30, vertical: 16),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(44),
                      border: Border.all(
                          color: _accent.withValues(alpha: 0.25 + 0.35 * sweep)),
                      boxShadow: [
                        BoxShadow(
                            color: _accent.withValues(alpha: glow),
                            blurRadius: 46,
                            spreadRadius: 3),
                      ],
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                            color: _accent.withValues(alpha: 0.12 + 0.14 * sweep),
                            shape: BoxShape.circle),
                        child: Icon(item.$1,
                            color: _accent, size: 22 + 3 * sweep),
                      ),
                      const SizedBox(width: 18),
                      Text(item.$2,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 19,
                              fontWeight: FontWeight.w600)),
                      if (hasValue) ...[
                        const SizedBox(width: 16),
                        SizedBox(
                          width: 64,
                          child: Text('$value${item.$4}',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                  color: _accent,
                                  fontSize: 24,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ])),
                        ),
                      ],
                    ]),
                  ),
                ),
              ),
            );
          },
        ),
      );
}
