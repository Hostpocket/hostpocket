// Servers module — Terminal app: an xterm view bound to a live dartssh2 shell
// (PTY) on the server. Mirrors Tether's existing remote terminal, but the byte
// pipe is an SSH channel instead of a WebRTC data channel.

import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../../ui/tether_style.dart';
import '../ssh/exec_target.dart';
import '../ssh/ssh_connection.dart';
import 'app_kit.dart';

class TerminalApp extends StatefulWidget {
  const TerminalApp({super.key, required this.connection, this.loginAs});
  final ServerConnection connection;

  /// Optional service user for the one-tap `sudo su - <loginAs>` chip.
  final String? loginAs;

  @override
  State<TerminalApp> createState() => _TerminalAppState();
}

class _TerminalAppState extends State<TerminalApp> {
  final Terminal _terminal = Terminal(maxLines: 10000);
  SSHSession? _session;
  bool _starting = true;
  String? _error;
  bool _ended = false;
  List<ContainerInfo> _containers = const [];

  @override
  void initState() {
    super.initState();
    _start();
    _loadContainers();
  }

  Future<void> _loadContainers() async {
    final list = await widget.connection.listContainers();
    if (mounted) setState(() => _containers = list);
  }

  Future<void> _start() async {
    setState(() {
      _starting = true;
      _error = null;
      _ended = false;
    });
    try {
      final session = await widget.connection
          .shell(cols: _terminal.viewWidth, rows: _terminal.viewHeight);
      _session = session;

      // server -> terminal
      session.stdout.listen(
        (data) => _terminal.write(utf8.decode(data, allowMalformed: true)),
        onDone: _onEnded,
      );
      session.stderr.listen(
        (data) => _terminal.write(utf8.decode(data, allowMalformed: true)),
      );

      // terminal -> server
      _terminal.onOutput = (data) {
        session.write(utf8.encode(data));
      };
      _terminal.onResize = (w, h, pw, ph) {
        session.resizeTerminal(w, h, pw, ph);
      };

      if (mounted) setState(() => _starting = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _starting = false;
          _error = 'Could not open a shell: $e';
        });
      }
    }
  }

  void _onEnded() {
    if (!mounted) return;
    setState(() => _ended = true);
    _terminal.write('\r\n\x1b[2m[session ended]\x1b[0m\r\n');
  }

  /// Inject a command into the live shell (with a trailing newline to run it).
  void _send(String command) {
    final s = _session;
    if (s == null || _ended) return;
    s.write(utf8.encode('$command\n'));
  }

  /// ⌘K / Ctrl+K — clear scrollback + screen (macOS-standard), then nudge the
  /// shell (Ctrl-L) to redraw its prompt.
  void _clear() {
    _terminal.write('\x1b[3J\x1b[H\x1b[2J');
    final s = _session;
    if (s != null && !_ended) s.write(utf8.encode('\x0c'));
  }

  @override
  void dispose() {
    try {
      _session?.close();
    } catch (_) {}
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return AppState(
        icon: Icons.error_outline_rounded,
        title: 'Terminal unavailable',
        subtitle: _error,
        action: OutlinedButton(onPressed: _start, child: const Text('Retry')),
      );
    }
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _clear,
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _clear,
      },
      child: Column(
      children: [
        _snippetBar(),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(
                  color: const Color(0xFF0A0A0D),
                  child: TerminalView(
                    _terminal,
                    theme: _theme,
                    autofocus: true,
                    backgroundOpacity: 0,
                    padding: const EdgeInsets.all(10),
                  ),
                ),
              ),
              if (_starting)
                const Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: T.signal),
                  ),
                ),
              if (_ended)
                Positioned(
                  right: 12,
                  bottom: 12,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('New shell'),
                    onPressed: _start,
                  ),
                ),
            ],
          ),
        ),
      ],
      ),
    );
  }

  /// One-tap dev snippets — the commands a junior dev types every day, sent
  /// straight into the live shell. Faster than SSH-ing and retyping.
  Widget _snippetBar() {
    final loginAs = widget.loginAs;
    final chips = <(String, String)>[
      if (loginAs != null && loginAs.isNotEmpty) ('su - $loginAs', 'sudo su - $loginAs'),
      ('pm2 ls', 'pm2 ls'),
      ('pm2 logs', 'pm2 logs --lines 50'),
      ('git status', 'git status'),
      ('git fetch', 'git fetch'),
      ('git pull', 'git pull'),
      ('ls -la', 'ls -la'),
      ('clear', 'clear'),
    ];
    return Container(
      height: 40,
      decoration: const BoxDecoration(
        color: Color(0xFF101014),
        border: Border(bottom: BorderSide(color: Colors.white10)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        children: [
          if (_containers.isNotEmpty) _containerMenu(),
          for (final c in chips) _chip(c.$1, c.$2),
        ],
      ),
    );
  }

  /// Dropdown of live containers → one tap drops into `docker exec -it <id> sh`.
  Widget _containerMenu() {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: PopupMenuButton<String>(
        tooltip: 'Enter a container',
        color: T.surfaceRaised,
        onSelected: (id) => _send('sudo docker exec -it $id sh'),
        itemBuilder: (_) => [
          PopupMenuItem<String>(
            enabled: false,
            height: 30,
            child: Text('ENTER CONTAINER', style: T.label.copyWith(fontSize: 9)),
          ),
          for (final c in _containers)
            PopupMenuItem<String>(
              value: c.id,
              height: 40,
              child: Row(children: [
                Icon(Icons.inventory_2_rounded,
                    size: 15, color: c.running ? T.signal : T.inkFaint),
                const SizedBox(width: 8),
                Text(c.name, style: T.bodyInk.copyWith(fontSize: 13)),
              ]),
            ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF14261B),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: T.signal.withValues(alpha: 0.3)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.inventory_2_rounded, size: 13, color: T.signal),
            const SizedBox(width: 6),
            Text('container', style: T.mono.copyWith(fontSize: 12, color: T.signal, letterSpacing: 0)),
            const Icon(Icons.expand_more_rounded, size: 14, color: T.signal),
          ]),
        ),
      ),
    );
  }

  Widget _chip(String label, String command) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: const Color(0xFF1B1B22),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => _send(command),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Center(
              child: Text(label,
                  style: T.mono.copyWith(
                      fontSize: 12, color: T.inkDim, letterSpacing: 0)),
            ),
          ),
        ),
      ),
    );
  }

  /// Terminal palette tuned to Tether's dark surface with a signal-green cursor.
  static const TerminalTheme _theme = TerminalTheme(
    cursor: Color(0xFF62E88B),
    selection: Color(0x4462E88B),
    foreground: Color(0xFFECECEC),
    background: Color(0xFF0A0A0D),
    black: Color(0xFF2A2A2E),
    red: Color(0xFFE86262),
    green: Color(0xFF62E88B),
    yellow: Color(0xFFE8C662),
    blue: Color(0xFF5B8CFF),
    magenta: Color(0xFF9B62E8),
    cyan: Color(0xFF42C9E8),
    white: Color(0xFFD8D8D8),
    brightBlack: Color(0xFF54545C),
    brightRed: Color(0xFFFF7A7A),
    brightGreen: Color(0xFF8CF2A9),
    brightYellow: Color(0xFFF2D98C),
    brightBlue: Color(0xFF8CB0FF),
    brightMagenta: Color(0xFFB98CF2),
    brightCyan: Color(0xFF7ADCF2),
    brightWhite: Color(0xFFF4F2EE),
    searchHitBackground: Color(0xFFE8C662),
    searchHitBackgroundCurrent: Color(0xFF62E88B),
    searchHitForeground: Color(0xFF070709),
  );
}
