import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../core/protocol.dart';
import '../session/peer_session.dart';
import '../core/osc7501.dart';
import 'terminal_service.dart';

/// The product's hero: watches agent PTY sessions, derives live status,
/// serves the `agents` channel (list / status / tail / approve / interrupt /
/// reply / launch).
///
/// An "agent session" is a PTY spawned through Tether running an AI CLI
/// (claude, codex, aider, …). External agent processes started outside Tether
/// are *discovered* (read-only) so the dashboard can nudge the user to relaunch
/// them inside Tether for full control.
class AgentService {
  AgentService(this.terminals) {
    terminals.changed.listen(_onSessionChanged);
    // Idle/waiting are time-based: re-derive periodically even without output.
    _ticker = Timer.periodic(const Duration(seconds: 2), (_) => _rescanStatuses());
  }

  final TerminalService terminals;
  final _statuses = <String, AgentStatus>{};
  final _subscribedTails = <String>{};
  final _peers = <PeerSession>[];
  late final Timer _ticker;

  static const knownAgentCommands = ['claude', 'codex', 'aider', 'goose', 'gemini'];

  /// Patterns that mean "the agent stopped and is asking a human something".
  /// Tuned for Claude Code first (primary target), generic fallbacks after.
  static final _approvalPatterns = <RegExp>[
    RegExp(r'Do you want to .*\?', caseSensitive: false),
    RegExp(r'❯\s*1\.\s*Yes'), // Claude Code numbered choice menu
    RegExp(r'\(y/n\)\s*$', caseSensitive: false, multiLine: true),
    RegExp(r'\[y/N\]\s*$', multiLine: true),
    RegExp(r'Allow .*\?', caseSensitive: false),
    RegExp(r'(Press|Hit) (Enter|enter) to (continue|confirm)'),
  ];

  static final _errorPatterns = <RegExp>[
    RegExp(r'(FATAL|panic(ked)? at|Traceback \(most recent call last\))'),
    RegExp(r'^error(\[E\d+\])?:', multiLine: true),
  ];

  // -------------------------------------------------------------------------
  // Status derivation
  // -------------------------------------------------------------------------

  AgentStatus statusOf(PtySession s) {
    if (s.exitCode != null) {
      return s.exitCode == 0 ? AgentStatus.exited : AgentStatus.errored;
    }
    // The program told us itself (OSC 7501): trust it over heuristics.
    final r = s.reported;
    if (r != null) {
      return switch (r.state) {
        ProgramState.working => AgentStatus.running,
        ProgramState.blocked => AgentStatus.waitingForApproval,
        ProgramState.error => AgentStatus.errored,
        ProgramState.idle || ProgramState.done => AgentStatus.idle,
      };
    }
    final sinceOutput = DateTime.now().difference(s.lastOutputAt);
    final tail = s.tail;
    // Only the very end of the buffer matters for "is it asking me something".
    final promptWindow = tail.substring(max(0, tail.length - 600));
    if (_approvalPatterns.any((p) => p.hasMatch(promptWindow))) {
      // A prompt at the tail with no output since = actually waiting.
      if (sinceOutput > const Duration(milliseconds: 800)) {
        return AgentStatus.waitingForApproval;
      }
    }
    if (_errorPatterns.any((p) => p.hasMatch(promptWindow)) &&
        sinceOutput > const Duration(seconds: 10)) {
      return AgentStatus.errored;
    }
    if (sinceOutput < const Duration(seconds: 5)) return AgentStatus.running;
    return AgentStatus.idle;
  }

  /// The question the agent is asking, for the dashboard's approval card.
  String? pendingPromptOf(PtySession s) {
    final tail = s.tail;
    final window = tail.substring(max(0, tail.length - 600));
    for (final p in _approvalPatterns) {
      final m = p.allMatches(window).lastOrNull;
      if (m != null) {
        // Give a little leading context, trimmed to one clean line block.
        final start = max(0, m.start - 200);
        return window.substring(start).trim();
      }
    }
    return null;
  }

  Map<String, dynamic> _describe(PtySession s) => {
        'id': s.id,
        'title': s.title,
        'command': s.command,
        'status': statusOf(s).name,
        'cwd': s.cwd,
        'startedAt': s.startedAt.toIso8601String(),
        'lastOutputAt': s.lastOutputAt.toIso8601String(),
        'pendingPrompt':
            statusOf(s) == AgentStatus.waitingForApproval ? pendingPromptOf(s) : null,
        'external': false,
      };

  List<Map<String, dynamic>> describeAll() => [
        for (final s in terminals.sessions.values)
          if (s.isAgent) _describe(s),
      ];

  // -------------------------------------------------------------------------
  // Change propagation
  // -------------------------------------------------------------------------

  void _onSessionChanged(PtySession s) {
    if (!s.isAgent) return;
    _pushStatusIfChanged(s);
    if (_subscribedTails.contains(s.id)) {
      final tail = s.tail;
      final preview = tail.substring(max(0, tail.length - 1200));
      for (final p in _peers) {
        p.send(Channels.agents, AgentsMsg.tail(s.id, preview));
      }
    }
  }

  void _rescanStatuses() {
    // Lightweight-app discipline: nobody is watching (no peer connected) →
    // don't spend cycles re-deriving status. Recomputed on connect anyway.
    if (_peers.isEmpty) return;
    for (final s in terminals.sessions.values) {
      if (s.isAgent) _pushStatusIfChanged(s);
    }
  }

  void _pushStatusIfChanged(PtySession s) {
    final now = statusOf(s);
    if (_statuses[s.id] != now) {
      _statuses[s.id] = now;
      for (final p in _peers) {
        p.send(Channels.agents, AgentsMsg.status(_describe(s)));
      }
    }
  }

  // -------------------------------------------------------------------------
  // Remote actions
  // -------------------------------------------------------------------------

  void bind(PeerSession peer) {
    _peers.add(peer);
    peer.done.then((_) => _peers.remove(peer));
    peer.connectionState.listen((st) {
      if (st == RTCPeerConnectionState.RTCPeerConnectionStateClosed ||
          st == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _peers.remove(peer);
      }
    });

    peer.ready(Channels.agents).then((_) {
      peer.send(Channels.agents, AgentsMsg.list(describeAll()));
      unawaited(_pushExternal(peer));
    });

    peer.on(Channels.agents).listen((msg) {
      final sid = msg['sid'] as String?;
      switch (msg['t']) {
        case 'approve':
          // Claude Code menus take "1<enter>" or just enter; plain y/n prompts
          // take "y". Send the most compatible sequence for the detected prompt.
          final s = terminals.sessions[sid];
          if (s == null) break;
          final prompt = pendingPromptOf(s);
          if (prompt == null) break; // never type into a screen we can't read
          if (prompt.contains('❯') || RegExp(r'\b1\.\s*Yes').hasMatch(prompt)) {
            terminals.write(sid!, utf8.encode('\r')); // menu: Enter = selected Yes
          } else {
            terminals.write(sid!, utf8.encode('y\r'));
          }
        case 'deny':
          final s = terminals.sessions[sid];
          if (s == null) break;
          final prompt = pendingPromptOf(s);
          if (prompt == null) break;
          if (prompt.contains('❯')) {
            terminals.write(sid!, utf8.encode('\x1b')); // menu: Esc backs out
          } else {
            terminals.write(sid!, utf8.encode('n\r'));
          }
        case 'interrupt':
          terminals.interrupt(sid!);
        case 'reply':
          terminals.write(sid!, utf8.encode('${msg['s']}\r'));
        case 'launch':
          final id = (msg['id'] as String?) ??
              'agent-${DateTime.now().millisecondsSinceEpoch}';
          // Dedupe: tapping "Resume here" twice for the same session uses the
          // same deterministic id. If it's already running, DON'T spawn a
          // second one — just re-announce so the remote attaches to the one.
          final existing = terminals.sessions[id];
          if (existing != null && existing.exitCode == null) {
            peer.send(Channels.agents, AgentsMsg.list(describeAll()));
            break;
          }
          final parts = (msg['cmd'] as String).trim().split(RegExp(r'\s+'));
          terminals.spawn(
            id: id,
            command: parts.first,
            args: parts.skip(1).toList(),
            cwd: msg['cwd'] as String?,
            cols: (msg['cols'] as num?)?.toInt() ?? 80,
            rows: (msg['rows'] as num?)?.toInt() ?? 24,
            isAgent: true,
          );
          peer.send(Channels.agents, AgentsMsg.list(describeAll()));
        case 'sub':
          _subscribedTails.add(sid!);
        case 'unsub':
          _subscribedTails.remove(sid);
        case 'dismiss':
          // Kill the PTY (if asked) and drop the session so it leaves the
          // board — the "remove from Tether" the user wants.
          if (msg['kill'] != false) terminals.kill(sid!);
          terminals.remove(sid!);
          _statuses.remove(sid);
          peer.send(Channels.agents, AgentsMsg.list(describeAll()));
        case 'scan':
          unawaited(_pushExternal(peer));
        case 'restart':
          // Relaunch an exited Tether session with the same command + cwd.
          final old = terminals.sessions[sid];
          if (old != null) {
            final id = 'agent-${DateTime.now().millisecondsSinceEpoch}';
            final parts = old.command.trim().split(RegExp(r'\s+'));
            terminals.spawn(
              id: id,
              command: parts.first,
              args: parts.skip(1).toList(),
              cwd: old.cwd,
              isAgent: true,
            );
            peer.send(Channels.agents, AgentsMsg.list(describeAll()));
          }
      }
    });
  }

  // -------------------------------------------------------------------------
  // Discovery of externally-launched agents (read-only)
  // -------------------------------------------------------------------------

  /// Best-effort scan for agent CLIs already running outside Tether, with
  /// pid + working directory so the remote can offer "relaunch in Tether".
  static Future<List<Map<String, dynamic>>> discoverExternalAgents() async {
    if (!Platform.isMacOS) {
      // Windows: name-only (cwd needs extra privileges); still useful.
      try {
        final r = await Process.run('tasklist', ['/fo', 'csv', '/nh']);
        final names = <Map<String, dynamic>>[];
        for (final l in (r.stdout as String).split('\n')) {
          final n = l.split('","').first.replaceAll('"', '').trim();
          final base = n.replaceAll(RegExp(r'\.exe$'), '');
          if (knownAgentCommands.contains(base)) {
            names.add({'name': base, 'pid': null, 'cwd': null});
          }
        }
        return names;
      } catch (_) {
        return const [];
      }
    }
    try {
      // pid + comm for matching CLIs, then cwd via lsof per pid.
      final ps = await Process.run('ps', ['-axo', 'pid=,comm=']);
      final out = <Map<String, dynamic>>[];
      for (final line in (ps.stdout as String).split('\n')) {
        final m = RegExp(r'^\s*(\d+)\s+(.+)$').firstMatch(line);
        if (m == null) continue;
        final pid = m.group(1)!;
        final comm = m.group(2)!.trim();
        final base = comm.split('/').last;
        if (!knownAgentCommands.contains(base)) continue;
        String? cwd;
        try {
          final l = await Process.run('lsof', ['-a', '-p', pid, '-d', 'cwd', '-Fn']);
          cwd = RegExp(r'^n(.+)$', multiLine: true)
              .firstMatch(l.stdout as String)
              ?.group(1);
        } catch (_) {}
        out.add({'name': base, 'pid': int.tryParse(pid), 'cwd': cwd});
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Push the external-agents list to a peer: running CLIs PLUS recent named
  /// Claude Code sessions (resumable by id), merged.
  Future<void> _pushExternal(PeerSession peer) async {
    // Claude Code sessions now come from ClaudeSessions ('board': tail-read
    // on an isolate). The old path here read whole multi-MB transcripts on
    // the main thread and froze the Mac.
    final running = await discoverExternalAgents();
    peer.send(Channels.agents, AgentsMsg.externalAgents(running));
  }

  /// Recent, named Claude Code sessions from ~/.claude/projects — each has a
  /// session id (resumable via `claude --resume <id>`), a human title, and
  /// its project folder. This is what surfaces MULTIPLE sessions per project.
  static Future<List<Map<String, dynamic>>> discoverClaudeSessions() async {
    if (!Platform.isMacOS && !Platform.isLinux) return const [];
    try {
      final home = Platform.environment['HOME'];
      if (home == null) return const [];
      final root = Directory('$home/.claude/projects');
      if (!root.existsSync()) return const [];
      final cutoff = DateTime.now().subtract(const Duration(days: 2));
      final out = <Map<String, dynamic>>[];
      for (final projDir in root.listSync().whereType<Directory>()) {
        // Dir name encodes the cwd with '/' -> '-'.
        final cwd = projDir.path.split('/').last.replaceAll('-', '/');
        final files = projDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.jsonl'))
            .toList()
          ..sort((a, b) =>
              b.statSync().modified.compareTo(a.statSync().modified));
        for (final f in files.take(4)) {
          final mod = f.statSync().modified;
          if (mod.isBefore(cutoff)) continue;
          final id = f.uri.pathSegments.last.replaceAll('.jsonl', '');
          out.add({
            'name': 'claude',
            'session': id,
            'title': _sessionTitle(f) ?? cwd.split('/').last,
            'cwd': cwd,
            'at': mod.toIso8601String(),
          });
        }
      }
      // Newest first, cap.
      out.sort((a, b) => (b['at'] as String).compareTo(a['at'] as String));
      return out.take(20).toList();
    } catch (_) {
      return const [];
    }
  }

  /// A short title for a session file: its stored summary, else the first
  /// real user line (skipping tool/caveat noise), else null.
  static String? _sessionTitle(File f) {
    try {
      String? summary;
      String? firstUser;
      for (final line in f.readAsLinesSync().take(60)) {
        Map<String, dynamic> o;
        try {
          o = jsonDecode(line) as Map<String, dynamic>;
        } catch (_) {
          continue;
        }
        if (o['type'] == 'summary' && (o['summary'] as String?)?.isNotEmpty == true) {
          summary = o['summary'] as String;
        }
        if (firstUser == null && o['type'] == 'user') {
          final c = (o['message'] as Map?)?['content'];
          String? text;
          if (c is String) {
            text = c;
          } else if (c is List) {
            for (final p in c) {
              if (p is Map && p['type'] == 'text') {
                text = p['text'] as String?;
                break;
              }
            }
          }
          if (text != null &&
              !text.contains('<local-command') &&
              !text.contains('<command-') &&
              text.trim().isNotEmpty) {
            firstUser = text.trim().replaceAll('\n', ' ');
          }
        }
        if (summary != null) break;
      }
      final t = summary ?? firstUser;
      if (t == null) return null;
      return t.length > 48 ? '${t.substring(0, 48)}…' : t;
    } catch (_) {
      return null;
    }
  }

  void dispose() => _ticker.cancel();
}
