import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'alerts_sheet.dart';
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
        actions: [
          IconButton(
            tooltip: 'Alerts',
            icon: const Icon(Icons.notifications_active_outlined),
            onPressed: () => showAlertsSheet(context),
          ),
        ],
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
                            (s['cpu'] as int?) ?? 0, 100,
                            sub: _cpuSub(s))),
                    const SizedBox(width: 12),
                    Expanded(child: _ramGauge(s)),
                  ]),
                  const SizedBox(height: 12),
                  _memoryDetail(s),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(child: _diskCard(s)),
                    const SizedBox(width: 12),
                    Expanded(child: _batteryCard(s)),
                  ]),
                  const SizedBox(height: 12),
                  // Only where the computer can tell (not on Windows).
                  if (s['thermal'] != null) ...[
                    _sensors(s),
                    const SizedBox(height: 12),
                  ],
                  _deviceCard(s),
                  const SizedBox(height: 22),
                  Row(children: [
                    const Text('TOP MEMORY', style: T.label),
                    const Spacer(),
                    Text('tap to kill',
                        style: T.label.copyWith(
                            fontSize: 9, color: T.inkFaint)),
                  ]),
                  const SizedBox(height: 12),
                  _procHeader(),
                  for (final p in (s['procs'] as List? ?? const []))
                    _procRow((p as Map).cast()),
                ],
              ),
      ),
    );
  }

  String? _cpuSub(Map<String, dynamic> s) {
    final u = s['cpuUser'], sy = s['cpuSys'];
    if (u == null || sy == null) return null;
    return 'user ${(u as num).round()}% · sys ${(sy as num).round()}%';
  }

  Widget _gauge(String label, String value, int v, int max, {String? sub}) {
    final frac = (v / max).clamp(0.0, 1.0);
    final hot = frac >= 0.85;
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '$label ${value.replaceAll('%', ' percent')}'
          '${sub == null ? '' : ', $sub'}',
      child: LiquidGlass(
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: T.label.copyWith(fontSize: 10)),
          const SizedBox(height: 8),
          Text(value, style: T.display(context, size: 30)),
          if (sub != null) ...[
            const SizedBox(height: 2),
            Text(sub, style: const TextStyle(color: T.inkFaint, fontSize: 11)),
          ],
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
    ));
  }

  // --- rich cards ------------------------------------------------------------

  Widget _card(String label, {required List<Widget> children, IconData? icon}) =>
      MergeSemantics(
        child: LiquidGlass(
        radius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: T.inkDim),
                const SizedBox(width: 6),
              ],
              Text(label, style: T.label.copyWith(fontSize: 10)),
            ]),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ));

  Widget _statRow(String k, String v, {Color? color}) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(k, style: const TextStyle(color: T.inkDim, fontSize: 12.5)),
          Text(v,
              style: TextStyle(
                  color: color ?? T.ink,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  fontFamily: 'HostpocketMono', fontFamilyFallback: ['TerminalSymbols', 'monospace'])),
        ]),
      );

  Widget _memoryDetail(Map<String, dynamic> s) {
    String g(String k) {
      final v = s[k] as int?;
      return v == null ? '—' : '${(v / 1024).toStringAsFixed(2)} GB';
    }

    final swapU = s['swapUsed'] as int?, swapT = s['swapTotal'] as int?;
    final pressure = s['memFreePct'] != null ? 100 - (s['memFreePct'] as int) : null;
    return _card('MEMORY BREAKDOWN', icon: Icons.memory_rounded, children: [
      _statRow('Active', g('memActive'), color: const Color(0xFF8B7BFF)),
      _statRow('Wired', g('memWired'), color: const Color(0xFF5B9DFF)),
      _statRow('Compressed', g('memCompressed'), color: T.signal),
      if (swapU != null && swapT != null)
        _statRow('Swap',
            '${(swapU / 1024).toStringAsFixed(1)} / ${(swapT / 1024).toStringAsFixed(0)} GB',
            color: swapU > swapT * 0.7 ? T.danger : T.ink),
      if (pressure != null)
        _statRow('Pressure', '$pressure%',
            color: pressure >= 70 ? T.amber : T.ink),
    ]);
  }

  Widget _diskCard(Map<String, dynamic> s) {
    final used = s['diskUsed'] as int?, total = s['diskTotal'] as int?;
    final pct = (used != null && total != null && total > 0)
        ? (used * 100 / total).round()
        : 0;
    return _card('DISK', icon: Icons.storage_rounded, children: [
      Text('$pct%', style: T.display(context, size: 26)),
      const SizedBox(height: 2),
      Text(used != null ? '$used / $total GB' : '—',
          style: const TextStyle(color: T.inkFaint, fontSize: 11)),
      const SizedBox(height: 8),
      ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: LinearProgressIndicator(
          value: pct / 100,
          minHeight: 6,
          backgroundColor: Colors.white12,
          valueColor: AlwaysStoppedAnimation(pct >= 90 ? T.danger : T.signal),
        ),
      ),
    ]);
  }

  Widget _batteryCard(Map<String, dynamic> s) {
    final pct = s['battery'] as int?;
    final temp = (s['battTemp'] as num?)?.toDouble();
    final volt = (s['battVolt'] as num?)?.toDouble();
    final charging = s['charging'] == true;
    return _card('BATTERY', icon: Icons.battery_full_rounded, children: [
      Text(pct != null ? '$pct%' : '—', style: T.display(context, size: 26)),
      const SizedBox(height: 2),
      Text(charging ? 'charging' : 'on battery',
          style: TextStyle(
              color: charging ? T.signal : T.inkFaint, fontSize: 11)),
      const SizedBox(height: 8),
      if (temp != null)
        _statRow('Temp', '${temp.toStringAsFixed(1)}°C',
            color: temp >= 40 ? T.amber : T.ink),
      if (volt != null) _statRow('Voltage', '${volt.toStringAsFixed(2)} V'),
    ]);
  }

  Widget _deviceCard(Map<String, dynamic> s) {
    final model = s['model'] as String?;
    final os = s['os'] as String?;
    final cores = s['cores'] as int?;
    final up = s['uptimeMin'] as int?;
    final ip = s['ip'] as String?;
    String uptime() {
      if (up == null) return '—';
      final d = up ~/ 1440, h = (up % 1440) ~/ 60, m = up % 60;
      return d > 0 ? '${d}d ${h}h' : (h > 0 ? '${h}h ${m}m' : '${m}m');
    }

    return _card('DEVICE', icon: Icons.laptop_mac_rounded, children: [
      if (model != null) _statRow('Model', model),
      if (os != null) _statRow('macOS', os),
      if (cores != null) _statRow('Cores', '$cores'),
      _statRow('Uptime', uptime()),
      if (ip != null) _statRow('IP', ip),
    ]);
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
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: 'RAM $pct percent'
          '${used != null && total != null ? ', $label' : ''}',
      child: LiquidGlass(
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
    ));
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

  Widget _procHeader() => Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
        child: Row(children: [
          Expanded(child: Text('PROCESS', style: T.label.copyWith(fontSize: 9))),
          SizedBox(
              width: 70,
              child: Text('MEMORY',
                  textAlign: TextAlign.right,
                  style: T.label.copyWith(fontSize: 9))),
          SizedBox(
              width: 52,
              child: Text('CPU',
                  textAlign: TextAlign.right,
                  style: T.label.copyWith(fontSize: 9))),
        ]),
      );

  String _mem(int mb) =>
      mb >= 1024 ? '${(mb / 1024).toStringAsFixed(2)} GB' : '$mb MB';

  Widget _procRow(Map<String, dynamic> p) {
    final name = p['name'] as String? ?? '?';
    final rss = p['rssMb'] as int? ?? 0;
    final cpu = (p['cpu'] as num?)?.toDouble() ?? 0;
    final heavy = rss >= 512; // >=0.5 GB
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        button: true,
        excludeSemantics: true,
        label: '$name, memory ${_mem(rss)}, CPU ${cpu.toStringAsFixed(0)} percent',
        hint: 'Asks whether to force quit it',
        onTap: () => _confirmKill(name),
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
            SizedBox(
              width: 70,
              child: Text(_mem(rss),
                  textAlign: TextAlign.right,
                  style: T.label.copyWith(
                      color: heavy ? T.amber : T.ink,
                      fontSize: 12,
                      fontFamily: 'HostpocketMono', fontFamilyFallback: ['TerminalSymbols', 'monospace'])),
            ),
            SizedBox(
              width: 52,
              child: Text('${cpu.toStringAsFixed(0)}%',
                  textAlign: TextAlign.right,
                  style: T.label.copyWith(
                      color: cpu >= 50 ? T.danger : T.inkDim,
                      fontSize: 12,
                      fontFamily: 'HostpocketMono', fontFamilyFallback: ['TerminalSymbols', 'monospace'])),
            ),
          ],
        ),
      ),
    ));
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
