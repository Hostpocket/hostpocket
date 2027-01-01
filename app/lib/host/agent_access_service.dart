import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../bridge/input_shim.dart';
import '../core/agent_access.dart';
import '../core/auth.dart';
import '../core/protocol.dart';
import '../session/peer_session.dart';
import '../session/tunnel_session.dart';
import '../signaling/servers.dart';
import '../signaling/signaling_client.dart';
import 'agent_job.dart';
import 'agent_rules.dart';
import 'claude_sessions.dart';

/// What agents can reach on this computer, so tests can stand in for it.
class AgentReach {
  AgentReach(
      {required this.shim,
      required this.display,
      required this.sessions,
      required this.notify,
      required this.about,
      this.elements,
      this.windows,
      this.focus,
      this.axAct,
      this.idle,
      this.frontApp,
      this.activate});
  final InputShim shim;
  final Future<DisplayRect> Function() display;
  final ClaudeSessions sessions;

  /// A message for the owner's phone; false when none is connected.
  final bool Function(String text) notify;

  /// Name, system, battery.
  final Future<Map<String, dynamic>> Function() about;

  /// The window in front by name, every open window, and bringing one forward
  /// (AppCatalog). Null where the system can't do it.
  final Future<Map<String, dynamic>> Function()? elements;
  final Future<List<Map<String, dynamic>>> Function()? windows;
  final Future<void> Function(Map<String, dynamic> window, int? tab)? focus;

  /// Press or focus element `ref` of the last [elements] read, through
  /// Accessibility: no pointer, no stealing the owner's mouse. Null: unknown.
  final Future<String> Function(int ref, String action)? axAct;

  /// Seconds since the last keyboard/mouse event on the computer (ours too).
  final Future<double> Function()? idle;

  /// The app in front, by name (cheap). Null: unknown.
  final Future<String> Function()? frontApp;

  /// Bring a running app forward by name.
  final Future<bool> Function(String name)? activate;
}

class _Pass {
  _Pass(this.id, this.name, this.level, this.key, this.expires);
  final String id, name;
  final AgentLevel level;
  final List<int> key;
  DateTime expires;
  bool warned = false; // told the owner it ends soon
  DateTime? lastSeen;
  final signals = <Uri, SignalingClient>{};
  PeerSession? peer;
  bool gone = false;
  final yesTo = <String>{};
  final jobs = <String, AgentJob>{};
  final calls = <DateTime>[];
  int lastJob = 0;
  final taken = <String>{};
  final listening = <Uri>{};
  (int, int)? shot; // size of the last screenshot it saw

  /// Running a recipe the owner saved (and so already read): its ordinary
  /// steps go ahead; private things and questions still ask.
  bool inRecipe = false;

  /// The app the agent means to work in: what it opened, switched to or last
  /// looked at. Keys and typing go only there.
  String expectApp = '';

  /// Set by stop on a background task: the next mouse/keyboard step ends it.
  bool stopTasks = false;

  /// What the agent last saw ("e12" means e12 of this): ref -> kind+name.
  Map<int, String> seen = {};

  /// Tool calls running in the background (`background: true`), by id t1….
  final tasks = <String, _Task>{};
  int lastTask = 0;

  /// Which window that was ("app|window"): ids never carry over to another.
  String seenWindow = '';

  /// The lines of that look, by id: after an action, only what changed is sent.
  Map<String, String> seenLines = {};

  /// Fields filled since the last check: (field, text). Checked on the next look.
  final fills = <(String, String)>[];

  bool get live => !gone && DateTime.now().isBefore(expires);
}

/// A tool call running in the background: the same answer, later.
class _Task {
  _Task(this.tool, this.started);
  final String tool;
  final DateTime started;
  Map<String, dynamic>? result;
  String? error;
  bool stopped = false;
  final done = Completer<void>();
  String get state => error != null ? 'failed' : result != null ? 'done' : 'running';
}

/// Lets agents the owner invited use this computer, within what the owner
/// allowed. Each invitation has its own room on the signaling server and its
/// own connection, so an agent never disturbs the phone.
class AgentAccess extends ChangeNotifier implements AgentOwner {
  AgentAccess(
      {required this.server,
      required this.reach,
      this.logDir,
      this.askFor = const Duration(minutes: 10)});
  final Uri server;
  final AgentReach reach;
  final Directory? logDir;

  /// How long a request waits for the owner.
  final Duration askFor;

  static const _key = 'tether.agent_passes.v1',
      site = 'https://hostpocket-app.vercel.app/agent/';
  final _passes = <String, _Pass>{};
  final _asks = <String, (AgentAsk, Completer<(bool, bool)>)>{};
  final _did = <AgentDid>[];
  Timer? _clock;
  bool _running = false;

  AgentState get state => AgentState(
        passes: [
          for (final p in _passes.values)
            AgentPass(
                id: p.id,
                name: p.name,
                level: p.level,
                expires: p.expires,
                lastSeen: p.lastSeen,
                online: p.peer != null)
        ],
        asks: [for (final a in _asks.values) a.$1],
        did: List.of(_did),
      );

  // --- owner --------------------------------------------------------------------

  Future<void> start() async {
    _running = true;
    final prefs = await SharedPreferences.getInstance();
    try {
      for (final j in (jsonDecode(prefs.getString(_key) ?? '[]') as List)
          .cast<Map<String, dynamic>>()) {
        final p = _Pass(
            j['id'] as String,
            j['name'] as String,
            AgentLevel.parse(j['level']),
            base64Decode(j['key'] as String),
            DateTime.parse(j['until'] as String));
        if (p.live) _open(p);
      }
    } catch (_) {/* damaged: nobody gets in, the owner makes a new link */}
    Servers.changed.addListener(_serversChanged);
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      for (final p in _passes.values.where((p) => !p.live).toList()) {
        _close(p, 'Time is up');
      }
      // A day ahead, so a working agent isn't cut off by surprise.
      for (final p in _passes.values) {
        if (!p.warned &&
            p.expires.difference(DateTime.now()) < const Duration(hours: 24)) {
          p.warned = true;
          reach.notify(
              '${p.name}\'s access ends in under a day. Open Agents and tap Keep to give it 7 more days, same link.');
        }
      }
    });
    notifyListeners();
  }

  Future<void> shutdown() async {
    _running = false;
    _clock?.cancel();
    Servers.changed.removeListener(_serversChanged);
    for (final p in _passes.values.toList()) {
      _close(p, null, forget: false);
    }
  }

  @override
  Future<String> create(
      {required String name,
      required AgentLevel level,
      required Duration lasts}) async {
    final clean = name.replaceAll(RegExp(r'[\x00-\x1f]'), ' ').trim();
    if (lasts > maxLife) lasts = maxLife;
    final id = _random(15), secret = _random(40);
    final p = _Pass(
        id,
        clean.isEmpty ? 'Agent' : clean.substring(0, min(40, clean.length)),
        level,
        await _keyOf(secret),
        DateTime.now().add(lasts));
    _open(p);
    _log(p.name, 'Invited (${level.label.toLowerCase()})', 'ok');
    await _save();
    notifyListeners();
    final custom = !Servers.isPublic(server)
        ? '.${base64Url.encode(utf8.encode('$server')).replaceAll('=', '')}'
        : '';
    return '$site#$id.$secret$custom';
  }

  /// Longest a link stays open without the owner renewing it.
  static const maxLife = Duration(days: 7);

  @override
  void extend(String passId) {
    final p = _passes[passId];
    if (p == null || !p.live) return;
    p.expires = DateTime.now().add(maxLife);
    p.warned = false;
    _log(p.name, 'Kept for 7 more days', 'ok');
    unawaited(_save());
    notifyListeners();
  }

  @override
  void stop(String passId) {
    final p = _passes[passId];
    if (p != null) _close(p, 'Stopped by you');
  }

  @override
  void answer(String askId, {required bool yes, bool always = false}) {
    final a = _asks.remove(askId);
    if (a == null) return;
    a.$2.complete((yes, always));
    notifyListeners();
  }

  void _serversChanged() {
    if (!_running) return;
    for (final p in _passes.values.where((p) => p.live)) {
      _listen(p);
    }
  }

  void _open(_Pass p) {
    _passes[p.id] = p;
    if (_running) _listen(p);
  }

  void _close(_Pass p, String? why, {bool forget = true}) {
    p.gone = true;
    for (final j in p.jobs.values) {
      j.stop();
    }
    for (final a in _asks.values.where((a) => a.$1.agent == p.name).toList()) {
      _asks.remove(a.$1.id);
      a.$2.complete((false, false));
    }
    unawaited(p.peer?.close());
    for (final s in [...p.signals.values]) {
      unawaited(s.close().catchError((_) {}));
    }
    p.peer = null;
    if (!forget) return;
    _passes.remove(p.id);
    if (why != null) _log(p.name, why, 'ended');
    unawaited(_save());
    notifyListeners();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _key,
        jsonEncode([
          for (final p in _passes.values)
            {
              'id': p.id,
              'name': p.name,
              'level': p.level.name,
              'key': base64Encode(p.key),
              'until': p.expires.toIso8601String()
            },
        ]));
  }

  static String _random(int n) {
    const abc = 'abcdefghijkmnpqrstuvwxyz23456789';
    final r = Random.secure();
    return List.generate(n, (_) => abc[r.nextInt(abc.length)]).join();
  }

  static Future<List<int>> _keyOf(String secret) async =>
      (await Sha256().hash(utf8.encode('hostpocket-agent|$secret'))).bytes;

  void _log(String agent, String what, String outcome) {
    final d =
        AgentDid(DateTime.now(), agent, AgentRules.hideSecrets(what), outcome);
    _did.insert(0, d);
    if (_did.length > 200) _did.removeLast();
    final dir = logDir;
    if (dir == null) return;
    try {
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
        if (!Platform.isWindows) {
          Process.runSync('/bin/chmod', ['700', dir.path]);
        }
      }
      final f = File('${dir.path}/agent-log.jsonl');
      if (f.existsSync() && f.lengthSync() > 2000000) {
        f.renameSync('${f.path}.1');
      }
      f.writeAsStringSync('${jsonEncode(d.toJson())}\n', mode: FileMode.append);
    } catch (_) {}
  }

  // --- connection ------------------------------------------------------------------

  /// On every public server, like the computer itself: an agent's network
  /// may reach only some of them.
  void _listen(_Pass p) {
    final want = Servers.isPublic(server) ? Servers.all : [server];
    for (final u in want) {
      if (!p.listening.add(u)) continue;
      unawaited(_listenOn(p, u).whenComplete(() => p.listening.remove(u)));
    }
  }

  Future<void> _listenOn(_Pass p, Uri u) async {
    bool wanted() =>
        _running &&
        p.live &&
        (!Servers.isPublic(server) || Servers.all.contains(u));
    while (wanted()) {
      try {
        final s = p.signals[u] = await SignalingClient.connect(
            u, 'HP-AGENT-${p.id}', 'host',
            legacyFallback: !Servers.isPublic(server) || Servers.all.length == 1);
        await for (final m in s.messages) {
          if (!p.live) break;
          if (m['type'] == 'peer-joined') {
            unawaited(_meet(p, s).catchError((_) {}));
          }
        }
      } catch (_) {}
      p.signals.remove(u);
      if (wanted()) await Future<void>.delayed(const Duration(seconds: 4));
    }
    await p.signals.remove(u)?.close().catchError((_) {});
  }

  Future<void> _meet(_Pass p, SignalingClient s) async {
    final early = <Map<String, dynamic>>[];
    final sub = s.signals.listen(early.add);
    // The one before keeps working until the newcomer has proved itself, but
    // must not react to the newcomer's connection set-up.
    p.peer?.stopSignaling();
    final peer = await PeerSession.asHost(s, replay: early, taken: p.taken);
    await sub.cancel();
    // Where the agent runs, direct connections are often not possible.
    unawaited(peer.tunnelAsked.then((asked) async {
      if (p.peer == peer || peer.isClosed) return;
      final t = await TunnelSession.forAgent(s, asked, p.key);
      unawaited(peer.close());
      await admit(p.id, t);
    }).catchError((_) {}));
    await admit(p.id, peer);
  }

  /// Check who it is, then serve it. [peer] is a fresh connection.
  @visibleForTesting
  Future<bool> admit(String passId, PeerSession peer) async {
    final p = _passes[passId];
    if (p == null || !p.live) {
      await peer.close();
      return false;
    }
    try {
      await peer.ready(Channels.control).timeout(const Duration(seconds: 30));
      final nonce = MasterPassword.randomBytes(32),
          binding = await peer.binding();
      if (binding == null) throw StateError('no binding');
      final reply = peer
          .on(Channels.control)
          .firstWhere((m) => m['t'] == 'auth-proof')
          .timeout(const Duration(seconds: 30));
      peer.send(Channels.control, {
        't': 'auth-challenge',
        'b': 2,
        'agent': true,
        'nonce': base64Encode(nonce)
      });
      final proof = base64Decode('${(await reply)['proof']}');
      if (!MasterPassword.constantTimeEquals(
          proof,
          await MasterPassword.proof(
              p.key, binding.message('remote', nonce)))) {
        throw StateError('wrong secret');
      }
      if (!p.live) throw StateError('ended');
      final old = p.peer;
      p.peer = peer;
      p.lastSeen = DateTime.now();
      unawaited(old?.close());
      peer.on(Channels.agents).listen((m) => _call(p, peer, m));
      peer.send(Channels.control, {
        't': 'auth-result',
        'ok': true,
        'hp': base64Encode(
            await MasterPassword.proof(p.key, binding.message('host', nonce))),
        'name': p.name,
        'level': p.level.name,
        'levelText': '${p.level.label}. ${p.level.what}',
        'until': p.expires.toIso8601String(),
        ...await reach.about(),
      });
      _log(p.name, 'Connected', 'ok');
      notifyListeners();
      unawaited(peer.done.then((_) {
        if (identical(p.peer, peer)) {
          p.peer = null;
          notifyListeners();
        }
      }));
      return true;
    } catch (_) {
      try {
        peer.send(Channels.control, {
          't': 'auth-result',
          'ok': false,
          'reason': 'This link is not valid any more.'
        });
        await Future<void>.delayed(const Duration(milliseconds: 100));
      } catch (_) {}
      await peer.close();
      return false;
    }
  }

  Future<void> _call(_Pass p, PeerSession peer, Map<String, dynamic> m) async {
    if (m['t'] != 'call') return;
    Map<String, dynamic> out;
    final now = DateTime.now();
    p.calls.removeWhere((t) => now.difference(t).inSeconds >= 60);
    p.lastSeen = now;
    if (!p.live) {
      out = {'error': 'This access has ended.'};
    } else if (p.calls.length >= 240) {
      out = {
        'error':
            'Too many calls. Wait a minute, and use `wait` instead of asking again and again.'
      };
    } else {
      p.calls.add(now);
      try {
        out = await use(p.id, '${m['name']}',
            (m['args'] as Map? ?? const {}).cast<String, dynamic>());
      } on AgentSays catch (e) {
        out = {'error': e.text};
      } catch (e) {
        out = {'error': '$e'.split('\n').first};
      }
    }
    // In pieces: one data channel message has a size limit.
    final s = jsonEncode(out);
    const piece = 48000;
    final n = (s.length / piece).ceil();
    for (var i = 0; i < n; i++) {
      peer.send(Channels.agents, {
        't': 'result',
        'id': m['id'],
        'part': i,
        'of': n,
        's': s.substring(i * piece, min(s.length, (i + 1) * piece)),
      });
      if (i % 16 == 15) {
        while (await peer.queued(Channels.agents) > 1 << 20) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }
    }
  }

  // --- asking the owner --------------------------------------------------------------

  int _askNo = 0;

  Future<bool> _ok(_Pass p,
      {required String title,
      required String detail,
      String? where,
      String? always,
      String? why,
      String? grant}) async {
    final key = grant ?? always;
    if (key != null && p.yesTo.contains(key)) return true;
    if (p.inRecipe && always != null) return true;
    if (_asks.values.where((a) => a.$1.agent == p.name).length >= 5) {
      throw const AgentSays(
          'Five requests are already waiting for the owner. Wait for those first.');
    }
    final a = AgentAsk(
        id: 'q${++_askNo}',
        agent: p.name,
        title: title,
        detail: detail,
        where: where,
        always: always,
        why: why);
    final c = Completer<(bool, bool)>();
    _asks[a.id] = (a, c);
    notifyListeners();
    final (yes, all) = await c.future.timeout(askFor, onTimeout: () {
      _asks.remove(a.id);
      notifyListeners();
      return (false, false);
    });
    if (yes && all && key != null) p.yesTo.add(key);
    return yes && p.live;
  }

  // --- what an agent can do -------------------------------------------------------------

  static String _home() =>
      Platform.environment['HOME'] ??
      Platform.environment['USERPROFILE'] ??
      '.';
  static String _path(Object? v, [String? base]) {
    var s = '${v ?? ''}'.trim();
    if (s.isEmpty) return base ?? _home();
    if (s == '~' || s.startsWith('~/')) s = _home() + s.substring(1);
    return s.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(s)
        ? s
        : '${base ?? _home()}/$s';
  }

  static Duration _wait(Object? v, int normal) => Duration(
      milliseconds:
          ((v is num ? v.toDouble() : normal).clamp(0, 55) * 1000).round());

  Map<String, dynamic> _report(AgentJob j, [int? since]) {
    final o = j.output(since),
        text = AgentRules.hideSecrets(AgentJob.plain(o.text));
    return {
      'job': j.id,
      'state': j.state,
      if (j.exit != null) 'exit': j.exit,
      'seconds': j.seconds,
      'output': text,
      if (o.from > 0 && since == null)
        'note': 'Only the end is shown. Use job with since=0 for the start.',
      'next': o.next,
      if (o.next < j.length) 'more': true,
      if (j.state == 'waiting for approval')
        'hint':
            'The owner was asked. Call job with id ${j.id} and wait=50 until it changes.',
      if (j.state == 'running')
        'hint':
            'Still running. Call job with id ${j.id}, wait=50 and since=${o.next}.',
      if (j.state == 'denied')
        'hint':
            'The owner said no or did not answer. Do not try to get around it. Ask them what they would prefer.',
    };
  }

  // --- the owner, from their own phone -------------------------------------------
  // Same engine as agents (plans, recipes), but it's the owner: no network
  // room, no approvals for ordinary steps, and it never expires.
  static const _ownerId = 'owner';
  late final _owner = _Pass(_ownerId, 'You', AgentLevel.full, const [],
      DateTime(9999))..inRecipe = true;

  /// Saved recipes, for the phone's Quick Open.
  Future<List<Map<String, dynamic>>> recipeList() async =>
      [for (final r in await _recipes()) {..._recipeOut(r), 'plan': r['plan']}];

  /// The owner runs a saved recipe from their phone.
  Future<Map<String, dynamic>> runRecipeAsOwner(
          String name, Map<String, String> fill) =>
      use(_ownerId, 'recipe', {'name': name, 'with': fill});

  @visibleForTesting
  void debugShot(String passId, int w, int h) => _passes[passId]!.shot = (w, h);

  @visibleForTesting
  Future<Map<String, dynamic>> use(
      String passId, String tool, Map<String, dynamic> a) async {
    final p = passId == _ownerId ? _owner : _passes[passId]!;
    // Any longer tool can run in the background and be followed with job,
    // the same way as a command.
    const backgroundable = {'do', 'recipe', 'act', 'tell', 'reply', 'find'};
    if (a['background'] == true && backgroundable.contains(tool)) {
      if (p.tasks.values.where((t) => t.state == 'running').length >= 4) {
        throw const AgentSays('Four things already run in the background. Wait for one with job.');
      }
      final id = 't${++p.lastTask}';
      final t = p.tasks[id] = _Task(tool, DateTime.now());
      final args = {...a}..remove('background');
      unawaited(use(passId, tool, args).then((r) => t.result = r, onError: (Object e) {
        t.error = e is AgentSays ? e.text : '$e';
      }).whenComplete(() => t.done.complete()));
      return {
        'job': id,
        'state': 'running',
        'hint': 'Call job with id $id and wait=50 until it is done.',
      };
    }
    final task = p.tasks['${a['id'] ?? a['job']}'];
    if (task != null && (tool == 'job' || tool == 'stop')) {
      if (tool == 'stop') {
        task.stopped = true;
        p.stopTasks = true; // checked between mouse/keyboard steps
      } else if (task.state == 'running') {
        await task.done.future.timeout(_wait(a['wait'], 0), onTimeout: () {});
      }
      return {
        'job': a['id'] ?? a['job'],
        'tool': task.tool,
        'state': task.stopped && task.state == 'running' ? 'stopping' : task.state,
        'seconds': DateTime.now().difference(task.started).inSeconds,
        if (task.result != null) 'result': task.result,
        if (task.error != null) 'error': task.error,
        if (task.state == 'running') 'hint': 'Still running. Call job again with wait=50.',
      };
    }
    AgentJob job() =>
        p.jobs['${a['id'] ?? a['job']}'] ??
        (throw const AgentSays('No such job. Call status for the list.'));
    switch (tool) {
      case 'status':
        return {
          ...await reach.about(),
          'access': '${p.level.label}. ${p.level.what}',
          'until': p.expires.toIso8601String(),
          'home': _home(),
          'recipes': [for (final r in await _recipes()) _recipeOut(r)],
          'jobs': [
            for (final j in p.jobs.values)
              {
                'id': j.id,
                'command': j.command,
                'state': j.state,
                'seconds': j.seconds
              }
          ],
        };

      case 'run':
        final cmd = '${a['command'] ?? ''}'.trim();
        if (cmd.isEmpty) throw const AgentSays('Give a command.');
        if (cmd.length > 8000) {
          throw const AgentSays(
              'That command is too long. Write a script file first, then run it.');
        }
        final cwd = _path(a['cwd']);
        if (!await Directory(cwd).exists()) {
          throw AgentSays('There is no folder $cwd.');
        }
        if (p.jobs.values.where((j) => !j.over).length >= 6) {
          throw const AgentSays(
              'Six jobs are already going. Stop or finish one first.');
        }
        final j = AgentJob('j${++p.lastJob}', cmd, cwd);
        p.jobs[j.id] = j;
        while (p.jobs.length > 40) {
          p.jobs.remove(
              p.jobs.values.firstWhere((x) => x.over, orElse: () => j).id);
        }
        // The folder counts too: `cat id_rsa` inside ~/.ssh.
        final why = Platform.isWindows
            ? 'It can change things.'
            : AgentRules.run(cmd, p.level) ??
                (AgentRules.touchesPrivate(cwd)
                    ? 'It touches keys or passwords.'
                    : null);
        unawaited(() async {
          if (why != null &&
              !await _ok(p,
                  title: 'Run a command',
                  detail: cmd,
                  where: cwd,
                  why: why,
                  always: AgentRules.kind(cmd))) {
            if (!j.over) j.end('denied');
            _log(p.name, cmd, 'not allowed');
            return;
          }
          if (j.over) return;
          _log(p.name, cmd, why == null ? 'ran' : 'ran with your yes');
          await j.start();
        }());
        await j.settled(_wait(a['wait'], 25));
        return _report(j);

      case 'job':
        final j = job();
        final since = a['since'] is num ? (a['since'] as num).toInt() : null;
        if (since == null || j.output(since).text.isEmpty) {
          await j.settled(_wait(a['wait'], 0));
        }
        return _report(j, since);

      case 'stop':
        final j = job()..stop();
        _log(p.name, 'Stopped: ${j.command}', 'ok');
        return _report(j);

      case 'read':
        final path = _path(a['path']);
        if (await FileSystemEntity.isDirectory(path)) {
          final l = [
            for (final e in await Directory(path).list().take(500).toList())
              e.path.split('/').last + (e is Directory ? '/' : '')
          ]..sort();
          return {'path': path, 'folder': l};
        }
        final f = File(path);
        if (!await f.exists()) throw AgentSays('There is no file $path.');
        // Where it really is, so a link can't hide it.
        final real = await f.resolveSymbolicLinks();
        if ((AgentRules.touchesPrivate(path) ||
                AgentRules.touchesPrivate(real)) &&
            !await _ok(p, title: 'Read a private file', detail: real)) {
          throw const AgentSays('The owner said no.');
        }
        _log(p.name, 'Read $path', 'ok');
        final size = await f.length(),
            from = (a['from'] is num ? (a['from'] as num).toInt() : 0)
                .clamp(0, size);
        final bytes = await f
            .openRead(from, min(size, from + 60000))
            .fold(<int>[], (List<int> x, b) => x..addAll(b));
        if (bytes.take(2000).contains(0)) {
          throw AgentSays('$path is not a text file ($size bytes).');
        }
        final end = from + bytes.length;
        return {
          'path': path,
          'size': size,
          'text':
              AgentRules.hideSecrets(utf8.decode(bytes, allowMalformed: true)),
          if (end < size) 'next': end
        };

      case 'write':
        final path = _path(a['path']), text = '${a['text'] ?? ''}';
        if (text.length > 2000000) {
          throw const AgentSays('That file is too big.');
        }
        final exists = await File(path).exists();
        final private = AgentRules.touchesPrivate(path) ||
            RegExp(r'/(\.[^/]+|Library/LaunchAgents/[^/]+)$').hasMatch(path) ||
            !path.startsWith('${_home()}/');
        if ((p.level != AgentLevel.full || private) &&
            !await _ok(p,
                title: exists ? 'Change a file' : 'Create a file',
                detail:
                    '$path\n\n${text.length > 3000 ? '${text.substring(0, 3000)}\n… ${text.length} characters in all' : text}',
                always: private
                    ? null
                    : 'write files in ${path.substring(0, path.lastIndexOf('/'))}')) {
          _log(p.name, 'Write $path', 'not allowed');
          throw const AgentSays('The owner said no.');
        }
        await File(path).parent.create(recursive: true);
        await File(path).writeAsString(text);
        _log(p.name, 'Wrote $path', 'ok');
        return {'path': path, 'written': text.length};

      case 'windows':
        await _maySee(p);
        final all = await _onMac(reach.windows);
        _log(p.name, 'Listed the open windows', 'ok');
        return {
          'windows': [
            for (final w in all.take(120))
              {
                'app': w['app'],
                'title': AgentRules.hideSecrets('${w['title']}'),
                if (w['minimized'] == true) 'minimized': true,
                if (w['tabs'] is List)
                  'tabs': [
                    for (final t in (w['tabs'] as List).take(60))
                      AgentRules.hideSecrets('${(t as Map)['title']}')
                  ],
              }
          ]
        };

      case 'switch':
        final name = '${a['app'] ?? ''}'.trim(),
            title = '${a['title'] ?? ''}'.trim();
        if (name.isEmpty && title.isEmpty) {
          throw const AgentSays(
              'Give an app, a title, or both. Call windows for the list.');
        }
        if (p.level != AgentLevel.full &&
            !await _ok(p,
                title: 'Switch to another window',
                detail: [name, title].where((s) => s.isNotEmpty).join(': '),
                always: 'switching windows')) {
          throw const AgentSays('The owner said no.');
        }
        final (w, tab) =
            pickWindow(await _onMac(reach.windows), app: name, title: title);
        await reach.focus!(w, tab);
        p.shot = null; // positions from before mean nothing now
        p.expectApp = '${w['app'] ?? ''}';
        _log(p.name, 'Switched to ${w['app']}: ${w['title']}', 'ok');
        return {'app': w['app'], 'title': w['title']};

      case 'look':
        await _maySee(p);
        final r = await _look();
        _log(p.name, 'Read the window ${r['app']}', 'ok');
        return _lookOut(r, p);

      case 'url':
        await _maySee(p);
        final r = await _look();
        final u = frontUrl(_items(r));
        return {
          'app': r['app'],
          'url': u == null ? null : AgentRules.hideSecrets(u),
          if (u == null) 'hint': 'No web address in the window in front. Switch to the browser.',
        };

      case 'clipboard':
        // pbcopy/pbpaste, PowerShell, or xclip (Linux).
        final (copyCmd, copyArgs, pasteCmd, pasteArgs) = Platform.isMacOS
            ? ('/usr/bin/pbcopy', const <String>[], '/usr/bin/pbpaste', const <String>[])
            : Platform.isWindows
                ? ('powershell', const ['-NoProfile', '-Command', r'$t=[Console]::In.ReadToEnd(); Set-Clipboard -Value $t'],
                    'powershell', const ['-NoProfile', '-Command', 'Get-Clipboard -Raw'])
                : ('xclip', const ['-selection', 'clipboard'], 'xclip', const ['-selection', 'clipboard', '-o']);
        final set = a['set'];
        if (set != null) {
          if (p.level != AgentLevel.full &&
              !await _ok(p,
                  title: 'Put text on the clipboard',
                  detail: '$set',
                  always: 'the clipboard')) {
            throw const AgentSays('The owner said no.');
          }
          final pr = await Process.start(copyCmd, copyArgs);
          pr.stdin.write('$set');
          await pr.stdin.close();
          await pr.exitCode;
          return {'copied': '$set'.length};
        }
        if (p.level != AgentLevel.full &&
            !await _ok(p,
                title: 'Read the clipboard',
                detail: 'See what was last copied on this computer.',
                always: 'the clipboard')) {
          throw const AgentSays('The owner said no.');
        }
        final r = await Process.run(pasteCmd, pasteArgs);
        final t = '${r.stdout}';
        return {'text': AgentRules.hideSecrets(t.length > 4000 ? '${t.substring(0, 4000)}…' : t)};

      case 'find':
        final q = '${a['query'] ?? a['q'] ?? ''}'.trim();
        if (q.isEmpty) throw const AgentSays('Give a word or part of an address.');
        final ql = q.toLowerCase();
        final tabs = <String>[];
        try {
          await _maySee(p);
          for (final w in await _onMac(reach.windows)) {
            if ('${w['title']}'.toLowerCase().contains(ql)) {
              tabs.add('${w['app']}: ${AgentRules.hideSecrets('${w['title']}')}');
            }
            for (final t in (w['tabs'] as List? ?? const [])) {
              final title = '${(t as Map)['title']}';
              if (title.toLowerCase().contains(ql)) {
                tabs.add('${w['app']} tab: ${AgentRules.hideSecrets(title)}');
              }
            }
          }
        } on AgentSays catch (_) {}
        final hist = await use(passId, 'history', {'query': q});
        return {
          'query': q,
          'open': tabs.take(20).toList(),
          ...hist,
          if (tabs.isNotEmpty)
            'hint': 'An open one: switch with its title. From history: open its url.',
        };

      case 'recipes':
        return {'recipes': [for (final r in await _recipes()) _recipeOut(r)]};

      case 'save':
        final name = '${a['name'] ?? ''}'.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9-]+'), '-');
        final plan = '${a['plan'] ?? ''}'.trim();
        final about = '${a['about'] ?? ''}'.trim();
        if (name.isEmpty || plan.isEmpty) {
          throw const AgentSays('Give a name like gchat-send, a short about, and the plan. Use {person} style blanks for what changes.');
        }
        parsePlan(plan); // fails early on a bad line
        if (!await _ok(p,
            title: 'Save a recipe: $name',
            detail: '${about.isEmpty ? '' : '$about\n\n'}$plan',
            why: 'Saved recipes run later without asking for each step.')) {
          throw const AgentSays('The owner said no.');
        }
        final all = (await _recipes()).where((r) => r['name'] != name).toList()
          ..add({'name': name, 'about': about, 'plan': plan, 'by': p.name, 'saved': DateTime.now().toIso8601String()});
        await _saveRecipes(all);
        _log(p.name, 'Saved recipe $name', 'ok');
        return {'saved': name, 'blanks': _blanks(plan), 'run': 'recipe with name $name'};

      case 'recipe':
        final name = '${a['name'] ?? ''}'.trim().toLowerCase();
        final r = (await _recipes()).where((x) => x['name'] == name).firstOrNull ??
            (throw AgentSays('No recipe called $name. Call recipes for the list.'));
        final fill = (a['with'] is Map ? (a['with'] as Map) : const {}).map((k, v) => MapEntry('$k', '$v'));
        var plan = '${r['plan']}';
        final missing = _blanks(plan).where((b) => !fill.containsKey(b)).toList();
        if (missing.isNotEmpty) {
          throw AgentSays('Fill in: ${missing.join(', ')}. Give them in "with", like {"${missing.first}": "…"}.');
        }
        fill.forEach((k, v) => plan = plan.replaceAll('{$k}', v.replaceAll('\n', ' ')));
        if (p.level != AgentLevel.full &&
            !await _ok(p,
                title: 'Run the recipe $name',
                detail: plan,
                always: 'recipe $name')) {
          throw const AgentSays('The owner said no.');
        }
        _log(p.name, 'Recipe $name', 'started');
        final was = p.inRecipe;
        p.inRecipe = true;
        try {
          return await use(passId, 'do', {'plan': plan});
        } finally {
          p.inRecipe = was;
        }

      case 'do':
        return _doPlan(passId, p, '${a['plan'] ?? a['steps'] ?? ''}');

      case 'screenshot':
        await _maySee(p);
        _log(p.name, 'Took a screenshot', 'ok');
        return _screenshot(p);

      case 'open':
        final what = '${a['what'] ?? ''}'.trim();
        final uri = Uri.tryParse(what),
            web =
                uri != null && (uri.scheme == 'https' || uri.scheme == 'http');
        if (what.isEmpty ||
            what.startsWith('-') ||
            (!web && what.contains(RegExp(r'[/:]')))) {
          throw const AgentSays(
              'Give an app name like "Google Chrome", or a web address.');
        }
        if (p.level != AgentLevel.full &&
            !await _ok(p,
                title: web ? 'Open a web page' : 'Open an app',
                detail: what,
                always: web ? 'pages on ${uri.host}' : 'opening $what')) {
          throw const AgentSays('The owner said no.');
        }
        final r = await (Platform.isWindows
            ? Process.run('powershell', [
                '-NoProfile',
                '-Command',
                'Start-Process -FilePath \$args[0]',
                what
              ])
            : Process.run(
                '/usr/bin/open', web ? [uri.toString()] : ['-a', what]));
        if (r.exitCode != 0) throw AgentSays('${r.stderr}'.trim());
        final front = reach.frontApp;
        if (web) {
          p.expectApp = ''; // whichever browser opens it
        } else {
          p.expectApp = what;
          // An app that was already running may stay behind the one in
          // front: bring it forward, and make sure it is there.
          if (front != null && !_sameApp(await front(), what)) {
            await reach.activate?.call(what);
            for (var i = 0; i < 20 && !_sameApp(await front(), what); i++) {
              await Future<void>.delayed(const Duration(milliseconds: 150));
            }
          }
        }
        _log(p.name, 'Opened $what', 'ok');
        return {
          'opened': what,
          if (front != null) 'in front': await front(),
        };

      case 'act':
        final steps = (a['steps'] as List? ?? const [])
            .whereType<Map>()
            .map((m) => m.cast<String, dynamic>())
            .take(30)
            .toList();
        if (steps.isEmpty) {
          throw const AgentSays(
              'Give steps, for example [{"press":"Search"},{"type":"hello"},{"key":"enter"}].');
        }
        if (_asks.values.any((x) => x.$1.agent == p.name)) {
          throw const AgentSays(
              'Something is waiting for the owner. Wait for that first.');
        }
        if (p.shot == null && steps.any((s) => s.keys.any(_byPosition.contains))) {
          throw const AgentSays(
              'Take a screenshot first. Positions are pixels in it. Or press something by its name: {"press":"Save"}.');
        }
        if (p.level != AgentLevel.full &&
            !await _ok(p,
                title: 'Use the mouse and keyboard',
                detail: steps.map(_say).join('\n'),
                always: 'mouse and keyboard')) {
          throw const AgentSays('The owner said no.');
        }
        _log(p.name, 'Mouse and keyboard: ${steps.map(_say).join(', ')}', 'ok');
        agentActing.value++;
        try {
          await _act(p, steps);
        } finally {
          Timer(const Duration(seconds: 1), () => agentActing.value--);
        }
        if (a['look'] == false) return {'done': steps.length};
        final byPlace = steps.any((s) => s.keys.any(_byPosition.contains));
        if (byPlace || a['look'] == 'picture') {
          await Future<void>.delayed(const Duration(milliseconds: 700));
          return {'done': steps.length, ...await _screenshot(p)};
        }
        try {
          return {'done': steps.length, 'now': await _afterLook(p)};
        } on AgentSays {
          return {'done': steps.length, ...await _screenshot(p)};
        }

      case 'ask':
        final q = '${a['question'] ?? ''}'.trim();
        if (q.isEmpty) {
          throw const AgentSays(
              'Give a question that can be answered with yes or no.');
        }
        final yes = await _ok(p, title: 'Has a question', detail: q);
        _log(p.name, 'Asked: $q', yes ? 'yes' : 'no');
        return {'answer': yes ? 'yes' : 'no, or no answer'};

      case 'notify':
        final t =
            '${a['text'] ?? ''}'.replaceAll(RegExp(r'[\x00-\x1f]'), ' ').trim();
        if (t.isEmpty) throw const AgentSays('Give a text.');
        return {
          'sent': reach.notify(
              '${p.name}: ${t.length > 240 ? '${t.substring(0, 239)}…' : t}')
        };

      case 'sessions':
        return {
          'sessions': [
            for (final s in await reach.sessions.list())
              {
                'title': s['title'],
                'state': s['state'],
                'folder': s['cwd'],
                'last': AgentRules.hideSecrets('${s['last'] ?? ''}'),
                if (a['full'] == true)
                  'reply': AgentRules.hideSecrets('${s['reply'] ?? ''}'),
                if (s['state'] == 'approval')
                  'waits for': AgentRules.hideSecrets(
                      '${s['tool'] ?? 'a tool'}: ${s['ask'] ?? 'see the session'}'),
              }
          ]
        };

      case 'tell':
        final title = '${a['session'] ?? ''}'.trim(),
            text = '${a['text'] ?? ''}'.trim();
        if (title.isEmpty || text.isEmpty) {
          throw const AgentSays(
              'Give the session title (see sessions) and a text.');
        }
        if (p.level != AgentLevel.full &&
            !await _ok(p,
                title: 'Write to Claude Code',
                detail: text,
                where: title,
                always: 'messages to “$title”')) {
          throw const AgentSays('The owner said no.');
        }
        final before = (await reach.sessions.list())
            .where((x) => x['title'] == title)
            .firstOrNull;
        await reach.sessions.sendToTerminal(title, text: text);
        _log(p.name, 'Told “$title”: $text', 'ok');
        // Wait for its answer here: one call instead of polling and
        // scrolling a terminal to read it. Long answers: call reply.
        final wait = ((a['wait'] as num?) ?? 55).toInt().clamp(0, 55);
        if (wait == 0) return {'sent': true, 'hint': 'Call reply with this session to get its answer.'};
        return _awaitReply(p, title, (before?['mtime'] as int?) ?? 0, wait);

      case 'reply':
        final title = '${a['session'] ?? ''}'.trim();
        if (title.isEmpty) throw const AgentSays('Give the session title (see sessions).');
        await _maySee(p);
        final wait = ((a['wait'] as num?) ?? 55).toInt().clamp(0, 55);
        // Already answered (or answering): wait from "now", not from a send.
        return _awaitReply(p, title, 0, wait);

      case 'history':
        final q = '${a['query'] ?? a['q'] ?? ''}'.trim();
        if (q.isEmpty || q.length > 120) {
          throw const AgentSays('Give a word or part of an address, like "beta-dashboard".');
        }
        if (!Platform.isMacOS) {
          throw const AgentSays('Browser history works on a Mac only for now.');
        }
        if (p.level != AgentLevel.full &&
            !await _ok(p,
                title: 'Search your browser history',
                detail: 'Find pages matching “$q” in Chrome, Arc, Brave, Edge and Safari history.',
                always: 'browser history')) {
          throw const AgentSays('The owner said no.');
        }
        final hits = await browserHistory(q);
        _log(p.name, 'Searched browser history for “$q”: ${hits.length} found', 'ok');
        if (hits.isEmpty &&
            await Directory('/Applications/Google Chrome.app').exists()) {
          // macOS may keep Hostpocket out of Chrome's files: ask Chrome itself.
          await Process.run('/usr/bin/open', [
            '-a',
            'Google Chrome',
            'chrome://history/?q=${Uri.encodeQueryComponent(q)}'
          ]);
          // Wait for the results, not a fixed time.
          var r = <String, dynamic>{};
          final until = DateTime.now().add(const Duration(seconds: 8));
          while (DateTime.now().isBefore(until)) {
            await Future<void>.delayed(const Duration(milliseconds: 400));
            try {
              r = await _look();
            } on AgentSays {
              continue;
            }
            if (_items(r).any((e) => RegExp(r'search results|No results', caseSensitive: false)
                .hasMatch('${e['name']}'))) {
              break;
            }
          }
          final items = _items(r);
          final pages = <Map<String, dynamic>>[];
          for (var i = 0; i < items.length && pages.length < 40; i++) {
            final e = items[i];
            if ('${e['kind']}' != 'link' || e['url'] == null) continue;
            pages.add({
              'title': AgentRules.hideSecrets('${e['name']}'),
              'url': AgentRules.hideSecrets('${e['url']}'),
            });
          }
          // Leave the owner's browser as it was: close only our own tab.
          if ('${r['window']}'.startsWith('History')) {
            await reach.shim.key('w', const ['meta'], down: true);
            await reach.shim.key('w', const ['meta'], down: false);
          }
          return {
            'query': q,
            'pages': pages,
            'from': 'Chrome history',
            if (pages.isEmpty) 'hint': 'Nothing found. Try a shorter word.',
          };
        }
        return {
          'query': q,
          'pages': hits,
          if (hits.isEmpty)
            'hint': 'Nothing found. Try a shorter word, or check open tabs with windows.',
        };
    }
    throw AgentSays(
        'There is no tool called $tool. Call status, do, run, job, stop, read, write, windows, switch, look, url, find, history, clipboard, screenshot, open, act, recipes, recipe, save, ask, notify, sessions, tell or reply.');
  }

  static const _byPosition = {'click', 'double', 'right', 'move', 'drag'};

  /// Waits until chat [title] has finished answering: its turn, and its
  /// transcript unchanged across two looks (a reply can pause between a
  /// sentence and a tool call). [since]: only changes after this mtime count.
  Future<Map<String, dynamic>> _awaitReply(
      _Pass p, String title, int since, int wait) async {
    final until = DateTime.now().add(Duration(seconds: wait));
    int? lastM;
    while (p.live) {
      final now = (await reach.sessions.list())
          .where((x) => x['title'] == title)
          .firstOrNull;
      if (now == null) {
        throw AgentSays('No chat called “$title”. Call sessions for the list.');
      }
      final m = now['mtime'] as int? ?? 0;
      final started = m > since || now['state'] == 'working';
      if (started && now['state'] == 'approval') {
        return {
          'state': 'waits for a permission',
          'waits for': AgentRules.hideSecrets('${now['tool'] ?? 'a tool'}: ${now['ask'] ?? ''}'),
          'hint': 'Tell the owner what it wants to do; do not approve it yourself.',
        };
      }
      final done = now['state'] == 'your-turn' || now['state'] == 'idle';
      if (started && done && lastM == m) {
        return {
          'state': 'answered',
          'answer': AgentRules.hideSecrets('${now['reply'] ?? now['last'] ?? ''}'),
        };
      }
      lastM = m;
      if (!DateTime.now().isBefore(until)) break;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    }
    return {
      'state': 'still working',
      'hint': 'Call reply with session “$title” and wait 55 for the answer. Don’t send the message again.',
    };
  }

  Map<String, dynamic> _lookOut(Map<String, dynamic> r, [_Pass? p]) {
    final lines = [
          for (final e in _items(r))
            [
              if (e['ref'] != null) 'e${e['ref']}',
              '${e['kind']}: ${AgentRules.hideSecrets('${e['name']}')}',
              if (e['value'] != null)
                '= ${AgentRules.hideSecrets('${e['value']}')}',
              if (e['url'] != null) '→ ${AgentRules.hideSecrets('${e['url']}')}',
              if (e['on'] != null) e['on'] == true ? '(on)' : '(off)',
              if (e['off'] == true) '(disabled)',
              if (e['focused'] == true) '(typing goes here)',
            ].join(' ')
        ];
    if (p != null) {
      p.seenWindow = '${r['app']}|${r['window']}';
      p.expectApp = '${r['app'] ?? ''}';
      p.seen = {
        for (final e in _items(r))
          if (e['ref'] is int) e['ref'] as int: '${e['kind']}|${e['name']}'
      };
      p.seenLines = {for (final l in lines) _lineId(l): l};
    }
    return {
        'app': r['app'],
        'window': AgentRules.hideSecrets('${r['window'] ?? ''}'),
        'items': lines,
        if (r['more'] == true)
          'note': 'There is more than this. Scroll, or take a screenshot.',
        if (_items(r).isEmpty)
          'note': 'This app does not say what it shows. Take a screenshot.',
      };
  }

  /// "e12 button: Send" -> "e12". Items without an id are keyed by their text.
  static String _lineId(String line) {
    final m = RegExp(r'^e\d+(?= )').firstMatch(line);
    return m?[0] ?? line;
  }

  /// After an action: wait until the screen stops changing (no fixed guess),
  /// then send only what changed since the agent's last look, when that's
  /// small. A different window, or a big change, gets the whole look.
  Future<Map<String, dynamic>> _afterLook(_Pass p,
      {Duration first = const Duration(milliseconds: 150)}) async {
    await Future<void>.delayed(first);
    var r = await _look();
    String sig(Map<String, dynamic> x) =>
        '${x['window']}\n${_items(x).map((e) => '${e['ref']}${e['name']}${e['value']}${e['focused']}${e['off']}${e['on']}').join('\n')}';
    var last = sig(r);
    final until = DateTime.now().add(const Duration(milliseconds: 1500));
    while (DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final again = await _look();
      final now = sig(again);
      r = again;
      if (now == last) break;
      last = now;
    }
    return lookChanges(r, p);
  }

  @visibleForTesting
  Map<String, dynamic> lookChanges(Map<String, dynamic> r, Object pass) {
    final p = pass as _Pass;
    final before = p.seenLines,
        sameWindow = '${r['app']}|${r['window']}' == p.seenWindow;
    final full = _lookOut(r, p);
    final check = _checkFills(r, p);
    if (check.isNotEmpty) full['check'] = check;
    if (!sameWindow || before.isEmpty) return full;
    final now = p.seenLines;
    final changed = <String>[], added = <String>[], gone = <String>[];
    now.forEach((id, line) {
      final b = before[id];
      if (b == null) {
        added.add(line);
      } else if (b != line) {
        changed.add(line);
      }
    });
    for (final id in before.keys) {
      if (!now.containsKey(id)) gone.add(id.length > 60 ? '${id.substring(0, 60)}…' : id);
    }
    final n = changed.length + added.length + gone.length;
    if (n > max(12, now.length * 0.4)) return full;
    return {
      'app': full['app'],
      'window': full['window'],
      if (n == 0) 'same': 'Nothing on screen changed.',
      if (changed.isNotEmpty) 'changed': changed,
      if (added.isNotEmpty) 'new': added,
      if (gone.isNotEmpty) 'gone': gone.take(40).toList(),
      if (check.isNotEmpty) 'check': check,
      'note': n == 0
          ? 'Your ids still hold.'
          : 'Only what changed since your last look; the other ids still hold. look shows everything.',
    };
  }

  /// Did the text land where it was meant to? Read back, not assumed.
  List<String> _checkFills(Map<String, dynamic> r, _Pass p) {
    if (p.fills.isEmpty) return const [];
    final out = <String>[];
    final items = _items(r);
    for (final (field, text) in p.fills) {
      if (text.isEmpty) continue;
      final f = field.toLowerCase();
      final e = items.firstWhere(
          (e) => '${e['kind']}'.contains('field') &&
              '${e['name']}'.toLowerCase().contains(f),
          orElse: () => items.firstWhere(
              (e) => e['focused'] == true && '${e['kind']}'.contains('field'),
              orElse: () => const {}));
      if (e.isEmpty || '${e['kind']}' == 'password field') continue;
      final v = '${e['value'] ?? ''}';
      if (v.isEmpty) continue; // this app doesn't say; don't guess
      out.add(v.contains(text)
          ? '$field has "$text".'
          : '$field says "${AgentRules.hideSecrets(v.length > 80 ? '${v.substring(0, 80)}…' : v)}", not "$text". Check before going on.');
    }
    p.fills.clear();
    return out;
  }

  /// The address of the page in front: the browser's address field.
  @visibleForTesting
  static String? frontUrl(List<Map<String, dynamic>> items) {
    final fields = items.where((e) => '${e['kind']}'.contains('field') && e['value'] != null);
    bool urlish(String v) => RegExp(r'^(https?://|[\w-]+(\.[\w-]+)+(/|$))').hasMatch(v.trim());
    for (final e in fields) {
      final n = '${e['name']}'.toLowerCase();
      if ((n.contains('address') || n.contains('url') || n.contains('search bar')) &&
          urlish('${e['value']}')) {
        return '${e['value']}'.trim();
      }
    }
    for (final e in fields) {
      if (urlish('${e['value']}')) return '${e['value']}'.trim();
    }
    return null;
  }

  // --- plans and recipes ---------------------------------------------------------

  static const _actVerbs = {'press', 'type', 'key', 'wait', 'scroll', 'click', 'double', 'right', 'waitfor', 'fill'};
  static const _toolVerbs = {
    'open': 'what', 'switch': 'title', 'history': 'query', 'find': 'query',
    'look': '', 'windows': '', 'screenshot': '', 'url': '', 'status': '',
    'run': 'command', 'read': 'path', 'ask': 'question', 'notify': 'text',
    'clipboard': 'set', 'recipe': 'name', 'recipes': '', 'reply': 'session',
  };

  /// "open Google Chrome" / "key cmd+l" / "fill To = Arpit" -> steps.
  @visibleForTesting
  static List<Map<String, dynamic>> parsePlan(String text) {
    final out = <Map<String, dynamic>>[];
    for (final raw in text.split(RegExp(r'\r?\n|;\s*(?=[a-zA-Z]+\b)'))) {
      final line = raw.replaceFirst(RegExp(r'^\s*(\d+[.)]|[-*•])\s*'), '').trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final m = RegExp(r'^([a-zA-Z]+)\s*:?\s*(.*)$', dotAll: true).firstMatch(line);
      if (m == null) throw AgentSays('Can\'t read the step "$line". Start it with a verb like open, press, type or key.');
      final verb = m[1]!.toLowerCase().replaceAll('wait_for', 'waitfor');
      var arg = m[2]!.trim();
      final q = RegExp(r'^["“](.*)["”]$', dotAll: true).firstMatch(arg);
      if (q != null) arg = q[1]!;
      if (verb == 'wait' && arg.toLowerCase().startsWith('for ')) {
        out.add({'act': {'waitfor': _unquote(arg.substring(4).trim())}});
      } else if (_actVerbs.contains(verb)) {
        Object v = arg;
        if (verb == 'wait' || verb == 'scroll') v = num.tryParse(arg) ?? 1;
        if (verb == 'click' || verb == 'double' || verb == 'right') {
          v = arg.split(RegExp(r'[ ,]+')).map((x) => num.tryParse(x) ?? -1).toList();
        }
        if (verb == 'fill') {
          final i = arg.indexOf('=');
          if (i < 1) throw AgentSays('Write fill like: fill To = Arpit Jindal');
          out.add({'act': {'fill': _unquote(arg.substring(0, i).trim()), 'text': _unquote(arg.substring(i + 1).trim())}});
          continue;
        }
        out.add({'act': {verb: v}});
      } else if (_toolVerbs.containsKey(verb)) {
        out.add({'tool': verb, 'arg': arg});
      } else {
        throw AgentSays('No step called $verb. Use open, switch, find, history, url, press, type, key, fill, wait, wait for, scroll, look, windows, clipboard, run, recipe, ask or notify.');
      }
    }
    if (out.isEmpty) throw const AgentSays('Write the steps, one per line.');
    if (out.length > 60) throw const AgentSays('At most 60 steps in one plan.');
    return out;
  }

  static String _unquote(String s) =>
      RegExp(r'^["“](.*)["”]$', dotAll: true).firstMatch(s)?[1] ?? s;

  Future<Map<String, dynamic>> _doPlan(String passId, _Pass p, String text) async {
    final steps = parsePlan(text);
    final log = <String>[];
    final batch = <Map<String, dynamic>>[];
    Map<String, dynamic>? last;
    Future<void> flush() async {
      if (batch.isEmpty) return;
      final b = [...batch];
      batch.clear();
      await use(passId, 'act', {'steps': b, 'look': false});
      log.add('ok  ${b.map((s) => s.entries.where((e) => e.key != 'text' && e.key != 'for').map((e) => '${e.key} ${e.value}').join()).join(', ')}');
    }
    try {
      for (final s in steps) {
        if (s['act'] != null) {
          batch.add((s['act'] as Map).cast<String, dynamic>());
          continue;
        }
        await flush();
        final tool = s['tool'] as String, arg = s['arg'] as String;
        final key = _toolVerbs[tool]!;
        final args = <String, dynamic>{if (key.isNotEmpty && arg.isNotEmpty) key: arg};
        if (tool == 'switch') {
          try {
            last = await use(passId, 'switch', {'title': arg});
          } on AgentSays {
            last = await use(passId, 'switch', {'app': arg});
          }
        } else if (tool == 'run') {
          last = await use(passId, 'run', {'command': arg, 'wait': 25});
        } else if (tool == 'recipe') {
          final parts = arg.split(RegExp(r'\s+'));
          final fill = <String, String>{};
          for (final kv in parts.skip(1).join(' ').split(RegExp(r',\s*'))) {
            final i = kv.indexOf('=');
            if (i > 0) fill[kv.substring(0, i).trim()] = kv.substring(i + 1).trim();
          }
          last = await use(passId, 'recipe', {'name': parts.first, 'with': fill});
        } else {
          last = await use(passId, tool, args);
        }
        final brief = tool == 'look'
            ? '${last['app']}: ${(last['items'] as List? ?? const []).length} things'
            : jsonEncode(last).length > 1200
                ? '${jsonEncode(last).substring(0, 1200)}…'
                : jsonEncode(last);
        log.add('${'ok  $tool $arg'.trim()}\n    $brief');
        if (tool == 'ask' && '${last['answer']}' != 'yes') {
          log.add('stopped: the owner did not say yes');
          return {'done': false, 'log': log};
        }
      }
      await flush();
    } on AgentSays catch (e) {
      log.add('FAILED: ${e.text}');
      Map<String, dynamic>? front;
      try {
        front = _lookOut(await _look(), p);
      } catch (_) {}
      return {'done': false, 'log': log, if (front != null) 'front': front};
    }
    Map<String, dynamic>? front;
    if (steps.last['tool'] == 'look') {
      front = last;
    } else {
      try {
        front = await _afterLook(p);
      } catch (_) {}
    }
    return {'done': true, 'log': log, if (front != null) 'front': front};
  }

  static List<String> _blanks(String plan) => {
        for (final m in RegExp(r'\{([a-zA-Z][\w-]*)\}').allMatches(plan)) m[1]!
      }.toList();

  Map<String, dynamic> _recipeOut(Map<String, dynamic> r) => {
        'name': r['name'],
        if ('${r['about'] ?? ''}'.isNotEmpty) 'about': r['about'],
        'blanks': _blanks('${r['plan']}'),
      };

  /// Kept on this computer only, next to nothing else.
  @visibleForTesting
  static String? recipesFile;
  static String recipesPath() =>
      recipesFile ?? '${_home()}/.hostpocket/recipes.json';

  Future<List<Map<String, dynamic>>> _recipes() async {
    try {
      final f = File(recipesPath());
      if (!await f.exists()) return [];
      return [
        for (final r in (jsonDecode(await f.readAsString()) as List).whereType<Map>())
          r.cast<String, dynamic>()
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveRecipes(List<Map<String, dynamic>> all) async {
    final f = File(recipesPath());
    await f.parent.create(recursive: true);
    await f.writeAsString(const JsonEncoder.withIndent('  ').convert(all));
  }

  /// Newest-first pages whose address or title contains [q], across the
  /// Chromium browsers' profiles and Safari. Reads a copy of each database
  /// (the browser keeps the original locked). Never throws.
  @visibleForTesting
  static Future<List<Map<String, dynamic>>> browserHistory(String q,
      {String? home}) async {
    final h = home ?? _home();
    final like = q.replaceAll("'", "''").replaceAll(RegExp(r'[\x00-\x1f]'), '');
    final dbs = <(String, String, bool)>[]; // (browser, path, safari)
    const chromium = {
      'Chrome': 'Library/Application Support/Google/Chrome',
      'Arc': 'Library/Application Support/Arc/User Data',
      'Brave': 'Library/Application Support/BraveSoftware/Brave-Browser',
      'Edge': 'Library/Application Support/Microsoft Edge',
      'Chromium': 'Library/Application Support/Chromium',
    };
    for (final e in chromium.entries) {
      final root = Directory('$h/${e.value}');
      if (!await root.exists()) continue;
      try {
        await for (final d in root.list()) {
          final f = File('${d.path}/History');
          if (d is Directory && await f.exists()) dbs.add((e.key, f.path, false));
        }
      } catch (_) {}
    }
    final safari = File('$h/Library/Safari/History.db');
    if (await safari.exists()) dbs.add(('Safari', safari.path, true));

    final out = <Map<String, dynamic>>[];
    final tmp = await Directory.systemTemp.createTemp('hp-hist');
    try {
      var i = 0;
      for (final (browser, path, isSafari) in dbs) {
        final copy = '${tmp.path}/h${i++}';
        try {
          await File(path).copy(copy);
        } catch (_) {
          continue; // Safari without Full Disk Access, etc.
        }
        final sql = isSafari
            ? "SELECT i.url AS url, v.title AS title, "
                "CAST((v.visit_time + 978307200) * 1000 AS INTEGER) AS at "
                "FROM history_items i JOIN history_visits v ON v.history_item = i.id "
                "WHERE i.url LIKE '%$like%' OR v.title LIKE '%$like%' "
                "GROUP BY i.url ORDER BY at DESC LIMIT 15;"
            : "SELECT url, title, "
                "CAST(last_visit_time / 1000 - 11644473600000 AS INTEGER) AS at "
                "FROM urls WHERE url LIKE '%$like%' OR title LIKE '%$like%' "
                "ORDER BY last_visit_time DESC LIMIT 15;";
        try {
          final r = await Process.run('/usr/bin/sqlite3', ['-json', '-readonly', copy, sql])
              .timeout(const Duration(seconds: 8));
          final text = '${r.stdout}'.trim();
          if (r.exitCode != 0 || text.isEmpty) continue;
          for (final row in (jsonDecode(text) as List).cast<Map>()) {
            out.add({
              'url': AgentRules.hideSecrets('${row['url']}'),
              'title': AgentRules.hideSecrets('${row['title'] ?? ''}'),
              'browser': browser,
              'at': row['at'],
            });
          }
        } catch (_) {}
      }
    } finally {
      unawaited(tmp.delete(recursive: true).catchError((_) => tmp));
    }
    out.sort((x, y) => ((y['at'] as num?) ?? 0).compareTo((x['at'] as num?) ?? 0));
    final seen = <String>{};
    return [
      for (final r in out)
        if (seen.add('${r['url']}'))
          {
            ...r,
            'when': r['at'] is num
                ? DateTime.fromMillisecondsSinceEpoch((r['at'] as num).toInt())
                    .toIso8601String()
                    .substring(0, 16)
                : null,
          }..remove('at'),
    ].take(15).toList();
  }

  Future<void> _maySee(_Pass p) async {
    if (p.level == AgentLevel.full ||
        await _ok(p,
            title: 'See the screen',
            detail: 'See what is on this computer’s screen: screenshots, '
                'window titles and the text in the window in front.',
            always: 'screenshots')) {
      return;
    }
    throw const AgentSays('The owner said no.');
  }

  static Future<T> _onMac<T>(Future<T> Function()? f) async {
    if (f == null) {
      throw const AgentSays('This works on a Mac only for now.');
    }
    return f();
  }

  Future<Map<String, dynamic>> _look() async {
    final r = await _onMac(reach.elements);
    if (r['error'] == 'permission') {
      throw const AgentSays(
          'The owner needs to allow Accessibility for Hostpocket on the Mac.');
    }
    if (r['own'] == true) {
      throw const AgentSays(
          'Hostpocket itself is in front. Agents can’t use it. Switch to another window.');
    }
    return r;
  }

  static List<Map<String, dynamic>> _items(Map<String, dynamic> r) => [
        for (final e in (r['items'] as List? ?? const []).whereType<Map>())
          e.cast<String, dynamic>()
      ];

  /// The one window that fits best. The title may also be a browser tab's.
  @visibleForTesting
  static (Map<String, dynamic>, int?) pickWindow(
      List<Map<String, dynamic>> all,
      {String app = '',
      String title = ''}) {
    final a = app.toLowerCase(), t = title.toLowerCase();
    bool has(Object? s, String q) => '$s'.toLowerCase().contains(q);
    final ofApp = [
      ...all.where((w) => '${w['app']}'.toLowerCase() == a),
      ...all.where((w) => '${w['app']}'.toLowerCase() != a && has(w['app'], a)),
    ];
    for (final w in ofApp) {
      if (has(w['title'], t)) return (w, null);
    }
    for (final w in ofApp) {
      final tabs = w['tabs'] as List? ?? const [];
      final i = tabs.indexWhere((x) => has((x as Map)['title'], t));
      if (i >= 0) return (w, i + 1);
    }
    throw AgentSays(
        'No open window fits. Open now: ${all.take(30).map((w) => '${w['app']}: ${w['title']}').join('; ')}. To start an app use open.');
  }

  /// "e12" = element 12 of what the agent last saw, if it is still the same
  /// thing (same kind and name); otherwise a name, as [pickItem] reads it.
  @visibleForTesting
  static Map<String, dynamic> resolveRef(
      Map<int, String> seen, List<Map<String, dynamic>> items, String what) {
    final m = RegExp(r'^e(\d{1,5})$').firstMatch(what.trim());
    if (m == null) return pickItem(items, what);
    final n = int.parse(m.group(1)!);
    final was = seen[n] ??
        (throw AgentSays('There was no $what in what you last saw. Call look.'));
    String id(Map e) => '${e['kind']}|${e['name']}';
    final same = items.where((e) => e['ref'] == n && id(e) == was).firstOrNull;
    if (same != null) return same;
    // The window shifted: the same thing under another number, if unique.
    final moved = items.where((e) => id(e) == was).toList();
    if (moved.length == 1) return moved.first;
    throw AgentSays('The window changed since you looked, so $what is not sure any more. Call look again.');
  }

  Map<String, dynamic> _resolve(_Pass p, Map<String, dynamic> r, String what) {
    // An id belongs to the window it was read from. Another window in
    // front (the owner switched, a dialog opened): never guess.
    if (RegExp(r'^e\d{1,5}$').hasMatch(what.trim()) &&
        '${r['app']}|${r['window']}' != p.seenWindow) {
      throw AgentSays('The window in front is now ${r['app']}: ${r['window']}, '
          'not the one where you saw $what. Call look again.');
    }
    return resolveRef(p.seen, _items(r), what);
  }

  /// What "press Save" means in [items]. Never guesses between two things.
  @visibleForTesting
  static Map<String, dynamic> pickItem(
      List<Map<String, dynamic>> items, String what) {
    var q = what.trim().toLowerCase();
    String? kind;
    // "Qmin beta #2": the second of several with that name, top to bottom.
    int? nth;
    final n = RegExp(r'\s+#(\d{1,2})$').firstMatch(q);
    if (n != null) {
      nth = int.parse(n.group(1)!);
      q = q.substring(0, n.start).trim();
    }
    // "button: Save", the way look writes it.
    final m = RegExp(r'^([a-z ]+): (.+)$').firstMatch(q);
    if (m != null && items.any((e) => e['kind'] == m.group(1))) {
      kind = m.group(1);
      q = m.group(2)!;
    }
    final on = [
      for (final e in items)
        if (e['off'] != true && (kind == null || e['kind'] == kind)) e
    ];
    String name(Map e) => '${e['name']}'.trim().toLowerCase();
    for (final test in <bool Function(Map)>[
      (e) => name(e) == q,
      (e) => q.isNotEmpty && name(e).startsWith(q),
      (e) => q.isNotEmpty && name(e).contains(q),
    ]) {
      var hit = on.where(test).toList();
      // A button and the text on it carry the same name.
      final real = hit
          .where((e) => !const {'text', 'image', 'cell', 'row'}.contains(e['kind']))
          .toList();
      if (real.isNotEmpty) hit = real;
      if (nth != null && hit.isNotEmpty) {
        if (nth < 1 || nth > hit.length) {
          throw AgentSays('Only ${hit.length} things fit "$q".');
        }
        return hit[nth - 1];
      }
      if (hit.length == 1) return hit.first;
      if (hit.length > 1) {
        throw AgentSays(
            'Several things fit "$what": ${hit.take(8).map((e) => '${e['kind']}: ${e['name']}').join('; ')}. Give the whole name, add #1 for the first (#2 the second…), or take a screenshot and click.');
      }
    }
    throw AgentSays(
        'There is nothing called "$what" in the window in front. Call look for what is there.');
  }

  static String _say(Map<String, dynamic> s) => s.entries
      .map((e) =>
          '${e.key} ${e.value is List ? (e.value as List).join(', ') : e.value}')
      .join(' ');

  Future<Map<String, dynamic>> _screenshot(_Pass p) async {
    if (!Platform.isMacOS) {
      throw const AgentSays('Screenshots work on a Mac only for now.');
    }
    final dir = await Directory.systemTemp.createTemp('hp-shot');
    try {
      final f = '${dir.path}/s.jpg';
      final r = await Process.run(
          '/usr/sbin/screencapture', ['-x', '-m', '-C', '-t', 'jpg', f]);
      if (r.exitCode != 0 || !File(f).existsSync()) {
        throw const AgentSays(
            'Could not take a screenshot. The owner may need to allow Screen Recording for Hostpocket.');
      }
      await Process.run(
          '/usr/bin/sips', ['-Z', '1440', '-s', 'formatOptions', '55', f]);
      final info = '${(await Process.run('/usr/bin/sips', [
            '-g',
            'pixelWidth',
            '-g',
            'pixelHeight',
            f
          ])).stdout}';
      int dim(String k) =>
          int.parse(RegExp('$k: (\\d+)').firstMatch(info)!.group(1)!);
      p.shot = (dim('pixelWidth'), dim('pixelHeight'));
      String front = '';
      try {
        final asn =
            '${(await Process.run('/usr/bin/lsappinfo', ['front'])).stdout}'
                .trim();
        front = RegExp(r'="([^"]+)"')
                .firstMatch('${(await Process.run('/usr/bin/lsappinfo', [
                      'info',
                      '-only',
                      'name',
                      asn
                    ])).stdout}')
                ?.group(1) ??
            '';
      } catch (_) {}
      return {
        'width': p.shot!.$1,
        'height': p.shot!.$2,
        'front': front,
        'jpeg': base64Encode(await File(f).readAsBytes())
      };
    } finally {
      await dir.delete(recursive: true);
    }
  }

  static const _typing = {'type', 'key', 'fill', 'press', 'click', 'double', 'right', 'drag'};

  static bool _sameApp(String a, String b) {
    final x = a.trim().toLowerCase(), y = b.trim().toLowerCase();
    return x.isNotEmpty && y.isNotEmpty && (x == y || x.contains(y) || y.contains(x));
  }

  /// Keys and clicks go only to the app the agent means (the one it opened,
  /// switched to or looked at). Another app in front: wait a moment (apps
  /// take time to come forward), then stop without typing anything.
  Future<void> _mustBeInFront(_Pass p) async {
    final f = reach.frontApp;
    if (f == null || p.expectApp.isEmpty) return;
    var now = await f();
    for (var i = 0; i < 13 && !_sameApp(now, p.expectApp); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      now = await f();
    }
    if (!_sameApp(now, p.expectApp)) {
      throw AgentSays('$now is in front, not ${p.expectApp}. Nothing was typed or clicked. '
          'Switch to ${p.expectApp} (or look, if $now is right) and try again.');
    }
  }

  /// When agent input was last sent: input after that is someone else's.
  DateTime _ownInput = DateTime.fromMillisecondsSinceEpoch(0);

  /// Someone (the owner at the Mac, or from their phone) used the keyboard
  /// or mouse in the last [quiet] seconds, and it wasn't us.
  Future<bool> _ownerActive({double quiet = 2}) async {
    final f = reach.idle;
    if (f == null) return false;
    final idle = await f();
    final sinceOurs = DateTime.now().difference(_ownInput).inMilliseconds / 1000;
    return idle < quiet && sinceOurs > idle + 0.3;
  }

  /// Agents never fight the owner for the mouse: wait for a pause of a few
  /// seconds, then go; give up after a while and say why.
  Future<void> _waitForOwner(_Pass p) async {
    final until = DateTime.now().add(const Duration(seconds: 15));
    while (await _ownerActive(quiet: 3)) {
      if (!p.live) return;
      if (!DateTime.now().isBefore(until)) {
        throw const AgentSays(
            'The owner is using the computer right now. Nothing was done. '
            'Try again in a minute, or ask them.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  Future<void> _act(_Pass p, List<Map<String, dynamic>> steps) async {
    await _waitForOwner(p);
    if (p.fills.length > 20) p.fills.clear();
    final d = await reach.display(), s = reach.shim;
    final (w, h) = p.shot ?? (1, 1);
    (double, double) at(Object? v) {
      if (v is List && v.length >= 2 && v[0] is num && v[1] is num) {
        final x = (v[0] as num) / w, y = (v[1] as num) / h;
        if (x >= 0 && x <= 1 && y >= 0 && y <= 1) {
          return (x.toDouble(), y.toDouble());
        }
      }
      throw AgentSays(
          'Positions are [x, y] inside the last screenshot, $w by $h.');
    }

    Future<void> gap(int ms) =>
        Future<void>.delayed(Duration(milliseconds: ms));
    for (final step in steps) {
      if (!p.live) return;
      if (_asks.isNotEmpty) {
        throw const AgentSays('Stopped: something is waiting for the owner.');
      }
      if (step.keys.any(_typing.contains)) await _mustBeInFront(p);
      if (p.stopTasks) {
        p.stopTasks = false;
        throw const AgentSays('Stopped, as asked. The steps before this one were done.');
      }
      if (await _ownerActive()) {
        throw const AgentSays(
            'Stopped: the owner started using the computer. The steps before this one were done.');
      }
      _ownInput = DateTime.now();
      for (final MapEntry(:key, :value) in step.entries) {
        _ownInput = DateTime.now();
        switch (key) {
          case 'click' || 'double' || 'right':
            final (x, y) = at(value);
            await s.pointerMove(x, y, d);
            await gap(40);
            for (var i = 0; i < (key == 'double' ? 2 : 1); i++) {
              await s.tap(x, y, d, key == 'right' ? 2 : 0);
              await gap(60);
            }
          case 'move':
            final (x, y) = at(value);
            await s.pointerMove(x, y, d);
          case 'drag':
            if (value is! List || value.length != 4) at(null);
            final l = value as List;
            final (x, y) = at(l.sublist(0, 2));
            final (x2, y2) = at(l.sublist(2));
            await s.pointerButton(x, y, d, 0, down: true);
            for (var i = 1; i <= 12; i++) {
              await s.pointerMove(
                  x + (x2 - x) * i / 12, y + (y2 - y) * i / 12, d);
              await gap(16);
            }
            await s.pointerButton(x2, y2, d, 0, down: false);
          case 'press':
            final e = _resolve(p, await _look(), '$value');
            // Straight to the element: no pointer, works off the main screen.
            if (e['ref'] is int && reach.axAct != null &&
                await reach.axAct!(e['ref'] as int, 'press') == 'ok') {
              await gap(150);
              break;
            }
            final x = ((e['x'] as num) + (e['w'] as num) / 2 - d.x) / d.w,
                y = ((e['y'] as num) + (e['h'] as num) / 2 - d.y) / d.h;
            if (x < 0 || x > 1 || y < 0 || y > 1) {
              throw AgentSays(
                  '"$value" is outside the main screen. Scroll to it, or use the keyboard.');
            }
            await s.pointerMove(x, y, d);
            await gap(40);
            await s.tap(x, y, d, 0);
            await gap(150);
          case 'type':
            await s.text('$value');
          case 'key':
            // "cmd+shift+g", "enter"
            final parts = '$value'.toLowerCase().split('+');
            const mods = {
              'cmd': 'meta',
              'command': 'meta',
              'meta': 'meta',
              'ctrl': 'ctrl',
              'control': 'ctrl',
              'alt': 'alt',
              'option': 'alt',
              'opt': 'alt',
              'shift': 'shift'
            };
            final m = [
              for (final x in parts.take(parts.length - 1))
                mods[x] ?? (throw AgentSays('I don\'t know the key "$x".'))
            ];
            const names = {
              'return': 'enter',
              'esc': 'escape',
              'del': 'backspace',
              'delete': 'backspace'
            };
            final k = names[parts.last] ?? parts.last;
            await s.key(k, m, down: true);
            await s.key(k, m, down: false);
          case 'scroll':
            final l = value is List ? value : [0, value];
            await s.scroll((l[0] as num).toDouble().clamp(-50, 50),
                (l[1] as num).toDouble().clamp(-50, 50));
          case 'wait':
            await gap(((value as num) * 1000).round().clamp(0, 10000));
          case 'waitfor':
            // Until something called this shows up: no guessing how long.
            final q = '$value'.toLowerCase();
            final until = DateTime.now().add(Duration(
                seconds: ((step['for'] as num?) ?? 12).toInt().clamp(1, 30)));
            var seen = false;
            while (!seen && DateTime.now().isBefore(until)) {
              try {
                final r = await _look();
                seen = '${r['window']}'.toLowerCase().contains(q) ||
                    _items(r).any((e) =>
                        '${e['name']}'.toLowerCase().contains(q) ||
                        '${e['value'] ?? ''}'.toLowerCase().contains(q));
              } on AgentSays {
                seen = false;
              }
              if (!seen) await gap(300);
            }
            if (!seen) {
              throw AgentSays('"$value" did not show up in time.');
            }
          case 'fill':
            // {"fill": "To", "text": "Arpit"}: press the field, replace its text.
            final e = _resolve(p, await _look(), '$value');
            final focused = e['ref'] is int && reach.axAct != null &&
                await reach.axAct!(e['ref'] as int, 'focus') == 'ok';
            if (!focused) {
              final x = ((e['x'] as num) + (e['w'] as num) / 2 - d.x) / d.w,
                  y = ((e['y'] as num) + (e['h'] as num) / 2 - d.y) / d.h;
              if (x < 0 || x > 1 || y < 0 || y > 1) {
                throw AgentSays('"$value" is outside the main screen.');
              }
              await s.tap(x, y, d, 0);
            }
            await gap(120);
            final sel = Platform.isMacOS ? 'meta' : 'ctrl';
            await s.key('a', [sel], down: true);
            await s.key('a', [sel], down: false);
            await gap(40);
            await s.text('${step['text'] ?? ''}');
            p.fills.add(('$value', '${step['text'] ?? ''}'));
          case 'for' || 'text':
            break; // options of waitfor / fill
          default:
            throw AgentSays(
                'I don\'t know the step "$key". Use press, type, key, fill, waitfor, click, double, right, move, drag, scroll or wait.');
        }
      }
      _ownInput = DateTime.now();
      await gap(90);
    }
  }
}

/// A plain sentence for the agent about what went wrong.
class AgentSays implements Exception {
  const AgentSays(this.text);
  final String text;
  @override
  String toString() => text;
}
