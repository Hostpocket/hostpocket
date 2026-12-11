import '../../session/peer_session.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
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
  const TerminalPage(
      {super.key,
      required this.engine,
      this.attachTo,
      this.command,
      this.args = const [],
      this.title});

  final RemoteEngine engine;

  /// Existing host session id to attach to; null = spawn a new shell.
  final String? attachTo;

  /// Spawn this instead of a login shell — e.g. `tmux attach` to join a
  /// shared Claude Code session (closing the page detaches; the session
  /// keeps running on the computer).
  final String? command;
  final List<String> args;
  final String? title;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  late final Terminal terminal;
  late final String sessionId;
  bool spawned = false;

  /// Send raw bytes straight to the host PTY (the key accessory bar uses this
  /// for keys the iOS soft keyboard can't produce: Esc, arrows, Tab, Ctrl-C).
  void Function(List<int> bytes)? _sendBytes;
  bool _ctrl = false; // Ctrl is armed for the next letter
  final _termFocus = FocusNode();
  int _rxBytes = 0; // debug: bytes received from host (proves transport)

  @override
  void initState() {
    super.initState();
    terminal = Terminal(maxLines: 10000);
    sessionId = widget.attachTo ??
        'shell-${DateTime.now().millisecondsSinceEpoch}';
    widget.engine.addListener(_onEngine);
    _wire();
  }

  /// Session the terminal is currently wired to. After a reconnect the
  /// engine has a NEW PeerSession; the old one is dead, so re-wire and
  /// re-attach to the same host PTY (it survives on the computer).
  PeerSession? _wired;
  StreamSubscription? _rx;

  void _onEngine() {
    final p = widget.engine.peer;
    if (p != null &&
        !identical(p, _wired) &&
        widget.engine.phase == RemotePhase.connected) {
      _wire();
    }
  }

  Future<void> _wire() async {
    final peer = widget.engine.peer;
    if (peer == null || identical(peer, _wired)) return;
    final reconnect = _wired != null;
    _wired = peer;
    await _rx?.cancel();

    _rx = peer.on(Channels.terminal).listen((msg) {
      if (msg['sid'] != sessionId) return;
      switch (msg['t']) {
        case 'data':
          final bytes = base64Decode(msg['b'] as String);
          if (mounted) setState(() => _rxBytes += bytes.length);
          terminal.write(utf8.decode(bytes, allowMalformed: true));
        case 'exit':
          terminal.write('\r\n[process exited: ${msg['code']}]\r\n');
      }
    });

    // Local keystrokes -> host PTY. Always the CURRENT session (never a
    // captured, possibly dead one).
    void send(Map<String, dynamic> m) =>
        widget.engine.peer?.send(Channels.terminal, m);
    terminal.onOutput = (data) =>
        send(TerminalMsg.data(sessionId, base64Encode(utf8.encode(data))));
    _sendBytes = (bytes) => send(TerminalMsg.data(sessionId, base64Encode(bytes)));
    terminal.onResize = (cols, rows, _, __) =>
        send(TerminalMsg.resize(sessionId, cols, rows));

    await peer.ready(Channels.terminal);
    if (!identical(peer, _wired)) return;
    if (widget.attachTo != null || reconnect) {
      // Existing PTY (agent, or our own shell after a reconnect): attach;
      // the host repaints the screen from its tail.
      peer.send(Channels.terminal, TerminalMsg.attach(sessionId));
      widget.engine.subscribeTail(sessionId);
      if (reconnect) {
        peer.send(Channels.terminal, TerminalMsg.resize(
            sessionId, terminal.viewWidth, terminal.viewHeight));
      }
    } else {
      peer.send(
        Channels.terminal,
        TerminalMsg.spawn(sessionId,
            command: widget.command,
            args: widget.args,
            cols: terminal.viewWidth,
            rows: terminal.viewHeight),
      );
      spawned = true;
    }
  }

  @override
  void dispose() {
    widget.engine.removeListener(_onEngine);
    _rx?.cancel();
    final peer = widget.engine.peer;
    if (peer != null) {
      if (spawned) {
        peer.send(Channels.terminal, TerminalMsg.kill(sessionId));
      } else {
        peer.send(Channels.terminal, TerminalMsg.detach(sessionId));
        widget.engine.unsubscribeTail(sessionId);
      }
    }
    _termFocus.dispose();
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
                          ? 'No claude/codex/aider sessions found outside Hostpocket.'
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
        title: Text('${widget.attachTo != null ? (widget.engine.agentSessions[widget.attachTo]?.title ?? 'session') : 'Terminal'} · ${_rxBytes}B'),
        actions: [
          IconButton(
            tooltip: 'Sessions',
            icon: const Icon(Icons.dashboard_customize_rounded),
            onPressed: _showSessions,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: TerminalView(
                terminal,
                focusNode: _termFocus,
                autofocus: true,
                // Soft keyboards don't send a delete key event when the hidden
                // input is empty; deleteDetection keeps a sentinel char so the
                // phone's own Backspace reaches the PTY.
                deleteDetection: _touch,
                backgroundOpacity: 1,
              ),
            ),
            _keyBar(),
          ],
        ),
      ),
    );
  }

  /// Key accessory bar — sequences a phone soft-keyboard can't send but a TUI
  /// (claude, vim, menus) needs. Fixed layout: the essentials are ALWAYS
  /// visible (Enter never scrolls off), with a keyboard-hide toggle so you can
  /// scroll history, and Enter given prominent space.
  /// Only touch remotes need the accessory bar; desktop-to-desktop uses a
  /// real keyboard.
  static final bool _touch = !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  Widget _keyBar() {
    if (!_touch) return const SizedBox.shrink();
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF16181D),
        border: Border(top: BorderSide(color: Color(0x22FFFFFF))),
      ),
      padding: const EdgeInsets.fromLTRB(6, 7, 6, 7),
      child: Row(
        children: [
          _iconKey(
              _keyboardOpen
                  ? Icons.keyboard_hide_rounded
                  : Icons.keyboard_rounded,
              _toggleKeyboard),
          _gap,
          // Middle cluster scrolls; the two most-used keys stay pinned right.
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _key('esc', () => _raw([0x1b])),
                _gap,
                _keyToggle('⌃', _ctrl, () => setState(() => _ctrl = !_ctrl)),
                _gap,
                _key('⇥', () => _raw([0x09])),
                _gap,
                _key('↑', () => _raw([0x1b, 0x5b, 0x41])),
                _gap,
                _key('↓', () => _raw([0x1b, 0x5b, 0x42])),
                _gap,
                _key('←', () => _raw([0x1b, 0x5b, 0x44])),
                _gap,
                _key('→', () => _raw([0x1b, 0x5b, 0x43])),
              ],
            ),
          ),
          _gap,
          _key('⌫', () => _raw([0x7f])), // DEL — what a Mac backspace sends
          _gap,
          _key('⏎', () => _raw([0x0d]), accent: true, minWidth: 70),
        ],
      ),
    );
  }

  static const _gap = SizedBox(width: 5);

  bool _keyboardOpen = true;

  void _toggleKeyboard() {
    setState(() => _keyboardOpen = !_keyboardOpen);
    if (_keyboardOpen) {
      _termFocus.requestFocus();
    } else {
      _termFocus.unfocus();
    }
  }

  /// Send bytes; if Ctrl is armed and this is a plain letter, send the control
  /// code instead (Ctrl-C = 0x03 etc), then disarm.
  void _raw(List<int> bytes) {
    HapticFeedback.selectionClick();
    if (_ctrl && bytes.length == 1) {
      final b = bytes.first;
      if (b >= 0x61 && b <= 0x7a) bytes = [b - 0x60]; // ctrl-a..z
      setState(() => _ctrl = false);
    }
    _sendBytes?.call(bytes);
  }

  Widget _key(String label, VoidCallback onTap,
          {bool accent = false, double minWidth = 34}) =>
      Material(
        color: accent ? const Color(0xFF1F4A32) : const Color(0xFF23262C),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            height: 38,
            constraints: BoxConstraints(minWidth: minWidth),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(label,
                style: TextStyle(
                    color: accent ? const Color(0xFF62E88B) : Colors.white70,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace')),
          ),
        ),
      );

  Widget _iconKey(IconData icon, VoidCallback onTap) => Material(
        color: const Color(0xFF23262C),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            height: 38,
            width: 40,
            alignment: Alignment.center,
            child: Icon(icon, color: Colors.white70, size: 20),
          ),
        ),
      );

  Widget _keyToggle(String label, bool on, VoidCallback onTap) => Material(
        color: on ? const Color(0xFF3A2A10) : const Color(0xFF23262C),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            height: 38,
            constraints: const BoxConstraints(minWidth: 34),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(label,
                style: TextStyle(
                    color: on ? const Color(0xFFE8C662) : Colors.white70,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'monospace')),
          ),
        ),
      );
}
