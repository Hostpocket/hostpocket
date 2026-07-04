import 'package:flutter/material.dart';

import '../../core/protocol.dart';
import '../remote_engine.dart';
import '../terminal/terminal_page.dart';
import '../viewer/screen_viewer.dart';

/// THE hero screen: your agents, live, steerable with one thumb.
/// Desktop mirror is deliberately a secondary action in the app bar.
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

  @override
  void dispose() {
    engine.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _launchAgent() async {
    final controller = TextEditingController(text: 'claude');
    final cmd = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Launch agent on host'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Command'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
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
    final sessions = engine.agentSessions.values.toList()
      ..sort((a, b) {
        // Needs-attention first, then running, then the rest.
        int rank(AgentStatus s) => switch (s) {
              AgentStatus.waitingForApproval => 0,
              AgentStatus.errored => 1,
              AgentStatus.running => 2,
              AgentStatus.idle => 3,
              AgentStatus.exited => 4,
            };
        return rank(a.status).compareTo(rank(b.status));
      });

    return Scaffold(
      appBar: AppBar(
        title: const Text('Agents'),
        actions: [
          if (engine.lastRtt != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text('${engine.lastRtt!.inMilliseconds} ms',
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            ),
          IconButton(
            tooltip: 'Remote desktop',
            icon: const Icon(Icons.desktop_windows_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => ScreenViewer(engine: engine)),
            ),
          ),
          IconButton(
            tooltip: 'New terminal',
            icon: const Icon(Icons.terminal),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => TerminalPage(engine: engine)),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _launchAgent,
        icon: const Icon(Icons.rocket_launch_outlined),
        label: const Text('Launch agent'),
      ),
      body: sessions.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.smart_toy_outlined, size: 64),
                  const SizedBox(height: 12),
                  Text('No agent sessions yet',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  const Text('Launch one here, or start claude/codex on your computer\nthrough a Tether terminal.',
                      textAlign: TextAlign.center),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              itemCount: sessions.length,
              itemBuilder: (_, i) => _AgentCard(
                session: sessions[i],
                engine: engine,
              ),
            ),
    );
  }
}

class _AgentCard extends StatelessWidget {
  const _AgentCard({required this.session, required this.engine});

  final AgentSessionInfo session;
  final RemoteEngine engine;

  (Color, IconData, String) _statusStyle(BuildContext context) =>
      switch (session.status) {
        AgentStatus.running => (Colors.greenAccent, Icons.play_arrow, 'running'),
        AgentStatus.waitingForApproval => (
            Colors.amber,
            Icons.pan_tool_outlined,
            'needs approval'
          ),
        AgentStatus.idle => (Colors.blueGrey, Icons.pause, 'idle'),
        AgentStatus.errored => (Colors.redAccent, Icons.error_outline, 'error'),
        AgentStatus.exited => (Colors.grey, Icons.stop, 'exited'),
      };

  @override
  Widget build(BuildContext context) {
    final (color, icon, label) = _statusStyle(context);
    final needsApproval = session.status == AgentStatus.waitingForApproval;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: needsApproval
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: color, width: 1.5))
          : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => TerminalPage(engine: engine, attachTo: session.id),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(session.title,
                        style: Theme.of(context).textTheme.titleMedium),
                  ),
                  Chip(
                    label: Text(label),
                    visualDensity: VisualDensity.compact,
                    side: BorderSide(color: color.withValues(alpha: 0.6)),
                  ),
                ],
              ),
              Text(session.command,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(fontFamily: 'monospace')),
              if (needsApproval && session.pendingPrompt != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    session.pendingPrompt!,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    FilledButton.icon(
                      icon: const Icon(Icons.check),
                      label: const Text('Approve'),
                      onPressed: () => engine.approve(session.id),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () => engine.deny(session.id),
                      child: const Text('Deny'),
                    ),
                  ],
                ),
              ] else ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    if (session.status == AgentStatus.running)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.stop, size: 16),
                        label: const Text('Interrupt'),
                        onPressed: () => engine.interrupt(session.id),
                      ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Quick reply',
                      icon: const Icon(Icons.reply),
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
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
            left: 16, right: 16, top: 16),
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
              icon: const Icon(Icons.send),
              onPressed: () => Navigator.pop(ctx, controller.text),
            ),
          ],
        ),
      ),
    );
    if (text != null && text.isNotEmpty) engine.reply(session.id, text);
  }
}
