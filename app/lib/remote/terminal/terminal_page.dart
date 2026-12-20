import '../../session/peer_session.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xterm/xterm.dart';

import '../../core/file_transfer.dart';
import '../../core/platform_bits.dart' show canPickFiles, pickFile;
import '../../core/protocol.dart';
import '../../core/telemetry.dart';
import '../../core/utf8_stream.dart';
import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import '../../ui/web_semantics.dart';
import '../files/file_sender.dart';
import '../files/send_strip.dart';
import '../remote_engine.dart';
import 'copy_pill.dart';
import 'terminal_keys.dart';
import 'terminal_text_mode.dart';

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
      this.title,
      @visibleForTesting this.debugPickFile});

  final RemoteEngine engine;

  /// Existing host session id to attach to; null = spawn a new shell.
  final String? attachTo;

  /// Spawn this instead of a login shell — e.g. `tmux attach` to join a
  /// shared Claude Code session (closing the page detaches; the session
  /// keeps running on the computer).
  final String? command;
  final List<String> args;
  final String? title;

  /// Tests: stands in for the phone's own picker (which only exists on web).
  final Future<PickedFile?> Function()? debugPickFile;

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
  final _selection = TerminalController();
  double _size = _defaultSize;
  bool _touchedLow = false;

  FileSend? _file; // the file being sent, or its result
  Timer? _fileFade;

  @override
  void initState() {
    super.initState();
    terminal = Terminal(maxLines: 10000);
    sessionId =
        widget.attachTo ?? 'shell-${DateTime.now().millisecondsSinceEpoch}';
    widget.engine.addListener(_onEngine);
    widget.engine.viewingSession = sessionId;
    unawaited(_loadSize());
    _wire();
  }

  /// Session the terminal is currently wired to. After a reconnect the
  /// engine has a NEW PeerSession; the old one is dead, so re-wire and
  /// re-attach to the same host PTY (it survives on the computer).
  PeerSession? _wired;

  /// The end of what is on screen, to find our place in the host's replay.
  String _seen = '';

  /// How many bytes of the program's output have arrived, if the computer
  /// says (0.26.1 and later).
  int? _at;
  var _text = Utf8Stream();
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

    var replay = reconnect; // the first message repeats what we may have shown
    // With a computer that counts its output, we ask for exactly the rest and
    // ignore live pieces until it comes: the rest includes them.
    final from = reconnect ? _at : null;
    var waiting = from != null;
    if (from == null) _text = Utf8Stream();
    _rx = peer.on(Channels.terminal).listen((msg) {
      if (msg['sid'] != sessionId) return;
      switch (msg['t']) {
        case 'data':
          final at = msg['at'], again = msg['again'];
          if (waiting && at is int && again == null) return;
          if (again == 'screen') _text = Utf8Stream();
          if (at is int) _at = at;
          var s = _text.add(base64Decode(msg['b'] as String));
          if (waiting && again == 'screen') {
            s = '\x1b[0m\r\n[some output is missing here]\r\n$s';
          } else if (replay && again != 'exact') {
            s = unseenPart(_seen, s); // computers from before 0.26.1
          }
          replay = waiting = false;
          final all = _seen + s;
          _seen =
              all.length > _anchor ? all.substring(all.length - _anchor) : all;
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
      if (!data.startsWith('\x1b')) _markUsed();
      send(
          TerminalMsg.data(sessionId, base64Encode(code ?? utf8.encode(data))));
    };
    _sendBytes =
        (bytes) => send(TerminalMsg.data(sessionId, base64Encode(bytes)));
    terminal.onResize =
        (cols, rows, _, __) => send(TerminalMsg.resize(sessionId, cols, rows));

    await peer.ready(Channels.terminal);
    if (!identical(peer, _wired)) return;
    if (widget.attachTo != null || spawned) {
      // Existing PTY (agent, or our own shell after a reconnect): attach;
      // the host repaints the screen from its tail. A shell whose first
      // connection died before it was started still has to be started.
      peer.send(
          Channels.terminal, TerminalMsg.attach(sessionId, from: from));
      widget.engine.subscribeTail(sessionId);
      if (reconnect) {
        peer.send(
            Channels.terminal,
            TerminalMsg.resize(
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
    _selection.dispose();
    if (widget.engine.viewingSession == sessionId) {
      widget.engine.viewingSession = null;
    }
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
                  s.status != AgentStatus.exited && s.id != widget.attachTo)
              .toList();
          final exited = engine.agentSessions.values
              .where((s) => s.status == AgentStatus.exited)
              .toList();
          final external = engine.externalAgents;
          return LiquidGlass(
            radius: 26,
            blur: 30,
            child: SafeArea(
              child: SingleChildScrollView(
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
                        _openSession(engine.launchAgent('claude'));
                      }),
                      _quickChip('Resume Claude', () {
                        Navigator.pop(ctx);
                        _openSession(engine.launchAgent('claude --continue'));
                      }),
                      _quickChip('New Codex', () {
                        Navigator.pop(ctx);
                        _openSession(engine.launchAgent('codex'));
                      }),
                    ]),
                    const SizedBox(height: 16),
                    if (live.isNotEmpty) ...[
                      const Text('RUNNING IN HOSTPOCKET', style: T.label),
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
                    const Text('STARTED IN OTHER APPS', style: T.label),
                    const SizedBox(height: 4),
                    Text(
                      external.isEmpty
                          ? 'No claude, codex or aider sessions found outside Hostpocket.'
                          : 'Started in another terminal. Hostpocket cannot take them over, but Resume here opens a copy you can join.',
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
                          _openSession(engine.launchAgent(
                              resumable ? '$name --continue' : name,
                              cwd: e['cwd'] as String?));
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
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Text(label,
            style:
                T.bodyInk.copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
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
                            fontFamily: 'HostpocketMono',
                            fontFamilyFallback: [
                              'TerminalSymbols',
                              'monospace'
                            ])),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(action, style: T.label.copyWith(color: T.signal)),
            ],
          ),
        ),
      );

  /// Attach to exactly the session just launched (the host accepts an attach
  /// before the session exists), never to "the newest one listed so far".
  void _openSession(String sid) => Navigator.pushReplacement(
      context,
      MaterialPageRoute(
          builder: (_) => TerminalPage(engine: widget.engine, attachTo: sid)));

  @override
  Widget build(BuildContext context) {
    // Leaving ends a shell opened here (a shared or agent session carries on).
    return PopScope(
      canPop: !_wouldLose,
      onPopInvokedWithResult: (popped, _) async {
        if (popped || !await _confirmClose() || !context.mounted) return;
        setState(() => _used = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) Navigator.of(context).maybePop();
        });
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.title ??
              widget.engine.agentSessions[widget.attachTo]?.title ??
              'Terminal'),
          actions: [
            IconButton(
              tooltip: 'Text size',
              icon: const Icon(Icons.format_size_rounded),
              onPressed: _pickSize,
            ),
            if (_canAttach)
              IconButton(
                tooltip: 'Send a photo or file',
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
                child: LayoutBuilder(
                    builder: (context, box) => Listener(
                          onPointerDown: (e) {
                            final low = e.localPosition.dy > box.maxHeight / 2;
                            if (low != _touchedLow) {
                              setState(() => _touchedLow = low);
                            }
                          },
                          child: Stack(children: [
                            Positioned.fill(
                                child: _asText(TerminalView(
                              terminal,
                              controller: _selection,
                              theme: _theme,
                              textStyle: T.terminal.copyWith(fontSize: _size),
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                              key: _view,
                              focusNode: _termFocus,
                              autofocus: !TextMode.on,
                              // Soft keyboards don't send a delete key event when the hidden
                              // input is empty; deleteDetection keeps a sentinel char so the
                              // phone's own Backspace reaches the PTY.
                              deleteDetection: _touch && !kIsWeb,
                              backgroundOpacity: 1,
                            ))),
                            // In the half the finger isn't, so it never covers the words.
                            Positioned(
                                top: _touchedLow ? 8 : null,
                                bottom: _touchedLow ? null : 8,
                                right: 12,
                                child: CopyPill(
                                    selection: _selection,
                                    onCopy: _copySelection)),
                          ]),
                        )),
              ),
              SendStrip(
                  send: _file,
                  waiting: _queue.length,
                  onClose: _closeFile,
                  onRetry: _retryFile),
              if (TextMode.on)
                TerminalCommandField(onText: (t) => _raw(utf8.encode(t))),
              if (_touch || TextMode.on)
                TerminalKeyBar(
                  onBytes: _raw,
                  ctrl: _ctrl,
                  onCtrl: () => setState(() => _ctrl = !_ctrl),
                  keyboardOpen: _keyboardOpen,
                  onKeyboard: _toggleKeyboard,
                  onPaste: _paste,
                ),
            ],
          ),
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
      (canPickFiles || widget.debugPickFile != null) &&
      widget.engine.hostInfo?['files'] == true;

  Future<void> _attach() async {
    final f = await (widget.debugPickFile ??
        pickFile)(); // straight from the tap: browsers require it
    if (f == null || !mounted) return;
    // One at a time, in the order picked.
    if (_file?.state == SendState.sending) {
      setState(() => _queue.add(f));
    } else {
      _startFile(f);
    }
  }

  final _queue = <PickedFile>[];

  bool _used = false; // something was typed into a shell we opened
  bool get _wouldLose => _used && spawned && widget.command == null;

  void _markUsed() {
    if (!_used && mounted) setState(() => _used = true);
  }

  Future<bool> _confirmClose() async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: T.surfaceRaised,
          title: const Text('Close this terminal?'),
          content: const Text('Anything still running in it will stop.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Keep it open')),
            TextButton(
                style: TextButton.styleFrom(foregroundColor: T.danger),
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Close')),
          ],
        ),
      ) ??
      false;

  // --- text size --------------------------------------------------------------

  static const _defaultSize = 13.0, _minSize = 9.0, _maxSize = 24.0;
  static const _sizeKey = 'tether.terminal_text_size';

  Future<void> _loadSize() async {
    final p = await SharedPreferences.getInstance();
    final v = p.getDouble(_sizeKey);
    if (v != null && mounted) {
      setState(() => _size = v.clamp(_minSize, _maxSize));
    }
  }

  Future<void> _setSize(double v) async {
    final size = v.clamp(_minSize, _maxSize);
    setState(() => _size = size);
    (await SharedPreferences.getInstance()).setDouble(_sizeKey, size);
  }

  /// No dimmed backdrop: the terminal behind it is the preview.
  Future<void> _pickSize() => showModalBottomSheet<void>(
        context: context,
        backgroundColor: T.surfaceRaised,
        barrierColor: Colors.transparent,
        builder: (_) => StatefulBuilder(
          builder: (context, redraw) {
            void to(double v) {
              _setSize(v);
              redraw(() {});
            }

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
                child: Row(children: [
                  const Expanded(
                      child: Text('Text size',
                          style: TextStyle(
                              color: T.ink,
                              fontSize: 16,
                              fontWeight: FontWeight.w600))),
                  if (_size != _defaultSize)
                    TextButton(
                        onPressed: () => to(_defaultSize),
                        child: const Text('Reset')),
                  IconButton(
                      tooltip: 'Smaller',
                      onPressed: _size > _minSize ? () => to(_size - 1) : null,
                      icon: const Icon(Icons.remove_rounded)),
                  Semantics(
                    liveRegion: true,
                    child: SizedBox(
                        width: 32,
                        child: Text('${_size.round()}',
                            textAlign: TextAlign.center,
                            style: T.mono.copyWith(color: T.ink))),
                  ),
                  IconButton(
                      tooltip: 'Larger',
                      onPressed: _size < _maxSize ? () => to(_size + 1) : null,
                      icon: const Icon(Icons.add_rounded)),
                ]),
              ),
            );
          },
        ),
      );

  Future<void> _copySelection() async {
    final range = _selection.selection;
    if (range == null) return;
    final text = terminal.buffer.getText(range).trimRight();
    _selection.clearSelection();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Copied'), duration: Duration(seconds: 1)));
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || text.isEmpty || !mounted) return;
    terminal.paste(text);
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
    if (!mounted || !identical(s, _file) || s.state == SendState.sending) {
      return;
    }
    if (s.state == SendState.failed) {
      HapticFeedback.heavyImpact();
      return;
    }
    HapticFeedback.lightImpact();
    Telemetry.featureAction('terminal', 'file_sent');
    // Type the path, never Enter: the user decides what to do with it.
    final windows = widget.engine.hostInfo?['os'] == 'windows';
    // As a paste where the program supports it: typed key by key, a path could
    // answer a menu the agent has just put up.
    terminal.paste('${quotePath(s.path!, windows: windows)} ');
    _fileFade = Timer(Duration(seconds: _queue.isEmpty ? 3 : 1), _closeFile);
  }

  void _closeFile() {
    final s = _file;
    if (s == null || !mounted) return;
    s.cancel();
    setState(() => _file = null);
    s.dispose();
    if (_queue.isNotEmpty) _startFile(_queue.removeAt(0));
  }

  void _retryFile() {
    final f = _file?.file;
    if (f != null) _startFile(f);
  }

  /// The app's own ground, and every colour readable on it (≥ 4.5:1).
  static const _theme = TerminalTheme(
    cursor: T.signal,
    selection: Color(0x5562E88B),
    foreground: Color(0xFFE4E2DE),
    background: T.bg,
    black: Color(0xFF000000),
    red: Color(0xFFF0716F),
    green: Color(0xFF4FD47C),
    yellow: T.amber,
    blue: Color(0xFF6AA6F8),
    magenta: Color(0xFFD58BE0),
    cyan: Color(0xFF4CC9DC),
    white: Color(0xFFE4E2DE),
    brightBlack: Color(0xFF8E8E98),
    brightRed: Color(0xFFFF8F8C),
    brightGreen: T.signal,
    brightYellow: Color(0xFFF6DC85),
    brightBlue: Color(0xFF93C0FF),
    brightMagenta: Color(0xFFE8AEF0),
    brightCyan: Color(0xFF82E2F0),
    brightWhite: Color(0xFFFFFFFF),
    searchHitBackground: T.amber,
    searchHitBackgroundCurrent: T.signal,
    searchHitForeground: T.bg,
  );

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

  Widget _asText(TerminalView view) => TextMode.on
      ? TerminalAsText(terminal: terminal, child: view)
      : Semantics(
          container: true,
          label: 'Terminal. Typing sends text to the computer',
          child: view);

  void _raw(List<int> bytes) {
    if (_ctrl) setState(() => _ctrl = false);
    _sendBytes?.call(bytes);
  }
}
