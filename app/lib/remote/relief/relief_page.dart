import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/tether_style.dart';
import '../remote_engine.dart';

/// Relief: get a struggling computer stable again, from the phone.
///
/// - A 3D "core" shows memory health at a glance (green / amber / red,
///   spinning faster under pressure).
/// - Free memory: macOS `purge` (flush file cache + compressed memory).
/// - Deep clean: runs the user's ~/clean-caches.sh at background priority.
/// - Biggest memory users, grouped by app, each one tap from quitting.
///
/// Always reachable from the dashboard; the floating danger orb
/// (ReliefOrb) brings you here automatically when the Mac is under load.
class ReliefPage extends StatefulWidget {
  const ReliefPage({super.key, required this.engine});
  final RemoteEngine engine;

  /// True while on screen — the floating orb hides itself then.
  static final open = ValueNotifier<bool>(false);

  @override
  State<ReliefPage> createState() => _ReliefPageState();
}

class _ReliefPageState extends State<ReliefPage>
    with SingleTickerProviderStateMixin {
  RemoteEngine get engine => widget.engine;
  late final AnimationController _spin =
      AnimationController(vsync: this, duration: const Duration(seconds: 14))
        ..repeat();
  Timer? _poll;
  bool _purging = false;

  @override
  void initState() {
    super.initState();
    ReliefPage.open.value = true;
    engine.addListener(_onEngine);
    engine.reliefScan();
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        engine.reliefScan();
      }
    });
  }

  @override
  void dispose() {
    ReliefPage.open.value = false;
    engine.removeListener(_onEngine);
    _poll?.cancel();
    _spin.dispose();
    super.dispose();
  }

  void _onEngine() {
    if (!mounted) return;
    final err = engine.ccError;
    final notice = engine.ccNotice;
    if (err != null) {
      engine.ccClearError();
      _purging = false;
      _toast(err, T.danger);
    } else if (notice != null) {
      engine.ccNotice = null;
      _purging = false;
      _toast(notice, T.signal);
    }
    // Spin speed follows the state: calm when normal, urgent when critical.
    final speed = switch (engine.pressure) {
      'critical' => 3.5,
      'warn' => 7.0,
      _ => 14.0,
    };
    final d = Duration(milliseconds: (speed * 1000).round());
    if (_spin.duration != d) {
      _spin.duration = d;
      if (_spin.isAnimating) _spin.repeat();
    }
    setState(() {});
  }

  void _toast(String text, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(text, style: TextStyle(color: color, fontSize: 13)),
      backgroundColor: T.surfaceRaised,
      behavior: SnackBarBehavior.floating,
    ));
  }

  Color get _stateColor => switch (engine.pressure) {
        'critical' => T.danger,
        'warn' => T.amber,
        _ => T.signal,
      };

  String get _stateLabel => switch (engine.pressure) {
        'critical' => 'UNDER HEAVY LOAD',
        'warn' => 'GETTING TIGHT',
        _ => 'RUNNING SMOOTH',
      };

  Future<void> _confirmQuit(Map<String, dynamic> h) async {
    final isApp = h['app'] != null;
    final name = (h['app'] ?? h['name']) as String;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: Text(isApp ? 'Quit $name?' : 'Stop $name?'),
        content: Text(
          isApp
              ? 'It quits normally (like ⌘Q) — it can still ask to save.'
              : 'Sends a polite stop signal to this one process '
                  '(pid ${h['pid']}). Unsaved work in it may be lost.',
          style: T.body,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('CANCEL')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(isApp ? 'QUIT' : 'STOP')),
        ],
      ),
    );
    if (ok == true) {
      HapticFeedback.mediumImpact();
      engine.reliefQuit(app: h['app'] as String?, pid: h['pid'] as int?);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = engine.relief;
    final free = r?['memFreePct'] as int?;
    final swapMb = (r?['swapUsed'] ?? engine.vitals?['swapUsed']) as int?;
    final cpu = (r?['cpu'] ?? engine.vitals?['cpu']) as num?;
    final hogs = ((r?['hogs'] as List?) ?? const []).cast<Map>();
    return Scaffold(
      backgroundColor: T.bg,
      body: SafeArea(
        child: LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth > c.maxHeight && c.maxWidth > 600;
          final core = _Core(
            spin: _spin,
            color: _stateColor,
            big: free == null ? '—' : '$free%',
            small: 'MEMORY AVAILABLE',
            size: wide ? math.min(c.maxHeight * 0.62, 300) : 230,
          );
          final header = Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
            child: Row(children: [
              IconButton(
                tooltip: 'Back',
                onPressed: () => Navigator.maybePop(context),
                icon: const Icon(Icons.arrow_back_rounded, color: T.inkDim),
              ),
              const Text('RELIEF', style: T.label),
              const Spacer(),
              IconButton(
                tooltip: 'Refresh',
                onPressed: engine.reliefScan,
                icon: const Icon(Icons.refresh_rounded, color: T.inkDim),
              ),
            ]),
          );
          final status = Column(
            crossAxisAlignment:
                wide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
            children: [
              Text(_stateLabel,
                  style: T.label.copyWith(color: _stateColor, fontSize: 12)),
              const SizedBox(height: 6),
              Text(
                [
                  if (swapMb != null)
                    'Swap ${(swapMb / 1024).toStringAsFixed(1)} GB',
                  if (cpu != null) 'CPU ${cpu.round()}%',
                ].join('  ·  '),
                style: T.body.copyWith(fontSize: 13),
              ),
            ],
          );
          final actions = _actions(r);
          final list = _hogList(hogs);

          if (wide) {
            return Column(children: [
              header,
              Expanded(
                child: Row(children: [
                  SizedBox(
                    width: c.maxWidth * 0.42,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [core, const SizedBox(height: 12), status],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(4, 0, 20, 24),
                      children: [actions, const SizedBox(height: 18), list],
                    ),
                  ),
                ]),
              ),
            ]);
          }
          return Column(children: [
            header,
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                children: [
                  Center(child: core),
                  const SizedBox(height: 10),
                  status,
                  const SizedBox(height: 22),
                  actions,
                  const SizedBox(height: 20),
                  list,
                ],
              ),
            ),
          ]);
        }),
      ),
    );
  }

  Widget _actions(Map<String, dynamic>? r) {
    final hasScript = r?['hasScript'] != false;
    return Column(children: [
      _ActionCard(
        icon: Icons.memory_rounded,
        title: 'Free memory',
        subtitle: r?['purgeReady'] == true
            ? 'Flush cached memory back to free — instant'
            : 'Flush cached memory back to free. First time: approve once at the Mac',
        color: T.signal,
        busy: _purging,
        onTap: () {
          HapticFeedback.mediumImpact();
          setState(() => _purging = true);
          engine.reliefPurge();
        },
      ),
      const SizedBox(height: 10),
      _ActionCard(
        icon: Icons.cleaning_services_rounded,
        title: engine.reliefCleaning ? 'Cleaning…' : 'Deep clean caches',
        subtitle: hasScript
            ? 'Runs ~/clean-caches.sh at low priority — frees disk, not RAM'
            : 'No ~/clean-caches.sh on this computer',
        color: T.amber,
        busy: engine.reliefCleaning,
        onTap: hasScript && !engine.reliefCleaning
            ? () {
                HapticFeedback.mediumImpact();
                engine.reliefClean();
              }
            : null,
      ),
    ]);
  }

  Widget _hogList(List<Map> hogs) {
    if (hogs.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Center(
          child: Text(
              engine.relief == null ? 'Checking memory…' : 'Nothing heavy running',
              style: T.body),
        ),
      );
    }
    final maxMb = hogs
        .map((h) => (h['mb'] as num).toDouble())
        .fold<double>(1, (a, b) => a > b ? a : b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('BIGGEST MEMORY USERS', style: T.label),
        const SizedBox(height: 10),
        for (final h in hogs)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _HogRow(
              name: (h['app'] ?? h['name']) as String,
              mb: (h['mb'] as num).toInt(),
              frac: (h['mb'] as num).toDouble() / maxMb,
              isApp: h['app'] != null,
              onQuit: () => _confirmQuit(h.cast<String, dynamic>()),
            ),
          ),
      ],
    );
  }
}

/// The 3D core: a glowing sphere inside three tilted orbit rings, rendered
/// with a perspective transform. Purely decorative motion, owned by the
/// page's ticker (stops when the page is covered or closed).
class _Core extends StatelessWidget {
  const _Core({
    required this.spin,
    required this.color,
    required this.big,
    required this.small,
    required this.size,
  });
  final Animation<double> spin;
  final Color color;
  final String big;
  final String small;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      excludeSemantics: true,
      label: big == '—'
          ? 'Memory available: not known yet'
          : 'Memory available $big',
      child: SizedBox(
      width: size,
      height: size,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: spin,
          builder: (_, __) {
            final t = spin.value * 2 * math.pi;
            Widget ring(double tiltX, double tiltY, double phase, double scale,
                double alpha) {
              final m = Matrix4.identity()
                ..setEntry(3, 2, 0.0016) // perspective
                ..rotateX(tiltX)
                ..rotateY(tiltY + t + phase)
                ..scaleByDouble(scale, scale, scale, 1);
              return Transform(
                alignment: Alignment.center,
                transform: m,
                child: Container(
                  width: size * 0.86,
                  height: size * 0.86,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: color.withValues(alpha: alpha), width: 2),
                  ),
                ),
              );
            }

            final pulse = 0.5 + 0.5 * math.sin(t * 2);
            return Stack(alignment: Alignment.center, children: [
              // soft halo
              Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [
                    color.withValues(alpha: 0.16 + 0.06 * pulse),
                    Colors.transparent,
                  ]),
                ),
              ),
              ring(1.15, 0, 0, 1.0, 0.55),
              ring(0.5, 0.9, math.pi / 3, 0.92, 0.35),
              ring(-0.75, -0.6, math.pi, 0.84, 0.25),
              // the sphere: radial shading = depth
              Container(
                width: size * 0.48,
                height: size * 0.48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    center: const Alignment(-0.35, -0.4),
                    radius: 1.0,
                    colors: [
                      Color.lerp(color, Colors.white, 0.55)!,
                      color,
                      Color.lerp(color, Colors.black, 0.65)!,
                    ],
                    stops: const [0, 0.45, 1],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: color.withValues(alpha: 0.35 + 0.2 * pulse),
                      blurRadius: 34,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(big,
                      style: TextStyle(
                          color: T.bg,
                          fontSize: size * 0.11,
                          fontWeight: FontWeight.w900)),
                  Text(small,
                      style: TextStyle(
                          color: T.bg.withValues(alpha: 0.75),
                          fontSize: size * 0.032,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1)),
                ]),
              ),
            ]);
          },
        ),
      ),
    ));
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
    this.busy = false,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !busy;
    return Material(
      color: T.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Row(children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
              ),
              child: busy
                  ? Padding(
                      padding: const EdgeInsets.all(13),
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: color))
                  : Icon(icon, color: color),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: T.bodyInk.copyWith(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: enabled || busy ? T.ink : T.inkFaint)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: T.body.copyWith(fontSize: 12.5)),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                color: enabled ? T.inkDim : T.inkFaint),
          ]),
        ),
      ),
    );
  }
}

class _HogRow extends StatelessWidget {
  const _HogRow({
    required this.name,
    required this.mb,
    required this.frac,
    required this.isApp,
    required this.onQuit,
  });
  final String name;
  final int mb;
  final double frac;
  final bool isApp;
  final VoidCallback onQuit;

  @override
  Widget build(BuildContext context) {
    final size = mb >= 1024 ? '${(mb / 1024).toStringAsFixed(1)} GB' : '$mb MB';
    final heavy = mb >= 2048;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: T.line),
      ),
      child: Row(children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Flexible(
                  child: Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: T.bodyInk.copyWith(
                          fontSize: 14, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 8),
                Text(size,
                    style: T.label.copyWith(
                        fontSize: 11, color: heavy ? T.amber : T.inkDim)),
              ]),
              const SizedBox(height: 7),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: frac.clamp(0.02, 1.0),
                  minHeight: 4,
                  backgroundColor: T.line,
                  color: heavy ? T.amber : T.signal,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        TextButton(
          onPressed: onQuit,
          child: Semantics(
            excludeSemantics: true,
            label: '${isApp ? 'Quit' : 'Stop'} $name',
            child: Text(isApp ? 'QUIT' : 'STOP',
              style: const TextStyle(
                  color: T.danger,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1)),
          ),
        ),
      ]),
    );
  }
}
