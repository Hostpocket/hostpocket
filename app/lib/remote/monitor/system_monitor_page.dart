import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import '../remote_engine.dart';

/// Real-time host system monitor: CPU, RAM, fan, temperature, and the
/// processes eating the most memory — with one-tap kill.
///
/// Subscribes on open (host streams a frame every 2s) and unsubscribes on
/// close, so there is zero cost when you're not looking.
class SystemMonitorPage extends StatefulWidget {
  const SystemMonitorPage({super.key, required this.engine});
  final RemoteEngine engine;

  @override
  State<SystemMonitorPage> createState() => _SystemMonitorPageState();
}

class _SystemMonitorPageState extends State<SystemMonitorPage> {
  RemoteEngine get engine => widget.engine;

  @override
  void initState() {
    super.initState();
    engine.addListener(_refresh);
    engine.ccSysmon(true); // subscribe
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    engine.ccSysmon(false); // unsubscribe — stop the host stream
    engine.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = engine.sysmon;
    return Scaffold(
      backgroundColor: T.bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('SYSTEM MONITOR', style: T.label),
        centerTitle: false,
      ),
      body: LiquidBackdrop(
        child: s == null
            ? const Center(
                child: SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(strokeWidth: 2)))
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 32),
                children: [
                  Row(children: [
                    Expanded(
                        child: _gauge('CPU', '${s['cpu'] ?? '—'}%',
                            (s['cpu'] as int?) ?? 0, 100)),
                    const SizedBox(width: 12),
                    Expanded(child: _ramGauge(s)),
                  ]),
                  const SizedBox(height: 12),
                  _sensors(s),
                  const SizedBox(height: 22),
                  const Text('TOP MEMORY', style: T.label),
                  const SizedBox(height: 4),
                  const Text('Tap a process to force-kill it',
                      style: TextStyle(color: T.inkFaint, fontSize: 12)),
                  const SizedBox(height: 12),
                  for (final p in (s['procs'] as List? ?? const []))
                    _procRow((p as Map).cast()),
                ],
              ),
      ),
    );
  }

  Widget _gauge(String label, String value, int v, int max) {
    final frac = (v / max).clamp(0.0, 1.0);
    final hot = frac >= 0.85;
    return LiquidGlass(
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: T.label.copyWith(fontSize: 10)),
          const SizedBox(height: 8),
          Text(value, style: T.display(context, size: 30)),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: frac,
              minHeight: 6,
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation(hot ? T.danger : T.signal),
            ),
          ),
        ],
      ),
    );
  }

  Widget _ramGauge(Map<String, dynamic> s) {
    final used = s['ramUsed'] as int?;
    final total = s['ramTotal'] as int?;
    final pct = (used != null && total != null && total > 0)
        ? (used * 100 / total).round()
        : 0;
    final label = (used != null && total != null)
        ? '${(used / 1024).toStringAsFixed(1)}/${(total / 1024).toStringAsFixed(0)}G'
        : '—';
    return LiquidGlass(
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('RAM', style: T.label.copyWith(fontSize: 10)),
          const SizedBox(height: 8),
          Text('$pct%', style: T.display(context, size: 30)),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(color: T.inkFaint, fontSize: 11)),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: pct / 100,
              minHeight: 6,
              backgroundColor: Colors.white12,
              valueColor:
                  AlwaysStoppedAnimation(pct >= 90 ? T.danger : T.signal),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sensors(Map<String, dynamic> s) {
    // Fan RPM + exact die temp aren't exposed on Apple Silicon (and Airs are
    // fanless), so we show thermal STATE — the useful signal (is it
    // throttling), free and instant, no root, works everywhere.
    final thermal = s['thermal'] as String? ?? 'nominal';
    final (label, color, icon) = switch (thermal) {
      'hot' => ('HOT', T.danger, Icons.local_fire_department_rounded),
      'throttling' => ('THROTTLING', T.amber, Icons.speed_rounded),
      _ => ('NOMINAL', T.signal, Icons.check_circle_rounded),
    };
    return LiquidGlass(
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Row(children: [
        Icon(icon, color: color, size: 24),
        const SizedBox(width: 14),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('THERMAL', style: T.label.copyWith(fontSize: 10)),
          const SizedBox(height: 2),
          Text(label,
              style: T.bodyInk.copyWith(
                  fontSize: 18, fontWeight: FontWeight.w700, color: color)),
        ]),
        const Spacer(),
        Text(
            thermal == 'nominal'
                ? 'running cool'
                : 'CPU speed limited',
            style: const TextStyle(color: T.inkFaint, fontSize: 11)),
      ]),
    );
  }

  Widget _procRow(Map<String, dynamic> p) {
    final name = p['name'] as String? ?? '?';
    final rss = p['rssMb'] as int? ?? 0;
    final cpu = (p['cpu'] as num?)?.toDouble() ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: LiquidGlass(
        radius: 14,
        blur: 12,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        onLongPress: () => _confirmKill(name),
        onTap: () => _confirmKill(name),
        child: Row(
          children: [
            Expanded(
              child: Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.bodyInk.copyWith(fontSize: 14)),
            ),
            const SizedBox(width: 10),
            Text('${(rss / 1024).toStringAsFixed(1)}G',
                style: T.label.copyWith(color: T.ink)),
            const SizedBox(width: 12),
            SizedBox(
              width: 46,
              child: Text('${cpu.toStringAsFixed(0)}%',
                  textAlign: TextAlign.right,
                  style: T.label.copyWith(
                      color: cpu >= 50 ? T.amber : T.inkDim)),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmKill(String procName) {
    HapticFeedback.mediumImpact();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surface,
        title: Text('Kill "$procName"?', style: T.bodyInk),
        content: const Text(
            'Force-kills the process. Unsaved work in it is lost.',
            style: T.body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL')),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              engine.ccKillProcess(procName);
            },
            child: const Text('KILL', style: TextStyle(color: T.danger)),
          ),
        ],
      ),
    );
  }
}
