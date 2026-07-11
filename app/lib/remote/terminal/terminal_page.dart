import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../../core/protocol.dart';
import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import '../remote_engine.dart';

/// Live terminal over the reliable `terminal` data channel: either a fresh
/// shell on the host, or attached to an existing (agent) session by id.
class TerminalPage extends StatefulWidget {
  const TerminalPage({super.key, required this.engine, this.attachTo});

  final RemoteEngine engine;

  /// Existing host session id to attach to; null = spawn a new shell.
  final String? attachTo;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  late final Terminal terminal;
  late final String sessionId;
  bool spawned = false;

  @override
  void initState() {
    super.initState();
    terminal = Terminal(maxLines: 10000);
    sessionId = widget.attachTo ??
        'shell-${DateTime.now().millisecondsSinceEpoch}';
    _wire();
  }

  Future<void> _wire() async {
    final peer = widget.engine.peer;
    if (peer == null) return;

    peer.on(Channels.terminal).listen((msg) {
      if (msg['sid'] != sessionId) return;
      switch (msg['t']) {
        case 'data':
          terminal.write(utf8.decode(base64Decode(msg['b'] as String),
              allowMalformed: true));
        case 'exit':
          terminal.write('\r\n[process exited: ${msg['code']}]\r\n');
      }
    });

    // Local keystrokes -> host PTY.
    terminal.onOutput = (data) {
      peer.send(Channels.terminal,
          TerminalMsg.data(sessionId, base64Encode(utf8.encode(data))));
    };
    terminal.onResize = (cols, rows, _, __) {
      peer.send(Channels.terminal, TerminalMsg.resize(sessionId, cols, rows));
    };

    await peer.ready(Channels.terminal);
    if (widget.attachTo != null) {
      peer.send(Channels.terminal, TerminalMsg.attach(sessionId));
      widget.engine.subscribeTail(sessionId);
    } else {
      peer.send(
        Channels.terminal,
        TerminalMsg.spawn(sessionId,
            cols: terminal.viewWidth, rows: terminal.viewHeight),
      );
      spawned = true;
    }
  }

  @override
  void dispose() {
    final peer = widget.engine.peer;
    if (peer != null) {
      if (spawned) {
        peer.send(Channels.terminal, TerminalMsg.kill(sessionId));
      } else {
        peer.send(Channels.terminal, TerminalMsg.detach(sessionId));
        widget.engine.unsubscribeTail(sessionId);
      }
    }
    super.dispose();
  }

  /// Sessions sheet: live Tether agents (join), AI CLIs running outside
  /// Tether (relaunch — their live I/O can't be hijacked on macOS), and
  /// exited sessions (restart in their old cwd).
  void _showSessions() {
    final engine = widget.engine;
    engine.scanExternalAgents(); // refresh
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => AnimatedBuilder(
        animation: engine,
        builder: (_, __) {
          final live = engine.agentSessions.values
              .where((s) =>
                  s.status != AgentStatus.exited &&
                  s.id != widget.attachTo)
              .toList();
          final exited = engine.agentSessions.values
              .where((s) => s.status == AgentStatus.exited)
              .toList();
          final external = engine.externalAgents;
          return LiquidGlass(
            radius: 26,
            blur: 30,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text('START OR RESUME', style: T.label),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      _quickChip('New Claude', () {
                        Navigator.pop(ctx);
                        engine.launchAgent('claude');
                        _openFreshAfterLaunch(engine);
                      }),
                      _quickChip('Resume Claude', () {
                        Navigator.pop(ctx);
                        engine.launchAgent('claude --continue');
                        _openFreshAfterLaunch(engine);
                      }),
                      _quickChip('New Codex', () {
                        Navigator.pop(ctx);
                        engine.launchAgent('codex');
                        _openFreshAfterLaunch(engine);
                      }),
                    ]),
                    const SizedBox(height: 16),
                    if (live.isNotEmpty) ...[
                      const Text('LIVE IN TETHER', style: T.label),
                      const SizedBox(height: 8),
                      for (final s in live)
                        _sessionRow(
                          icon: Icons.smart_toy_rounded,
                          title: s.title,
                          sub: s.command,
                          action: 'JOIN',
                          onTap: () {
                            Navigator.pop(ctx);
                            Navigator.pushReplacement(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => TerminalPage(
                                        engine: engine, attachTo: s.id)));
                          },
                        ),
                      const SizedBox(height: 16),
                    ],
                    const Text('RUNNING OUTSIDE TETHER', style: T.label),
                    const SizedBox(height: 4),
                    Text(
                      external.isEmpty
                          ? 'No claude/codex/aider sessions found outside Tether.'
                          : "Started in another terminal — can't hijack their I/O, but relaunch gives a joinable copy.",
                      style: const TextStyle(color: T.inkFaint, fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    for (final e in external)
                      _sessionRow(
                        icon: Icons.terminal_rounded,
                        title: e['name'] as String? ?? '?',
                        sub: (e['cwd'] as String?) ?? 'unknown folder',
                        action: 'RESUME HERE',
                        onTap: () {
                          Navigator.pop(ctx);
                          // Resume in the SAME folder the external session runs
                          // in, so it picks up that project's context.
                          final name = e['name'] as String;
                          final resumable = name == 'claude' || name == 'codex';
                          engine.launchAgent(
                              resumable ? '$name --continue' : name,
                              cwd: e['cwd'] as String?);
                          _openFreshAfterLaunch(engine);
                        },
                      ),
                    if (exited.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const Text('STALE · EXITED', style: T.label),
                      const SizedBox(height: 8),
                      for (final s in exited)
                        _sessionRow(
                          icon: Icons.replay_rounded,
                          title: s.title,
                          sub: s.command,
                          action: 'RESTART',
                          onTap: () {
                            Navigator.pop(ctx);
                            engine.restartAgent(s.id);
                          },
                        ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _quickChip(String label, VoidCallback onTap) => LiquidGlass(
        radius: 14,
        blur: 12,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Text(label,
            style: T.bodyInk.copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
      );

  Widget _sessionRow({
    required IconData icon,
    required String title,
    required String sub,
    required String action,
    required VoidCallback onTap,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: LiquidGlass(
          radius: 14,
          blur: 12,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Row(
            children: [
              Icon(icon, color: T.signal, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: T.bodyInk.copyWith(fontSize: 14)),
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: T.inkFaint,
                            fontSize: 11,
                            fontFamily: 'monospace')),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(action, style: T.label.copyWith(color: T.signal)),
            ],
          ),
        ),
      );

  /// After relaunching an external agent, hop to a fresh terminal showing the
  /// newest Tether session once the host reports it.
  void _openFreshAfterLaunch(RemoteEngine engine) {
    // The host will add a new agent session; give it a moment, then attach to
    // the most recent one.
    Future.delayed(const Duration(milliseconds: 700), () {
      if (!mounted) return;
      final newest = engine.agentSessions.values
          .where((s) => s.status != AgentStatus.exited)
          .fold<AgentSessionInfo?>(null, (a, b) => a == null ? b : b);
      if (newest != null) {
        Navigator.pushReplacement(
            context,
            MaterialPageRoute(
                builder: (_) =>
                    TerminalPage(engine: engine, attachTo: newest.id)));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.attachTo != null
            ? (widget.engine.agentSessions[widget.attachTo]?.title ?? 'session')
            : 'Terminal'),
        actions: [
          IconButton(
            tooltip: 'Sessions',
            icon: const Icon(Icons.dashboard_customize_rounded),
            onPressed: _showSessions,
          ),
        ],
      ),
      body: SafeArea(
        child: TerminalView(
          terminal,
          autofocus: true,
          backgroundOpacity: 1,
        ),
      ),
    );
  }
}
