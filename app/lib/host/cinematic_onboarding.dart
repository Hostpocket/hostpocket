import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:macos_window_utils/macos_window_utils.dart';
import 'package:window_manager/window_manager.dart';

import '../ui/tether_style.dart';
import 'host_log.dart';

/// Perplexity-style cinematic first-run intro.
///
/// The window becomes a borderless, FULLY TRANSPARENT sheet covering the
/// screen — the desktop stays perfectly visible everywhere except a soft
/// glowing halo behind the center content (no full-screen tint). A continuous
/// ambient score loops underneath; scenes are always in motion (3D sway,
/// word cascades, drifting particles); one scene is interactive — press ⌘K
/// and the intro reacts with a glow burst + shake, and ⌘K stays wired in the
/// app afterwards as the pair-a-phone shortcut.
class CinematicMode {
  static bool _active = false;
  static Size? _restoreSize;
  static Offset? _restorePos;
  static final active = ValueNotifier<bool>(false);

  static const _prefsKey = 'tether.intro.seen.v1';

  static Future<bool> shouldPlay() async {
    // macOS: full transparent-overlay treatment. Windows: same intro on a
    // plain dark fullscreen surface (no transparency APIs there; UNTESTED on
    // real Windows hardware — guarded so failures degrade to no intro).
    if (!Platform.isMacOS && !Platform.isWindows) return false;
    try {
      final p = await SharedPreferences.getInstance();
      return !(p.getBool(_prefsKey) ?? false);
    } catch (_) {
      return false;
    }
  }

  static Future<void> markSeen() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_prefsKey, true);
    } catch (_) {}
  }

  static Future<void> enter() async {
    if (_active || (!Platform.isMacOS && !Platform.isWindows)) return;
    _active = true;
    active.value = true;
    try {
      _restoreSize = await windowManager.getSize();
      _restorePos = await windowManager.getPosition();
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden,
          windowButtonVisibility: false);
      if (Platform.isMacOS) {
        // transparency is macOS-only (macos_window_utils)
        await WindowManipulator.setWindowBackgroundColorToClear();
        await WindowManipulator.makeTitlebarTransparent();
        await WindowManipulator.disableShadow();
      }
      await windowManager.setAlwaysOnTop(true);
      // Cover the primary display (no macOS fullscreen Space — just a big
      // borderless window, like Perplexity's intro).
      final displays = await const MethodChannel('tether/displays')
          .invokeMethod<List<dynamic>>('bounds');
      final primary = (displays ?? const [])
          .cast<Map<dynamic, dynamic>>()
          .where((d) => d['primary'] == true)
          .toList();
      final w = primary.isNotEmpty ? primary.first['w'] as int : 1440;
      final h = primary.isNotEmpty ? primary.first['h'] as int : 900;
      await windowManager
          .setBounds(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()));
      // Borderless windows don't reliably become key — force focus so the
      // interactive ⌘K scene actually receives keyboard events.
      await windowManager.focus();
    } catch (e) {
      HostLog.emit('onboard', 'cinematic enter FAILED: $e');
      _active = false;
      active.value = false;
    }
  }

  static Future<void> exit() async {
    if (!_active) return;
    _active = false;
    active.value = false;
    await markSeen();
    try {
      if (Platform.isMacOS) {
        await WindowManipulator.setWindowBackgroundColorToDefaultColor();
        await WindowManipulator.enableShadow();
      }
      await windowManager.setAlwaysOnTop(false);
      // The app's resting style is borderless (hidden titlebar, buttons on).
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden,
          windowButtonVisibility: true);
      if (_restoreSize != null) await windowManager.setSize(_restoreSize!);
      if (_restorePos != null) await windowManager.setPosition(_restorePos!);
      await windowManager.center();
    } catch (e) {
      HostLog.emit('onboard', 'cinematic exit FAILED: $e');
    }
  }
}

/// One scene: a builder plus how long it holds. `interactive` scenes don't
/// auto-advance — they wait for the user's input.
class _Scene {
  const _Scene(this.build,
      {this.hold = const Duration(milliseconds: 3100), this.interactive = false});
  final Widget Function(BuildContext) build;
  final Duration hold;
  final bool interactive;
}

class CinematicOnboarding extends StatefulWidget {
  const CinematicOnboarding({super.key});

  @override
  State<CinematicOnboarding> createState() => _CinematicOnboardingState();
}

class _CinematicOnboardingState extends State<CinematicOnboarding>
    with TickerProviderStateMixin {
  final _music = AudioPlayer();
  final _fx = AudioPlayer();
  final _focus = FocusNode();
  int _index = 0;
  Timer? _advance;
  bool _cmdKDone = false;

  late final AnimationController _in = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 800));

  /// Glow burst + shake when the user nails the interactive shortcut.
  late final AnimationController _burst = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 3400));

  late final List<_Scene> _scenes = [
    _Scene(_logoScene, hold: const Duration(milliseconds: 3200)),
    _Scene((_) => _line([_n('Your Mac, '), _i('in your pocket.')])),
    _Scene((_) => _vignette(
          caption: [_n('One tap and they\'re '), _i('tethered.')],
          child: const _LinkScene(),
        ), hold: const Duration(milliseconds: 4200)),
    _Scene((_) => _vignette(
          caption: [_n('Watch your screen from your phone — '), _i('live.')],
          child: _screenDemo(),
        )),
    _Scene((_) => _vignette(
          caption: [
            _i('Resume '),
            _n('Claude & Codex sessions from anywhere.')
          ],
          child: _glassPill(
              icon: Icons.terminal_rounded,
              tint: T.amber,
              title: 'claude --resume',
              sub: 'running · Thinking…',
              pulse: true),
        )),
    _Scene((_) => _vignette(
          caption: [_n('Volume, apps, lock, sleep — '), _i('control it all.')],
          child: const _ControlsDemo(),
        ), hold: const Duration(milliseconds: 5400)),
    _Scene((_) => _vignette(
          caption: [_n('Open apps, watch CPU & memory — '), _i('kill hogs in a tap.')],
          child: _glassPill(
              icon: Icons.monitor_heart_rounded,
              tint: const Color(0xFF5BC8E8),
              title: 'Activity Monitor',
              sub: 'CPU 12% · RAM 9.8 GB · battery 27°C',
              pulse: true),
        )),
    _Scene((_) => _vignette(
          caption: [_i('Any machine to any machine.')],
          child: _crossPlatformRow(),
        )),
    _Scene((_) => _cmdKScene(), interactive: true),
    _Scene((_) => _line([_n("Now let's make it "), _i('yours.')]),
        hold: const Duration(milliseconds: 2600)),
  ];

  @override
  void initState() {
    super.initState();
    // One continuous cinematic bed for the whole intro — no per-scene stabs.
    _music.setReleaseMode(ReleaseMode.loop);
    _music.play(AssetSource('sounds/ambient.mp3'), volume: 1.0).catchError((_) {});
    _in.forward();
    _schedule();
    // GLOBAL key handler — a FocusNode in a borderless overlay window can
    // silently never become primary focus, which left ⌘K undetected. The
    // hardware handler sees every key regardless of focus.
    HardwareKeyboard.instance.addHandler(_hwKey);
  }

  bool _hwKey(KeyEvent e) {
    if (!_scenes[_index].interactive || _cmdKDone) return false;
    if (e is KeyDownEvent &&
        e.logicalKey == LogicalKeyboardKey.keyK &&
        HardwareKeyboard.instance.isMetaPressed) {
      _cmdKSuccess();
      return true;
    }
    return false;
  }

  void _cmdKSuccess() {
    if (_cmdKDone) return;
    _cmdKDone = true;
    _fx.play(AssetSource('sounds/shatter.mp3'), volume: 0.9).catchError((_) {});
    _burst.forward(from: 0);
    setState(() {});
    _advance?.cancel();
    _advance = Timer(const Duration(milliseconds: 3800), _next);
  }

  void _schedule() {
    _advance?.cancel();
    if (_scenes[_index].interactive) return; // waits for the user
    _advance = Timer(_scenes[_index].hold, _next);
  }

  Future<void> _next() async {
    if (!mounted) return;
    if (_index >= _scenes.length - 1) {
      unawaited(_music.stop().catchError((_) {}));
      await Future.delayed(const Duration(milliseconds: 500));
      await CinematicMode.exit();
      return;
    }
    setState(() => _index++);
    _in
      ..reset()
      ..forward();
    // The interactive scene needs OS-level key focus — grab it again here;
    // focus at enter() alone proved unreliable (first ⌘K went to another app).
    if (_scenes[_index].interactive) {
      windowManager.focus();
    }
    _schedule();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_hwKey);
    _advance?.cancel();
    _in.dispose();
    _burst.dispose();
    _music.dispose();
    _fx.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
        // FULLY transparent — the desktop is visible everywhere. The only
        // light is the halo painted behind the center content.
        backgroundColor: Colors.transparent,
        body: Stack(children: [
          // drifting particles, whole screen, very faint
          const Positioned.fill(child: IgnorePointer(child: _Particles())),
          // full-screen glass shatter on ⌘K (cracks race out, shards fly)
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
                // burst shake: decaying jitter after ⌘K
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
                    child:
                        Transform.scale(scale: 0.98 + 0.02 * t, child: child),
                  ),
                );
              },
              child: _GlowHalo(
                burst: _burst,
                child: KeyedSubtree(
                    key: ValueKey(_index),
                    // Scale down fixed-width scenes on small windows.
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: _Ambient(
                            child: _scenes[_index].build(context)))),
              ),
            ),
          ),
          Positioned(
            right: 28,
            bottom: 24,
            child: TextButton(
              onPressed: () async {
                _advance?.cancel();
                unawaited(_music.stop().catchError((_) {}));
                await CinematicMode.exit();
              },
              style: TextButton.styleFrom(
                foregroundColor: Colors.white70,
                backgroundColor: Colors.black45,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20)),
              ),
              child: const Text('Skip intro', style: TextStyle(fontSize: 12)),
            ),
          ),
        ]),
    );
  }

  // ---- scenes --------------------------------------------------------------

  Widget _logoScene(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Spin3D(
              child: Container(
            width: 108,
            height: 108,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(27),
              boxShadow: [
                BoxShadow(
                    color: T.signal.withValues(alpha: 0.35),
                    blurRadius: 60,
                    spreadRadius: 6),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(27),
              child:
                  Image.asset('assets/brand/tether-logo.png', fit: BoxFit.cover),
            ),
          )),
          const SizedBox(height: 26),
          Text('tether',
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.96),
                  fontSize: 44,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 10)),
        ],
      );

  /// Interactive: press ⌘K. On success — burst, glass shatter, shake, advance.
  /// The shortcut stays live in the app (⌘K opens Pair a Phone).
  Widget _cmdKScene() => Column(mainAxisSize: MainAxisSize.min, children: [
        _line([_n('Try it — press '), _i('⌘ K')]),
        const SizedBox(height: 30),
        GestureDetector(
          onTap: _cmdKSuccess, // mouse fallback — never leave anyone stuck
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            _keycap('⌘', done: _cmdKDone),
            const SizedBox(width: 14),
            _keycap('K', done: _cmdKDone),
          ]),
        ),
        const SizedBox(height: 26),
        AnimatedOpacity(
          opacity: _cmdKDone ? 1 : 0.55,
          duration: const Duration(milliseconds: 300),
          child: Text(
            _cmdKDone
                ? 'Nice. ⌘K opens “Pair a phone” anytime.'
                : 'This shortcut stays in Hostpocket — or click the keys.',
            style: TextStyle(
                color: Colors.white.withValues(alpha: 0.75), fontSize: 14),
          ),
        ),
      ]);

  Widget _keycap(String label, {required bool done}) => AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        width: 84,
        height: 84,
        decoration: BoxDecoration(
          color: done
              ? T.signal.withValues(alpha: 0.20)
              : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
              color: done ? T.signal : Colors.white.withValues(alpha: 0.20),
              width: done ? 1.6 : 1),
          boxShadow: [
            BoxShadow(
                color: (done ? T.signal : Colors.white)
                    .withValues(alpha: done ? 0.35 : 0.10),
                blurRadius: done ? 40 : 18,
                spreadRadius: done ? 4 : 0),
          ],
        ),
        child: Center(
          child: Text(label,
              style: TextStyle(
                  color: done ? T.signal : Colors.white,
                  fontSize: 34,
                  fontWeight: FontWeight.w700)),
        ),
      );

  /// Mini phone-screen demo: a glass phone frame with a live-ish "stream".
  Widget _screenDemo() => Container(
        width: 168,
        height: 108,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          boxShadow: [
            BoxShadow(
                color: T.signal.withValues(alpha: 0.20),
                blurRadius: 40,
                spreadRadius: 2),
          ],
        ),
        padding: const EdgeInsets.all(10),
        child: Row(children: [
          // "mac screen"
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      T.signal.withValues(alpha: 0.30),
                      Colors.white.withValues(alpha: 0.05),
                    ]),
                borderRadius: BorderRadius.circular(9),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Icon(Icons.arrow_forward_rounded,
              color: Colors.white.withValues(alpha: 0.6), size: 18),
          const SizedBox(width: 10),
          // "phone"
          Container(
            width: 34,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
              gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    T.signal.withValues(alpha: 0.35),
                    Colors.white.withValues(alpha: 0.06),
                  ]),
            ),
          ),
        ]),
      );

  /// Serif-italic accent text — every WORD rises in on its own beat.
  Widget _line(List<TextSpan> spans) {
    final words = <(String, TextStyle)>[];
    for (final s in spans) {
      for (final w in (s.text ?? '').split(' ')) {
        if (w.isNotEmpty) words.add((w, s.style!));
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 60),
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
          fontSize: 34,
          height: 1.35,
          fontFamily: 'Georgia',
          fontWeight: FontWeight.w400,
          shadows: const [Shadow(color: Colors.black87, blurRadius: 16)]));

  TextSpan _i(String s) => TextSpan(
      text: s,
      style: TextStyle(
          color: Colors.white.withValues(alpha: 0.95),
          fontSize: 34,
          height: 1.35,
          fontFamily: 'Georgia',
          fontStyle: FontStyle.italic,
          fontWeight: FontWeight.w400,
          shadows: const [Shadow(color: Colors.black87, blurRadius: 16)]));

  Widget _vignette({required List<TextSpan> caption, required Widget child}) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        child,
        const SizedBox(height: 34),
        _line(caption),
      ]);

  Widget _glassPill(
      {required IconData icon,
      required Color tint,
      required String title,
      required String sub,
      bool pulse = false}) {
    final core = Container(
      padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 16),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(40),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        boxShadow: [
          BoxShadow(
              color: tint.withValues(alpha: 0.25),
              blurRadius: 44,
              spreadRadius: 2),
        ],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.16), shape: BoxShape.circle),
          child: Icon(icon, color: tint, size: 22),
        ),
        const SizedBox(width: 16),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(sub,
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55), fontSize: 12.5)),
        ]),
      ]),
    );
    if (!pulse) return core;
    return _Pulse(child: core);
  }

  /// Mac ↔ Windows ↔ phone — the connect-anything story.
  Widget _crossPlatformRow() {
    Widget node(IconData icon, String label) => Column(children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            ),
            child: Icon(icon, color: Colors.white, size: 24),
          ),
          const SizedBox(height: 8),
          Text(label,
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.7),
                  fontSize: 11,
                  shadows: const [Shadow(color: Colors.black87, blurRadius: 8)])),
        ]);
    Widget link() => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Icon(Icons.sync_alt_rounded,
              color: T.signal.withValues(alpha: 0.8), size: 20),
        );
    return Row(mainAxisSize: MainAxisSize.min, children: [
      _StaggerIn(delay: Duration.zero, child: node(Icons.laptop_mac_rounded, 'Mac')),
      link(),
      _StaggerIn(
          delay: const Duration(milliseconds: 150),
          child: node(Icons.desktop_windows_rounded, 'Windows')),
      link(),
      _StaggerIn(
          delay: const Duration(milliseconds: 300),
          child: node(Icons.smartphone_rounded, 'Phone')),
      link(),
      _StaggerIn(
          delay: const Duration(milliseconds: 450),
          child: node(Icons.language_rounded, 'Web')),
    ]);
  }

}

/// The Perplexity look: no full-screen tint — just a soft dark glow radiating
/// from behind the center content, breathing slowly, flaring on burst.
class _GlowHalo extends StatefulWidget {
  const _GlowHalo({required this.child, required this.burst});
  final Widget child;
  final AnimationController burst;
  @override
  State<_GlowHalo> createState() => _GlowHaloState();
}

class _GlowHaloState extends State<_GlowHalo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
      vsync: this, duration: const Duration(seconds: 4))
    ..repeat(reverse: true);
  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  late final AnimationController _spin = AnimationController(
      vsync: this, duration: const Duration(seconds: 11))
    ..repeat();

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([_breath, _spin, widget.burst]),
        builder: (_, child) {
          final b = Curves.easeInOut.transform(_breath.value);
          final flare = widget.burst.isAnimating
              ? (1 - widget.burst.value) * 0.6
              : 0.0;
          return CustomPaint(
            painter: _AuroraPainter(
                breath: b, spin: _spin.value, flare: flare),
            child: Padding(
              padding: const EdgeInsets.all(150),
              child: child,
            ),
          );
        },
        child: widget.child,
      );
}

/// The halo itself: a dark legibility core, TWO slowly counter-rotating
/// aurora arcs (green + cyan sweep gradients, blurred wide), and a fine
/// luminous ring that breathes — far more alive than a static radial circle.
class _AuroraPainter extends CustomPainter {
  _AuroraPainter({required this.breath, required this.spin, required this.flare});
  final double breath;
  final double spin;
  final double flare;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide * (0.52 + 0.03 * breath + 0.08 * flare);

    // dark core for text legibility, soft edge
    canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(colors: [
            Colors.black.withValues(alpha: 0.85),
            Colors.black.withValues(alpha: 0.66),
            Colors.transparent,
          ], stops: const [0.0, 0.62, 1.0])
              .createShader(Rect.fromCircle(center: c, radius: r)));

    // aurora arc 1 — green, clockwise
    _arc(canvas, c, r * (0.92 + 0.05 * breath), spin * 2 * math.pi,
        const Color(0xFF62E88B), 0.38 + 0.5 * flare, 42);
    // aurora arc 2 — cyan, counter-clockwise, different radius
    _arc(canvas, c, r * (1.04 - 0.04 * breath), -spin * 2 * math.pi * 0.7 + 2.1,
        const Color(0xFF5BC8E8), 0.24 + 0.4 * flare, 54);
    // arc 3 — slow deep-green underlayer, adds body without shouting
    _arc(canvas, c, r * 1.12, spin * 2 * math.pi * 0.45 + 4.0,
        const Color(0xFF2E9B5F), 0.14 + 0.3 * flare, 70);
    // outer bloom — very faint wide ring of light beyond the core
    canvas.drawCircle(
        c,
        r * (1.18 + 0.04 * breath),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 60
          ..color = const Color(0xFF62E88B)
              .withValues(alpha: 0.05 + 0.04 * breath + 0.2 * flare)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 48));

    // fine breathing ring
    canvas.drawCircle(
        c,
        r * 0.98,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..color = Colors.white.withValues(alpha: 0.10 + 0.10 * breath + 0.3 * flare)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
  }

  void _arc(Canvas canvas, Offset c, double radius, double phase, Color color,
      double alpha, double blur) {
    final rect = Rect.fromCircle(center: c, radius: radius);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 26
      ..strokeCap = StrokeCap.round
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur)
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: 2 * math.pi,
        transform: GradientRotation(phase),
        colors: [
          Colors.transparent,
          color.withValues(alpha: alpha),
          color.withValues(alpha: alpha * 0.35),
          Colors.transparent,
          Colors.transparent,
        ],
        stops: const [0.0, 0.18, 0.34, 0.5, 1.0],
      ).createShader(rect);
    canvas.drawArc(rect, 0, 2 * math.pi, false, paint);
  }

  @override
  bool shouldRepaint(_AuroraPainter old) =>
      old.breath != breath || old.spin != spin || old.flare != flare;
}

/// Faint particles drifting upward across the whole screen.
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
  final _seeds = List.generate(26, (i) => math.Random(i * 991));
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, __) => CustomPaint(painter: _ParticlePainter(_c.value, _seeds)),
      );
}

class _ParticlePainter extends CustomPainter {
  _ParticlePainter(this.t, this.seeds);
  final double t;
  final List<math.Random> seeds;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < seeds.length; i++) {
      final r = math.Random(i * 991);
      final x = r.nextDouble() * size.width +
          18 * math.sin(2 * math.pi * (t + r.nextDouble()));
      final y = size.height * ((r.nextDouble() + 1 - t) % 1.0);
      final radius = 1.0 + r.nextDouble() * 1.8;
      final alpha = 0.05 + 0.10 * r.nextDouble();
      canvas.drawCircle(
          Offset(x, y),
          radius,
          Paint()
            ..color = const Color(0xFF62E88B).withValues(alpha: alpha)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
    }
  }

  @override
  bool shouldRepaint(_ParticlePainter old) => old.t != t;
}

/// Continuous ambient 3D drift: slow float + faint perspective sway so the
/// scene keeps breathing for its whole hold — nothing sits still.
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
              ..setEntry(3, 2, 0.0012) // perspective
              ..rotateX(0.02 * math.sin(t))
              ..rotateY(0.03 * math.cos(t * 0.8))
              ..translateByDouble(0, 5 * math.sin(t * 0.9), 0, 1),
            child: child,
          );
        },
        child: widget.child,
      );
}

/// The logo's continuous 3D presentation: perspective entrance (tips back to
/// upright) then an endless gentle Y-axis sway, like a slowly turning object.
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

/// Soft infinite glow pulse (the "Thinking…" pill).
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

/// Per-item staggered entrance used by word cascades and the icon row.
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

/// Full-screen 3D glass shatter, v2 — a real breaking pane.
///
/// The screen is treated as a sheet of glass: a crack web (radial spokes ×
/// fracture rings) tessellates it into quad shards. Phase 1 (0→0.25): the
/// cracks flash across the pane. Phase 2: every shard DETACHES and FALLS —
/// true gravity (y ∝ t²), each tumbling around its own axis with perspective
/// foreshortening and a moving glint, staggered so shards near the impact
/// let go first. Pure canvas, deterministic.
class _ShatterPainter extends CustomPainter {
  _ShatterPainter(this.t);
  final double t;

  static const _spokes = 12;
  static const _rings = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final maxR = size.longestSide * 0.8;

    // --- crack web geometry (deterministic jitter) -------------------------
    // vertex[ring][spoke]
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

    // --- phase 1: flash the crack web --------------------------------------
    if (crackT < 1 || t < 0.35) {
      final crack = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = Colors.white.withValues(alpha: 0.6 * fade);
      final glow = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.4
        ..color = const Color(0xFF62E88B).withValues(alpha: 0.28 * fade)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
      for (var si = 0; si < _spokes; si++) {
        final path = Path()..moveTo(c.dx, c.dy);
        final reach = (crackT * (_rings + 1)).clamp(0.0, _rings + 0.0);
        for (var ri = 1; ri <= reach.floor(); ri++) {
          path.lineTo(verts[ri][si].dx, verts[ri][si].dy);
        }
        canvas.drawPath(path, glow);
        canvas.drawPath(path, crack);
      }
      for (var ri = 1; ri <= (_rings * crackT).floor(); ri++) {
        final ring = Path()
          ..moveTo(verts[ri][0].dx, verts[ri][0].dy);
        for (var si = 1; si <= _spokes; si++) {
          final v = verts[ri][si % _spokes];
          ring.lineTo(v.dx, v.dy);
        }
        canvas.drawPath(
            ring,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.9
              ..color = Colors.white.withValues(alpha: 0.4 * fade));
      }
    }

    // --- phase 2: shards fall under gravity ---------------------------------
    if (t < 0.18) return;
    for (var ri = 0; ri < _rings; ri++) {
      for (var si = 0; si < _spokes; si++) {
        final r = math.Random(ri * 449 + si * 61);
        // shard quad: two verts on ring ri, two on ring ri+1
        final a0 = verts[ri][si];
        final a1 = verts[ri][(si + 1) % _spokes];
        final b0 = verts[ri + 1][si];
        final b1 = verts[ri + 1][(si + 1) % _spokes];
        final center = Offset((a0.dx + a1.dx + b0.dx + b1.dx) / 4,
            (a0.dy + a1.dy + b0.dy + b1.dy) / 4);

        // inner shards release first; each has its own delay
        final release = 0.18 + ri * 0.07 + r.nextDouble() * 0.08;
        final local = ((t - release) / (1 - release)).clamp(0.0, 1.0);
        if (local <= 0) continue;

        // gravity fall + slight outward drift from the impact
        final g = size.height * 1.35;
        final fallY = g * local * local;
        final driftX = (center.dx - c.dx) * 0.22 * local +
            (r.nextDouble() - .5) * 60 * local;
        // 3D tumble: rotate + squash both axes as it turns
        final spinZ = (r.nextDouble() - .5) * 6 * local;
        final flipX = 1.0 - 0.75 * local * r.nextDouble(); // foreshorten
        final flipY = 1.0 - 0.55 * local * r.nextDouble();
        final alpha = (1 - local) * 0.9;
        if (alpha <= 0.01) continue;

        canvas.save();
        canvas.translate(center.dx + driftX, center.dy + fallY);
        canvas.rotate(spinZ);
        canvas.scale(flipX, flipY);
        canvas.translate(-center.dx, -center.dy);
        final shard = Path()
          ..moveTo(a0.dx, a0.dy)
          ..lineTo(a1.dx, a1.dy)
          ..lineTo(b1.dx, b1.dy)
          ..lineTo(b0.dx, b0.dy)
          ..close();
        // glass body — cool translucent fill
        canvas.drawPath(
            shard,
            Paint()
              ..color = const Color(0xFFBFE8FF)
                  .withValues(alpha: alpha * 0.10));
        // moving glint: brightens as the shard turns through the "light"
        final glint =
            (math.sin(spinZ * 2 + ri + si) * 0.5 + 0.5) * alpha;
        canvas.drawPath(
            shard,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.0
              ..color = Colors.white.withValues(alpha: 0.25 + 0.55 * glint));
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_ShatterPainter old) => old.t != t;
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
