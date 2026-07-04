import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_pty/flutter_pty.dart';

import '../core/protocol.dart';
import '../session/peer_session.dart';

/// One PTY running on the host — a plain shell or an AI agent process.
class PtySession {
  PtySession({
    required this.id,
    required this.command,
    required this.title,
    required this.pty,
    this.isAgent = false,
    this.cwd,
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

  /// Rolling tail of recent output — status heuristics + dashboard previews.
  final StringBuffer _tail = StringBuffer();
  static const _tailMax = 4096;

  final output = StreamController<Uint8List>.broadcast();

  void recordOutput(Uint8List data) {
    lastOutputAt = DateTime.now();
    final text = utf8.decode(data, allowMalformed: true);
    _tail.write(text);
    final s = _tail.toString();
    if (s.length > _tailMax) {
      _tail
        ..clear()
        ..write(s.substring(s.length - _tailMax));
    }
    output.add(data);
  }

  String get tail => _tail.toString();
}

/// Host-side terminal engine: spawns PTYs, pumps their bytes over the
/// `terminal` data channel, applies resize/kill/attach from the remote.
class TerminalService {
  final _sessions = <String, PtySession>{};
  final _attached = <String>{}; // session ids currently streamed to the remote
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
    _changed.add(session);
    return session;
  }

  void write(String id, List<int> bytes) =>
      _sessions[id]?.pty.write(Uint8List.fromList(bytes));

  void resize(String id, int cols, int rows) =>
      _sessions[id]?.pty.resize(rows, cols);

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
  void bind(PeerSession peer) {
    // Stream output of attached sessions to the remote.
    for (final s in _sessions.values) {
      _pipe(peer, s);
    }
    _changed.stream.listen((s) {/* pipes attach lazily below */});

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
          _attached.add(s.id);
          _pipe(peer, s);
        case 'attach':
          final s = _sessions[sid];
          if (s != null) {
            _attached.add(s.id);
            // Replay the tail so the remote terminal isn't blank on attach.
            peer.send(Channels.terminal,
                TerminalMsg.data(s.id, base64Encode(utf8.encode(s.tail))));
          }
        case 'detach':
          _attached.remove(sid);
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
    s.output.stream.listen((data) {
      if (_attached.contains(s.id)) {
        peer.send(Channels.terminal, TerminalMsg.data(s.id, base64Encode(data)));
      }
    });
    s.pty.exitCode.then((code) {
      peer.send(Channels.terminal, TerminalMsg.exit(s.id, code));
    });
  }
}
