import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/tether_style.dart';
import '../remote_engine.dart';
import 'relief_page.dart';

/// Floating "danger" orb: appears on ANY screen when the computer is under
/// real memory pressure (macOS's own level) or its CPU is pinned. Tap →
/// Relief. Long-press → hide it for 10 minutes. Animates only while shown.
class ReliefOrb extends StatefulWidget {
  const ReliefOrb({super.key, required this.navigatorKey});
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  State<ReliefOrb> createState() => _ReliefOrbState();
}

class _ReliefOrbState extends State<ReliefOrb>
    with SingleTickerProviderStateMixin {
  RemoteEngine? _engine;
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 2));
  DateTime? _snoozedUntil;
  bool _wasShown = false;

  @override
  void initState() {
    super.initState();
    RemoteEngine.active.addListener(_onActive);
    ReliefPage.open.addListener(_rebuild);
    _onActive();
  }

  @override
  void dispose() {
    RemoteEngine.active.removeListener(_onActive);
    ReliefPage.open.removeListener(_rebuild);
    _engine?.removeListener(_rebuild);
    _c.dispose();
    super.dispose();
  }

  void _onActive() {
    final e = RemoteEngine.active.value;
    if (identical(e, _engine)) return;
    _engine?.removeListener(_rebuild);
    _engine = e;
    _engine?.addListener(_rebuild);
    _rebuild();
  }

  void _rebuild() {
    if (!mounted) return;
    final show = _shouldShow;
    if (show && !_wasShown) HapticFeedback.heavyImpact(); // it just appeared
    _wasShown = show;
    if (show && !_c.isAnimating) _c.repeat();
    if (!show && _c.isAnimating) _c.stop();
    setState(() {});
  }

  bool get _shouldShow {
    final e = _engine;
    if (e == null || !e.underPressure || ReliefPage.open.value) return false;
    final s = _snoozedUntil;
    return s == null || DateTime.now().isAfter(s);
  }

  void _open() {
    final e = _engine;
    if (e == null) return;
    HapticFeedback.mediumImpact();
    widget.navigatorKey.currentState?.push(
        MaterialPageRoute(builder: (_) => ReliefPage(engine: e)));
  }

  void _snooze() {
    HapticFeedback.selectionClick();
    _snoozedUntil = DateTime.now().add(const Duration(minutes: 10));
    Timer(const Duration(minutes: 10, seconds: 1), _rebuild);
    _rebuild();
  }

  @override
  Widget build(BuildContext context) {
    final show = _shouldShow;
    final critical = _engine?.pressure == 'critical';
    final color = critical || _engine?.pressure == null ? T.danger : T.amber;
    final pad = MediaQuery.paddingOf(context);
    return Positioned(
      right: 16 + pad.right,
      bottom: 96 + pad.bottom,
      child: IgnorePointer(
        ignoring: !show,
        child: ExcludeSemantics(
          excluding: !show,
          child: AnimatedScale(
          scale: show ? 1 : 0.4,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutBack,
          child: AnimatedOpacity(
            opacity: show ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            // No Tooltip: this sits above the Navigator's Overlay.
            child: Semantics(
              button: true,
              excludeSemantics: true,
              label: critical
                  ? 'Relief. The computer is almost out of memory'
                  : 'Relief. The computer is under heavy load',
              hint: 'Opens Relief. Press and hold to hide this for 10 minutes',
              onTap: _open,
              onLongPress: _snooze,
              child: GestureDetector(
              onTap: _open,
              onLongPress: _snooze,
              child: AnimatedBuilder(
                animation: _c,
                builder: (_, __) {
                  final t = _c.value * 2 * math.pi;
                  final pulse = 0.5 + 0.5 * math.sin(t);
                  return SizedBox(
                    width: 74,
                    height: 74,
                    child: Stack(alignment: Alignment.center, children: [
                      // expanding warning ripple
                      Container(
                        width: 58 + 16 * pulse,
                        height: 58 + 16 * pulse,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: color.withValues(alpha: 0.18 * (1 - pulse)),
                        ),
                      ),
                      // tilted orbit ring — the 3D cue
                      Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..setEntry(3, 2, 0.004)
                          ..rotateX(1.1)
                          ..rotateZ(t),
                        child: Container(
                          width: 66,
                          height: 66,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                                color: color.withValues(alpha: 0.7), width: 2),
                          ),
                        ),
                      ),
                      // shaded sphere
                      Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            center: const Alignment(-0.35, -0.4),
                            colors: [
                              Color.lerp(color, Colors.white, 0.5)!,
                              color,
                              Color.lerp(color, Colors.black, 0.6)!,
                            ],
                            stops: const [0, 0.5, 1],
                          ),
                          boxShadow: [
                            BoxShadow(
                                color: color.withValues(alpha: 0.5),
                                blurRadius: 18 + 8 * pulse),
                          ],
                        ),
                        child: const Icon(Icons.bolt_rounded,
                            color: Colors.black87, size: 26),
                      ),
                    ]),
                  );
                },
              ),
            ),
            ),
          ),
        ),
        ),
      ),
    );
  }
}
