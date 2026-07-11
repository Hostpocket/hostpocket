import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/protocol.dart';
import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import '../remote_engine.dart';
import '../terminal/terminal_page.dart';

/// Parallel agent board — every agent session at once, grouped into status
/// columns you swipe between: which is working, which needs you, which is
/// idle, which finished. Built for running many agents at the same time.
class AgentBoardPage extends StatefulWidget {
  const AgentBoardPage({super.key, required this.engine});
  final RemoteEngine engine;

  @override
  State<AgentBoardPage> createState() => _AgentBoardPageState();
}

class _Column {
  const _Column(this.title, this.statuses, this.accent);
  final String title;
  final Set<AgentStatus> statuses;
  final Color accent;
}

class _AgentBoardPageState extends State<AgentBoardPage> {
  RemoteEngine get engine => widget.engine;

  static final _columns = <_Column>[
    _Column('NEEDS YOU', {AgentStatus.waitingForApproval}, T.amber),
    _Column('WORKING', {AgentStatus.running}, T.signal),
    _Column('IDLE', {AgentStatus.idle}, T.inkDim),
    _Column('DONE', {AgentStatus.exited, AgentStatus.errored}, T.inkFaint),
  ];

  @override
  void initState() {
    super.initState();
    engine.addListener(_refresh);
    engine.scanExternalAgents(); // find claude/codex running in other terminals
    // Subscribe to tails for every session so cards show live previews.
    for (final s in engine.agentSessions.values) {
      engine.subscribeTail(s.id);
    }
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    for (final s in engine.agentSessions.values) {
      engine.unsubscribeTail(s.id);
    }
    engine.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = engine.agentSessions.values.toList();
    final ext = engine.externalAgents;
    final empty = all.isEmpty && ext.isEmpty;
    return Scaffold(
      backgroundColor: T.bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('AGENT BOARD', style: T.label),
        centerTitle: false,
        actions: [
          IconButton(
            tooltip: 'Rescan',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              HapticFeedback.selectionClick();
              engine.scanExternalAgents();
            },
          ),
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: Text('${all.length + ext.length} AGENTS',
                  style: T.label.copyWith(color: T.inkFaint)),
            ),
          ),
        ],
      ),
      body: LiquidBackdrop(
        child: empty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                          'No agents found.',
                          style: TextStyle(
                              color: T.inkDim, fontSize: 16, height: 1.6)),
                      const SizedBox(height: 8),
                      const Text(
                          'Launch one from the dashboard, or start claude / codex in any terminal on your Mac — it shows up here.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: T.inkFaint, height: 1.6)),
                      const SizedBox(height: 20),
                      TextButton.icon(
                        onPressed: () => engine.scanExternalAgents(),
                        icon: const Icon(Icons.refresh_rounded,
                            color: T.signal, size: 18),
                        label: Text('RESCAN',
                            style: T.label.copyWith(color: T.signal)),
                      ),
                    ],
                  ),
                ),
              )
            : ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                children: [
                  for (final col in _columns)
                    _columnView(col, all
                        .where((s) => col.statuses.contains(s.status))
                        .toList()),
                  if (engine.externalAgents.isNotEmpty) _externalColumn(),
                ],
              ),
      ),
    );
  }

  Widget _columnView(_Column col, List<AgentSessionInfo> items) {
    return Container(
      width: 300,
      margin: const EdgeInsets.only(right: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration:
                      BoxDecoration(shape: BoxShape.circle, color: col.accent),
                ),
                const SizedBox(width: 8),
                Text(col.title, style: T.label.copyWith(color: col.accent)),
                const SizedBox(width: 8),
                Text('${items.length}',
                    style: T.label.copyWith(color: T.inkFaint)),
              ],
            ),
          ),
          Expanded(
            child: items.isEmpty
                ? const SizedBox()
                : ListView(
                    children: [for (final s in items) _card(s, col.accent)],
                  ),
          ),
        ],
      ),
    );
  }

  /// Column for AI CLIs running OUTSIDE Tether (Warp, iTerm, plain Terminal).
  /// macOS won't let us hijack their live I/O, so each offers "Resume here" —
  /// a joinable copy launched in that session's own folder.
  Widget _externalColumn() {
    final ext = engine.externalAgents;
    return Container(
      width: 300,
      margin: const EdgeInsets.only(right: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
            child: Row(children: [
              const Icon(Icons.open_in_new_rounded,
                  size: 14, color: Color(0xFF6F9DFF)),
              const SizedBox(width: 8),
              Text('OUTSIDE TETHER',
                  style: T.label.copyWith(color: const Color(0xFF6F9DFF))),
              const SizedBox(width: 8),
              Text('${ext.length}', style: T.label.copyWith(color: T.inkFaint)),
            ]),
          ),
          Expanded(
            child: ListView(children: [
              for (final e in ext) _externalCard(e),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _externalCard(Map<String, dynamic> e) {
    final name = e['name'] as String? ?? '?';
    final cwd = e['cwd'] as String?;
    final resumable = name == 'claude' || name == 'codex';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LiquidGlass(
        radius: 16,
        blur: 14,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.terminal_rounded,
                  size: 16, color: Color(0xFF6F9DFF)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(name,
                    style: T.bodyInk.copyWith(
                        fontSize: 14, fontWeight: FontWeight.w700)),
              ),
              if (e['pid'] != null)
                Text('pid ${e['pid']}',
                    style: const TextStyle(
                        color: T.inkFaint, fontSize: 10, fontFamily: 'monospace')),
            ]),
            if (cwd != null) ...[
              const SizedBox(height: 4),
              Text(cwd,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: T.inkFaint, fontSize: 11, fontFamily: 'monospace')),
            ],
            const SizedBox(height: 8),
            const Text('Running in another terminal',
                style: TextStyle(color: T.inkDim, fontSize: 11.5)),
            const SizedBox(height: 12),
            _btn(resumable ? 'RESUME HERE' : 'RELAUNCH', const Color(0xFF6F9DFF),
                () {
              HapticFeedback.mediumImpact();
              engine.launchAgent(resumable ? '$name --continue' : name,
                  cwd: cwd);
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text('Resuming $name in Tether…',
                    style: const TextStyle(fontSize: 13)),
                backgroundColor: T.surfaceRaised,
              ));
            }),
          ],
        ),
      ),
    );
  }

  Widget _card(AgentSessionInfo s, Color accent) {
    final tail = engine.agentTails[s.id];
    final needs = s.status == AgentStatus.waitingForApproval;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LiquidGlass(
        radius: 16,
        tint: needs ? T.amber : null,
        padding: const EdgeInsets.all(14),
        onTap: () {
          HapticFeedback.selectionClick();
          Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) =>
                      TerminalPage(engine: engine, attachTo: s.id)));
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: T.bodyInk
                          .copyWith(fontSize: 14, fontWeight: FontWeight.w700)),
                ),
                Container(
                  width: 7,
                  height: 7,
                  decoration:
                      BoxDecoration(shape: BoxShape.circle, color: accent),
                ),
              ],
            ),
            if (s.cwd != null) ...[
              const SizedBox(height: 2),
              Text(s.cwd!.split('/').last,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: T.inkFaint, fontSize: 11, fontFamily: 'monospace')),
            ],
            if (s.pendingPrompt != null) ...[
              const SizedBox(height: 10),
              Text(s.pendingPrompt!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: T.bodyInk.copyWith(fontSize: 12, height: 1.4)),
            ] else if (tail != null && tail.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(8)),
                child: Text(
                  _lastLines(tail, 3),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: T.inkDim,
                      fontSize: 10.5,
                      height: 1.35,
                      fontFamily: 'monospace'),
                ),
              ),
            ],
            if (needs) ...[
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: _btn('APPROVE', T.signal, () {
                    HapticFeedback.mediumImpact();
                    engine.approve(s.id);
                  }),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _btn('DENY', T.danger, () {
                    HapticFeedback.mediumImpact();
                    engine.deny(s.id);
                  }),
                ),
              ]),
            ] else if (s.status == AgentStatus.running) ...[
              const SizedBox(height: 12),
              _btn('INTERRUPT', T.amber, () {
                HapticFeedback.mediumImpact();
                engine.interrupt(s.id);
              }),
            ],
          ],
        ),
      ),
    );
  }

  Widget _btn(String label, Color color, VoidCallback onTap) => Material(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Center(
              child: Text(label,
                  style: T.label.copyWith(color: color, fontSize: 11)),
            ),
          ),
        ),
      );

  String _lastLines(String s, int n) {
    final lines =
        s.split('\n').where((l) => l.trim().isNotEmpty).toList();
    return lines.length <= n ? lines.join('\n') : lines.sublist(lines.length - n).join('\n');
  }
}
