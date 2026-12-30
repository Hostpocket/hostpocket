import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../core/protocol.dart';
import '../session/peer_session.dart';

/// Claude Code sessions for the Board, end to end:
///  - discovery with REAL names (Claude's own `ai-title`), real cwd and live
///    state, parsed from the transcript TAIL on a background isolate (files
///    reach many MB — never read whole, never on the main thread);
///  - shared sessions: Claude Code running inside tmux (socket "tether"),
///    so the Mac terminal and the phone attach to the same live terminal;
///  - a live transcript feed for sessions started the old way, and
///    "Continue on phone" (resume one into a shared session).
class ClaudeSessions {
  static String get _home => Platform.environment['HOME'] ?? '';
  static const sock = 'tether';

  static String? get tmux {
    for (final p in ['/opt/homebrew/bin/tmux', '/usr/local/bin/tmux', '/usr/bin/tmux']) {
      if (File(p).existsSync()) return p;
    }
    return null;
  }

  static String? get realClaude {
    for (final p in [
      '$_home/.local/bin/claude',
      '/opt/homebrew/bin/claude',
      '/usr/local/bin/claude',
    ]) {
      if (File(p).existsSync()) return p;
    }
    return null;
  }

  final _feeds = <PeerSession, Timer>{};

  void bind(PeerSession peer) {
    peer.done.then((_) => _feeds.remove(peer)?.cancel());
    peer.on(Channels.agents).listen((msg) async {
      try {
        switch (msg['t']) {
          case 'board':
            peer.send(Channels.agents, {
              't': 'board',
              'sessions': await list(),
              'setup': setupStatus(),
            });
          case 'ss-setup':
            final r = await setup();
            peer.send(Channels.agents,
                {'t': 'ss-setup', 'ok': r == null, 'error': r, 'setup': setupStatus()});
          case 'tr-open':
            _openFeed(peer, msg['file'] as String);
          case 'tr-close':
            _feeds.remove(peer)?.cancel();
          case 'tr-send':
            await sendToTerminal(msg['title'] as String,
                text: msg['text'] as String?, key: msg['key'] as String?);
            peer.send(Channels.agents, {'t': 'tr-sent'});
          case 'ss-continue':
            final name = await continueShared(
                msg['session'] as String, msg['cwd'] as String);
            peer.send(Channels.agents, {'t': 'ss-started', 'name': name});
        }
      } catch (e) {
        peer.send(Channels.agents, {'t': 'ss-error', 'error': '$e'});
      }
    });
  }

  // --- setup ------------------------------------------------------------------

  Map<String, dynamic> setupStatus() => {
        'tmux': tmux != null,
        'wrapper': File('$_home/.tether/bin/claude').existsSync(),
        'path': _rcHasPath(),
      };

  bool _rcHasPath() {
    final rc = File('$_home/.zshrc');
    return rc.existsSync() && rc.readAsStringSync().contains('# tether-shared-sessions');
  }

  /// One-time: tmux config, `claude` wrapper, PATH line. Returns error or null.
  Future<String?> setup() async {
    if (tmux == null) {
      final brew = File('/opt/homebrew/bin/brew').existsSync()
          ? '/opt/homebrew/bin/brew'
          : '/usr/local/bin/brew';
      if (!File(brew).existsSync()) return 'Install tmux first (brew install tmux)';
      final r = await Process.run(brew, ['install', 'tmux']);
      if (r.exitCode != 0 || tmux == null) return 'brew install tmux failed';
    }
    final dir = Directory('$_home/.tether/bin')..createSync(recursive: true);
    File('$_home/.tether/tmux.conf').writeAsStringSync('''
# Tether shared sessions: look and feel like a plain terminal.
set -g status off
set -g mouse on
set -g history-limit 50000
set -g default-terminal "xterm-256color"
set -sg escape-time 0
# Size follows whichever device you're typing on (Mac or phone).
set -g window-size latest
setw -g aggressive-resize on
''');
    final wrapper = File('${dir.path}/claude');
    wrapper.writeAsStringSync(r'''#!/bin/bash
# Tether: run Claude Code inside a shared tmux session so this terminal AND
# your phone see/type into the same live session. Opt out: TETHER_NO_SHARE=1
REAL=""
for c in "$HOME/.local/bin/claude" /opt/homebrew/bin/claude /usr/local/bin/claude; do
  [ -x "$c" ] && REAL="$c" && break
done
[ -z "$REAL" ] && { echo "tether: real claude not found" >&2; exit 127; }
TMUX_BIN="$(command -v tmux || echo /opt/homebrew/bin/tmux)"
if [ -n "${TMUX:-}" ] || [ -n "${TETHER_NO_SHARE:-}" ] || [ ! -x "$TMUX_BIN" ] || [ ! -t 1 ]; then
  exec "$REAL" "$@"
fi
NAME="claude-$(basename "$PWD" | tr -c 'A-Za-z0-9_\n-' '-')-$(date +%H%M%S)"
exec "$TMUX_BIN" -L tether -f "$HOME/.tether/tmux.conf" new-session -s "$NAME" -c "$PWD" "$REAL" "$@"
''');
    await Process.run('chmod', ['+x', wrapper.path]);
    for (final rcName in ['.zshrc', '.bashrc']) {
      final rc = File('$_home/$rcName');
      if (rcName == '.bashrc' && !rc.existsSync()) continue;
      final cur = rc.existsSync() ? rc.readAsStringSync() : '';
      if (!cur.contains('# tether-shared-sessions')) {
        rc.writeAsStringSync(
            '$cur\n# tether-shared-sessions\nexport PATH="\$HOME/.tether/bin:\$PATH"\n');
      }
    }
    return null;
  }

  // --- listing ----------------------------------------------------------------

  Future<List<Map<String, dynamic>>>? _listing;

  /// Agent alerts ask every 30 s, the open board more often: everyone who asks
  /// while a listing runs gets that one.
  Future<List<Map<String, dynamic>>> list() =>
      _listing ??= _list().whenComplete(() => _listing = null);

  /// What each transcript said, by path. Only files that changed are read
  /// again; most of the 25 haven't.
  Map<String, Map<String, dynamic>> _parsed = {};

  Future<List<Map<String, dynamic>>> _list() async {
    final shared = await _tmuxSessions();
    final alive = await _claudeCwds();
    final home = _home, known = _parsed;
    _parsed = await Isolate.run(() => _scan(home, known));
    final rows = [for (final raw in _parsed.values) _judge(raw)];
    // Attach shared tmux sessions to their transcript: same cwd, newest file
    // written after the tmux session started.
    final used = <String>{};
    for (final t in shared) {
      Map<String, dynamic>? best;
      for (final r in rows) {
        if (r['cwd'] != t['cwd'] || used.contains(r['session'])) continue;
        if ((r['mtime'] as int) < (t['created'] as int) * 1000 - 5000) continue;
        if (best == null || (r['mtime'] as int) > (best['mtime'] as int)) best = r;
      }
      if (best != null) {
        used.add(best['session'] as String);
        best['shared'] = t['name'];
      } else {
        rows.insert(0, {
          'session': t['name'],
          'title': 'New session',
          'cwd': t['cwd'],
          'state': 'starting',
          'mtime': (t['created'] as int) * 1000,
          'shared': t['name'],
        });
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final r in rows) {
      final cwd = r['cwd'] as String;
      final age = now - (r['mtime'] as int);
      // The process cwd is where claude was LAUNCHED; the transcript cwd
      // follows later `cd`s — match by prefix, and trust recent writes.
      final live = r['shared'] != null ||
          age < 120000 ||
          (age < 6 * 3600000 &&
              alive.any((c) => cwd == c || cwd.startsWith('$c/')));
      if (!live && now - (r['mtime'] as int) > 120000) r['state'] = 'ended';
      r['alive'] = live;
    }
    rows.sort((a, b) => (b['mtime'] as int).compareTo(a['mtime'] as int));
    return rows.take(25).toList();
  }

  Future<List<Map<String, dynamic>>> _tmuxSessions() async {
    final t = tmux;
    if (t == null) return const [];
    final r = await Process.run(t, [
      '-L', sock, 'list-panes', '-a', '-F',
      '#{session_name}|#{pane_current_path}|#{session_created}|#{pane_dead}',
    ]);
    if (r.exitCode != 0) return const [];
    return [
      for (final l in (r.stdout as String).split('\n'))
        if (l.split('|') case [final n, final cwd, final created, final dead]
            when dead != '1')
          {'name': n, 'cwd': cwd, 'created': int.tryParse(created) ?? 0},
    ];
  }

  /// cwds of running `claude` processes (alive sessions started anywhere).
  Future<Set<String>> _claudeCwds() async {
    final r = await Process.run('pgrep', ['-x', 'claude']);
    final pids =
        (r.stdout as String).split('\n').where((p) => p.isNotEmpty).join(',');
    if (pids.isEmpty) return {};
    final l =
        await Process.run('lsof', ['-a', '-p', pids, '-d', 'cwd', '-Fn']);
    return {
      for (final m in RegExp(r'^n(.+)$', multiLine: true)
          .allMatches(l.stdout as String))
        m.group(1)!,
    };
  }

  /// Runs on a background isolate. Reads only the head/tail of each file.
  static Map<String, Map<String, dynamic>> _scan(
      String home, Map<String, Map<String, dynamic>> known) {
    final root = Directory('$home/.claude/projects');
    if (!root.existsSync()) return {};
    final cutoff = DateTime.now().subtract(const Duration(days: 3));
    final files = <(File, FileStat)>[];
    for (final d in root.listSync().whereType<Directory>()) {
      for (final f in d.listSync().whereType<File>()) {
        if (!f.path.endsWith('.jsonl')) continue;
        final st = f.statSync();
        if (st.modified.isAfter(cutoff)) files.add((f, st));
      }
    }
    files.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
    final out = <String, Map<String, dynamic>>{};
    for (final (f, st) in files.take(25)) {
      final mtime = st.modified.millisecondsSinceEpoch;
      final old = known[f.path];
      final info = old != null && old['mtime'] == mtime && old['size'] == st.size
          ? old
          : _parseTail(f, mtime, st.size);
      if (info != null) out[f.path] = info;
    }
    return out;
  }

  @visibleForTesting
  static Map<String, Map<String, dynamic>> debugScan(
          String home, Map<String, Map<String, dynamic>> known) =>
      _scan(home, known);
  @visibleForTesting
  static Map<String, dynamic> debugJudge(Map<String, dynamic> raw) =>
      _judge(raw);

  static List<Map<String, dynamic>> _readEntries(File f, int fromEnd) {
    final raf = f.openSync();
    try {
      final len = raf.lengthSync();
      final start = len > fromEnd ? len - fromEnd : 0;
      raf.setPositionSync(start);
      final bytes = raf.readSync(len - start);
      final text = utf8.decode(bytes, allowMalformed: true);
      final lines = text.split('\n');
      if (start > 0 && lines.isNotEmpty) lines.removeAt(0); // partial line
      final out = <Map<String, dynamic>>[];
      for (final l in lines) {
        if (l.isEmpty) continue;
        try {
          out.add((jsonDecode(l) as Map).cast<String, dynamic>());
        } catch (_) {}
      }
      return out;
    } finally {
      raf.closeSync();
    }
  }

  /// What the transcript says, without judging how long ago that was.
  static Map<String, dynamic>? _parseTail(File f, int mtime, int size) {
    final es = _readEntries(f, 400000);
    if (es.isEmpty) return null;
    String? title, cwd, lastText, tool, ask;
    var state = 'idle';
    for (final e in es) {
      final t = e['type'];
      if (t == 'ai-title') title = e['aiTitle'] as String? ?? title;
      if (t == 'custom-title') title = e['customTitle'] as String? ?? title;
      cwd = e['cwd'] as String? ?? cwd;
      if (t == 'assistant' || t == 'user') {
        final content = (e['message'] as Map?)?['content'];
        if (content is List) {
          for (final c in content.whereType<Map>()) {
            if (c['type'] == 'text' && t == 'assistant') {
              lastText = c['text'] as String?;
              state = 'your-turn';
              tool = ask = null;
            } else if (c['type'] == 'tool_use') {
              tool = c['name'] as String?;
              ask = _asking(c['input']);
              state = 'tool';
            } else if (c['type'] == 'tool_result') {
              state = 'working';
              tool = ask = null;
            }
          }
        } else if (content is String && t == 'user') {
          state = 'working';
        }
      }
    }
    final firstLine = (lastText ?? '').trim().split('\n').first;
    return {
      'session': f.uri.pathSegments.last.replaceAll('.jsonl', ''),
      'file': f.path,
      'title': title ?? (cwd ?? '').split('/').last,
      'cwd': cwd ?? '',
      'state': state,
      'tool': tool,
      if (ask != null) 'ask': ask,
      'last': firstLine.length > 160 ? '${firstLine.substring(0, 160)}…' : firstLine,
      // The whole last answer, for agents that asked it something.
      'reply': (lastText ?? '').length > 12000
          ? '${lastText!.substring(0, 12000)}…'
          : (lastText ?? ''),
      'mtime': mtime,
      'size': size,
    };
  }

  /// What exactly the pending tool call would do: the command, the file, the
  /// address. Shown to the owner before they say yes, so never shortened
  /// without saying so.
  static String? _asking(Object? input) {
    if (input is! Map) return null;
    final s = [
      for (final k in const [
        'command', 'file_path', 'notebook_path', 'url', 'query', 'pattern',
        'plan', 'prompt'
      ])
        if (input[k] is String) input[k] as String,
      if (input['questions'] case final List q)
        for (final x in q.whereType<Map>()) '${x['question'] ?? ''}',
    ].where((x) => x.trim().isNotEmpty).join('\n').trim();
    if (s.isEmpty) return null;
    return s.length > 4000
        ? '${s.substring(0, 4000)}\n… ${s.length} characters in all. Open the session to see the rest.'
        : s;
  }

  /// [raw] as of now: the same unfinished tool call means "working" at first
  /// and "waiting for you" a little later.
  static Map<String, dynamic> _judge(Map<String, dynamic> raw) {
    var state = raw['state'] as String;
    final tool = raw['tool'] as String?;
    final age = DateTime.now().millisecondsSinceEpoch - (raw['mtime'] as int);
    // A tool call with no result for a while = waiting on a permission prompt.
    if (state == 'tool' && age > 8000) state = 'approval';
    // These finish in a blink unless something is blocking them. Shell
    // commands, sub-agents and web calls can simply take long, so for those
    // "waiting" is only a guess: shown on the board, never alerted.
    final sure = state == 'approval' &&
        const {'Edit', 'Write', 'MultiEdit', 'NotebookEdit', 'ExitPlanMode',
          'AskUserQuestion'}.contains(tool);
    if ((state == 'working' || state == 'tool') && age > 120000) state = 'idle';
    return {...raw, 'state': state, 'sure': sure}..remove('size');
  }

  // --- live transcript feed ---------------------------------------------------

  static List<Map<String, dynamic>> _items(List<Map<String, dynamic>> es) {
    final out = <Map<String, dynamic>>[];
    for (final e in es) {
      final t = e['type'];
      if (t != 'assistant' && t != 'user') continue;
      if (e['isSidechain'] == true) continue;
      final content = (e['message'] as Map?)?['content'];
      if (content is String && t == 'user') {
        if (content.startsWith('<')) continue; // caveats / command noise
        out.add({'k': 'you', 'text': _clip(content)});
      } else if (content is List) {
        for (final c in content.whereType<Map>()) {
          switch (c['type']) {
            case 'text':
              final txt = c['text'] as String? ?? '';
              if (txt.trim().isEmpty || txt.startsWith('<')) break;
              out.add({'k': t == 'assistant' ? 'claude' : 'you', 'text': _clip(txt)});
            case 'tool_use':
              final input = c['input'];
              final hint = input is Map
                  ? (input['description'] ?? input['command'] ?? input['file_path'] ??
                          input['pattern'] ?? '')
                      .toString()
                  : '';
              out.add({'k': 'tool', 'text': '${c['name']}  ${_clip(hint, 120)}'});
          }
        }
      }
    }
    return out;
  }

  static String _clip(String s, [int n = 1500]) =>
      s.length > n ? '${s.substring(0, n)}…' : s;

  void _openFeed(PeerSession peer, String path) {
    _feeds.remove(peer)?.cancel();
    final f = File(path);
    if (!path.startsWith('$_home/.claude/projects/') || !f.existsSync()) return;
    var pos = f.lengthSync();
    final first = _items(_readEntries(f, 300000));
    peer.send(Channels.agents, {
      't': 'tr',
      'file': path,
      'reset': true,
      'items': first.length > 60 ? first.sublist(first.length - 60) : first,
    });
    _feeds[peer] = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      try {
        final len = f.lengthSync();
        if (len <= pos) return;
        final raf = f.openSync();
        raf.setPositionSync(pos);
        final text = utf8.decode(raf.readSync(len - pos), allowMalformed: true);
        raf.closeSync();
        final cut = text.lastIndexOf('\n');
        if (cut < 0) return;
        pos += utf8.encode(text.substring(0, cut + 1)).length;
        final es = <Map<String, dynamic>>[];
        for (final l in text.substring(0, cut).split('\n')) {
          try {
            es.add((jsonDecode(l) as Map).cast<String, dynamic>());
          } catch (_) {}
        }
        final items = _items(es);
        if (items.isNotEmpty) {
          peer.send(Channels.agents, {'t': 'tr', 'file': path, 'items': items});
        }
      } catch (_) {}
    });
  }

  /// Type into a session running in an ordinary terminal tab (Warp has no
  /// automation API). Claude Code sets the tab title to the session name, so:
  /// bring the terminal forward, step through its tabs until the window
  /// title matches, paste the text (or press a key), Enter, then hand focus
  /// back to whatever app was in front. The clipboard is restored.
  Future<void> sendToTerminal(String title, {String? text, String? key}) async {
    if (!Platform.isMacOS) throw 'Sending to a terminal tab is macOS-only';
    final want = title.replaceAll('"', '').replaceAll('\\', '').trim();
    if (want.isEmpty) throw 'Session has no title to find its tab by';
    String esc(String v) => v.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
    final keyScript = switch (key) {
      'esc' => 'key code 53',
      'enter' => 'key code 36',
      final k? when RegExp(r'^[0-9]$').hasMatch(k) => 'keystroke "$k"',
      _ => null,
    };
    if (text != null) {
      // Paste is unicode-safe and lands as one bracketed paste in claude.
      final prev = await Process.run('pbpaste', []);
      final p = await Process.start('pbcopy', []);
      p.stdin.write(text);
      await p.stdin.close();
      await p.exitCode;
      try {
        await _typeInTab(esc(want), 'keystroke "v" using command down\n'
            '      delay 0.15\n      key code 36');
      } finally {
        final r = await Process.start('pbcopy', []);
        r.stdin.write(prev.stdout as String);
        await r.stdin.close();
      }
    } else if (keyScript != null) {
      await _typeInTab(esc(want), keyScript);
    }
  }

  Future<void> _typeInTab(String want, String action) async {
    final script = '''
set want to "$want"
tell application "System Events"
  set prevApp to name of first application process whose frontmost is true
end tell
set found to false
repeat with appName in {"Warp", "Terminal", "iTerm2"}
  if found then exit repeat
  if application appName is running then
    tell application appName to activate
    repeat 20 times
      tell application "System Events" to set n to count windows of process appName
      if n > 0 then exit repeat
      delay 0.1
    end repeat
    tell application "System Events" to tell process appName
      repeat with w in windows
        if found then exit repeat
        perform action "AXRaise" of w
        delay 0.1
        repeat 25 times
          if name of front window contains want then
            set found to true
            exit repeat
          end if
          keystroke "]" using {command down, shift down}
          delay 0.35
        end repeat
      end repeat
      if found then
        $action
      end if
    end tell
  end if
end repeat
delay 0.2
if prevApp is not "tether" then
  try
    tell application prevApp to activate
  end try
end if
if not found then error "tab not found"
''';
    final r = await Process.run('osascript', ['-e', script]);
    if (r.exitCode != 0) {
      final err = (r.stderr as String).trim();
      throw err.contains('tab not found')
          ? 'Could not find the tab "$want". If its Warp window is on another '
              'desktop or full screen, move it to this desktop once.'
          : 'Typing into the terminal needs Accessibility for Hostpocket: $err';
    }
  }

  /// Resume an existing conversation inside a NEW shared tmux session.
  Future<String> continueShared(String session, String cwd) async {
    final t = tmux;
    final c = realClaude;
    if (t == null) throw 'Set up shared sessions first (needs tmux)';
    if (c == null) throw 'claude not found on this computer';
    final name =
        'claude-${cwd.split('/').last.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '-')}-${DateTime.now().millisecondsSinceEpoch % 100000}';
    final r = await Process.run(t, [
      '-L', sock, '-f', '$_home/.tether/tmux.conf',
      'new-session', '-d', '-s', name, '-c', cwd, c, '--resume', session,
    ]);
    if (r.exitCode != 0) throw 'tmux: ${(r.stderr as String).trim()}';
    return name;
  }
}
