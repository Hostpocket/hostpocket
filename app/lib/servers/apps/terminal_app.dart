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

  // --- Find in terminal (⌘F) — highlight-all + current match, like iTerm2 ---
  final TerminalController _ctrl = TerminalController();
  final ScrollController _scroll = ScrollController();
  final TextEditingController _query = TextEditingController();
  final FocusNode _findFocus = FocusNode();
  final List<TerminalHighlight> _hl = [];
  List<_FindMatch> _matches = const [];
  int _current = -1;
  bool _findOpen = false;
  bool _caseSensitive = false;
  bool _regex = false;
  bool _badRegex = false;
  static const int _maxHighlights = 800;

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
    _clearHighlights();
    setState(() {
      _matches = const [];
      _current = -1;
    });
  }

  @override
  void dispose() {
    _clearHighlights();
    _query.dispose();
    _findFocus.dispose();
    _scroll.dispose();
    _ctrl.dispose();
    try {
      _session?.close();
    } catch (_) {}
    super.dispose();
  }

  // ----------------------------- find in buffer -----------------------------

  void _openFind() {
    setState(() => _findOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _findFocus.requestFocus();
      if (_query.text.isNotEmpty) _runSearch();
    });
  }

  void _closeFind() {
    _clearHighlights();
    setState(() {
      _findOpen = false;
      _matches = const [];
      _current = -1;
    });
  }

  void _clearHighlights() {
    for (final h in _hl) {
      try {
        h.dispose();
      } catch (_) {}
    }
    _hl.clear();
  }

  /// Scan the whole scrollback for matches (plain or regex, case option).
  List<_FindMatch> _findAll(String raw) {
    _badRegex = false;
    final q = raw;
    if (q.isEmpty) return const [];
    final out = <_FindMatch>[];
    final buf = _terminal.buffer;
    final n = buf.height;
    RegExp? re;
    String needle = q;
    if (_regex) {
      try {
        re = RegExp(q, caseSensitive: _caseSensitive);
      } catch (_) {
        _badRegex = true;
        return const [];
      }
    } else if (!_caseSensitive) {
      needle = q.toLowerCase();
    }
    for (var y = 0; y < n; y++) {
      final text = buf.lines[y].getText();
      if (text.isEmpty) continue;
      if (re != null) {
        for (final m in re.allMatches(text)) {
          if (m.end > m.start) out.add(_FindMatch(y, m.start, m.end));
        }
      } else {
        final hay = _caseSensitive ? text : text.toLowerCase();
        var i = hay.indexOf(needle);
        while (i >= 0) {
          out.add(_FindMatch(y, i, i + needle.length));
          i = hay.indexOf(needle, i + needle.length);
        }
      }
    }
    return out;
  }

  void _runSearch() {
    final matches = _findAll(_query.text);
    setState(() {
      _matches = matches;
      _current = matches.isEmpty ? -1 : 0;
    });
    _applyHighlights();
    _scrollToCurrent();
  }

  /// Paint every match (translucent yellow) plus the current one (green),
  /// capped so a pathological match count can't stall the renderer.
  void _applyHighlights() {
    _clearHighlights();
    final buf = _terminal.buffer;
    const other = Color(0x55E8C662); // theme searchHit yellow, translucent
    const current = Color(0x8862E88B); // signal green, translucent
    // Always paint the current match; fill the rest up to the cap.
    final order = <int>[
      if (_current >= 0) _current,
      for (var i = 0; i < _matches.length && i < _maxHighlights; i++)
        if (i != _current) i,
    ];
    for (final idx in order) {
      final m = _matches[idx];
      try {
        _hl.add(_ctrl.highlight(
          p1: buf.createAnchor(m.startX, m.line),
          p2: buf.createAnchor(m.endX, m.line),
          color: idx == _current ? current : other,
        ));
      } catch (_) {}
    }
  }

  void _go(int delta) {
    if (_matches.isEmpty) return;
    var next = (_current + delta) % _matches.length;
    if (next < 0) next += _matches.length;
    setState(() => _current = next);
    _applyHighlights();
    _scrollToCurrent();
  }

  /// Bring the current match into view (proportional scroll over the buffer).
  void _scrollToCurrent() {
    if (_current < 0 || _current >= _matches.length) return;
    if (!_scroll.hasClients) return;
    try {
      final total = _terminal.buffer.height;
      final view = _terminal.viewHeight;
      final scrollableLines = total - view;
      if (scrollableLines <= 0) return;
      final targetLine =
          (_matches[_current].line - 2).clamp(0, scrollableLines);
      final max = _scroll.position.maxScrollExtent;
      final offset = (targetLine / scrollableLines) * max;
      _scroll.animateTo(offset.clamp(0.0, max),
          duration: const Duration(milliseconds: 160), curve: Curves.easeOut);
    } catch (_) {}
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
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): _openFind,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): _openFind,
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
                    controller: _ctrl,
                    scrollController: _scroll,
                    textStyle: T.terminal,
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
              if (_findOpen)
                Positioned(top: 10, right: 10, child: _findBar()),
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

  /// Compact find bar (⌘F): live match count, prev/next, case + regex, Esc to
  /// close. Deliberately minimal — it floats over the terminal and gets out of
  /// the way, matching iTerm2/Warp's find-on-page.
  Widget _findBar() {
    final hasQuery = _query.text.isNotEmpty;
    final count = _matches.length;
    final label = _badRegex
        ? 'bad regex'
        : !hasQuery
            ? ''
            : count == 0
                ? 'no results'
                : '${_current + 1} of $count';
    final labelColor =
        _badRegex || (hasQuery && count == 0) ? T.danger : T.inkFaint;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _closeFind,
        const SingleActivator(LogicalKeyboardKey.enter, shift: true): () =>
            _go(-1),
      },
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 460,
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
          decoration: BoxDecoration(
            color: T.surfaceRaised,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: T.line),
            boxShadow: const [
              BoxShadow(
                  color: Colors.black54, blurRadius: 18, offset: Offset(0, 6)),
            ],
          ),
          child: Row(children: [
            const Icon(Icons.search_rounded, size: 15, color: T.inkDim),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _query,
                focusNode: _findFocus,
                autofocus: true,
                style: T.mono
                    .copyWith(fontSize: 13, color: T.ink, letterSpacing: 0),
                cursorColor: T.signal,
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: 'Find in terminal',
                  contentPadding: EdgeInsets.symmetric(vertical: 8),
                ),
                onChanged: (_) => _runSearch(),
                onSubmitted: (_) => _go(1),
              ),
            ),
            const SizedBox(width: 8),
            if (label.isNotEmpty)
              Text(label,
                  style: T.label.copyWith(fontSize: 10, color: labelColor)),
            const SizedBox(width: 4),
            _findIcon(Icons.keyboard_arrow_up_rounded, 'Previous  ⇧⏎',
                count > 0 ? () => _go(-1) : null),
            _findIcon(Icons.keyboard_arrow_down_rounded, 'Next  ⏎',
                count > 0 ? () => _go(1) : null),
            Container(
                width: 1,
                height: 18,
                color: T.line,
                margin: const EdgeInsets.symmetric(horizontal: 4)),
            _findToggle('Aa', 'Match case', _caseSensitive, () {
              setState(() => _caseSensitive = !_caseSensitive);
              _runSearch();
            }),
            _findToggle('.*', 'Regular expression', _regex, () {
              setState(() => _regex = !_regex);
              _runSearch();
            }),
            _findIcon(Icons.close_rounded, 'Close  Esc', _closeFind),
          ]),
        ),
      ),
    );
  }

  Widget _findIcon(IconData icon, String tip, VoidCallback? onTap) {
    return IconButton(
      tooltip: tip,
      onPressed: onTap,
      iconSize: 17,
      padding: const EdgeInsets.all(4),
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
      color: T.inkDim,
      icon: Icon(icon),
    );
  }

  Widget _findToggle(String label, String tip, bool on, VoidCallback onTap) {
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 1),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          decoration: BoxDecoration(
            color: on ? T.signal.withValues(alpha: 0.18) : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(label,
              style: T.mono.copyWith(
                  fontSize: 12,
                  letterSpacing: 0,
                  color: on ? T.signal : T.inkFaint)),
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

/// A single search hit: the absolute buffer line and the column span [startX, endX).
class _FindMatch {
  const _FindMatch(this.line, this.startX, this.endX);
  final int line;
  final int startX;
  final int endX;
}
