// Servers module — Tier 3: deep detail for one process, pulled from
// /proc/<pid> only while this screen is open. Full command line, memory, cpu
// time, threads, context switches, I/O and fd count — plus guarded SIGTERM /
// SIGKILL (the only thing here that changes the server).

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

class ProcessView extends StatefulWidget {
  const ProcessView({
    super.key,
    required this.node,
    required this.pid,
    required this.store,
    this.comm = '',
  });
  final FleetNode node;
  final int pid;
  final ServerStore store;
  final String comm;

  @override
  State<ProcessView> createState() => _ProcessViewState();
}

class _ProcessViewState extends State<ProcessView> {
  static const _interval = Duration(seconds: 2);

  ProcDetail? _detail;
  Timer? _timer;
  bool _busy = false;
  bool _paused = false;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    AppActivity.instance.retain();
    AppActivity.instance.state.addListener(_onActivity);
    _poll();
    _timer = Timer.periodic(_interval, (_) => _poll());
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
    if (_busy || !widget.node.conn.isConnected) return;
    _busy = true;
    try {
      final out = await widget.node.conn.run(processProbe(widget.pid));
      if (!mounted) return;
      final trimmed = out.trim();
      // No /proc/<pid> content → the process has exited.
      final gone = !trimmed.contains('STATUS') && !trimmed.contains('STAT');
      setState(() {
        _gone = gone && _detail != null;
        if (!gone) _detail = parseProcDetail(out, widget.pid);
      });
    } catch (_) {
      // transient
    } finally {
      _busy = false;
    }
  }

  Future<void> _kill({required bool force}) async {
    if (!allowMutation(context)) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: Text(force ? 'Force kill (SIGKILL)?' : 'Terminate (SIGTERM)?'),
        content: Text(
          'Send ${force ? 'SIGKILL' : 'SIGTERM'} to pid ${widget.pid}'
          '${widget.comm.isNotEmpty ? ' (${widget.comm})' : ''} on '
          '${widget.node.profile.label}? This changes the server.',
          style: T.body,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: T.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(force ? 'Force kill' : 'Terminate'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    var success = true;
    try {
      await widget.node.conn.run(killCommand(widget.pid, force: force));
    } catch (_) {
      success = false;
    }
    OpsAudit.instance.record('kill', widget.node.profile.label,
        detail: 'pid ${widget.pid} ${widget.comm} '
            '(${force ? 'SIGKILL' : 'SIGTERM'})',
        ok: success);
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        backgroundColor: T.surfaceRaised,
        content: Text(
            'Sent ${force ? 'SIGKILL' : 'SIGTERM'} to pid ${widget.pid}',
            style: const TextStyle(color: T.ink, fontSize: 13)),
      ));
    }
  }

  void _goInside() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          ServerSession(profile: widget.node.profile, store: widget.store),
    ));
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
    final d = _detail;
    return Scaffold(
      backgroundColor: T.bg.withValues(alpha: 0.92),
      body: LiquidBackdrop(
        child: SafeArea(
          child: Column(children: [
            _header(),
            if (_gone) _goneBanner(),
            Expanded(
              child: d == null
                  ? const Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            color: T.signal, strokeWidth: 2),
                      ),
                    )
                  : _content(d),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _header() {
    final d = _detail;
    final title = (d?.comm.isNotEmpty ?? false)
        ? d!.comm
        : (widget.comm.isNotEmpty ? widget.comm : 'pid ${widget.pid}');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
      child: Row(children: [
        IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded, color: T.inkDim),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.bodyInk
                      .copyWith(fontSize: 20, fontWeight: FontWeight.w800)),
              Text('pid ${widget.pid} · ${widget.node.profile.label}',
                  style: T.mono.copyWith(fontSize: 11, color: T.inkFaint)),
            ],
          ),
        ),
        TextButton.icon(
          onPressed: _goInside,
          icon: const Icon(Icons.login_rounded, size: 15, color: T.signal),
          label: Text('Go inside',
              style: T.body.copyWith(fontSize: 12, color: T.signal)),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Terminate (SIGTERM)',
          icon: const Icon(Icons.stop_circle_outlined, color: T.amber),
          onPressed: () => _kill(force: false),
        ),
        IconButton(
          tooltip: 'Force kill (SIGKILL)',
          icon: const Icon(Icons.dangerous_outlined, color: T.danger),
          onPressed: () => _kill(force: true),
        ),
      ]),
    );
  }

  Widget _goneBanner() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: T.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: T.danger.withValues(alpha: 0.4)),
      ),
      child: Row(children: [
        const Icon(Icons.info_outline_rounded, size: 16, color: T.danger),
        const SizedBox(width: 8),
        Expanded(
          child: Text('This process has exited — showing the last snapshot.',
              style: T.body.copyWith(fontSize: 12, color: T.ink)),
        ),
      ]),
    );
  }

  Widget _content(ProcDetail d) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
      children: [
        _panel(
          'Command',
          SelectableText(d.cmdline.isEmpty ? d.comm : d.cmdline,
              style: T.mono.copyWith(fontSize: 12, color: T.ink, height: 1.4)),
        ),
        const SizedBox(height: 12),
        _panel(
          'Process',
          Wrap(spacing: 24, runSpacing: 14, children: [
            _kv('State', d.stateLabel, infoKey: 'state'),
            _kv('PPID', '${d.ppid}', infoKey: 'ppid'),
            _kv('User', d.uid.isEmpty ? '—' : d.uid),
            _kv('Group', d.gid.isEmpty ? '—' : d.gid),
            _kv('Threads', '${d.threads ?? '—'}', infoKey: 'threads'),
            _kv('Nice', '${d.nice ?? '—'}', infoKey: 'nice'),
            _kv('Priority', '${d.priority ?? '—'}', infoKey: 'priority'),
            _kv('Open FDs',
                (d.fdCount != null && d.fdCount! > 0) ? '${d.fdCount}' : '—',
                infoKey: 'fds'),
          ]),
        ),
        const SizedBox(height: 12),
        _panel(
          'Memory',
          Wrap(spacing: 24, runSpacing: 14, children: [
            _kv('RSS (resident)', d.vmRssKb != null ? fmtKb(d.vmRssKb!) : '—',
                infoKey: 'rss'),
            _kv('Virtual', d.vmSizeKb != null ? fmtKb(d.vmSizeKb!) : '—',
                infoKey: 'virtual'),
            _kv('Peak virtual', d.vmPeakKb != null ? fmtKb(d.vmPeakKb!) : '—',
                infoKey: 'peakvirtual'),
          ]),
        ),
        const SizedBox(height: 12),
        _panel(
          'CPU & I/O',
          Wrap(spacing: 24, runSpacing: 14, children: [
            _kv('User CPU',
                d.utime != null ? '${(d.utime! / 100).toStringAsFixed(1)}s' : '—',
                infoKey: 'usercpu'),
            _kv('System CPU',
                d.stime != null ? '${(d.stime! / 100).toStringAsFixed(1)}s' : '—',
                infoKey: 'syscpu'),
            _kv('Read', d.readBytes != null ? fmtBytes(d.readBytes!) : '—',
                infoKey: 'read'),
            _kv('Written', d.writeBytes != null ? fmtBytes(d.writeBytes!) : '—',
                infoKey: 'written'),
            _kv('Ctx switch (vol)', '${d.volCtxt ?? '—'}', infoKey: 'ctxvol'),
            _kv('Ctx switch (invol)', '${d.nonvolCtxt ?? '—'}',
                infoKey: 'ctxinvol'),
          ]),
        ),
      ],
    );
  }

  Widget _kv(String label, String value, {String? infoKey}) {
    return SizedBox(
      width: 156,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InfoLabel(label, infoKey: infoKey),
        const SizedBox(height: 3),
        SelectableText(value, style: T.bodyInk.copyWith(fontSize: 13)),
      ]),
    );
  }

  Widget _panel(String title, Widget child) {
    return LiquidGlass(
      radius: 16,
      blur: 18,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title.toUpperCase(), style: T.label),
        const SizedBox(height: 12),
        child,
      ]),
    );
  }
}
