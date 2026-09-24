import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../core/auth.dart';
import '../core/device_identity.dart';
import '../core/protocol.dart';
import '../session/peer_session.dart';
import '../signaling/signaling_client.dart';
import 'latency_tuner_io.dart' if (dart.library.js_interop) 'latency_tuner_web.dart';
import 'remote_log.dart';
import '../core/telemetry.dart';
import 'session_log.dart';

/// One agent session as seen on the dashboard.
class AgentSessionInfo {
  AgentSessionInfo.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        title = j['title'] as String? ?? 'agent',
        command = j['command'] as String? ?? '',
        status = AgentStatus.parse(j['status'] as String? ?? 'idle'),
        cwd = j['cwd'] as String?,
        pendingPrompt = j['pendingPrompt'] as String?;

  final String id;
  final String title;
  final String command;
  final AgentStatus status;
  final String? cwd;
  final String? pendingPrompt;
}

enum RemotePhase {
  connecting,
  authenticating,
  pendingApproval,
  connected,
  reconnecting,
  failed,
}

/// Auth was rejected (bad password / revoked device) — retrying won't help.
class _AuthRejected implements Exception {
  _AuthRejected(this.reason);
  final String reason;
}

/// The phone side: connects to a host by device ID, authenticates, then
/// exposes the video track, agent list, terminal streams, and input sender.
class RemoteEngine extends ChangeNotifier {
  RemoteEngine({
    required this.signalingUrl,
    required this.hostDeviceId,
    required this.deviceName,
    this.deviceMeta,
  });

  final Uri signalingUrl;
  final String hostDeviceId;
  final String deviceName;

  /// Structured device info ({os, model}) for the host's trust list.
  final Map<String, String>? deviceMeta;

  PeerSession? _peer;
  SignalingClient? _signal;

  RemotePhase phase = RemotePhase.connecting;
  String? failureReason;

  /// Live screen from the host.
  final renderer = RTCVideoRenderer();
  bool hasVideo = false;

  /// Agent dashboard state.
  final agentSessions = <String, AgentSessionInfo>{};
  final agentTails = <String, String>{};

  /// AI CLIs running outside Tether (name, pid, cwd) — offered for
  /// relaunch-in-Tether since their live I/O can't be hijacked.
  var externalAgents = <Map<String, dynamic>>[];

  /// Host metadata (displays for the picker, etc.).
  Map<String, dynamic>? hostInfo;

  /// Live host vitals (battery, charging, awake) — from host-info + periodic
  /// vitals messages. Drives the dashboard status row.
  Map<String, dynamic>? vitals;

  /// Latest real-time system-monitor frame (CPU, RAM, top procs, fan, temp).
  /// Only flows while the monitor screen is open (subscribed).
  Map<String, dynamic>? sysmon;

  /// Latest Claude Code + Codex usage snapshot ({claude, codex, contrib, ts}).
  /// Pulled on demand from the Usage screen; reflects the account signed in on
  /// the host right now.
  Map<String, dynamic>? usage;

  /// Last clipboard text synced in either direction (dedupe).
  String? _lastClip;
  Timer? _clipPushTimer;

  /// True where a background pasteboard READ triggers a system permission
  /// prompt: iOS shows "Allow paste from …?" every single poll when the
  /// clipboard holds content from another device (Universal Clipboard from
  /// the Mac makes this constant). Auto-polling there is prompt spam.
  static bool get _clipboardReadPrompts =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Push the phone's clipboard to the Mac if it changed. On Android/desktop
  /// this runs on a light timer while connected + on app resume. On iOS it
  /// must only run from an explicit user action (the OS prompt is then a
  /// one-time, expected ask) — never from the timer.
  Future<void> pushClipboard() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text;
    if (text != null && text.isNotEmpty && text != _lastClip) {
      _lastClip = text;
      _peer?.send(Channels.control, ControlMsg.clipboard(text));
    }
  }

  /// Displays advertised by the host (empty until host-info arrives).
  List<Map<String, dynamic>> get displays => [
        for (final d in (hostInfo?['displays'] as List?) ?? const [])
          (d as Map).cast<String, dynamic>(),
      ];

  /// Id of the display currently being streamed, per the host's last
  /// host-info (updated optimistically the moment we request a switch).
  String? get currentDisplayId {
    final ds = displays;
    for (final d in ds) {
      if (d['current'] == true) return d['id'] as String?;
    }
    return ds.isNotEmpty ? ds.first['id'] as String? : null;
  }

  /// Latest control-center snapshot from the host (null until first cc-get).
  Map<String, dynamic>? ccState;

  /// Last control-center error (one-shot; UI shows it as a toast and clears).
  String? ccError;

  /// Last control-center success notice (one-shot, e.g. "Screenshot saved").
  String? ccNotice;

  /// Measured control-channel round trip.
  Duration? lastRtt;
  Timer? _pingTimer;
  int _pingSeq = 0;

  // --- reconnect machinery -------------------------------------------------
  String? _password; // kept in memory only, for silent re-auth on reconnect
  bool _disposed = false;
  bool _reconnecting = false;
  Timer? _discTimer;
  DateTime _lastPong = DateTime.now();

  Future<void> connect(String masterPassword) async {
    _password = masterPassword;
    if (kIsWeb) unawaited(RemoteLog.start(signalingUrl, hostDeviceId));
    await renderer.initialize();
    // First-connect watchdog: the very first attempt sometimes stalls in
    // ICE/negotiation (a warm reconnect always works). Instead of making the
    // user kill and retry, auto-reconnect if we're still not connected after
    // 12s.
    _connectWatchdog?.cancel();
    _connectWatchdog = Timer(const Duration(seconds: 12), () {
      if (!_disposed && phase != RemotePhase.connected &&
          phase != RemotePhase.failed) {
        _scheduleReconnect();
      }
    });
    try {
      await _establish();
    } on _AuthRejected catch (e) {
      failureReason = e.reason;
      _setPhase(RemotePhase.failed);
    } catch (e) {
      failureReason = '$e';
      _setPhase(RemotePhase.failed);
    }
  }

  Timer? _connectWatchdog;

  /// One full connection attempt: signaling → offer → auth → live.
  /// Throws on transport failure; throws [_AuthRejected] when the host says no.
  Future<void> _establish() async {
    final signal =
        await SignalingClient.connect(signalingUrl, hostDeviceId, 'remote');
    _signal = signal;
    final peer = await PeerSession.asRemote(signal);
    _peer = peer;

    peer.pc.onTrack = (event) {
      RemoteLog.emit(
          'rweb',
          'onTrack: kind=${event.track.kind} id=${event.track.id} '
              'streams=${event.streams.length} muted=${event.track.muted}');
      if (event.track.kind == 'video' && event.streams.isNotEmpty) {
        renderer.srcObject = event.streams.first;
        hasVideo = true;
        notifyListeners();
        // Play frames as they arrive — don't let the browser's jitter buffer
        // sit on 100-200ms of "smoothness" we don't want for a live desktop.
        unawaited(tuneReceiverLatency(peer.pc));
      }
    };
    if (kIsWeb) _startRemoteStats(peer);

    _setPhase(RemotePhase.authenticating);
    final identity = await DeviceIdentity.load();
    final auth = RemoteAuth(
        identity: identity, deviceName: deviceName, meta: deviceMeta);

    // Surface "waiting for host approval" while the host owner decides.
    final pendingSub = peer
        .on(Channels.control)
        .where((m) => m['t'] == 'auth-result' && m['pending'] == true)
        .listen((_) => _setPhase(RemotePhase.pendingApproval));

    final result = await auth.run(peer, _password ?? '');
    await pendingSub.cancel();

    if (result['ok'] != true) {
      throw _AuthRejected(
          result['reason'] as String? ?? 'authentication failed');
    }

    _listen(peer);
    _lastPong = DateTime.now();
    _connectWatchdog?.cancel();
    _setPhase(RemotePhase.connected);
    _startPing(peer);
    // Capture stays live from connect (so the screen shows the instant you
    // open it, and the negotiated sendonly video keeps flowing). It only
    // pauses when you CLOSE the screen view — which still frees DRM playback
    // whenever you're not actually watching, without any pause-while-watching
    // race.
    // Phone -> Mac clipboard: poll the phone clipboard while connected —
    // except on iOS, where every read pops the system paste prompt (see
    // _clipboardReadPrompts). iOS pushes only on explicit user action.
    _clipPushTimer?.cancel();
    if (!_clipboardReadPrompts) {
      _clipPushTimer = Timer.periodic(const Duration(milliseconds: 1500),
          (_) => unawaited(pushClipboard()));
    }
  }

  /// Kick off the background reconnect loop (idempotent). Called when the
  /// peer connection dies or the host stops answering pings — e.g. the host
  /// app was killed, the laptop slept, or the network flipped.
  void _scheduleReconnect() {
    if (_disposed || _reconnecting) return;
    _reconnecting = true;
    _setPhase(RemotePhase.reconnecting);
    unawaited(_reconnectLoop());
  }

  Future<void> _reconnectLoop() async {
    _pingTimer?.cancel();
    _discTimer?.cancel();
    _discTimer = null;
    hasVideo = false;
    notifyListeners();
    try {
      await _peer?.close();
    } catch (_) {}
    try {
      await _signal?.close();
    } catch (_) {}
    _peer = null;
    _signal = null;

    var delay = const Duration(seconds: 2);
    while (!_disposed) {
      try {
        await _establish();
        _reconnecting = false;
        return;
      } on _AuthRejected catch (e) {
        // Password/trust problem — no point hammering the host.
        failureReason = e.reason;
        _setPhase(RemotePhase.failed);
        _reconnecting = false;
        return;
      } catch (_) {
        // Transport failure — clean up the half-open attempt and retry.
        try {
          await _peer?.close();
        } catch (_) {}
        try {
          await _signal?.close();
        } catch (_) {}
        _peer = null;
        _signal = null;
        if (_disposed) break;
        _setPhase(RemotePhase.reconnecting);
        await Future.delayed(delay);
        if (delay < const Duration(seconds: 12)) delay *= 2;
      }
    }
    _reconnecting = false;
  }

  void _listen(PeerSession peer) {
    peer.on(Channels.agents).listen((msg) {
      switch (msg['t']) {
        case 'list':
          agentSessions.clear();
          for (final s in (msg['sessions'] as List)) {
            final info = AgentSessionInfo.fromJson((s as Map).cast());
            agentSessions[info.id] = info;
          }
        case 'status':
          final info =
              AgentSessionInfo.fromJson((msg['session'] as Map).cast());
          agentSessions[info.id] = info;
        case 'tail':
          agentTails[msg['sid'] as String] = msg['text'] as String;
        case 'external':
          externalAgents = [
            for (final e in (msg['external'] as List? ?? const []))
              (e as Map).cast<String, dynamic>(),
          ];
      }
      notifyListeners();
    });

    peer.on(Channels.control).listen((msg) {
      switch (msg['t']) {
        case 'host-info':
          hostInfo = msg;
          if (msg['vitals'] is Map) {
            vitals = (msg['vitals'] as Map).cast<String, dynamic>();
          }
          notifyListeners();
        case 'vitals':
          vitals = (msg['v'] as Map).cast<String, dynamic>();
          notifyListeners();
        case 'cc-sysmon-frame':
          sysmon = (msg['f'] as Map).cast<String, dynamic>();
          notifyListeners();
        case 'cc-usage-frame':
          usage = (msg['f'] as Map).cast<String, dynamic>();
          notifyListeners();
        case 'clip':
          // Mac -> phone clipboard. Remember it so our own push loop doesn't
          // bounce it straight back.
          final text = msg['s'] as String?;
          if (text != null && text.isNotEmpty && text != _lastClip) {
            _lastClip = text;
            Clipboard.setData(ClipboardData(text: text));
          }
        case 'cc-state':
          ccState = msg;
          notifyListeners();
        case 'cc-error':
          ccError = msg['msg'] as String?;
          notifyListeners();
        case 'cc-notice':
          ccNotice = msg['msg'] as String?;
          notifyListeners();
        case 'pong':
          final sent = msg['ts'] as int;
          lastRtt = Duration(
              microseconds: DateTime.now().microsecondsSinceEpoch - sent);
          _lastPong = DateTime.now();
          notifyListeners();
      }
    });

    peer.connectionState.listen((st) {
      if (_peer != peer) return; // stale session
      switch (st) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          _discTimer?.cancel();
          _discTimer = null;
        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
          // Often transient (network flip, brief radio dropout). Let ICE try
          // to recover before rebuilding the whole session.
          _discTimer ??= Timer(const Duration(seconds: 10), () {
            _discTimer = null;
            _scheduleReconnect();
          });
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
          _scheduleReconnect();
        default:
          break;
      }
    });
  }

  Timer? _remoteStatsTimer;

  /// Web forensics: sample inbound video RTP + the selected ICE pair every 3s
  /// into the -LOGS room. Separates "packets never arrive at the browser"
  /// (packetsReceived=0) from "arrive but don't decode/render"
  /// (packetsReceived>0, framesDecoded=0) — the two halves of a black screen
  /// the host-side stats can't tell apart.
  void _startRemoteStats(PeerSession peer) {
    _remoteStatsTimer?.cancel();
    _remoteStatsTimer = Timer.periodic(const Duration(seconds: 3), (t) async {
      if (_peer != peer) {
        t.cancel();
        return;
      }
      try {
        final reports = await peer.pc.getStats();
        var sawInbound = false;
        for (final r in reports) {
          final v = r.values;
          if (r.type == 'inbound-rtp' &&
              (v['kind'] == 'video' || v['mediaType'] == 'video')) {
            sawInbound = true;
            RemoteLog.emit(
                'rweb',
                'inbound video: pkts=${v['packetsReceived']} '
                    'bytes=${v['bytesReceived']} '
                    'framesDecoded=${v['framesDecoded']} '
                    'framesDropped=${v['framesDropped']} '
                    'fps=${v['framesPerSecond']} '
                    'w=${v['frameWidth']} h=${v['frameHeight']} '
                    'decoder=${v['decoderImplementation']}');
          } else if (r.type == 'candidate-pair' &&
              (v['state'] == 'succeeded') &&
              (v['nominated'] == true || v['selected'] == true)) {
            RemoteLog.emit(
                'rweb',
                'ice pair: state=${v['state']} '
                    'bytesSent=${v['bytesSent']} '
                    'bytesReceived=${v['bytesReceived']} '
                    'rtt=${v['currentRoundTripTime']}');
          }
        }
        if (!sawInbound) {
          RemoteLog.emit('rweb', 'inbound video: NO inbound-rtp video report');
        }
        RemoteLog.emit(
            'rweb',
            'renderer: hasVideo=$hasVideo '
                'videoSize=${renderer.videoWidth}x${renderer.videoHeight} '
                'srcObject=${renderer.srcObject != null}');
      } catch (e) {
        RemoteLog.emit('rweb', 'stats error: $e');
      }
    });
  }

  void _startPing(PeerSession peer) {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      // Watchdog: a killed host app leaves the connection half-open — the
      // ICE state can dangle for a long time, but pongs stop immediately.
      if (phase == RemotePhase.connected &&
          DateTime.now().difference(_lastPong) > const Duration(seconds: 20)) {
        _scheduleReconnect();
        return;
      }
      peer.send(Channels.control,
          ControlMsg.ping(_pingSeq++, DateTime.now().microsecondsSinceEpoch));
    });
  }

  // --- dashboard actions -------------------------------------------------

  void approve(String sid) => _peer?.send(Channels.agents, AgentsMsg.approve(sid));
  void deny(String sid) => _peer?.send(Channels.agents, AgentsMsg.deny(sid));
  void interrupt(String sid) => _peer?.send(Channels.agents, AgentsMsg.interrupt(sid));
  void reply(String sid, String text) =>
      _peer?.send(Channels.agents, AgentsMsg.reply(sid, text));
  /// Launch an agent; returns the session id it will get so the caller can
  /// open the terminal attached to exactly this session.
  String launchAgent(String command, {String? cwd, String? id}) {
    final sid = id ?? 'agent-${DateTime.now().microsecondsSinceEpoch}';
    _peer?.send(Channels.agents,
        AgentsMsg.launch(command: command, cwd: cwd, id: sid));
    return sid;
  }
  void subscribeTail(String sid) => _peer?.send(Channels.agents, AgentsMsg.subscribe(sid));
  void unsubscribeTail(String sid) => _peer?.send(Channels.agents, AgentsMsg.unsubscribe(sid));
  void scanExternalAgents() => _peer?.send(Channels.agents, AgentsMsg.scanExternal());
  void restartAgent(String sid) => _peer?.send(Channels.agents, AgentsMsg.restart(sid));
  void dismissAgent(String sid, {bool kill = true}) =>
      _peer?.send(Channels.agents, AgentsMsg.dismiss(sid, kill: kill));

  // --- screen/input ------------------------------------------------------

  // --- pointer-move coalescing ---------------------------------------------
  // Touchscreens fire moves at up to 120Hz; sending each as its own message
  // floods the input channel and backs up the host's injection queue, so the
  // cursor visibly trails the finger. Only the LATEST position matters for a
  // move, so coalesce: keep the newest, flush at ~90Hz. Clicks/scroll/keys are
  // never coalesced — ordering matters for those, and a click must not
  // overtake the move that positions it, so any other message flushes the
  // pending move first.
  Map<String, dynamic>? _pendingMove;
  Timer? _moveFlush;

  void sendInput(Map<String, dynamic> msg) {
    if (msg['t'] == 'mv') {
      _pendingMove = msg;
      _moveFlush ??= Timer(const Duration(milliseconds: 11), () {
        _moveFlush = null;
        final m = _pendingMove;
        _pendingMove = null;
        if (m != null) _peer?.send(Channels.input, m);
      });
      return;
    }
    // Non-move input: deliver any queued move first so positions stay ordered.
    final m = _pendingMove;
    if (m != null) {
      _pendingMove = null;
      _moveFlush?.cancel();
      _moveFlush = null;
      _peer?.send(Channels.input, m);
    }
    _peer?.send(Channels.input, msg);
  }

  void selectDisplay(String id) {
    _peer?.send(Channels.control, ControlMsg.selectDisplay(id));
    // Optimistic highlight — the host re-sends host-info once the switch
    // lands, which confirms (or corrects) this.
    final info = hostInfo;
    if (info != null) {
      hostInfo = {
        ...info,
        'displays': [
          for (final d in displays) {...d, 'current': d['id'] == id},
        ],
      };
      notifyListeners();
    }
  }

  /// Switch macOS Spaces (virtual desktops) on the host by injecting the
  /// system shortcut: ⌃← / ⌃→. Windows hosts use ⌘⌃← / ⌘⌃→ (Win+Ctrl+arrow —
  /// 'meta' maps to the Windows key in the shim).
  void switchDesktop({required bool next}) {
    final os = hostInfo?['os'] as String?;
    final mods = os == 'windows' ? ['meta', 'ctrl'] : ['ctrl'];
    final key = next ? PortableKey.right : PortableKey.left;
    sendInput(InputMsg.key(key, modifiers: mods, down: true));
    sendInput(InputMsg.key(key, modifiers: mods, down: false));
  }

  // --- control center ------------------------------------------------------

  void ccRefresh() => _peer?.send(Channels.control, ControlMsg.ccGet());
  void ccSetVolume(int v) =>
      _peer?.send(Channels.control, ControlMsg.ccVolume(v));
  void ccSetMuted(bool m) =>
      _peer?.send(Channels.control, ControlMsg.ccMute(m));
  void ccBrightness({required bool up}) =>
      _peer?.send(Channels.control, ControlMsg.ccBrightness(up: up));
  void ccSetWifi(bool on) =>
      _peer?.send(Channels.control, ControlMsg.ccWifi(on));
  void ccSetVpn(String name, bool on) =>
      _peer?.send(Channels.control, ControlMsg.ccVpn(name, on));
  void ccApp(String id, String action) =>
      _peer?.send(Channels.control, ControlMsg.ccApp(id, action));
  void ccClearError() {
    ccError = null;
    notifyListeners();
  }

  void ccLock() => _peer?.send(Channels.control, ControlMsg.ccLock());
  void ccMedia(String k) =>
      _peer?.send(Channels.control, ControlMsg.ccMedia(k));
  void ccScreenshot() =>
      _peer?.send(Channels.control, ControlMsg.ccScreenshot());
  void ccRecord(bool on) =>
      _peer?.send(Channels.control, ControlMsg.ccRecord(on));
  void ccOpenUrl(String url) =>
      _peer?.send(Channels.control, ControlMsg.ccOpenUrl(url));
  void ccAwake(bool on) =>
      _peer?.send(Channels.control, ControlMsg.ccAwake(on));
  void ccSleep() => _peer?.send(Channels.control, ControlMsg.ccSleep());
  void ccSysmon(bool on) =>
      _peer?.send(Channels.control, ControlMsg.ccSysmon(on));

  /// Ask the host for a fresh usage snapshot. Response arrives as a
  /// `cc-usage-frame` and lands in [usage].
  void ccUsage() => _peer?.send(Channels.control, ControlMsg.ccUsage());
  void ccEnableSensors() =>
      _peer?.send(Channels.control, ControlMsg.ccEnableSensors());
  void ccKillProcess(String name) =>
      _peer?.send(Channels.control, ControlMsg.ccKillProcess(name));
  void ccQuitApp(String name) =>
      _peer?.send(Channels.control, ControlMsg.ccQuitApp(name));

  /// Open Mission Control (macOS: ⌃↑) / Task View (Windows: Win+Tab).
  void missionControl() {
    final os = hostInfo?['os'] as String?;
    if (os == 'windows') {
      sendInput(InputMsg.key(PortableKey.tab, modifiers: ['meta'], down: true));
      sendInput(InputMsg.key(PortableKey.tab, modifiers: ['meta'], down: false));
    } else {
      sendInput(InputMsg.key(PortableKey.up, modifiers: ['ctrl'], down: true));
      sendInput(InputMsg.key(PortableKey.up, modifiers: ['ctrl'], down: false));
    }
  }

  /// Show all windows of the current app — macOS App Exposé (⌃↓) /
  /// Windows: Win+Tab as a reasonable analogue.
  void showAppWindows() {
    final os = hostInfo?['os'] as String?;
    if (os == 'windows') {
      sendInput(InputMsg.key(PortableKey.tab, modifiers: ['meta'], down: true));
      sendInput(InputMsg.key(PortableKey.tab, modifiers: ['meta'], down: false));
    } else {
      sendInput(InputMsg.key(PortableKey.down, modifiers: ['ctrl'], down: true));
      sendInput(InputMsg.key(PortableKey.down, modifiers: ['ctrl'], down: false));
    }
  }

  /// Tell the host the live screen view opened/closed so it only captures
  /// while you're watching (keeps DRM playback working otherwise).
  void setScreenView(bool open) =>
      _peer?.send(Channels.control, ControlMsg.screenView(open));

  void setQuality(String tier) =>
      _peer?.send(Channels.control, ControlMsg.quality(tier));

  // --- terminal ----------------------------------------------------------

  PeerSession? get peer => _peer;

  /// When the current connected stretch began (null = not connected).
  /// Drives the local session-time log (see SessionLog — never leaves device).
  DateTime? _sessionStart;

  void _setPhase(RemotePhase p) {
    if (p == RemotePhase.connected) {
      if (_sessionStart == null) {
        _sessionStart = DateTime.now();
        Telemetry.sessionStart('p2p');
      }
    } else if (p == RemotePhase.failed) {
      _flushSessionLog(clean: false);
    }
    phase = p;
    notifyListeners();
  }

  void _flushSessionLog({bool clean = true}) {
    final start = _sessionStart;
    _sessionStart = null;
    if (start != null) {
      final dur = DateTime.now().difference(start);
      unawaited(SessionLog.record(hostDeviceId, start, DateTime.now()));
      Telemetry.sessionEnd(dur, clean: clean);
    }
  }

  Future<void> disconnect() async {
    _flushSessionLog();
    _disposed = true;
    _connectWatchdog?.cancel();
    _pingTimer?.cancel();
    _remoteStatsTimer?.cancel();
    _clipPushTimer?.cancel();
    _discTimer?.cancel();
    await _peer?.close();
    await _signal?.close();
    await renderer.dispose();
  }
}
