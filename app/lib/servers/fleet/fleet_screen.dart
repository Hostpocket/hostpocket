// Servers module — Fleet Monitor overview: "htop of all your servers". You
// pick which servers to watch (chips + Select All); each selected server gets a
// live glass card. Tap a card to open its full htop. Polling pauses when the
// window is hidden. Nothing polls until you select something.

import 'package:flutter/material.dart';

import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import '../core/app_activity.dart';
import '../models/server_profile.dart';
import '../models/server_store.dart';
import '../server_session.dart';
import 'fleet_controller.dart';
import 'fleet_node.dart';
import 'fleet_models.dart';
import 'fleet_widgets.dart';
import 'server_scope_view.dart';

class FleetScreen extends StatefulWidget {
  const FleetScreen({super.key, required this.store});
  final ServerStore store;

  @override
  State<FleetScreen> createState() => _FleetScreenState();
}

class _FleetScreenState extends State<FleetScreen> {
  final FleetMonitor _monitor = FleetMonitor();

  @override
  void initState() {
    super.initState();
    _monitor.prompt = _promptSecret;
    _monitor.onHostKey = _promptHostKey;
    AppActivity.instance.retain();
    AppActivity.instance.state.addListener(_onActivity);
  }

  void _onActivity() {
    if (AppActivity.instance.isVisible) {
      _monitor.resumeAll();
    } else {
      _monitor.pauseAll();
    }
  }

  @override
  void dispose() {
    AppActivity.instance.state.removeListener(_onActivity);
    AppActivity.instance.release();
    _monitor.dispose();
    super.dispose();
  }

  void _openServer(FleetNode node) {
    Navigator.of(context)
        .push(blurRoute(ServerScopeView(node: node, store: widget.store)));
  }

  void _goInsideServer(FleetNode node) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          ServerSession(profile: node.profile, store: widget.store),
    ));
  }

  Future<String?> _promptSecret(String label, bool isPassphrase) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: Text(isPassphrase ? 'Key passphrase' : 'Password'),
        content: TextField(
          controller: controller,
          obscureText: true,
          autofocus: true,
          style: T.bodyInk,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('OK')),
        ],
      ),
    );
  }

  Future<bool> _promptHostKey(String type, String fingerprint, bool changed) async {
    if (!changed) return true; // first-time trust is silent for the fleet
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Host key changed!'),
        content: Text(
          'This server is presenting a different key than before. Only continue '
          'if you know why it changed.\n\n$type\n$fingerprint',
          style: T.body.copyWith(color: T.danger),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: T.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Trust anyway'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      body: LiquidBackdrop(
        child: SafeArea(
          child: AnimatedBuilder(
            animation: Listenable.merge([_monitor, widget.store]),
            builder: (context, _) => CustomScrollView(
              slivers: [
                SliverToBoxAdapter(child: _header()),
                SliverToBoxAdapter(child: _chipBar()),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(28, 8, 28, 44),
                  sliver: _grid(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    final n = _monitor.count;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 32, 28, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            IconButton(
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back_rounded, color: T.inkDim),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            const SizedBox(width: 4),
            Text('HOSTPOCKET · FLEET', style: T.label),
            const Spacer(),
            Text(n == 0 ? 'nothing watched' : 'watching $n',
                style: T.label.copyWith(color: n == 0 ? T.inkFaint : T.signal)),
          ]),
          const SizedBox(height: 12),
          Text('Live Fleet', style: T.display(context, size: 40)),
          const SizedBox(height: 8),
          Text(
            'Pick the servers to watch right now. Each shows a live summary; '
            'tap one for its full htop. Only selected servers are polled.',
            style: T.body.copyWith(fontSize: 14),
          ),
        ],
      ),
    );
  }

  Widget _chipBar() {
    final all = widget.store.profiles;
    if (all.isEmpty) return const SizedBox.shrink();
    final allOn = _monitor.count == all.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 6, 28, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            _miniAction(
              allOn ? 'Clear all' : 'Select all',
              allOn ? Icons.remove_done_rounded : Icons.done_all_rounded,
              () => allOn ? _monitor.clear() : _monitor.selectAll(all),
            ),
            if (_monitor.count > 0 && !allOn) ...[
              const SizedBox(width: 6),
              _miniAction('Clear', Icons.close_rounded, _monitor.clear),
            ],
          ]),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final p in all) _chip(p)],
          ),
        ],
      ),
    );
  }

  Widget _chip(ServerProfile p) {
    final on = _monitor.isSelected(p.id);
    final c = Color(p.color);
    return GestureDetector(
      onTap: () => _monitor.toggle(p),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: on ? c.withValues(alpha: 0.16) : T.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
              color: on ? c.withValues(alpha: 0.7) : T.line, width: 1),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(on ? Icons.check_circle_rounded : Icons.circle_outlined,
              size: 14, color: on ? c : T.inkFaint),
          const SizedBox(width: 7),
          Text(p.label,
              style: T.body
                  .copyWith(fontSize: 13, color: on ? T.ink : T.inkDim)),
        ]),
      ),
    );
  }

  Widget _miniAction(String label, IconData icon, VoidCallback onTap) {
    return TextButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 15, color: T.inkDim),
      label: Text(label, style: T.body.copyWith(fontSize: 12, color: T.inkDim)),
      style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6)),
    );
  }

  Widget _grid() {
    final nodes = _monitor.nodes.toList();
    if (nodes.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 70),
          child: Center(
            child: Column(children: [
              const Icon(Icons.monitor_heart_outlined,
                  size: 42, color: T.inkFaint),
              const SizedBox(height: 12),
              Text('Select servers above to start watching', style: T.body),
            ]),
          ),
        ),
      );
    }
    return SliverToBoxAdapter(
      child: Wrap(
        spacing: 16,
        runSpacing: 16,
        children: [
          for (final node in nodes)
            FleetCard(
              node: node,
              onOpen: () => _openServer(node),
              onGoInside: () => _goInsideServer(node),
            ),
        ],
      ),
    );
  }
}


/// A single live server tile on the fleet overview. Listens to its own node so
/// only this card repaints each tick.
class FleetCard extends StatelessWidget {
  const FleetCard({
    super.key,
    required this.node,
    required this.onOpen,
    this.onGoInside,
  });
  final FleetNode node;
  final VoidCallback onOpen;
  final VoidCallback? onGoInside;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: node,
      builder: (context, _) {
        final s = node.latest;
        final cpu = s?.cpuPercent;
        final hist =
            node.history.values.map((e) => e.cpuPercent ?? 0.0).toList();
        return SizedBox(
          width: 340,
          child: LiquidGlass(
            radius: 20,
            blur: 20,
            onTap: onOpen,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _header(context),
                const SizedBox(height: 14),
                _cpuBlock(cpu, hist),
                const SizedBox(height: 12),
                _memBlock(s),
                const SizedBox(height: 12),
                _footRow(s),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _header(BuildContext context) {
    final p = node.profile;
    final c = Color(p.color);
    final (dot, text) = switch (node.state) {
      FleetNodeState.live => (T.signal, 'Live'),
      FleetNodeState.connecting => (T.amber, 'Connecting…'),
      FleetNodeState.reconnecting => (T.amber, 'Reconnecting…'),
      FleetNodeState.failed => (T.danger, 'Unreachable'),
    };
    return Row(children: [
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
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(p.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: T.bodyInk
                    .copyWith(fontSize: 16, fontWeight: FontWeight.w700)),
            Text(p.host,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: T.mono.copyWith(fontSize: 11, color: T.inkFaint)),
          ],
        ),
      ),
      Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(shape: BoxShape.circle, color: dot)),
      const SizedBox(width: 6),
      Text(text, style: T.label.copyWith(fontSize: 9, color: T.inkDim)),
      if (onGoInside != null)
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: IconButton(
            tooltip: 'Go inside (open desktop + terminal)',
            iconSize: 16,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            color: T.inkFaint,
            hoverColor: T.signal.withValues(alpha: 0.14),
            onPressed: onGoInside,
            icon: const Icon(Icons.login_rounded),
          ),
        ),
    ]);
  }

  Widget _cpuBlock(double? cpu, List<double> hist) {
    final color = loadColor(cpu);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text('CPU', style: T.label.copyWith(fontSize: 10)),
        const Spacer(),
        Text(cpu == null ? '—' : '${cpu.round()}%',
            style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                color: color,
                height: 1)),
      ]),
      const SizedBox(height: 6),
      Sparkline(values: hist, color: color, max: 100, height: 30),
    ]);
  }

  Widget _memBlock(FleetSample? s) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text('MEM', style: T.label.copyWith(fontSize: 10)),
        const Spacer(),
        Text(s?.memLabel ?? '—', style: T.bodyInk.copyWith(fontSize: 12)),
        if ((s?.memDetail ?? '').isNotEmpty) ...[
          const SizedBox(width: 6),
          Text(s!.memDetail,
              style: T.body.copyWith(fontSize: 11, color: T.inkFaint)),
        ],
      ]),
      const SizedBox(height: 6),
      StatBar(percent: s?.memPercent, color: const Color(0xFF5B8CFF)),
    ]);
  }

  Widget _footRow(FleetSample? s) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        _stat('LOAD', s?.loadLabel ?? '—'),
        _stat('DOWN', s == null ? '—' : fmtRate(s.rxPerSec)),
        _stat('UP', s == null ? '—' : fmtRate(s.txPerSec)),
        _stat('UPTIME', s?.uptimeLabel ?? '—'),
      ]),
      if ((s?.topProcess ?? '').isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(children: [
            const Icon(Icons.trending_up_rounded, size: 12, color: T.inkFaint),
            const SizedBox(width: 6),
            Expanded(
              child: Text('top · ${s!.topProcess}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.body.copyWith(fontSize: 11, color: T.inkDim)),
            ),
          ]),
        ),
    ]);
  }

  Widget _stat(String label, String value) {
    return Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: T.label.copyWith(fontSize: 9, color: T.inkFaint)),
        const SizedBox(height: 2),
        Text(value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: T.bodyInk.copyWith(fontSize: 12)),
      ]),
    );
  }
}
