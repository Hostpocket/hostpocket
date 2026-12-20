import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/protocol.dart';
import '../../ui/liquid_glass.dart';
import '../../features_page.dart';
import '../alert_banner.dart' show agentsPage;
import '../../ui/readable_text.dart';
import '../../ui/tether_style.dart';
import '../board/agent_board_page.dart';
import '../control/control_center_page.dart';
import '../dock/dock_page.dart';
import '../relief/relief_page.dart';
import '../monitor/system_monitor_page.dart';
import '../../core/telemetry.dart';
import '../usage/usage_page.dart';
import '../remote_engine.dart';
import '../terminal/terminal_page.dart';
import '../viewer/screen_viewer.dart';

/// THE hero screen: your agents, live, steerable with one thumb.
/// Desktop mirror is deliberately a secondary action.
class AgentDashboard extends StatefulWidget {
  const AgentDashboard({super.key, required this.engine});

  final RemoteEngine engine;

  @override
  State<AgentDashboard> createState() => _AgentDashboardState();
}

class _AgentDashboardState extends State<AgentDashboard> {
  RemoteEngine get engine => widget.engine;

  @override
  void initState() {
    super.initState();
    engine.addListener(_refresh);
  }

  void _refresh() => setState(() {});

  /// Open a feature screen + log which surface got used (feature ranking).
  void _openFeature(String feature, Widget page) {
    Telemetry.featureOpen(feature);
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }

  @override
  void dispose() {
    engine.removeListener(_refresh);
    // NOT disconnecting here: a route rebuild/replacement must never kill a
    // live session. Old sessions end when a new connect starts (connect())
    // or via the overlay's EXIT.
    super.dispose();
  }

  Future<void> _launchAgent() async {
    final controller = TextEditingController(text: 'claude');
    final cmd = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Launch agent on your computer'),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: T.mono,
          decoration: const InputDecoration(labelText: 'Command'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('Launch')),
        ],
      ),
    );
    if (cmd != null && cmd.trim().isNotEmpty) engine.launchAgent(cmd.trim());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: T.ink,
        foregroundColor: T.bg,
        onPressed: _launchAgent,
        icon: const Icon(Icons.add_rounded),
        label: const Text('LAUNCH AGENT',
            style: TextStyle(letterSpacing: 1.2, fontWeight: FontWeight.w700)),
      ),
      body: LiquidBackdrop(
          child: SafeArea(
        child: Column(
          children: [
            // Drops/reconnects: the app-wide ConnectionOverlay.
            Expanded(child: _content(context)),
          ],
        ),
      )),
    );
  }

  Widget _content(BuildContext context) {
    final sessions = engine.agentSessions.values.toList()
      ..sort((a, b) {
        int rank(AgentStatus s) => switch (s) {
              AgentStatus.waitingForApproval => 0,
              AgentStatus.errored => 1,
              AgentStatus.running => 2,
              AgentStatus.idle => 3,
              AgentStatus.exited => 4,
            };
        return rank(a.status).compareTo(rank(b.status));
      });
    final attention = sessions
        .where((s) => s.status == AgentStatus.waitingForApproval)
        .length;
    final hostName = (engine.hostInfo?['name'] as String?) ?? 'your computer';
    return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 18, 24, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                            child:
                                Text(hostName.toUpperCase(), style: T.label)),
                        _VitalsRow(engine: engine),
                        if (engine.lastRtt != null) ...[
                          const SizedBox(width: 10),
                          Semantics(
                            excludeSemantics: true,
                            label:
                                'Delay ${engine.lastRtt!.inMilliseconds} milliseconds',
                            child: Text('${engine.lastRtt!.inMilliseconds} MS',
                                style: T.label.copyWith(
                                    color: engine.lastRtt!.inMilliseconds < 120
                                        ? T.signal
                                        : T.amber)),
                          ),
                        ],
                      ],
                    ),
                    if (engine.tunnelled) ...[
                      const SizedBox(height: 6),
                      Text(
                          'No direct connection from this network, so it goes '
                          'through our server, still encrypted. The screen '
                          'updates about once a second.',
                          style: T.body.copyWith(fontSize: 13)),
                    ],
                    const SizedBox(height: 10),
                    Text(
                      attention > 0
                          ? 'NEEDS\nYOUR CALL'
                          : (sessions
                                  .any((s) => s.status == AgentStatus.running)
                              ? 'AGENTS\nWORKING'
                              : 'ALL\nQUIET'),
                      style: T.display(context, size: 44),
                    ),
                    const SizedBox(height: 18),
                    GridView.count(
                      // Portrait phone: 4 across (2 rows). Landscape/tablet:
                      // one row — 3 across made each tile ~270pt tall on a
                      // sideways phone and pushed the agents off screen.
                      crossAxisCount:
                          MediaQuery.sizeOf(context).width >= 560 ? 8 : 4,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 0.95,
                      children: [
                        _NavTile(
                          icon: Icons.apps_rounded,
                          label: 'DOCK',
                          onTap: () =>
                              _openFeature('dock', DockPage(engine: engine)),
                        ),
                        _NavTile(
                          icon: Icons.view_column_rounded,
                          label: 'BOARD',
                          accent: attention > 0,
                          onTap: () => _openFeature(
                              'board', AgentBoardPage(engine: engine)),
                        ),
                        _NavTile(
                          icon: Icons.terminal_rounded,
                          label: 'TERMINAL',
                          onTap: () => _openFeature(
                              'terminal', TerminalPage(engine: engine)),
                        ),
                        _NavTile(
                          icon: Icons.desktop_windows_outlined,
                          label: 'SCREEN',
                          onTap: () => _openFeature(
                              'screen', ScreenViewer(engine: engine)),
                        ),
                        _NavTile(
                          icon: Icons.tune_rounded,
                          label: 'CONTROL',
                          onTap: () => _openFeature(
                              'control', ControlCenterPage(engine: engine)),
                        ),
                        _NavTile(
                          icon: Icons.monitor_heart_rounded,
                          label: 'MONITOR',
                          onTap: () => _openFeature(
                              'monitor', SystemMonitorPage(engine: engine)),
                        ),
                        _NavTile(
                          icon: Icons.bolt_rounded,
                          label: 'RELIEF',
                          accent: engine.underPressure,
                          onTap: () => _openFeature(
                              'relief', ReliefPage(engine: engine)),
                        ),
                        _NavTile(
                          icon: Icons.data_usage_rounded,
                          label: 'USAGE',
                          onTap: () =>
                              _openFeature('usage', UsagePage(engine: engine)),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                      if (engine.hostInfo?['aa'] == true)
                        ListenableBuilder(
                          listenable: engine.agents,
                          builder: (context, _) {
                            final n = engine.agents.state.asks.length;
                            return TextButton(
                              style: TextButton.styleFrom(
                                  foregroundColor: n > 0 ? T.amber : T.ink,
                                  minimumSize: const Size(44, 44)),
                              onPressed: () =>
                                  _openFeature('agents', agentsPage(engine)),
                              child: Text(n > 0
                                  ? 'AI agents ($n waiting)'
                                  : 'AI agents'),
                            );
                          },
                        )
                      else
                        const SizedBox.shrink(),
                      TextButton(
                        style: TextButton.styleFrom(
                            foregroundColor: T.inkDim,
                            minimumSize: const Size(44, 44)),
                        onPressed: () => showFeatures(context, engine: engine),
                        child: const Text('All features'),
                      ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (sessions.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 110),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Try first',
                          style: TextStyle(
                              color: T.ink,
                              fontSize: 22,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      FeatureTaster(engine: engine),
                      const SizedBox(height: 20),
                      Text(
                        'Coding agents show up here by themselves. Launch one '
                        'below, or start claude or codex in a terminal on '
                        '$hostName.',
                        style: T.body,
                      ),
                    ],
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(24, 6, 24, 110),
                sliver: SliverList.builder(
                  itemCount: sessions.length,
                  itemBuilder: (_, i) =>
                      _AgentCard(session: sessions[i], engine: engine),
                ),
              ),
      ],
    );
  }
}

/// Compact live-vitals cluster in the dashboard header: battery (+charge/
/// awake state). Grows naturally as more host stats arrive.
class _VitalsRow extends StatelessWidget {
  const _VitalsRow({required this.engine});
  final RemoteEngine engine;

  @override
  Widget build(BuildContext context) {
    final v = engine.vitals;
    if (v == null) return const SizedBox.shrink();
    final children = <Widget>[];

    final batt = v['battery'] as int?;
    if (batt != null) {
      final charging = v['charging'] == true;
      final low = batt <= 20 && !charging;
      children.add(Semantics(
        excludeSemantics: true,
        label: 'Battery $batt percent${charging ? ', charging' : ''}'
            '${low ? ', low' : ''}',
        child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(
          charging
              ? Icons.battery_charging_full_rounded
              : (batt >= 90
                  ? Icons.battery_full_rounded
                  : batt >= 30
                      ? Icons.battery_5_bar_rounded
                      : Icons.battery_2_bar_rounded),
          size: 15,
          color: low ? T.danger : (charging ? T.signal : T.inkDim),
        ),
        const SizedBox(width: 3),
        Text('$batt%',
            style: T.label.copyWith(
                color: low ? T.danger : (charging ? T.signal : T.inkDim))),
      ])));
    }

    final cpu = v['cpu'] as int?;
    if (cpu != null) {
      children.add(Semantics(
          excludeSemantics: true,
          label: 'CPU $cpu percent',
          child: Text('CPU $cpu%',
              style: T.label.copyWith(color: cpu >= 85 ? T.amber : T.inkDim))));
    }

    final ramU = v['ramUsed'] as int?;
    final ramT = v['ramTotal'] as int?;
    if (ramU != null && ramT != null && ramT > 0) {
      final pct = (ramU * 100 / ramT).round();
      children.add(Semantics(
          excludeSemantics: true,
          label: 'Memory $pct percent',
          child: Text('RAM $pct%',
              style: T.label.copyWith(color: pct >= 90 ? T.amber : T.inkDim))));
    }

    final thermal = v['thermal'] as String?;
    if (thermal == 'throttling' || thermal == 'hot') {
      children.add(Semantics(
          label: thermal == 'hot'
              ? 'The computer is very hot'
              : 'The computer is hot and slowing down',
          excludeSemantics: true,
          child: Icon(Icons.local_fire_department_rounded,
              size: 14, color: thermal == 'hot' ? T.danger : T.amber)));
    }

    if (v['awake'] == true) {
      children.add(Semantics(
          label: 'Keep awake is on',
          excludeSemantics: true,
          child: const Icon(Icons.coffee_rounded, size: 14, color: T.signal)));
    }

    if (children.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          children[i],
        ],
      ],
    );
  }
}

/// Bigger square nav card — replaces the cramped horizontal chip strip so the
/// destinations don't run off the side of the screen as they grow.
class _NavTile extends StatelessWidget {
  const _NavTile(
      {required this.icon,
      required this.label,
      required this.onTap,
      this.accent = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: accent ? '$title, needs your attention' : title,
      onTap: onTap,
      child: LiquidGlass(
      radius: 16,
      blur: 16,
      tint: accent ? T.amber : null,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 24, color: accent ? T.amber : T.ink),
          const SizedBox(height: 8),
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: T.label.copyWith(
                  color: accent ? T.amber : T.inkDim,
                  fontSize: 10,
                  letterSpacing: 1.1)),
        ],
      ),
    ));
  }

  String get title => label[0] + label.substring(1).toLowerCase();
}


class _AgentCard extends StatelessWidget {
  const _AgentCard({required this.session, required this.engine});

  final AgentSessionInfo session;
  final RemoteEngine engine;

  (Color, String) get _status => switch (session.status) {
        AgentStatus.running => (T.signal, 'RUNNING'),
        AgentStatus.waitingForApproval => (T.amber, 'NEEDS APPROVAL'),
        AgentStatus.idle => (T.inkDim, 'IDLE'),
        AgentStatus.errored => (T.danger, 'ERROR'),
        AgentStatus.exited => (T.inkFaint, 'EXITED'),
      };

  @override
  Widget build(BuildContext context) {
    final (color, label) = _status;
    final needsApproval = session.status == AgentStatus.waitingForApproval;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: T.br,
        border: Border.all(
            color: needsApproval ? color.withValues(alpha: 0.55) : T.line),
      ),
      child: InkWell(
        borderRadius: T.br,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => TerminalPage(engine: engine, attachTo: session.id),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                      child: Text(session.title,
                          style: T.bodyInk.copyWith(
                              fontSize: 16, fontWeight: FontWeight.w600))),
                  Container(
                    width: 7,
                    height: 7,
                    decoration:
                        BoxDecoration(shape: BoxShape.circle, color: color),
                  ),
                  const SizedBox(width: 7),
                  Text(label,
                      style: T.label.copyWith(color: color, fontSize: 10)),
                ],
              ),
              const SizedBox(height: 4),
              Text(session.command,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.mono.copyWith(fontSize: 12, color: T.inkDim)),
              if (needsApproval && session.pendingPrompt != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: T.bg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: T.line),
                  ),
                  child: ReadableText(
                    session.pendingPrompt!,
                    style: T.mono.copyWith(fontSize: 12, height: 1.5),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                    'Approve lets ${session.title} go ahead with this'
                    '${session.cwd != null ? ' in ${session.cwd}' : ''}. '
                    'Deny stops it.',
                    style: T.bodyInk.copyWith(fontSize: 13, height: 1.45)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: () => engine.approve(session.id),
                        child: const Text('APPROVE',
                            style: TextStyle(letterSpacing: 1.2)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => engine.deny(session.id),
                        child: const Text('DENY',
                            style: TextStyle(letterSpacing: 1.2)),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (session.status == AgentStatus.running)
                      OutlinedButton(
                        onPressed: () => engine.interrupt(session.id),
                        child: const Text('INTERRUPT',
                            style:
                                TextStyle(letterSpacing: 1.2, fontSize: 12)),
                      ),
                    const Spacer(),
                    TextButton.icon(
                      icon: const Icon(Icons.reply_rounded,
                          size: 16, color: T.inkDim),
                      label: Text('REPLY',
                          style:
                              T.label.copyWith(color: T.inkDim, fontSize: 10)),
                      onPressed: () => _quickReply(context),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _quickReply(BuildContext context) async {
    final controller = TextEditingController();
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: T.surfaceRaised,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
            left: 16,
            right: 16,
            top: 16),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                autofocus: true,
                decoration:
                    InputDecoration(hintText: 'Reply to ${session.title}…'),
                onSubmitted: (v) => Navigator.pop(ctx, v),
              ),
            ),
            IconButton(
              tooltip: 'Send reply',
              icon: const Icon(Icons.send_rounded),
              onPressed: () => Navigator.pop(ctx, controller.text),
            ),
          ],
        ),
      ),
    );
    if (text != null && text.isNotEmpty) engine.reply(session.id, text);
  }
}
