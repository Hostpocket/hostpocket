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
import '../signaling/signaling_client.dart';
import 'agent_access_service.dart';
import 'agent_service.dart';
import 'app_catalog.dart';
import 'claude_sessions.dart';
import '../core/live_update.dart';
import 'file_inbox.dart';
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
  final screen = ScreenPublisher();
  late final InputSink inputSink =
      InputSink(createInputShim(), onActivity: _touchActivity);
  late final ControlCenterService controlCenter =
      ControlCenterService(inputSink.shim);

  /// Dock: every launchable app + icons + running state (see AppCatalog).
  final appCatalog = AppCatalog();

  /// Board: Claude Code sessions, shared (tmux) sessions, live transcripts.
  final claudeSessions = ClaudeSessions();

  SignalingClient? _signal;
  PeerSession? _peer;
  bool _running = false;
  Timer? _disconnectGrace;
  Timer? _vitalsTimer;
  Timer? _clipTimer;
  Timer? _pressureTimer;

  /// True while the phone's live screen view is open for the current
  /// session. Capture (ScreenCaptureKit + VideoToolbox H.264 at Retina res)
  /// is the single heaviest thing Tether does — it runs only while this is set.
  bool _viewing = false;

  /// Display the phone last switched to; survives reconnects.
  String? _lastDisplayId;
  String? _lastClip; // last clipboard text seen (either direction) — dedupe

  /// Remote activity hook (no-op). Screen capture is controlled solely by the
  /// phone's screen view opening/closing — auto-resuming here made capture
  /// thrash on every background control message and kept re-blocking DRM.
  void _touchActivity() {}

  String status = 'stopped';
  ApprovalRequest? pendingApproval;
  String? connectedDeviceName;

  /// True while the WebSocket to the signaling server is up — the host is
  /// discoverable from the internet. Drives the SERVER dot in the UI.
  bool serverOnline = false;

  bool _reportedOnline = false; // telemetry: host_online once per launch

  Future<void> start() async {
    identity = await DeviceIdentity.load();
    trust = await TrustStore.load();
    _running = true;
    // Sparkle/WinSparkle: daily background update checks + in-app install.
    unawaited(LiveUpdate.initDesktop());
    unawaited(DemoMode.load());
    unawaited(_notify.start());
    access.addListener(_agentsChanged);
    unawaited(access.start());
    unawaited(HostLog.start(signalingUrl, identity.deviceId));
    // Shared session code logs through this hook; a direct HostLog import in
    // peer_session.dart would pull dart:io into the web build and crash it.
    PeerSession.logger = HostLog.emit;
    _setStatus('waiting for remote');
    unawaited(_loop());
  }

  Future<void> _loop() async {
    var lastConnectedAt = DateTime.fromMillisecondsSinceEpoch(0);
    while (_running) {
      try {
        final signal =
            await SignalingClient.connect(signalingUrl, identity.deviceId, 'host');
        _signal = signal;
        serverOnline = true;
        if (!_reportedOnline) {
          _reportedOnline = true;
          Telemetry.hostOnline(Platform.operatingSystem);
        }
        lastConnectedAt = DateTime.now();
        _setStatus('waiting for remote');

        await for (final msg in signal.messages) {
          if (!_running) break;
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
          serverOnline = false;
          _setStatus('signaling unstable (dropped after ${upFor.inSeconds}s) — retrying');
        } else {
          _setStatus('signaling dropped — reconnecting');
        }
        notifyListeners();
      } on SignalingRejected catch (e) {
        serverOnline = false;
        _setStatus('$e — retrying'); // e.g. "signaling rejected: room full"
      } catch (e) {
        serverOnline = false;
        // Trim noisy socket exceptions to their first line.
        final msg = '$e'.split('\n').first;
        _setStatus('signaling offline ($msg) — retrying');
      }
      if (_running) {
        await Future.delayed(
            serverOnline ? const Duration(milliseconds: 400) : const Duration(seconds: 3));
      }
    }
  }

  final _files = FileInbox();

  /// The phone that passed auth. [_peer] is set before auth, so anything that
  /// pushes content on its own must check this one.
  PeerSession? _authed;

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
        final v = await controlCenter.vitals();
        return {
          'name': DemoMode.on ? 'MacBook' : Platform.localHostname,
          'os': Platform.operatingSystem,
          if (v['battery'] != null) 'battery': v['battery'],
          if (v['battery'] != null) 'charging': v['charging'],
        };
      },
      elements: Platform.isMacOS ? appCatalog.elements : null,
      windows: Platform.isMacOS ? appCatalog.allWindows : null,
      focus: (w, tab) => appCatalog.focusWindow(
          '${w['path']}', w['wid'] as int,
          asId: w['asId'] as int?, tabIndex: tab),
    ),
  );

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
    final s = access.state, p = _authed;
    if (p != null && identical(p, _peer)) {
      p.send(Channels.agents, {'t': 'aa-state', 's': s.toJson()});
    } else if (Platform.isMacOS) {
      // No phone to ask: say so on the computer.
      for (final a in s.asks.where((a) => !_askedAbout.contains(a.id))) {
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
      if (_authed != peer) return;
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
        case 'aa-answer':
          access.answer('${m['id']}', yes: m['yes'] == true, always: m['always'] == true);
      }
    });
  }

  late final _notify = NotifySocket(deliver: _tellPhone);

  bool _tellPhone(String text) {
    final p = _authed;
    if (p == null || !identical(p, _peer)) return false;
    p.send(Channels.control, {'t': 'notify', 's': text});
    return true;
  }

  /// Connected, but not signed in yet. At most a few at a time.
  final _candidates = <PeerSession>[];
  final _taken = <String>{};
  Future<void> _handover = Future.value();

  /// [peer] has signed in: it takes the place of whoever was connected.
  Future<void> _promote(PeerSession peer) =>
      _handover = _handover.then((_) async {
        _candidates.remove(peer);
        if (peer.isClosed) return;
        final old = _peer;
        _disconnectGrace?.cancel();
        _disconnectGrace = null;
        _peer = peer;
        if (old == null || old.isClosed) return;
        // Tell the old device it was taken over, so it parks instead of
        // auto-reconnecting and kicking this one off (two devices used to
        // ping-pong the single host slot forever).
        try {
          old.send(Channels.control, {'t': 'replaced'});
        } catch (_) {}
        Timer(const Duration(milliseconds: 150),
            () => unawaited(old.close().catchError((_) {})));
        terminals.unbind(old);
        try {
          await screen.stop();
        } catch (_) {}
      });

  Future<void> _serveSession(SignalingClient signal) async {
    if (_peer == null) _setStatus('remote connecting…');
    // The remote fires its offer the moment it joins — often while we're
    // still tearing down the previous session below. Capture everything
    // from the first instant and replay it into the new session, or the
    // offer is lost and the session dead-ends in an auth timeout.
    final early = <Map<String, dynamic>>[];
    final earlySub = signal.signals.listen(early.add);
    PeerSession? peer;
    try {
      // The phone in use stays connected until the newcomer has signed in:
      // knowing a computer's ID must not be enough to throw its owner out.
      // Phones from before 0.26.1 can't tell the newcomer's messages apart.
      if (_peer case final p? when !p.named) p.stopSignaling();
      peer = await PeerSession.asHost(signal, replay: early, taken: _taken);
      await earlySub.cancel();
      _candidates.add(peer);
      if (_candidates.length > 4) unawaited(_candidates.first.close());
      final direct = peer;
      unawaited(direct.tunnelAsked.then((asked) async {
        // No direct way between the two networks.
        if (_peer == direct || direct.isClosed) return;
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

    peer.connectionState.listen((st) {
      // Shows up in /tmp/tether-host.log when launched from a terminal —
      // the only visibility we have into release-build session churn.
      debugPrint('[tether-host] pc state: $st');
      if (_peer != peer) return; // not signed in yet, or replaced
      switch (st) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          // Recovered from a blip — cancel any pending teardown.
          _disconnectGrace?.cancel();
          _disconnectGrace = null;
          if (connectedDeviceName == null && _peer == peer) {
            _setStatus('connected');
          }
        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
          // Transient by definition (ICE can and does recover, especially on
          // cellular). Tearing down capture here is what used to blank the
          // screen for good after a 1-second wobble. Give it time.
          _disconnectGrace ??= Timer(const Duration(seconds: 15), () {
            _disconnectGrace = null;
            if (_peer == peer) _teardownRemote();
          });
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
          _disconnectGrace?.cancel();
          _disconnectGrace = null;
          if (_peer == peer) _teardownRemote();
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
      if (_peer == null) _setStatus('auth timed out — waiting for remote');
      return;
    }
    if (!result.ok) {
      await peer.close();
      if (_peer == null) _setStatus('auth failed — waiting for remote');
      return;
    }
    // Track the phone's screen view from the very first message: a phone
    // that RECONNECTS while watching re-sends screen-view=open right after
    // auth — before the full control handler below is registered — and the
    // post-negotiation auto-pause must see it.
    _viewing = false;
    peer
        .on(Channels.control)
        .where((m) => m['t'] == 'screen-view')
        .listen((m) => _viewing = m['open'] == true);

    await _promote(peer);
    if (_peer != peer) return; // gone, or someone newer signed in meanwhile

    connectedDeviceName = result.deviceName;
    _setStatus('connected: ${result.deviceName}');

    // Screen (Phase 1).
    try {
      if (peer.tunnelled) {
        await _syncInputDisplay(0);
        await _sendHostInfo(peer);
        _stills(peer);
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
      await screen.publish(peer.pc, source: start);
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
        if (_peer == peer && !_viewing) {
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
      await _syncInputDisplay(start == null ? null : sources.indexOf(start),
          sourceId: start?.id);
      await _sendHostInfo(peer);
      }
    } catch (e) {
      // No capture permission yet — session still serves terminal + agents.
      _setStatus('connected (no screen permission): $e');
      try {
        await _sendHostInfo(peer); // name, OS and file support still matter
      } catch (_) {}
    }

    // Input (Phase 2), terminal (Phase 3), agents (Phase 4).
    inputSink.bind(peer);
    terminals.bind(peer);
    _files.bind(peer);
    _authed = peer;
    agents.bind(peer);
    _bindAgentOwner(peer);
    controlCenter.bind(peer);
    appCatalog.onFrontWindow = (r) => _followWindow(peer, r);
    appCatalog.bind(peer);
    claudeSessions.bind(peer);

    // Live vitals (battery, awake) to the dashboard every 30s while connected.
    _vitalsTimer?.cancel();
    _vitalsTimer = Timer.periodic(const Duration(seconds: 30), (t) async {
      if (_peer != peer) {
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
    _pressureTimer?.cancel();
    String? lastPressure;
    _pressureTimer = Timer.periodic(const Duration(seconds: 10), (t) async {
      if (_peer != peer) {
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

    // Both timers die with the session, not just when a newer one starts.
    peer.done.then((_) {
      if (_peer == peer || _peer == null) {
        _vitalsTimer?.cancel();
        _clipTimer?.cancel();
        _pressureTimer?.cancel();
      }
    });

    // Clipboard sync (Mac -> phone): watch the host clipboard while connected
    // and push changes to the phone. Cheap pbpaste poll; only while paired.
    _clipTimer?.cancel();
    _lastClip = null;
    int? lastCount;
    _clipTimer = Timer.periodic(const Duration(milliseconds: 1200), (t) async {
      if (_peer != peer) {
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
          peer.send(Channels.control, ControlMsg.clipboard(clip));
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
          }
        case 'select-display':
          await _selectDisplay(peer, msg['id'] as String?);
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
          _setStatus(open ? 'connected — screen live' : 'connected');
        case 'ping':
          peer.send(Channels.control,
              ControlMsg.pong(msg['seq'] as int, msg['ts'] as int));
      }
    });
  }

  /// Announce host metadata: name, OS, and the display list with the one
  /// currently being captured flagged (`current`) so the remote picker can
  /// highlight it.
  Future<void> _sendHostInfo(PeerSession peer) async {
    var sources = await screen
        .listScreens()
        .onError((_, __) => const []); // no screen permission
    final currentId = screen.currentSource?.id;
    peer.send(
      Channels.control,
      ControlMsg.hostInfo(
        hostName: DemoMode.on ? 'MacBook' : Platform.localHostname,
        os: Platform.operatingSystem,
        vitals: await controlCenter.vitals(),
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

  /// The remote is truly gone (Failed/Closed, or Disconnected past the grace
  /// window): tear down capture so DRM playback unblocks and the host UI
  /// returns to "waiting". The signaling loop stays up for the next connect.
  void _teardownRemote() {
    connectedDeviceName = null;
    _vitalsTimer?.cancel();
    _clipTimer?.cancel();
    _pressureTimer?.cancel();
    final p = _peer;
    _authed = null;
    if (p != null) terminals.unbind(p);
    unawaited(stopSharing());
    _setStatus('waiting for remote');
  }

  /// No video through a tunnel: while the phone looks at the screen it gets a
  /// picture about once a second, and only when something changed.
  void _stills(PeerSession peer) {
    if (!Platform.isMacOS) return;
    var busy = false;
    List<int>? last;
    final t = Timer.periodic(const Duration(milliseconds: 900), (_) async {
      if (busy || !_viewing || _peer != peer || peer.isClosed) return;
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

  Future<void> _selectDisplay(PeerSession peer, String? id) async {
    if (peer.tunnelled) return; // the main screen only
    final sources = await screen.listScreens();
    final source = sources.where((s) => s.id == id).firstOrNull;
    if (source == null) return;
    _lastDisplayId = source.id;
    await screen.selectDisplay(peer.pc, source);
    await _syncInputDisplay(sources.indexOf(source), sourceId: source.id);
    // Re-announce so the remote's picker highlights the live screen.
    await _sendHostInfo(peer);
  }

  /// An app/window was just brought forward from the phone. If the phone is
  /// watching the screen and that window sits on a different monitor
  /// (external display etc.), switch the stream there so the user sees it.
  /// Returns false when monitor geometry is unavailable.
  Future<bool> _followWindow(PeerSession peer, List<int> r) async {
    if (!sharing || screen.paused) return true;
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
      if (source.id != _lastDisplayId) {
        HostLog.emit('dock', 'following window to display ${source.id}');
        await _selectDisplay(peer, source.id);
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

  Future<void> _syncInputDisplay(int? sourceIndex, {String? sourceId}) async {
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
      inputSink.display = DisplayRect(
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
      if (w > 0 && h > 0) inputSink.display = DisplayRect(0, 0, w, h);
    }
  }

  /// Whether the screen is being captured right now.
  bool get sharing => screen.active;

  /// Stop screen capture immediately (user-facing "Stop sharing" control and
  /// automatic teardown on disconnect). Terminal/agent channels stay alive.
  Future<void> stopSharing() async {
    final p = _peer;
    await screen.stop(pc: p == null || p.tunnelled ? null : p.pc);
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
    await _peer?.close();
    await _signal?.close();
    await screen.stop();
    agents.dispose();
    await controlCenter.dispose(); // restore normal sleep if we disabled it
    _setStatus('stopped');
  }
}
