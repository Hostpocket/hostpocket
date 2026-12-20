import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../core/osc7501.dart';
import '../core/utf8_stream.dart';

import 'package:flutter_pty/flutter_pty.dart';

import '../core/byte_tail.dart';
import '../core/protocol.dart';
import '../session/peer_session.dart';
import 'host_log.dart';
import 'output_flow.dart';

/// One PTY running on the host — a plain shell or an AI agent process.
class PtySession {
  PtySession({
    required this.id,
    required this.command,
    required this.title,
    required this.pty,
    this.isAgent = false,
    this.cwd,
    this.cols = 80,
    this.rows = 24,
  }) : startedAt = DateTime.now();

  final String id;
  final String command;
  final String title;
  final Pty pty;
  final bool isAgent;
  final String? cwd;
  final DateTime startedAt;

  DateTime lastOutputAt = DateTime.now();
  int? exitCode;
  int cols;
  int rows;

  /// Rolling tail of recent output — status heuristics + dashboard previews.
  final StringBuffer _tail = StringBuffer();
  static const _tailMax = 24576; // room for a full TUI screen redraw

  /// Pieces of output, each with the count of bytes up to its end.
  final output = StreamController<(Uint8List, int)>.broadcast();
  final bytes = ByteTail();

  /// Self-reported program status (OSC 7501 — Herdr's open protocol). When
  /// set it beats the screen-scraping heuristics in AgentService.
  ///
  /// A program that is waiting is quiet. If it keeps printing well after it
  /// said "blocked", that report is stale (e.g. a nested tool died).
  ProgramStatus? get reported =>
      _reported?.state == ProgramState.blocked &&
              lastOutputAt.difference(_reportedAt) > const Duration(seconds: 3)
          ? null
          : _reported;
  ProgramStatus? _reported;
  DateTime _reportedAt = DateTime(0), _repliedAt = DateTime(0);
  final _osc = Osc7501();
  final _utf8 = Utf8Stream();

  /// The program accepts pastes. Announced once at start, so a phone that
  /// joins later must be told, or a file path would be typed key by key.
  bool pasteMode = false;
  String _cut = '';

  void recordOutput(Uint8List data) {
    lastOutputAt = DateTime.now();
    final text = _utf8.add(data);
    // With the end of the last piece: the code may be cut in two.
    final seen = _cut + text;
    _cut = seen.substring(seen.length < 8 ? 0 : seen.length - 7);
    final on = seen.lastIndexOf('\x1b[?2004h'), off = seen.lastIndexOf('\x1b[?2004l');
    if (on != off) pasteMode = on > off;
    final r = _osc.feed(text);
    if (r != null) {
      if (r.hasReport) {
        _reported = r.status;
        _reportedAt = lastOutputAt;
      }
      // "Do you speak 7501?" — answer so tools turn their reporting on. At
      // most once a second: pty.write blocks when a program floods queries
      // without reading, and that would stall the whole app.
      if (r.replies.isNotEmpty &&
          lastOutputAt.difference(_repliedAt) > const Duration(seconds: 1)) {
        _repliedAt = lastOutputAt;
        try {
          pty.write(Uint8List.fromList(utf8.encode(r.replies.last)));
        } catch (_) {}
      }
    }
    _tail.write(text);
    final s = _tail.toString();
    if (s.length > _tailMax) {
      _tail
        ..clear()
        ..write(s.substring(s.length - _tailMax));
    }
    bytes.add(data);
    output.add((data, bytes.total));
  }

  String get tail => _tail.toString();
}

/// Host-side terminal engine: spawns PTYs, pumps their bytes over the
/// `terminal` data channel, applies resize/kill/attach from the remote.
class TerminalService {
  final _sessions = <String, PtySession>{};
  /// Session id -> devices it is streamed to. One closing a terminal must not
  /// stop it on another.
  final _attached = <String, Set<PeerSession>>{};
  bool _watched(String id) => _attached[id]?.isNotEmpty ?? false;
  final _peers = <PeerSession>[]; // bound peers, for piping new sessions
  final _piped = <String>{}; // 'peerHash:sid' already wired (avoid dupes)
  final _changed = StreamController<PtySession>.broadcast();
  final _exited = StreamController<PtySession>.broadcast();

  Map<String, PtySession> get sessions => Map.unmodifiable(_sessions);
  Stream<PtySession> get changed => _changed.stream;
  Stream<PtySession> get exited => _exited.stream;

  String get _defaultShell => Platform.isWindows
      ? 'powershell.exe'
      : (Platform.environment['SHELL'] ?? '/bin/zsh');

  PtySession spawn({
    required String id,
    String? command,
    List<String> args = const [],
    String? cwd,
    int cols = 80,
    int rows = 24,
    bool isAgent = false,
  }) {
    final cmd = command ?? _defaultShell;
    final pty = Pty.start(
      cmd,
      arguments: args,
      workingDirectory: cwd,
      columns: cols,
      rows: rows,
      environment: {...Platform.environment, 'TERM': 'xterm-256color'},
    );
    final session = PtySession(
      id: id,
      command: [cmd, ...args].join(' '),
      title: isAgent ? cmd.split(Platform.pathSeparator).last : 'shell',
      pty: pty,
      isAgent: isAgent,
      cwd: cwd,
      cols: cols,
      rows: rows,
    );
    _sessions[id] = session;

    pty.output.listen(
      (data) {
        session.recordOutput(data);
        _changed.add(session);
      },
      onDone: () {},
    );
    pty.exitCode.then((code) {
      session.exitCode = code;
      _exited.add(session);
      _changed.add(session);
    });
    // Pipe this new session to every bound peer NOW — agent-launched sessions
    // (via AgentService) used to never reach the phone because piping only
    // happened at bind or on the `spawn` message path.
    for (final peer in _peers) {
      _pipe(peer, session);
    }
    _changed.add(session);
    // Cross-channel race: the remote's `attach` (terminal channel) can arrive
    // and mark this id attached BEFORE `launch` (agents channel) spawns it. If
    // so, the TUI already rendered its first frame into a socket nobody was
    // reading yet — force a repaint once it's up so the phone isn't blank.
    if (_watched(id)) {
      _log('spawn: $id is pre-attached — scheduling repaint');
      Future.delayed(const Duration(milliseconds: 700), () {
        if (_sessions.containsKey(id)) {
          _replay(id);
          _nudge(session);
        }
      });
    }
    _log('spawn: $id cmd="$cmd" attached=${_watched(id)} peers=${_peers.length}');
    return session;
  }

  static Map<String, dynamic> _recent(PtySession s, [String before = '']) =>
      TerminalMsg.data(
          s.id, base64Encode(utf8.encode('$before${_screenOf(s)}')),
          at: s.bytes.total, again: 'screen');

  /// What a phone that joins late needs: recent output and the paste mode.
  static String _screenOf(PtySession s) =>
      '${s.tail}${s.pasteMode ? '\x1b[?2004h' : '\x1b[?2004l'}';

  void _replay(String id) {
    final s = _sessions[id];
    if (s == null) return;
    for (final peer in _attached[id] ?? const <PeerSession>{}) {
      peer.send(Channels.terminal, _recent(s));
    }
  }

  static void _log(String m) {
    HostLog.emit('term', m);
  }

  void write(String id, List<int> bytes) =>
      _sessions[id]?.pty.write(Uint8List.fromList(bytes));

  void resize(String id, int cols, int rows) {
    final s = _sessions[id];
    if (s == null) return;
    s..cols = cols..rows = rows;
    s.pty.resize(rows, cols);
  }

  void interrupt(String id) {
    // ^C down the PTY line discipline — works cross-platform, exactly what a
    // human pressing Ctrl-C in that terminal would do.
    write(id, [0x03]);
  }

  void kill(String id) => _sessions[id]?.pty.kill();

  void remove(String id) {
    _attached.remove(id);
    _sessions.remove(id);
  }

  /// Serve `terminal` channel messages from the remote for a live session.
  /// Per-peer subscriptions to PTY output, cancelled on [unbind] — they
  /// used to outlive their session forever (one more dead listener per
  /// reconnect, each firing on every output chunk).
  final _subs = <PeerSession, List<StreamSubscription>>{};

  void bind(PeerSession peer) {
    _peers.add(peer);
    peer.done.then((_) => unbind(peer));
    // Stream output of attached sessions to the remote.
    for (final s in _sessions.values) {
      _pipe(peer, s);
    }

    peer.on(Channels.terminal).listen((msg) {
      final sid = msg['sid'] as String?;
      switch (msg['t']) {
        case 'spawn':
          final s = spawn(
            id: sid!,
            command: msg['cmd'] as String?,
            args: (msg['args'] as List? ?? const []).cast<String>(),
            cols: msg['cols'] as int? ?? 80,
            rows: msg['rows'] as int? ?? 24,
          );
          (_attached[s.id] ??= {}).add(peer);
        case 'attach':
          // Mark attached even if the session doesn't exist YET (a freshly
          // launched agent may spawn a beat later); when it appears its
          // output pipes through because the id is already in _attached.
          (_attached[sid!] ??= {}).add(peer);
          final s = _sessions[sid];
          _log('attach: $sid exists=${s != null} tailLen=${s?.tail.length ?? 0}');
          if (s != null) {
            // Replay current screen so the remote isn't blank; then nudge the
            // PTY (tiny resize) so a full-screen TUI like claude repaints.
            final from = msg['from'];
            final rest = from is int ? s.bytes.after(from) : null;
            peer.send(
                Channels.terminal,
                rest == null
                    ? _recent(s)
                    : TerminalMsg.data(s.id, base64Encode(rest),
                        at: s.bytes.total, again: 'exact'));
            _nudge(s);
          }
        case 'detach':
          _attached[sid]?.remove(peer);
        case 'data':
          write(sid!, base64Decode(msg['b'] as String));
        case 'resize':
          resize(sid!, msg['cols'] as int, msg['rows'] as int);
        case 'kill':
          kill(sid!);
      }
    });
  }

  void _pipe(PeerSession peer, PtySession s) {
    // Avoid double-wiring the same session to the same peer.
    final key = '${peer.hashCode}:${s.id}';
    if (!_piped.add(key)) return;
    // NO per-chunk logging here: this fires for every PTY write (hundreds
    // per second while an agent streams) and each log line was a websocket
    // send to the signaling server.
    var at = 0;
    final flow = OutputFlow(
      send: (data) => peer.send(Channels.terminal,
          TerminalMsg.data(s.id, base64Encode(data), at: at)),
      queued: () => peer.queued(Channels.terminal),
      catchUp: () {
        if (!(_attached[s.id]?.contains(peer) ?? false)) return;
        peer.send(
            Channels.terminal,
            _recent(
                s,
                '\x1b[0m\x1b[2J\x1b[H'
                '[skipped ahead: output was faster than the connection]\r\n'));
        _nudge(s);
      },
    );
    peer.done.then((_) => flow.close());
    final sub = s.output.stream.listen((piece) {
      at = piece.$2;
      if (_attached[s.id]?.contains(peer) ?? false) flow.add(piece.$1);
    });
    (_subs[peer] ??= []).add(sub);
    s.pty.exitCode.then((code) {
      if (_peers.contains(peer)) {
        peer.send(Channels.terminal, TerminalMsg.exit(s.id, code));
      }
    });
  }

  /// Force a full-screen TUI (claude, vim…) to repaint by resizing the PTY by
  /// one column and back — the app redraws its whole frame on SIGWINCH.
  void _nudge(PtySession s) {
    final cols = s.cols;
    final rows = s.rows;
    if (cols <= 1 || rows <= 1) return;
    s.pty.resize(rows, cols - 1);
    Future.delayed(const Duration(milliseconds: 120),
        () {
      // Back to what it is by then: the phone may have turned meanwhile.
      if (s.exitCode == null) s.pty.resize(s.rows, s.cols);
    });
  }

  /// Drop a peer on disconnect so we stop piping to a dead socket.
  void unbind(PeerSession peer) {
    _peers.remove(peer);
    for (final w in _attached.values) {
      w.remove(peer);
    }
    for (final sub in _subs.remove(peer) ?? const <StreamSubscription>[]) {
      sub.cancel();
    }
    _piped.removeWhere((k) => k.startsWith('${peer.hashCode}:'));
  }
}
