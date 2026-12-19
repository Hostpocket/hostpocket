import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One command an agent started: runs in its own process group, with the
/// environment the owner's terminal has, and keeps the end of its output.
class AgentJob {
  AgentJob(this.id, this.command, this.cwd);
  final String id, command, cwd;

  String state = 'waiting for approval';
  int? exit;
  DateTime? _started, _ended;
  Process? _p;
  Timer? _limit;
  final _changed = StreamController<void>.broadcast();

  static const _keep = 400000, maxTime = Duration(hours: 2);
  final _text = StringBuffer();
  int _dropped = 0;
  int get length => _dropped + _text.length;
  bool get over => const {'done', 'denied', 'stopped', 'failed', 'timed out'}
      .contains(state);
  int get seconds => _started == null
      ? 0
      : (_ended ?? DateTime.now()).difference(_started!).inSeconds;

  void end(String how) {
    state = how;
    _ended = DateTime.now();
    _limit?.cancel();
    if (!_changed.isClosed) _changed.add(null);
  }

  /// PATH, JAVA_HOME and friends as a terminal window has them. An app opened
  /// from the Dock gets almost none of that. Read once.
  static Future<Map<String, String>>? _env;
  static Future<Map<String, String>> shellEnv() => _env ??= () async {
        final base = Map.of(Platform.environment);
        if (!Platform.isMacOS && !Platform.isLinux) return base;
        try {
          final sh = base['SHELL'] ?? '/bin/zsh';
          final p = await Process.start(
              sh, ['-ilc', r"printf '\0HP\0'; /usr/bin/env -0"],
              environment: {'TERM': 'dumb'});
          unawaited(p.stdin.close());
          unawaited(p.stderr.drain<void>());
          final bytes = await p.stdout
              .fold(<int>[], (List<int> a, b) => a..addAll(b)).timeout(
                  const Duration(seconds: 8), onTimeout: () {
            p.kill(ProcessSignal.sigkill);
            return <int>[];
          });
          final parts = utf8.decode(bytes, allowMalformed: true).split('\x00');
          final at = parts.indexOf('HP');
          if (at < 0) return base;
          return {
            for (final l in parts.skip(at + 1))
              if (l.indexOf('=') case final i when i > 0)
                l.substring(0, i): l.substring(i + 1),
          };
        } catch (_) {
          return base;
        }
      }();

  Future<void> start() async {
    _started = DateTime.now();
    state = 'running';
    try {
      final env = {
        ...await shellEnv(),
        'TERM': 'dumb',
        'NO_COLOR': '1',
        'PAGER': 'cat',
        'GIT_PAGER': 'cat'
      };
      final (exe, args) = Platform.isWindows
          ? (
              'powershell',
              ['-NoProfile', '-NonInteractive', '-Command', command]
            )
          // Own group, so stopping it stops everything it started. Awake while
          // it runs, so a long build isn't cut short by the Mac dozing off.
          : (
              '/usr/bin/perl',
              [
                '-e',
                r'setpgrp(0,0); exec { $ARGV[0] } @ARGV',
                '--',
                if (Platform.isMacOS) ...['/usr/bin/caffeinate', '-i'],
                Platform.isMacOS ? '/bin/zsh' : '/bin/sh',
                '-c',
                command,
              ]
            );
      final p = _p = await Process.start(exe, args,
          workingDirectory: cwd,
          environment: env,
          includeParentEnvironment: false);
      unawaited(p.stdin.close().catchError((_) {}));
      if (over) return kill();
      void add(List<int> b) {
        _text.write(utf8.decode(b, allowMalformed: true));
        if (_text.length > _keep * 2) {
          final s = _text.toString(), cut = s.length - _keep;
          _dropped += cut;
          _text
            ..clear()
            ..write(s.substring(cut));
        }
        _changed.add(null);
      }

      final out = p.stdout.listen(add).asFuture<void>(),
          err = p.stderr.listen(add).asFuture<void>();
      _limit = Timer(maxTime, () {
        kill();
        end('timed out');
      });
      unawaited(p.exitCode.then((c) async {
        // Something left running in the background may hold the pipes open.
        await Future.wait([out, err])
            .timeout(const Duration(seconds: 1), onTimeout: () => const [])
            .catchError((_) => const <void>[]);
        exit = c;
        if (!over) end('done');
      }));
    } catch (e) {
      _text.write('$e'.split('\n').first);
      end('failed');
    }
  }

  void kill() {
    final p = _p;
    if (p == null) return;
    if (Platform.isWindows) {
      Process.run('taskkill', ['/pid', '${p.pid}', '/t', '/f']);
      return;
    }
    Process.run('/bin/kill', ['-TERM', '-${p.pid}']);
    Timer(const Duration(seconds: 3),
        () => Process.run('/bin/kill', ['-KILL', '-${p.pid}']));
  }

  void stop() {
    if (over) return;
    kill();
    end('stopped');
  }

  /// Until it is over, or [wait] has passed.
  Future<void> settled(Duration wait) async {
    if (over) return;
    final done = Completer<void>();
    final sub = _changed.stream.listen((_) {
      if (over && !done.isCompleted) done.complete();
    });
    await done.future.timeout(wait, onTimeout: () {});
    await sub.cancel();
  }

  static final _codes = RegExp(
      r'\x1b(\[[0-?]*[ -/]*[@-~]|\][^\x07\x1b]*(\x07|\x1b\\)|[@-Z\\-_])');

  /// Plain text: no colours, and of a progress line only its last state.
  static String plain(String s) => s
      .replaceAll(_codes, '')
      .replaceAll('\r\n', '\n')
      .split('\n')
      .map((l) => l.contains('\r')
          ? l
              .substring(l.lastIndexOf('\r', l.length - 2) + 1)
              .replaceAll('\r', '')
          : l)
      .join('\n');

  static const page = 16000;

  /// The end of the output, or what came after [since].
  ({String text, int from, int next}) output([int? since]) {
    final s = _text.toString();
    final from = (since ?? length - page).clamp(_dropped, length);
    final to = (from + page).clamp(from, length);
    return (
      text: s.substring(from - _dropped, to - _dropped),
      from: from,
      next: to
    );
  }
}
