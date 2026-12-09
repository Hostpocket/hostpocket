// Servers module — Tier 2: the full live htop for the one server you opened.
// Borrows the node's existing SSH connection (no new connection) and runs the
// heavier full probe on a short interval, only while this screen is on top.
// Per-core CPU, memory/swap, disks, per-interface net, and the full process
// table (tap a row for the process deep-dive).

import 'dart:async';

import 'package:flutter/material.dart';

import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import '../core/app_activity.dart';
import '../models/server_store.dart';
import '../ops/ops_audit.dart';
import '../ops/ops_guard.dart';
import '../server_session.dart';
import 'fleet_info.dart';
import 'fleet_models.dart';
import 'fleet_node.dart';
import 'fleet_probes.dart';
import 'fleet_widgets.dart';
import 'metrics_history.dart';
import 'process_view.dart';

class ServerScopeView extends StatefulWidget {
  const ServerScopeView({super.key, required this.node, required this.store});
  final FleetNode node;
  final ServerStore store;

  @override
  State<ServerScopeView> createState() => _ServerScopeViewState();
}

class _ServerScopeViewState extends State<ServerScopeView> {
  static const _interval = Duration(seconds: 2);

  FullSnapshot? _snap;
  FullReading? _prev;
  Timer? _timer;
  bool _busy = false;
  bool _paused = false;
  ProcSort _sort = ProcSort.cpu;

  // Static hardware/OS specs: read once on open (and on manual refresh), never
  // polled — they don't change between 2 s ticks.
  ServerSpecs? _specs;
  bool _specsLoading = true;

  FleetNode get node => widget.node;
  ServerStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    AppActivity.instance.retain();
    AppActivity.instance.state.addListener(_onActivity);
    _poll();
    _loadSpecs();
    _timer = Timer.periodic(_interval, (_) => _poll());
  }

  Future<void> _loadSpecs() async {
    if (mounted) setState(() => _specsLoading = true);
    try {
      final out = await node.conn.run(specsProbe);
      if (!mounted) return;
      setState(() {
        _specs = parseSpecs(out);
        _specsLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _specsLoading = false); // keep any earlier specs on screen
    }
  }

  void _onActivity() {
    final visible = AppActivity.instance.isVisible;
    if (visible && _paused) {
      _paused = false;
      _poll();
      _timer = Timer.periodic(_interval, (_) => _poll());
    } else if (!visible && !_paused) {
      _paused = true;
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _poll() async {
    if (_busy || !node.conn.isConnected) return;
    _busy = true;
    try {
      final out = await node.conn.run(fullProbe);
      if (!mounted) return;
      final reading = parseFull(out);
      setState(() {
        _snap = buildFull(reading, _prev);
        _prev = reading;
      });
    } catch (_) {
      // transient; keep last snapshot on screen
    } finally {
      _busy = false;
    }
  }

  void _openProcess(ProcRow row) {
    Navigator.of(context).push(blurRoute(
        ProcessView(node: node, pid: row.pid, comm: row.comm, store: store)));
  }

  /// Open the full server desktop (terminal opens automatically) — the
  /// "I've seen the load, now let me actually fix it" path.
  void _goInside() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ServerSession(profile: node.profile, store: store),
    ));
  }

  /// Two-step, clearly-labelled kill so it can't be fired by accident: a small
  /// separate icon opens this dialog, which defaults to Cancel and needs an
  /// explicit SIGTERM/SIGKILL choice.
  Future<void> _confirmKill(ProcRow row) async {
    if (!allowMutation(context)) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Kill this process?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(row.comm.isEmpty ? 'pid ${row.pid}' : row.comm,
                style: T.bodyInk.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('pid ${row.pid} · ${row.user} · on ${node.profile.label}',
                style: T.mono.copyWith(fontSize: 12, color: T.inkDim)),
            const SizedBox(height: 12),
            Text(
              'This stops the process on the live server. SIGTERM asks it to '
              'exit cleanly; SIGKILL forces it immediately. This cannot be undone.',
              style: T.body.copyWith(fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'TERM'),
              child: Text('SIGTERM',
                  style: T.body.copyWith(color: T.amber))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: T.danger),
            onPressed: () => Navigator.pop(ctx, 'KILL'),
            child: const Text('SIGKILL'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    var ok = true;
    try {
      await node.conn.run(killCommand(row.pid, force: choice == 'KILL'));
    } catch (_) {
      ok = false;
    }
    OpsAudit.instance.record('kill', node.profile.label,
        detail: 'pid ${row.pid} ${row.comm} (SIG$choice)', ok: ok);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      duration: const Duration(seconds: 2),
      backgroundColor: T.surfaceRaised,
      content: Text('Sent SIG$choice to pid ${row.pid}',
          style: const TextStyle(color: T.ink, fontSize: 13)),
    ));
    _poll();
  }

  @override
  void dispose() {
    AppActivity.instance.state.removeListener(_onActivity);
    AppActivity.instance.release();
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg.withValues(alpha: 0.92),
      body: LiquidBackdrop(
        child: SafeArea(
          child: Column(
            children: [
              _header(),
              Expanded(child: _content()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    final p = node.profile;
    final c = Color(p.color);
    final s = _snap;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 24, 12),
      child: Row(children: [
        IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded, color: T.inkDim),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        Hero(
          tag: 'fleet-glyph-${p.id}',
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              color: c.withValues(alpha: 0.16),
            ),
            child: Icon(Icons.dns_rounded, size: 18, color: c),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(p.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.bodyInk
                      .copyWith(fontSize: 20, fontWeight: FontWeight.w800)),
              Text(p.target,
                  style: T.mono.copyWith(fontSize: 11, color: T.inkFaint)),
            ],
          ),
        ),
        _summaryStat('CPU',
            s?.overallCpu == null ? '—' : '${s!.overallCpu!.round()}%',
            loadColor(s?.overallCpu),
            infoKey: 'cpu'),
        const SizedBox(width: 18),
        _summaryStat('LOAD', s?.load1?.toStringAsFixed(2) ?? '—', T.ink,
            infoKey: 'load'),
        const SizedBox(width: 18),
        _summaryStat('UP', fmtUptime(s?.uptimeSeconds), T.ink,
            infoKey: 'uptime'),
        const SizedBox(width: 20),
        FilledButton.icon(
          onPressed: _goInside,
          icon: const Icon(Icons.login_rounded, size: 16),
          label: const Text('Go inside'),
          style: FilledButton.styleFrom(
            backgroundColor: T.signal,
            foregroundColor: T.bg,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            textStyle:
                const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
        ),
      ]),
    );
  }

  Widget _summaryStat(String label, String value, Color color,
      {String? infoKey}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
      InfoLabel(label, infoKey: infoKey),
      const SizedBox(height: 2),
      Text(value,
          style: TextStyle(
              fontSize: 18, fontWeight: FontWeight.w800, color: color)),
    ]);
  }

  Widget _content() {
    final s = _snap;
    if (s == null) {
      return const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(color: T.signal, strokeWidth: 2),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 32),
      children: [
        _specsCard(),
        const SizedBox(height: 12),
        _coresCard(s),
        if (MetricsHistory.instance.cpu(node.profile.id).length >= 3) ...[
          const SizedBox(height: 12),
          _trendCard(),
        ],
        const SizedBox(height: 12),
        _memCard(s),
        if (s.nets.isNotEmpty) ...[
          const SizedBox(height: 12),
          _netCard(s),
        ],
        if (s.disks.isNotEmpty) ...[
          const SizedBox(height: 12),
          _disksCard(s),
        ],
        const SizedBox(height: 12),
        _procTable(s),
      ],
    );
  }

  /// Static hardware/OS facts (model, CPU, RAM, disks, GPU, network, power).
  Widget _specsCard() {
    final sp = _specs;
    final Widget body;
    if (sp == null && _specsLoading) {
      body = Row(children: [
        const SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(color: T.signal, strokeWidth: 2),
        ),
        const SizedBox(width: 10),
        Text('Reading hardware…',
            style: T.body.copyWith(fontSize: 12, color: T.inkFaint)),
      ]);
    } else if (sp == null || sp.isEmpty) {
      body = Text("Couldn't read hardware specs from this server.",
          style: T.body.copyWith(fontSize: 12, color: T.inkFaint));
    } else {
      body = Wrap(spacing: 32, runSpacing: 18, children: [
        for (final sec in sp.sections)
          SizedBox(
            width: 320,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(sec.title.toUpperCase(),
                  style: T.mono.copyWith(
                      fontSize: 10, letterSpacing: 1.2, color: T.inkFaint)),
              const SizedBox(height: 6),
              for (final r in sec.rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 104,
                          child: Text(r.label,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: T.body
                                  .copyWith(fontSize: 12, color: T.inkFaint)),
                        ),
                        Expanded(
                          child: SelectableText(r.value,
                              style: T.bodyInk.copyWith(fontSize: 12.5)),
                        ),
                      ]),
                ),
            ]),
          ),
      ]);
    }
    return _panel(
      'SPECS',
      body,
      trailing: IconButton(
        tooltip: 'Re-read specs',
        iconSize: 16,
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.refresh_rounded, color: T.inkDim),
        onPressed: _specsLoading ? null : _loadSpecs,
      ),
    );
  }

  Widget _panel(String title, Widget child, {Widget? trailing, String? infoKey}) {
    return LiquidGlass(
      radius: 16,
      blur: 18,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          InfoLabel(title, infoKey: infoKey, fontSize: 11, color: T.inkDim),
          const Spacer(),
          if (trailing != null) trailing,
        ]),
        const SizedBox(height: 12),
        child,
      ]),
    );
  }

  Widget _inlineStat(String label, String value, Color color,
      {String? infoKey}) {
    return Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InfoLabel(label, infoKey: infoKey),
        const SizedBox(height: 3),
        Text(value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: T.bodyInk.copyWith(fontSize: 13, color: color)),
      ]),
    );
  }

  Widget _trendCard() {
    final cpu = MetricsHistory.instance.cpu(node.profile.id);
    return _panel(
      'CPU trend · last ${cpu.length} samples',
      Sparkline(values: cpu, color: T.signal, max: 100, height: 48),
      infoKey: 'cpu',
    );
  }

  Widget _coresCard(FullSnapshot s) {
    return _panel(
      'CPU · ${s.cores.length} cores',
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final c in s.cores)
              SizedBox(
                width: 72,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Text('c${c.index}',
                          style: T.label
                              .copyWith(fontSize: 9, color: T.inkFaint)),
                      const Spacer(),
                      Text('${c.percent.round()}%',
                          style: T.bodyInk.copyWith(
                              fontSize: 10, color: loadColor(c.percent))),
                    ]),
                    const SizedBox(height: 4),
                    StatBar(
                        percent: c.percent,
                        color: loadColor(c.percent),
                        height: 5),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Row(children: [
          _inlineStat(
              'Overall',
              s.overallCpu == null ? '—' : '${s.overallCpu!.round()}%',
              loadColor(s.overallCpu),
              infoKey: 'cpu'),
          _inlineStat(
              'Load',
              '${s.load1?.toStringAsFixed(2) ?? '—'}  ${s.load5?.toStringAsFixed(2) ?? '—'}  ${s.load15?.toStringAsFixed(2) ?? '—'}',
              T.ink,
              infoKey: 'load'),
          _inlineStat('Procs', '${s.procCount ?? '—'}', T.ink,
              infoKey: 'procs'),
          _inlineStat('Threads', '${s.threadCount ?? '—'}', T.ink,
              infoKey: 'threads'),
        ]),
      ]),
      infoKey: 'cores',
    );
  }

  Widget _barRow(String label, double? pct, Color color, String detail,
      {String? infoKey}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        SizedBox(
            width: 60,
            child: InfoLabel(label,
                infoKey: infoKey, fontSize: 11, color: T.inkDim)),
        Expanded(child: StatBar(percent: pct, color: color, height: 8)),
        const SizedBox(width: 10),
        Text(pct == null ? '—' : '${pct.round()}%',
            style: T.bodyInk.copyWith(fontSize: 12)),
      ]),
      if (detail.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(left: 60, top: 3),
          child: Text(detail,
              style: T.body.copyWith(fontSize: 11, color: T.inkFaint)),
        ),
    ]);
  }

  Widget _memCard(FullSnapshot s) {
    return _panel(
      'Memory',
      Column(children: [
        _barRow(
            'RAM',
            s.memPercent,
            const Color(0xFF5B8CFF),
            (s.memUsedKb != null && s.memTotalKb != null)
                ? '${fmtKb(s.memUsedKb!)} / ${fmtKb(s.memTotalKb!)}'
                : '',
            infoKey: 'ram'),
        if (s.swapTotalKb != null && s.swapTotalKb! > 0) ...[
          const SizedBox(height: 12),
          _barRow(
              'Swap',
              s.swapPercent,
              const Color(0xFF9B62E8),
              (s.swapUsedKb != null && s.swapTotalKb != null)
                  ? '${fmtKb(s.swapUsedKb!)} / ${fmtKb(s.swapTotalKb!)}'
                  : '',
              infoKey: 'swap'),
        ],
        const SizedBox(height: 14),
        Row(children: [
          _inlineStat('Cached', s.cachedKb != null ? fmtKb(s.cachedKb!) : '—',
              T.inkDim,
              infoKey: 'cached'),
          _inlineStat('Buffers',
              s.buffersKb != null ? fmtKb(s.buffersKb!) : '—', T.inkDim,
              infoKey: 'buffers'),
          _inlineStat(
              'Free', s.memFreeKb != null ? fmtKb(s.memFreeKb!) : '—', T.inkDim,
              infoKey: 'free'),
          _inlineStat('Shmem', s.shmemKb != null ? fmtKb(s.shmemKb!) : '—',
              T.inkDim,
              infoKey: 'shmem'),
        ]),
      ]),
      infoKey: 'ram',
    );
  }

  Widget _netCard(FullSnapshot s) {
    return _panel(
      'Network',
      Column(children: [
        for (final n in s.nets)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              SizedBox(
                  width: 84,
                  child: Text(n.iface,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: T.mono.copyWith(fontSize: 12, color: T.inkDim))),
              Expanded(
                child: Text('↓ ${fmtRate(n.rxPerSec)}',
                    style: T.bodyInk.copyWith(fontSize: 12, color: T.signal)),
              ),
              Expanded(
                child: Text('↑ ${fmtRate(n.txPerSec)}',
                    style: T.bodyInk
                        .copyWith(fontSize: 12, color: const Color(0xFF5B8CFF))),
              ),
            ]),
          ),
      ]),
    );
  }

  Widget _disksCard(FullSnapshot s) {
    return _panel(
      'Disks',
      Column(children: [
        for (final d in s.disks)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text(d.mount,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: T.bodyInk.copyWith(fontSize: 12)),
                ),
                Text('${fmtKb(d.usedKb)} / ${fmtKb(d.sizeKb)}',
                    style: T.body.copyWith(fontSize: 11, color: T.inkFaint)),
                const SizedBox(width: 8),
                Text('${d.usePercent}%',
                    style: T.bodyInk.copyWith(
                        fontSize: 12,
                        color: loadColor(d.usePercent.toDouble()))),
              ]),
              const SizedBox(height: 4),
              StatBar(
                  percent: d.usePercent.toDouble(),
                  color: loadColor(d.usePercent.toDouble()),
                  height: 5),
            ]),
          ),
      ]),
    );
  }

  Widget _procTable(FullSnapshot s) {
    final rows = s.sorted(_sort);
    return _panel(
      'Processes · ${s.procCount ?? rows.length}',
      Column(children: [
        _procHeader(),
        const Divider(height: 14, color: T.line),
        for (final r in rows.take(120)) _procRow(r),
      ]),
      trailing: _sortChips(),
      infoKey: 'procs',
    );
  }

  Widget _sortChips() {
    Widget chip(String label, ProcSort v) {
      final on = _sort == v;
      return GestureDetector(
        onTap: () => setState(() => _sort = v),
        child: Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: on ? T.signal.withValues(alpha: 0.16) : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                  color: on ? T.signal.withValues(alpha: 0.6) : T.line),
            ),
            child: Text(label,
                style: T.label.copyWith(
                    fontSize: 9, color: on ? T.signal : T.inkDim)),
          ),
        ),
      );
    }

    return Row(mainAxisSize: MainAxisSize.min, children: [
      chip('CPU', ProcSort.cpu),
      chip('MEM', ProcSort.mem),
      chip('RSS', ProcSort.rss),
      chip('PID', ProcSort.pid),
    ]);
  }

  Widget _procHeader() {
    Widget h(String t, double w, {bool expand = false, String? infoKey}) {
      final label = InfoLabel(t, infoKey: infoKey);
      return expand ? Expanded(child: label) : SizedBox(width: w, child: label);
    }

    return Row(children: [
      h('PID', 52),
      h('USER', 78),
      h('CPU%', 46, infoKey: 'proc_cpu'),
      h('MEM%', 46, infoKey: 'proc_mem'),
      h('RSS', 64, infoKey: 'rss'),
      h('COMMAND', 0, expand: true),
      const SizedBox(width: 52),
    ]);
  }

  Widget _procRow(ProcRow r) {
    return InkWell(
      onTap: () => _openProcess(r),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
        child: Row(children: [
          SizedBox(
              width: 52,
              child: Text('${r.pid}',
                  style: T.mono.copyWith(fontSize: 11, color: T.inkDim))),
          SizedBox(
              width: 78,
              child: Text(r.user,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.body.copyWith(fontSize: 11, color: T.inkDim))),
          SizedBox(
              width: 46,
              child: Text(r.cpu.toStringAsFixed(1),
                  style: T.bodyInk.copyWith(
                      fontSize: 11,
                      color: loadColor(r.cpu > 100 ? 100 : r.cpu)))),
          SizedBox(
              width: 46,
              child: Text(r.mem.toStringAsFixed(1),
                  style: T.bodyInk.copyWith(fontSize: 11))),
          SizedBox(
              width: 64,
              child: Text(fmtKb(r.rssKb),
                  style: T.body.copyWith(fontSize: 11, color: T.inkFaint))),
          Expanded(
            child: Text(r.comm,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: T.bodyInk.copyWith(fontSize: 11)),
          ),
          SizedBox(
            width: 30,
            child: IconButton(
              tooltip: 'Kill process…',
              iconSize: 15,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              color: T.inkFaint,
              hoverColor: T.danger.withValues(alpha: 0.14),
              onPressed: () => _confirmKill(r),
              icon: const Icon(Icons.power_settings_new_rounded),
            ),
          ),
          const SizedBox(width: 6),
          const Icon(Icons.chevron_right_rounded, size: 14, color: T.inkFaint),
        ]),
      ),
    );
  }
}
