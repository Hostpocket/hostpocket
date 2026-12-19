import '../../session/peer_session.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../../core/file_transfer.dart';
import '../../core/platform_bits.dart' show canPickFiles, pickFile;
import '../../core/protocol.dart';
import '../../core/telemetry.dart';
import '../../core/utf8_stream.dart';
import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import '../files/file_sender.dart';
import '../files/send_strip.dart';
import '../remote_engine.dart';
import 'terminal_keys.dart';

const _anchor = 1024;

/// The part of the host's [replay] that isn't on screen yet, given the last
/// characters shown. Without this every reconnect prints recent commands again
/// and it looks as if they ran twice. All of it when our place isn't in there.
String unseenPart(String seen, String replay) {
  final at = seen.length < _anchor
      ? (replay.startsWith(seen) ? 0 : -1) // short: we saw it from the start
      : replay.lastIndexOf(seen);
  return at < 0 ? replay : replay.substring(at + seen.length);
}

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

  FileSend? _file; // the file being sent, or its result
  Timer? _fileFade;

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

  /// The end of what is on screen, to find our place in the host's replay.
  String _seen = '';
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

    final text = Utf8Stream();
    var replay = reconnect; // the first message repeats what we may have shown
    _rx = peer.on(Channels.terminal).listen((msg) {
      if (msg['sid'] != sessionId) return;
      switch (msg['t']) {
        case 'data':
          var s = text.add(base64Decode(msg['b'] as String));
          if (replay) s = unseenPart(_seen, s);
          replay = false;
          final all = _seen + s;
          _seen = all.length > _anchor
              ? all.substring(all.length - _anchor)
              : all;
          terminal.write(s);
        case 'exit':
          terminal.write('\r\n[process exited: ${msg['code']}]\r\n');
      }
    });

    // Local keystrokes -> host PTY. Always the CURRENT session (never a
    // captured, possibly dead one).
    void send(Map<String, dynamic> m) =>
        widget.engine.peer?.send(Channels.terminal, m);
    terminal.onOutput = (data) {
      // Ctrl armed on the key bar applies to the next thing typed, letter or
      // not. Replies the terminal sends by itself (ESC…) don't use it up.
      final code = _ctrl ? controlCode(data) : null;
      if (_ctrl && !data.startsWith('\x1b') && mounted) {
        setState(() => _ctrl = false);
      }
      // A phone keyboard's return key arrives as a line feed (Ctrl J), which
      // agents read as "new line", not "send".
      if (_touch &&
          data == '\n' &&
          !HardwareKeyboard.instance.isControlPressed) {
        data = '\r';
      }
      send(TerminalMsg.data(
          sessionId, base64Encode(code ?? utf8.encode(data))));
    };
    _sendBytes = (bytes) => send(TerminalMsg.data(sessionId, base64Encode(bytes)));
    terminal.onResize = (cols, rows, _, __) =>
        send(TerminalMsg.resize(sessionId, cols, rows));

    await peer.ready(Channels.terminal);
    if (!identical(peer, _wired)) return;
    if (widget.attachTo != null || spawned) {
      // Existing PTY (agent, or our own shell after a reconnect): attach;
      // the host repaints the screen from its tail. A shell whose first
      // connection died before it was started still has to be started.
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
    _fileFade?.cancel();
    _file?.cancel();
    _file?.dispose();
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
        title: Text(widget.title ??
            widget.engine.agentSessions[widget.attachTo]?.title ??
            'Terminal'),
        actions: [
          if (_canAttach && !_touch)
            IconButton(
              tooltip: 'Send a file',
              icon: const Icon(Icons.attach_file_rounded),
              onPressed: _attach,
            ),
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
                key: _view,
                focusNode: _termFocus,
                autofocus: true,
                // Soft keyboards don't send a delete key event when the hidden
                // input is empty; deleteDetection keeps a sentinel char so the
                // phone's own Backspace reaches the PTY.
                deleteDetection: _touch && !kIsWeb,
                backgroundOpacity: 1,
              ),
            ),
            SendStrip(send: _file, onClose: _closeFile, onRetry: _retryFile),
            if (_touch)
              TerminalKeyBar(
                onBytes: _raw,
                ctrl: _ctrl,
                onCtrl: () => setState(() => _ctrl = !_ctrl),
                keyboardOpen: _keyboardOpen,
                onKeyboard: _toggleKeyboard,
                onAttach: _canAttach ? _attach : null,
              ),
          ],
        ),
      ),
    );
  }

  /// Phones and tablets, in the web app as well as native. A desktop browser
  /// has a real keyboard and doesn't need the extra keys.
  static final bool _touch = defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android;

  // --- send a photo or file -------------------------------------------------

  bool get _canAttach =>
      canPickFiles && widget.engine.hostInfo?['files'] == true;

  Future<void> _attach() async {
    final f = await pickFile(); // straight from the tap: browsers require it
    if (f != null && mounted) _startFile(f);
  }

  void _startFile(PickedFile f) {
    final peer = widget.engine.peer;
    if (peer == null) return;
    _fileFade?.cancel();
    _file?.cancel();
    final old = _file;
    final s = FileSend(f,
        send: (m) => peer.send(Channels.files, m),
        messages: peer.on(Channels.files));
    s.addListener(() => _onFile(s));
    setState(() => _file = s);
    old?.dispose();
    s.start();
  }

  void _onFile(FileSend s) {
    if (!mounted || !identical(s, _file) || s.state == SendState.sending) return;
    if (s.state == SendState.failed) {
      HapticFeedback.heavyImpact();
      return;
    }
    HapticFeedback.lightImpact();
    Telemetry.featureAction('terminal', 'file_sent');
    // Type the path, never Enter: the user decides what to do with it.
    final windows = widget.engine.hostInfo?['os'] == 'windows';
    _sendBytes?.call(
        utf8.encode('${quotePath(s.path!, windows: windows)} '));
    _fileFade = Timer(const Duration(seconds: 3), _closeFile);
  }

  void _closeFile() {
    final s = _file;
    if (s == null || !mounted) return;
    s.cancel();
    setState(() => _file = null);
    s.dispose();
  }

  void _retryFile() {
    final f = _file?.file;
    if (f != null) _startFile(f);
  }

  final _view = GlobalKey<TerminalViewState>();

  /// Asked from the system, not remembered: the keyboard also opens from a tap
  /// on the terminal, closes by swiping it away, and on iPhone never opens by
  /// itself with the page.
  bool get _keyboardOpen => MediaQuery.viewInsetsOf(context).bottom > 0;

  void _toggleKeyboard() {
    if (_keyboardOpen) {
      _termFocus.unfocus();
    } else {
      // The terminal may still have focus with no keyboard. A fresh input
      // connection, inside the tap, is what makes the phone raise it again.
      _view.currentState
        ?..closeKeyboard()
        ..requestKeyboard();
    }
  }

  void _raw(List<int> bytes) {
    if (_ctrl) setState(() => _ctrl = false);
    _sendBytes?.call(bytes);
  }
}
