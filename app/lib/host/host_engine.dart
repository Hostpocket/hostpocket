import 'dart:math';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../bridge/input_shim.dart';
import '../core/agent_access.dart';
import '../core/auth.dart';
import '../core/device_identity.dart';
import '../core/protocol.dart';
import '../core/telemetry.dart';
import '../core/trust_store.dart';
import '../session/peer_session.dart';
import '../session/tunnel_session.dart';
import 'package:window_manager/window_manager.dart';
import 'overlay_mode.dart';
import '../signaling/servers.dart';
import '../signaling/signaling_client.dart';
import 'agent_access_service.dart';
import 'agent_service.dart';
import 'app_catalog.dart';
import 'claude_sessions.dart';
import '../core/live_update.dart';
import 'file_inbox.dart';
import 'crash_watch.dart';
import 'front_watch.dart';
import 'win_uia.dart';
import 'web_push.dart';
import 'host_log.dart';
import 'notify_socket.dart';
import 'control_center_service.dart';
import 'demo_mode.dart';
import 'input_sink.dart';
import 'screen_publisher.dart';
import 'terminal_service.dart';

/// A pending "approve this phone?" request surfaced to the host UI.
class ApprovalRequest {
  ApprovalRequest(this.deviceName, this.pubKeyB64, this._completer);
  final String deviceName;
  final String pubKeyB64;
  final Completer<bool> _completer;
  void approve() => _answer(true);
  void reject() => _answer(false);
  void _answer(bool v) {
    if (!_completer.isCompleted) _completer.complete(v);
  }
}

/// The always-on host: sits in the signaling room named by this device's ID,
/// authenticates each remote P2P, then serves screen + input + terminal +
/// agents. Reconnects to signaling forever (laptops sleep, hotspots drop).
class HostEngine extends ChangeNotifier {
  HostEngine({required this.signalingUrl});

  final Uri signalingUrl;

  late DeviceIdentity identity;
  late TrustStore trust;
  final terminals = TerminalService();
  late final AgentService agents = AgentService(terminals);
  late final InputSink inputSink =
      InputSink(createInputShim(), onActivity: _touchActivity);
  late final ControlCenterService controlCenter =
      ControlCenterService(inputSink.shim);

  /// Dock: every launchable app + icons + running state (see AppCatalog).
  final appCatalog = AppCatalog();

  /// Board: Claude Code sessions, shared (tmux) sessions, live transcripts.
  final claudeSessions = ClaudeSessions();

  /// One connection per introduction server: with the public servers the
  /// computer is on all of them, so a phone finds it on any that works.
  final _signals = <Uri, SignalingClient>{};
  final _up = <Uri, bool>{};
  final _looping = <Uri>{};
  Timer? _wakeTimer;

  /// Signed-in devices, oldest first. They all see the same terminals and
  /// sessions; each has its own screen stream, so one can watch a monitor the
  /// other doesn't.
  final _devices = <_Device>[];
  Map<String, dynamic> _vitals = const {};
  DateTime? _vitalsAt;

  late final _front = FrontWatch(
    active: () => _devices.any((d) => d.viewing),
    onChange: (fx) {
      for (final d in _devices) {
        if (d.viewing) d.peer.send(Channels.control, fx);
      }
    },
  );
  static const maxDevices = 4;
  bool _running = false;
  Timer? _clipTimer;

  /// Display the phone last switched to; survives reconnects.
  String? _lastDisplayId;
  String? _lastClip; // last clipboard text seen (either direction) — dedupe

  /// Remote activity hook (no-op). Screen capture is controlled solely by the
  /// phone's screen view opening/closing — auto-resuming here made capture
  /// thrash on every background control message and kept re-blocking DRM.
  void _touchActivity() {}

  String status = 'stopped';
  ApprovalRequest? pendingApproval;

  /// "Aryaman's iPhone", "iPhone and iPad"; null when nobody is connected.
  String? get connectedDeviceName {
    final n = [for (final d in _devices) d.name];
    if (n.isEmpty) return null;
    return n.length == 1
        ? n.single
        : '${n.take(n.length - 1).join(', ')} and ${n.last}';
  }

  /// True while the WebSocket to the signaling server is up — the host is
  /// discoverable from the internet. Drives the SERVER dot in the UI.
  bool get serverOnline => _up.values.any((x) => x);

  bool _reportedOnline = false; // telemetry: host_online once per launch

  Future<void> start() async {
    identity = await DeviceIdentity.load();
    trust = await TrustStore.load();
    _running = true;
    // Sparkle/WinSparkle: daily background update checks + in-app install.
    unawaited(LiveUpdate.initDesktop());
    unawaited(DemoMode.load());
    unawaited(_notify.start());
    // A crash since last start goes to the diagnostics log, once.
    unawaited(Future<void>.delayed(const Duration(seconds: 20), CrashWatch.check));
    access.addListener(_agentsChanged);
    unawaited(access.start());
    unawaited(HostLog.start(signalingUrl, identity.deviceId));
    // Shared session code logs through this hook; a direct HostLog import in
    // peer_session.dart would pull dart:io into the web build and crash it.
    PeerSession.logger = HostLog.emit;
    _setStatus('waiting for remote');
    _startLoops();
    if (Servers.isPublic(signalingUrl)) {
      Servers.changed.addListener(_startLoops);
      // A free server sleeps after 15 minutes without a request.
      void wake() {
        for (final u in Servers.all) {
          unawaited(Servers.wake(u));
        }
      }
      wake();
      _wakeTimer = Timer.periodic(const Duration(minutes: 9), (_) {
        wake();
        unawaited(Servers.refresh());
      });
    }
  }

  void _startLoops() {
    if (!_running) return;
    final want = Servers.isPublic(signalingUrl) ? Servers.all : [signalingUrl];
    for (final u in want) {
      if (_looping.add(u)) unawaited(_loop(u));
    }
  }

  /// [u] isn't in the list any more: stop using it.
  bool _dropped(Uri u) =>
      Servers.isPublic(signalingUrl) && !Servers.all.contains(u) && u != signalingUrl;

  /// What the status line says about the servers: only bad news when none
  /// of them works.
  void _serverTrouble(Uri u, String text) {
    _up[u] = false;
    if (!serverOnline) _setStatus(text);
  }

  Future<void> _loop(Uri server) async {
    var lastConnectedAt = DateTime.fromMillisecondsSinceEpoch(0);
    while (_running && !_dropped(server)) {
      var soon = false; // it was up a good while: back at once
      try {
        final signal = await SignalingClient.connect(
            server, identity.deviceId, 'host',
            legacyFallback: !Servers.isPublic(signalingUrl) || Servers.all.length == 1);
        _signals[server] = signal;
        _up[server] = true;
        if (!_reportedOnline) {
          _reportedOnline = true;
          Telemetry.hostOnline(Platform.operatingSystem);
        }
        lastConnectedAt = DateTime.now();
        if (_devices.isEmpty) _setStatus('waiting for remote');

        await for (final msg in signal.messages) {
          if (!_running || _dropped(server)) break;
          switch (msg['type']) {
            case 'peer-joined':
              // NEVER await here: a session that hangs (ICE that never comes
              // up, auth that never answers) would block this loop and make
              // the host deaf to every later reconnect attempt.
              unawaited(_serveSession(signal).catchError((Object e) {
                _setStatus('session error — waiting for remote');
              }));
            case 'error':
              // Relay refused something — show the actual reason instead of
              // leaving people (and us) guessing on remote machines.
              _setStatus('signaling error: ${msg['message']}');
          }
        }
        // Stream ended: the connection dropped (network blip, proxy reap,
        // server restart). A quick reconnect usually succeeds — only show
        // the red state when drops come fast (a genuinely unstable path).
        final upFor = DateTime.now().difference(lastConnectedAt);
        if (upFor < const Duration(seconds: 10)) {
          _serverTrouble(server,
              'signaling unstable (dropped after ${upFor.inSeconds}s) — retrying');
        } else {
          soon = true;
          _up[server] = false;
          if (!serverOnline) _setStatus('signaling dropped — reconnecting');
        }
        notifyListeners();
      } on SignalingRejected catch (e) {
        _serverTrouble(server, '$e — retrying'); // e.g. "room full"
      } catch (e) {
        // Trim noisy socket exceptions to their first line.
        final msg = '$e'.split('\n').first;
        _serverTrouble(server, 'signaling offline ($msg) — retrying');
      }
      _signals.remove(server);
      if (_running) {
        await Future.delayed(soon
            ? const Duration(milliseconds: 400)
            : const Duration(seconds: 3));
      }
    }
    // Taken off the list.
    _looping.remove(server);
    _up.remove(server);
    await _signals.remove(server)?.close();
    notifyListeners();
  }

  final _files = FileInbox();

  /// AI agents the owner invited. Own rooms and connections (see AgentAccess).
  late final access = AgentAccess(
    server: signalingUrl,
    logDir: Directory('${Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '.'}/.hostpocket'),
    reach: AgentReach(
      shim: inputSink.shim,
      display: _mainDisplay,
      sessions: claudeSessions,
      notify: _tellPhone,
      about: () async {
        // Battery changes slowly; reading it costs most of a status call.
        final now = DateTime.now();
        if (_vitalsAt == null || now.difference(_vitalsAt!).inSeconds > 30) {
          _vitals = await controlCenter.vitals();
          _vitalsAt = now;
        }
        final v = _vitals;
        return {
          'name': DemoMode.on ? 'MacBook' : Platform.localHostname,
          'os': Platform.operatingSystem,
          if (v['battery'] != null) 'battery': v['battery'],
          if (v['battery'] != null) 'charging': v['charging'],
        };
      },
      elements: Platform.isMacOS
          ? appCatalog.elements
          : Platform.isWindows
              ? WinUia.elements
              : null,
      frontApp: Platform.isMacOS ? appCatalog.frontApp : null,
      activate: Platform.isMacOS ? appCatalog.activate : null,
      axAct: Platform.isMacOS
          ? appCatalog.axAct
          : Platform.isWindows
              ? WinUia.act
              : null,
      idle: Platform.isMacOS
          ? appCatalog.idleSeconds
          : Platform.isWindows
              ? () async => WinUia.idleSeconds()
              : Platform.isLinux
                  ? _linuxIdle
                  : null,
      windows: Platform.isMacOS ? appCatalog.allWindows : null,
      focus: (w, tab) => appCatalog.focusWindow(
          '${w['path']}', w['wid'] as int,
          asId: w['asId'] as int?, tabIndex: tab),
    ),
  );

  /// Linux (X11): seconds since the last input, if xprintidle is installed.
  static Future<double> _linuxIdle() async {
    try {
      final r = await Process.run('xprintidle', const []);
      return (int.tryParse('${r.stdout}'.trim()) ?? 1000000000) / 1000.0;
    } catch (_) {
      return 1e9;
    }
  }

  Future<DisplayRect> _mainDisplay() async {
    try {
      for (final e in await _displaysChannel.invokeMethod<List<dynamic>>('bounds') ?? const []) {
        final d = (e as Map).cast<String, dynamic>();
        if (d['x'] == 0 && d['y'] == 0) {
          return DisplayRect(0, 0, (d['w'] as num).toInt(), (d['h'] as num).toInt());
        }
      }
    } catch (_) {}
    return inputSink.display;
  }

  Set<String> _askedAbout = const {};
  void _agentsChanged() {
    final s = access.state;
    if (_devices.isNotEmpty) {
      for (final d in _devices) {
        d.peer.send(Channels.agents, {'t': 'aa-state', 's': s.toJson()});
      }
    } else if (Platform.isMacOS) {
      // No phone app open: the phone's lock screen, and the computer.
      for (final a in s.asks.where((a) => !_askedAbout.contains(a.id))) {
        unawaited(push.send('${a.agent} needs your OK',
            '${a.title}: ${a.detail.split('\n').first}',
            tag: 'ask-${a.id}'));
        unawaited(Process.run('/usr/bin/osascript', [
          '-e', 'on run argv', '-e',
          'display notification (item 2 of argv) with title (item 1 of argv)',
          '-e', 'end run', '${a.agent} needs your yes', a.detail.split('\n').first,
        ]).then((_) {}, onError: (_) {}));
      }
    }
    _askedAbout = {for (final a in s.asks) a.id};
    notifyListeners();
  }

  /// The owner's phone manages agents too. Only bound after sign-in.
  void _bindAgentOwner(PeerSession peer) {
    peer.on(Channels.agents).listen((m) async {
      if (!_devices.any((d) => d.peer == peer)) return;
      switch (m['t']) {
        case 'aa-get':
          _agentsChanged();
        case 'aa-create':
          final link = await access.create(
              name: '${m['name']}',
              level: AgentLevel.parse(m['level']),
              lasts: Duration(hours: (m['hours'] as num? ?? 24).toInt().clamp(1, 168)));
          peer.send(Channels.agents, {'t': 'aa-link', 'id': m['id'], 'link': link});
        case 'aa-stop':
          access.stop('${m['id']}');
        case 'aa-extend':
          access.extend('${m['id']}');
        case 'aa-recipes':
          peer.send(Channels.agents, {'t': 'aa-recipes', 'recipes': await access.recipeList()});
        case 'aa-recipe-run':
          final name = '${m['name']}';
          try {
            final r = await access.runRecipeAsOwner(name,
                ((m['with'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v')));
            peer.send(Channels.agents, {'t': 'aa-recipe-done', 'name': name, 'ok': r['done'] == true, 'log': r['log']});
          } catch (e) {
            peer.send(Channels.agents, {'t': 'aa-recipe-done', 'name': name, 'ok': false, 'log': ['$e']});
          }
        case 'aa-answer':
          access.answer('${m['id']}', yes: m['yes'] == true, always: m['always'] == true);
      }
    });
  }

  late final _notify = NotifySocket(deliver: _tellPhone);

  final push = WebPushBook();

  bool _tellPhone(String text) {
    for (final d in _devices) {
      d.peer.send(Channels.control, {'t': 'notify', 's': text});
    }
    // No app open: the lock screen instead (if a phone signed up for it).
    if (_devices.isEmpty) {
      unawaited(push.send('Hostpocket', text, tag: 'note-${text.hashCode}'));
    }
    return _devices.isNotEmpty;
  }

  /// Connected, but not signed in yet. At most a few at a time.
  final _candidates = <PeerSession>[];
  final _taken = <String>{};
  Future<void> _handover = Future.value();

  /// [device] has signed in. Others stay, except its own earlier connection
  /// (a second tab, or a reconnect) and, beyond [maxDevices], the oldest.
  Future<void> _admit(_Device device) => _handover = _handover.then((_) async {
        _candidates.remove(device.peer);
        if (device.peer.isClosed) return;
        for (final old in devicesToReplace(
            [for (final d in _devices) d.key], device.key, maxDevices)
            .map((i) => _devices[i]).toList()) {
          // Tell it, so it parks instead of reconnecting and throwing this
          // one out again, forever.
          try {
            old.peer.send(Channels.control, {'t': 'replaced'});
          } catch (_) {}
          Timer(const Duration(milliseconds: 150),
              () => unawaited(old.peer.close().catchError((_) {})));
          _drop(old);
        }
        _devices.add(device);
      });

  /// Which of [now] (device keys, oldest first) make way for [arriving].
  @visibleForTesting
  static List<int> devicesToReplace(
      List<String> now, String arriving, int most) {
    final same = [
      for (final (i, k) in now.indexed)
        if (k == arriving) i
    ];
    final over = now.length - same.length + 1 - most;
    return [
      ...same,
      ...[
        for (final (i, k) in now.indexed)
          if (k != arriving) i
      ].take(over < 0 ? 0 : over),
    ]..sort();
  }

  /// This device is gone: end its screen stream and forget it.
  void _drop(_Device d) {
    if (!_devices.remove(d)) return;
    d.stopTimers();
    terminals.unbind(d.peer);
    unawaited(d.screen.stop().catchError((_) {}));
    if (_devices.isEmpty) _clipTimer?.cancel();
    _front.sync();
    _showConnected();
  }

  void _showConnected() => _setStatus(_devices.isEmpty
      ? 'waiting for remote'
      : 'connected: $connectedDeviceName');

  Future<void> _serveSession(SignalingClient signal) async {
    if (_devices.isEmpty) _setStatus('remote connecting…');
    // The remote fires its offer the moment it joins — often while we're
    // still tearing down the previous session below. Capture everything
    // from the first instant and replay it into the new session, or the
    // offer is lost and the session dead-ends in an auth timeout.
    final early = <Map<String, dynamic>>[];
    final earlySub = signal.signals.listen(early.add);
    PeerSession? peer;
    try {
      // Phones from before 0.26.1 can't tell the newcomer's messages apart.
      for (final d in _devices) {
        if (!d.peer.named) d.peer.stopSignaling();
      }
      peer = await PeerSession.asHost(signal, replay: early, taken: _taken);
      await earlySub.cancel();
      _candidates.add(peer);
      if (_candidates.length > 4) unawaited(_candidates.first.close());
      final direct = peer;
      unawaited(direct.tunnelAsked.then((asked) async {
        // No direct way between the two networks.
        if (_devices.any((d) => d.peer == direct) || direct.isClosed) return;
        final t = await TunnelSession.asHost(signal, asked);
        _candidates.add(t);
        unawaited(direct.close());
        try {
          await _runSession(signal, t);
        } finally {
          _candidates.remove(t);
        }
      }).catchError((_) {}));
      await _runSession(signal, peer);
    } finally {
      _candidates.remove(peer);
      unawaited(earlySub.cancel());
    }
  }

  Future<void> _runSession(SignalingClient signal, PeerSession peer) async {

    final device = _Device(peer);
    peer.connectionState.listen((st) {
      // Shows up in /tmp/tether-host.log when launched from a terminal —
      // the only visibility we have into release-build session churn.
      debugPrint('[tether-host] pc state: $st');
      if (!_devices.contains(device)) return; // not signed in yet, or gone
      switch (st) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          // Recovered from a blip — cancel any pending teardown.
          device.grace?.cancel();
          device.grace = null;
        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
          // Transient by definition (ICE can and does recover, especially on
          // cellular). Tearing down capture here is what used to blank the
          // screen for good after a 1-second wobble. Give it time.
          device.grace ??= Timer(const Duration(seconds: 15), () => _drop(device));
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
          _drop(device);
        default:
          break;
      }
    });

    // Gate everything on auth (allow-list + master password, verified P2P).
    final auth = HostAuth(
      trust: trust,
      onApprovalNeeded: (name, pub) {
        final completer = Completer<bool>();
        final mine = ApprovalRequest(name, pub, completer);
        pendingApproval = mine;
        notifyListeners();
        unawaited(_showApproval(name));
        // Nobody is waiting for the answer any more once the phone has gone.
        unawaited(peer.done.then((_) {
          if (!completer.isCompleted) completer.complete(false);
        }));
        return completer.future
            .timeout(const Duration(minutes: 3), onTimeout: () => false)
            .whenComplete(() {
          if (identical(pendingApproval, mine)) pendingApproval = null;
          notifyListeners();
        });
      },
    );
    HostAuthResult result;
    try {
      result = await auth.run(peer);
    } catch (_) {
      // Timeout or channel death mid-handshake — reap this session so the
      // next connect starts clean.
      await peer.close();
      if (_devices.isEmpty) _setStatus('auth timed out — waiting for remote');
      return;
    }
    if (!result.ok) {
      await peer.close();
      if (_devices.isEmpty) _setStatus('auth failed — waiting for remote');
      return;
    }
    // Track the phone's screen view from the very first message: a phone
    // that RECONNECTS while watching re-sends screen-view=open right after
    // auth — before the full control handler below is registered — and the
    // post-negotiation auto-pause must see it.
    peer
        .on(Channels.control)
        .where((m) => m['t'] == 'screen-view')
        .listen((m) {
      device.viewing = m['open'] == true;
      _front.sync();
      final fx = _front.current;
      if (device.viewing && fx != null) device.peer.send(Channels.control, fx);
    });

    device
      ..name = result.deviceName ?? 'A device'
      ..key = result.devicePubKeyB64 ?? '${identityHashCode(peer)}';
    await _admit(device);
    if (!_devices.contains(device)) return; // gone meanwhile
    unawaited(peer.done.then((_) => _drop(device)));
    _showConnected();
    final screen = device.screen;

    // Input (Phase 2), terminal (Phase 3), agents (Phase 4).
    inputSink.bind(peer, display: () => device.display ?? inputSink.display);
    terminals.bind(peer);
    _files.bind(peer);
    agents.bind(peer);
    _bindAgentOwner(peer);
    controlCenter.bind(peer);
    // The newest device's own choice of window decides which monitor it sees.
    appCatalog.onFrontWindow = (r) => _devices.isEmpty
        ? Future.value(true)
        : _followWindow(_devices.last, r);
    appCatalog.bind(peer);
    claudeSessions.bind(peer);

    // Live vitals (battery, awake) to the dashboard every 30s while connected.
    device.vitals = Timer.periodic(const Duration(seconds: 30), (t) async {
      if (!_devices.contains(device)) {
        t.cancel();
        return;
      }
      try {
        peer.send(Channels.control,
            ControlMsg.vitals(await controlCenter.vitals()));
      } catch (_) {/* peer gone; next tick cancels */}
    });

    // Memory pressure watch: one cheap sysctl every 10s; the phone hears
    // about a change immediately (drives its Relief "danger" orb) instead of
    // on the next 30s vitals tick.
    String? lastPressure;
    device.pressure = Timer.periodic(const Duration(seconds: 10), (t) async {
      if (!_devices.contains(device)) {
        t.cancel();
        return;
      }
      final level = await controlCenter.pressureLevel();
      if (level != lastPressure) {
        final first = lastPressure == null;
        lastPressure = level;
        if (!first) {
          try {
            peer.send(Channels.control,
                ControlMsg.vitals(await controlCenter.vitals()));
          } catch (_) {}
        }
      }
    });

    // Clipboard sync (Mac -> phone): watch the host clipboard while connected
    // and push changes to the phone. Cheap pbpaste poll; only while paired.
    // One watcher for all devices.
    _clipTimer?.cancel();
    _lastClip = null;
    int? lastCount;
    _clipTimer = Timer.periodic(const Duration(milliseconds: 1200), (t) async {
      if (_devices.isEmpty) {
        t.cancel();
        return;
      }
      // macOS: gate on NSPasteboard.changeCount (in-process int read) so we
      // don't fork `pbpaste` ~50x a minute for the whole session.
      if (Platform.isMacOS) {
        try {
          final c = await _pasteboardChannel.invokeMethod<int>('changeCount');
          if (c != null) {
            if (c == lastCount) return;
            lastCount = c;
          }
        } catch (_) {/* older native build: fall back to plain poll */}
      }
      final clip = await controlCenter.getClipboard();
      if (clip != null && clip.isNotEmpty && clip != _lastClip) {
        _lastClip = clip;
        try {
          for (final d in _devices) {
            d.peer.send(Channels.control, ControlMsg.clipboard(clip));
          }
        } catch (_) {}
      }
    });

    // Screen capture is now demand-driven (on only while the phone's screen
    // view is open — see the 'screen-view' handler). That already stops
    // capture the moment you leave the view, which both saves battery AND
    // unblocks DRM playback, so the old idle timer is unnecessary.
    // Control odds and ends.
    peer.on(Channels.control).listen((msg) async {
      // Any control traffic except our own periodic pings counts as activity.
      if (msg['t'] != 'ping') _touchActivity();
      switch (msg['t']) {
        case 'clip':
          // Phone -> Mac clipboard. Dedupe so our own watcher doesn't echo.
          final text = msg['s'] as String?;
          if (text != null && text.isNotEmpty && text != _lastClip) {
            _lastClip = text;
            await controlCenter.setClipboard(text);
            for (final d in _devices) {
              if (d != device) {
                d.peer.send(Channels.control, ControlMsg.clipboard(text));
              }
            }
          }
        case 'push-sub' when msg['sub'] is Map:
          await push.add(device.key, (msg['sub'] as Map).cast<String, dynamic>());
          HostLog.emit('push', 'phone signed up for notifications');
        case 'select-display':
          await _selectDisplay(device, msg['id'] as String?);
        case 'quality':
          if (!peer.tunnelled) await screen.setQuality(msg['q'] as String? ?? 'auto');
        case 'screen-view':
          // Capture only while the phone is actually watching — otherwise
          // stop it so DRM playback (Hotstar/Netflix) works on the Mac.
          final open = msg['open'] == true;
          if (open) _touchActivity();
          if (!peer.tunnelled) await screen.setPaused(!open);
          HostLog.emit('conn', open
              ? 'screen view OPENED — capture resumed'
              : 'screen view CLOSED — capture paused (DRM ok)');
          _showConnected();
        case 'ping':
          peer.send(Channels.control,
              ControlMsg.pong(msg['seq'] as int, msg['ts'] as int));
      }
    });

    // Last, and nothing waits for it: starting a capture can take long or
    // hang, and the terminal and everything else must work all the same.
    await _sendHostInfo(device);
    await _startScreen(device);
  }

  Future<void> _startScreen(_Device device) async {
    final peer = device.peer, screen = device.screen;
    try {
      if (peer.tunnelled) {
        await _syncInputDisplay(device, 0);
        await _sendHostInfo(device);
        _stills(device);
      } else {
      final sources = await screen.listScreens();
      // Resume on the display the user last picked (external monitor etc.)
      // — a reconnect used to snap back to display 1, so touches and
      // gestures silently landed on the wrong screen.
      final start = sources.where((x) => x.id == _lastDisplayId).firstOrNull ??
          (sources.isNotEmpty ? sources.first : null);
      // Remember what we actually stream, so following a window to another
      // monitor knows when it's already on the right one.
      if (start != null) _lastDisplayId = start.id;
      final capture = screen.publish(peer.pc, source: start);
      await capture.timeout(const Duration(seconds: 10), onTimeout: () {
        // Should it still come, it is of no use any more.
        unawaited(capture.then((_) => screen.stop()).catchError((_) {}));
        throw TimeoutException('screen capture did not start');
      });
      if (!_devices.contains(device)) {
        await screen.stop(); // it left while the capture was starting
        return;
      }
      // EXPLICIT renegotiation. The track above was added after the initial
      // offer/answer, so its m-line has never been negotiated — without this
      // the encoder never starts (framesEncoded=0) and the remote's screen
      // stays black even though data channels work.
      await peer.renegotiate();
      // Encoder tuning must wait until the answer is applied: setParameters
      // on an un-negotiated sender wedges the native encoder.
      unawaited(peer.negotiationComplete
          .timeout(const Duration(seconds: 8))
          .then((_) => screen.setQuality('auto'))
          .then((_) => Future<void>.delayed(const Duration(milliseconds: 300)))
          .then((_) async {
        // The video m-line is negotiated and the remote has bound onTrack —
        // the capture's job for the handshake is done. Unless the phone is
        // already watching, stop it: otherwise the Mac encodes its full
        // screen at 60fps for the whole session while the phone sits on the
        // dashboard. Resume (screen-view open) re-acquires via replaceTrack,
        // no renegotiation.
        if (_devices.contains(device) && !device.viewing) {
          await screen.setPaused(true);
          HostLog.emit('screen', 'idle after negotiation — capture paused');
          notifyListeners(); // clears the red "Screen is being shared" row
        }
      }).catchError((_) {}));
      // Capture stays live through the initial negotiation so the remote
      // actually receives the video track (onTrack). The remote then sends
      // screen-view=false right away when it isn't watching, which pauses
      // capture (via replaceTrack(null)) so DRM playback works — without ever
      // dropping the negotiated track.
      await _syncInputDisplay(device, start == null ? null : sources.indexOf(start),
          sourceId: start?.id);
      await _sendHostInfo(device);
      }
    } catch (e) {
      // No capture permission yet, or no second capture possible: pictures
      // instead of video. Terminal and agents don't need either.
      HostLog.emit('screen', 'no video for ${device.name}: $e');
      if (!_devices.contains(device)) return;
      _setStatus('connected (no screen permission): $e');
      if (!screen.hasPermission) return;
      await _syncInputDisplay(device, 0);
      _stills(device);
    }
  }

  /// A device waits for a yes. The card is in the main window, which may be
  /// hidden, behind others, or shrunk to the floating icon: bring it forward,
  /// and say so where the owner looks anyway.
  Future<void> _showApproval(String name) async {
    try {
      await OverlayMode.exit();
      await windowManager.show();
      await windowManager.focus();
    } catch (_) {}
    if (Platform.isMacOS) {
      try {
        await Process.run('/usr/bin/osascript', [
          '-e', 'on run argv',
          '-e', 'display notification (item 2 of argv) with title (item 1 of argv) sound name "Glass"',
          '-e', 'end run',
          'Hostpocket: approve $name?',
          'A new device wants to connect. Approve or deny it in the Hostpocket window.',
        ]);
      } catch (_) {}
    }
  }

  /// Announce host metadata: name, OS, and the display list with the one
  /// currently being captured flagged (`current`) so the remote picker can
  /// highlight it.
  Future<void> _sendHostInfo(_Device device) async {
    final peer = device.peer, screen = device.screen;
    var sources = await screen
        .listScreens()
        .timeout(const Duration(seconds: 4))
        .onError((_, __) => const []); // no screen permission
    final currentId = screen.currentSource?.id;
    peer.send(
      Channels.control,
      ControlMsg.hostInfo(
        hostName: DemoMode.on ? 'MacBook' : Platform.localHostname,
        os: Platform.operatingSystem,
        vitals: await controlCenter.vitals(),
        vapid: await push.vapidKey(),
        displays: [
          for (final (i, s) in sources.indexed)
            {
              'id': s.id,
              'name': s.name,
              'primary': i == 0,
              'current': currentId == null ? i == 0 : s.id == currentId,
            },
        ],
      ),
    );
  }

  /// No video through a tunnel: while the phone looks at the screen it gets a
  /// picture about once a second, and only when something changed.
  void _stills(_Device device) {
    if (!Platform.isMacOS) return;
    final peer = device.peer;
    var busy = false;
    List<int>? last;
    final t = Timer.periodic(const Duration(milliseconds: 900), (_) async {
      if (busy || !device.viewing || !_devices.contains(device)) return;
      busy = true;
      try {
        if (await peer.queued(Channels.control) > 20000) return;
        final dir = await Directory.systemTemp.createTemp('hp-still');
        try {
          final f = '${dir.path}/s.jpg';
          await Process.run('/usr/sbin/screencapture', ['-x', '-m', '-C', '-t', 'jpg', f]);
          await Process.run('/usr/bin/sips', ['-Z', '1280', '-s', 'formatOptions', '35', f]);
          final b = await File(f).readAsBytes();
          if (last != null && listEquals(last, b)) return;
          last = b;
          peer.send(Channels.control, {'t': 'still', 'b': base64Encode(b)});
        } finally {
          await dir.delete(recursive: true);
        }
      } catch (_) {
      } finally {
        busy = false;
      }
    });
    unawaited(peer.done.then((_) => t.cancel()));
  }

  Future<void> _selectDisplay(_Device device, String? id) async {
    final peer = device.peer, screen = device.screen;
    if (peer.tunnelled) return; // the main screen only
    final sources = await screen.listScreens();
    final source = sources.where((s) => s.id == id).firstOrNull;
    if (source == null) return;
    _lastDisplayId = source.id;
    await screen.selectDisplay(peer.pc, source);
    await _syncInputDisplay(device, sources.indexOf(source), sourceId: source.id);
    // Re-announce so the remote's picker highlights the live screen.
    await _sendHostInfo(device);
  }

  /// An app/window was just brought forward from the phone. If the phone is
  /// watching the screen and that window sits on a different monitor
  /// (external display etc.), switch the stream there so the user sees it.
  /// Returns false when monitor geometry is unavailable.
  Future<bool> _followWindow(_Device device, List<int> r) async {
    final screen = device.screen;
    if (!screen.active || screen.paused) return true;
    try {
      final raw = await _displaysChannel.invokeMethod<List<dynamic>>('bounds');
      final list = [
        for (final e in raw ?? []) (e as Map).cast<String, dynamic>()
      ];
      if (list.length < 2) return true; // single monitor: nothing to follow
      // Monitor holding the window's center; else the one it overlaps most
      // (window hanging off an edge). Global top-left coords, in points, on
      // both sides; negative origins (monitor left of/above main) work too.
      Map<String, dynamic>? best;
      num bestArea = 0;
      for (final d in list) {
        final x = (d['x'] as num).toInt(), y = (d['y'] as num).toInt();
        final w = (d['w'] as num).toInt(), h = (d['h'] as num).toInt();
        final ow = (min(r[0] + r[2], x + w) - max(r[0], x)).clamp(0, w);
        final oh = (min(r[1] + r[3], y + h) - max(r[1], y)).clamp(0, h);
        final cx = r[0] + r[2] ~/ 2, cy = r[1] + r[3] ~/ 2;
        final area = (cx >= x && cx < x + w && cy >= y && cy < y + h)
            ? 1 << 40
            : ow * oh;
        if (area > bestArea) {
          bestArea = area;
          best = d;
        }
      }
      if (best == null) return true;
      final sources = await screen.listScreens();
      // macOS capture source ids are the CGDirectDisplayID; if a WebRTC
      // build ever differs, fall back to the same position in the list.
      var source =
          sources.where((s) => s.id == '${best!['id']}').firstOrNull;
      if (source == null && sources.length == list.length) {
        source = sources[list.indexOf(best)];
      }
      if (source == null) {
        HostLog.emit('dock', 'follow: no capture source for display '
            '${best['id']} (sources: ${sources.map((s) => s.id).join(',')})');
        return true;
      }
      if (source.id != screen.currentSource?.id) {
        HostLog.emit('dock', 'following window to display ${source.id}');
        await _selectDisplay(device, source.id);
      }
      return true;
    } catch (e) {
      // No native bounds (Windows host / old Runner): stay put.
      HostLog.emit('dock', 'follow skipped: $e');
      return false;
    }
  }

  /// Point InputSink at the real GLOBAL bounds of the captured display.
  ///
  /// Origins come from native CGDisplayBounds (tether/displays channel) —
  /// the same top-left global space CGEvent injection uses. Without real
  /// origins, watching a secondary monitor moved the cursor on the primary
  /// one (normalized coords were mapped into the wrong screen's rectangle).
  static const _displaysChannel = MethodChannel('tether/displays');
  static const _pasteboardChannel = MethodChannel('tether/pasteboard');

  Future<void> _syncInputDisplay(_Device device, int? sourceIndex,
      {String? sourceId}) async {
    if (sourceIndex == null) return;
    try {
      final raw = await _displaysChannel.invokeMethod<List<dynamic>>('bounds');
      final list = [for (final e in raw ?? []) (e as Map).cast<String, dynamic>()];
      if (list.isEmpty) throw MissingPluginException();
      // desktopCapturer source ids on macOS are the CGDirectDisplayID —
      // match by id first, fall back to list order.
      Map<String, dynamic>? match;
      final wantedId = int.tryParse(sourceId ?? '');
      if (wantedId != null) {
        for (final d in list) {
          if (d['id'] == wantedId) match = d;
        }
      }
      match ??= list[sourceIndex < list.length ? sourceIndex : 0];
      inputSink.display = device.display = DisplayRect(
        (match['x'] as num).toInt(),
        (match['y'] as num).toInt(),
        (match['w'] as num).toInt(),
        (match['h'] as num).toInt(),
      );
      debugPrint('[tether-host] input display -> ${inputSink.display.x},'
          '${inputSink.display.y} ${inputSink.display.w}x${inputSink.display.h}');
    } catch (_) {
      // Channel unavailable (Windows / older Runner): primary-only fallback.
      final displays = PlatformDispatcher.instance.displays.toList();
      if (displays.isEmpty) return;
      final d = displays[sourceIndex < displays.length ? sourceIndex : 0];
      final w = (d.size.width / d.devicePixelRatio).round();
      final h = (d.size.height / d.devicePixelRatio).round();
      if (w > 0 && h > 0) {
        inputSink.display = device.display = DisplayRect(0, 0, w, h);
      }
    }
  }

  /// Signed-in devices for the menu bar: id is the device's key.
  List<({String id, String name})> get deviceList =>
      [for (final d in _devices) (id: d.key, name: d.name)];

  /// Menu bar "Disconnect": end one device's session.
  Future<void> disconnectDevice(String id) async {
    final d = _devices.where((x) => x.key == id).firstOrNull;
    if (d != null) await d.peer.close();
  }

  /// Whether the screen is being captured right now.
  bool get sharing => _devices.any((d) => d.screen.active);

  /// Stop screen capture immediately (user-facing "Stop sharing" control and
  /// automatic teardown on disconnect). Terminal/agent channels stay alive.
  Future<void> stopSharing() async {
    for (final d in [..._devices]) {
      await d.screen.stop(pc: d.peer.tunnelled ? null : d.peer.pc);
    }
    notifyListeners();
  }

  void _setStatus(String s) {
    HostLog.emit('status', s);
    status = s;
    notifyListeners();
  }

  Future<void> stop() async {
    _running = false;
    unawaited(_notify.stop());
    unawaited(access.shutdown());
    for (final d in [..._devices]) {
      _drop(d);
      await d.peer.close();
    }
    _wakeTimer?.cancel();
    Servers.changed.removeListener(_startLoops);
    for (final s in [..._signals.values]) {
      await s.close();
    }
    agents.dispose();
    await controlCenter.dispose(); // restore normal sleep if we disabled it
    _setStatus('stopped');
  }
}

/// One signed-in phone, tablet or browser.
class _Device {
  _Device(this.peer);
  final PeerSession peer;
  String name = 'A device';

  /// Its public key: the same device signing in again takes its own place.
  String key = '';
  final screen = ScreenPublisher();

  /// The monitor it looks at; its touches land there.
  DisplayRect? display;

  /// True while its screen view is open. Capture is the single heaviest
  /// thing Hostpocket does, so it runs only then.
  bool viewing = false;
  Timer? grace, vitals, pressure;

  void stopTimers() {
    grace?.cancel();
    vitals?.cancel();
    pressure?.cancel();
  }
}
