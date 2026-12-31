import 'dart:async';
import 'dart:ui' as ui;
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'package:shared_preferences/shared_preferences.dart';
import '../core/auth.dart';
import '../core/platform_bits.dart' show showSystemNotification, pushSubscribe;
import '../core/device_identity.dart';
import '../core/protocol.dart';
import '../session/peer_session.dart';
import '../session/tunnel_session.dart';
import 'alerts.dart';
import '../signaling/servers.dart';
import '../signaling/signaling_client.dart';
import 'latency_tuner_io.dart' if (dart.library.js_interop) 'latency_tuner_web.dart';
import 'remote_agents.dart';
import 'remote_log.dart';
import '../core/telemetry.dart';
import 'session_log.dart';

/// One launchable app on the host, as listed in the Dock. [id] is the host's
/// own handle (bundle path on macOS, shortcut path on Windows).
class DockApp {
  const DockApp(this.id, this.name);
  final String id;
  final String name;

  Map<String, String> toJson() => {'id': id, 'name': name};
  static DockApp fromJson(Map<String, dynamic> j) =>
      DockApp(j['id'] as String, j['name'] as String);
}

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

  /// Automatic retries are used up — the connection is down until the user
  /// taps Reconnect (or brings the app back to the foreground).
  offline,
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

  /// The session the app-wide connection overlay follows (see
  /// ConnectionOverlay). Set on connect, cleared on disconnect.
  static final active = ValueNotifier<RemoteEngine?>(null);

  /// Automatic reconnect attempts before giving up to [RemotePhase.offline].
  static const maxAutoRetries = 2;

  /// Computers that have proved themselves over a bound connection.
  static const provedHostsKey = 'tether.proved_hosts';

  /// 1-based attempt currently running while [phase] is reconnecting.
  int reconnectAttempt = 0;

  /// When the session last came back after a drop (drives "Reconnected").
  DateTime? recoveredAt;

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

  /// Front app on the computer and whether a text field has focus
  /// (`{bid, name, text}`), pushed by the host while the screen is watched.
  final front = ValueNotifier<Map<String, dynamic>?>(null);

  /// Push sign-up sent on this connection.
  bool _pushSent = false;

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

  /// Where reading the clipboard WITHOUT a user gesture is free and silent.
  /// Not iOS ("Allow paste from …?" prompt on every read), not web (Safari
  /// rejects / shows the Paste callout, Chrome asks permission), not Android
  /// 12+ (a "Tether pasted from your clipboard" toast on every read). So the
  /// phone never polls: it pushes when the app comes back to the foreground
  /// (you just copied something elsewhere) on Android, and from explicit user
  /// actions everywhere.
  static bool get _clipboardPushOnResume =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  _ResumeObserver? _lifecycle;

  /// Push the phone's clipboard to the computer if it changed. Only call
  /// from a user action or app resume (see [_clipboardPushOnResume]).
  Future<void> pushClipboard() async {
    _act('clipboard', 'pushClipboard');
    try {
      final data = await Clipboard.getData('text/plain');
      final text = data?.text;
      if (text != null && text.isNotEmpty && text != _lastClip) {
        _lastClip = text;
        _peer?.send(Channels.control, ControlMsg.clipboard(text));
      }
    } catch (_) {/* denied / no gesture — fine, next explicit push wins */}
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

  Future<void> connect(String masterPassword) async {
    _password = masterPassword;
    // Exactly ONE live session per app: a previous engine (failed connect,
    // back-to-connect-page, double tap on Connect) used to live on forever,
    // reconnecting on its own and kicking this one off the host — each kick
    // a fresh host session + capture spike.
    final prev = active.value;
    if (prev != null && !identical(prev, this)) unawaited(prev.disconnect());
    active.value = this;
    _lifecycle ??= _ResumeObserver(_onResume, onBackground: _onBackground);
    WidgetsBinding.instance.addObserver(_lifecycle!);
    if (kIsWeb) unawaited(RemoteLog.start(signalingUrl, hostDeviceId));
    await renderer.initialize();
    // First-connect watchdog: the very first attempt sometimes stalls in
    // ICE/negotiation (a warm reconnect always works). Instead of making the
    // user kill and retry, auto-reconnect if the TRANSPORT still isn't up
    // after 12s. It is disarmed the moment the control channel opens (see
    // _establish): past that point the slow part is the password KDF on the
    // phone, and tearing the session down mid-KDF only restarts the KDF.
    _connectWatchdog?.cancel();
    _connectWatchdog = Timer(const Duration(seconds: 12), () {
      if (!_disposed && phase != RemotePhase.connected &&
          phase != RemotePhase.failed &&
          phase != RemotePhase.pendingApproval) {
        _scheduleReconnect();
      }
    });
    final firstAttempt = _attemptSeq + 1;
    try {
      await _establish();
    } on _AuthRejected catch (e) {
      if (_attemptSeq != firstAttempt) return; // superseded by a reconnect
      failureReason = e.reason;
      _attemptSeq++;
      await _teardownTransport();
      _setPhase(RemotePhase.failed);
    } catch (e) {
      // A stalled first attempt that the watchdog already replaced keeps
      // running and times out ~30s later — by then the reconnect may have
      // SUCCEEDED, and marking the live session "failed" put a raw
      // TimeoutException pill over a working screen. Stale = not our call.
      if (_attemptSeq != firstAttempt || phase == RemotePhase.connected) {
        return;
      }
      // The watchdog (or a dropped PC) already handed this attempt to the
      // reconnect loop, which closed our peer under us — the in-flight auth
      // then dies with "Bad state: No element" (firstWhere on a closed
      // stream). That is NOT a failure the user should see; the loop owns
      // the connection now and will flip us to connected.
      if (_reconnecting || _disposed) return;
      // Transport trouble (timeout, ICE, signaling) is retryable: offline +
      // RECONNECT with a human reason, never a raw exception string.
      offlineReason = e is _HostAbsent
          ? _HostAbsent.message
          : e is _NoWay
          ? _NoWay.message
          : _transportUp
          ? unfinishedSignIn
          : e is TimeoutException
          ? "Couldn't reach the computer. Is it awake and online?"
          : 'Connection failed. Check both devices are online.';
      RemoteLog.emit('conn', 'first connect failed: $e');
      _attemptSeq++;
      await _teardownTransport();
      _setPhase(RemotePhase.offline);
    }
  }

  Timer? _connectWatchdog;

  /// Computers that needed a tunnel last time: less waiting next time.
  static final _noDirectWay = <String>{};

  /// Connected through the server, because no direct way exists.
  bool get tunnelled => _peer?.tunnelled ?? false;

  /// Over a tunnel the screen comes as pictures.
  ui.Image? still;

  /// Size of what the screen view shows, video or picture.
  Size get pictureSize => switch (still) {
        final s? => Size(s.width.toDouble(), s.height.toDouble()),
        null => Size(renderer.videoWidth.toDouble(), renderer.videoHeight.toDouble()),
      };

  /// One full connection attempt: signaling → offer → auth → live.
  /// Throws on transport failure; throws [_AuthRejected] when the host says no.
  /// Bumped for every attempt. An attempt abandoned by the reconnect loop's
  /// timeout keeps running in the background; when it notices it is stale
  /// it closes what it built instead of becoming a second live session.
  int _attemptSeq = 0;

  /// The server to meet the computer on. With the public servers, the first
  /// where the computer is: if one is down, another brings them together.
  Future<(SignalingClient, Uri)> _join() async {
    if (!Servers.isPublic(signalingUrl)) {
      return (
        await SignalingClient.connect(signalingUrl, hostDeviceId, 'remote'),
        signalingUrl
      );
    }
    final (s, u) = await Servers.pick(
        Servers.order,
        (u) => SignalingClient.connect(u, hostDeviceId, 'remote',
            legacyFallback: Servers.all.length == 1),
        (s) => s.peersOnJoin != 0,
        (s) => s.close());
    if (s.peersOnJoin != 0) Servers.worked(u);
    return (s, u);
  }

  Future<void> _establish() async {
    final my = ++_attemptSeq;
    Future<void> bailIfStale(SignalingClient s, [PeerSession? p]) async {
      if (my == _attemptSeq && !_disposed) return;
      try {
        await p?.close();
      } catch (_) {}
      try {
        await s.close();
      } catch (_) {}
      throw StateError('superseded attempt');
    }

    var (signal, server) = await _join();
    await bailIfStale(signal);
    _signal = signal;
    if (signal.peersOnJoin == 0) {
      // The computer isn't connected to the server. Before, we sent an offer
      // into an empty room and waited out a minute of timeouts. Give it a
      // moment (it may be mid-reconnect), longer if we were just connected,
      // then say so. The instant it appears, join again: the host only
      // answers someone who arrives after it.
      final came = await signal.messages
          .where((m) => m['type'] == 'peer-joined' && m['role'] == 'host')
          .first
          .then((_) => true)
          .timeout(Duration(seconds: everConnected ? 10 : 4),
              onTimeout: () => false)
          .catchError((_) => false);
      await bailIfStale(signal);
      await signal.close();
      if (!came) throw const _HostAbsent();
      signal = await SignalingClient.connect(server, hostDeviceId, 'remote');
      await bailIfStale(signal);
      _signal = signal;
    }
    final direct = await PeerSession.asRemote(signal);
    await bailIfStale(signal, direct);
    _peer = direct;

    direct.pc.onTrack = (event) {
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
        unawaited(tuneReceiverLatency(direct.pc));
      }
    };

    // Some networks (offices, mobile carriers, cloud machines) let no direct
    // connection through. After a fair try the same session goes through the
    // server instead, encrypted between the two ends.
    //
    // "Open" means the computer's sign-in question got here: some networks let
    // the link come up and then carry nothing at all (seen from a cloud
    // browser: handshake done, not one byte after).
    PeerSession peer = direct;
    final challenge = direct
        .on(Channels.control)
        .firstWhere((m) => m['t'] == 'auth-challenge');
    unawaited(challenge.then((_) {}, onError: (_) {}));
    unawaited(direct.ready(Channels.control).then((_) {
      if (_peer == direct) _connectWatchdog?.cancel(); // it is getting there
    }, onError: (_) {}));
    Map<String, dynamic>? asked;
    final opened = await Future.any([
      challenge.then((m) {
        asked = m;
        return true;
      }),
      direct.connectionState
          .firstWhere((s) => s == RTCPeerConnectionState.RTCPeerConnectionStateFailed)
          .then((_) => false, onError: (_) => false),
      Future<bool>.delayed(
          Duration(milliseconds: _noDirectWay.contains(hostDeviceId) ? 2500 : 8000),
          () => false),
    ]);
    await bailIfStale(signal, direct);
    if (!opened && direct.attempt != null) {
      final t = await TunnelSession.asRemote(signal, direct.attempt!);
      await bailIfStale(signal, t ?? direct);
      if (t != null) {
        _noDirectWay.add(hostDeviceId);
        asked = null; // the computer asks again on the new route
        _peer = peer = t;
        unawaited(direct.close());
      } else if (direct.answered) {
        throw const _NoWay();
      }
    }
    still = null;
    if (kIsWeb && !peer.tunnelled) _startRemoteStats(peer);

    // Transport is up once control opens — disarm the first-connect
    // watchdog so it can't kill a healthy session during auth.
    unawaited(peer.ready(Channels.control).then((_) {
      _transportUp = true;
      if (_peer == peer) _connectWatchdog?.cancel();
    }, onError: (_) {}));

    _setPhase(RemotePhase.authenticating);
    final identity = await DeviceIdentity.load();
    final prefs = await SharedPreferences.getInstance();
    final proved = prefs.getStringList(provedHostsKey) ?? const [];
    final auth = RemoteAuth(
        identity: identity,
        deviceName: deviceName,
        meta: deviceMeta,
        requireBound: proved.contains(hostDeviceId));

    // Surface "waiting for host approval" while the host owner decides.
    final pendingSub = peer
        .on(Channels.control)
        .where((m) => m['t'] == 'auth-result' && m['pending'] == true)
        .listen((_) => _setPhase(RemotePhase.pendingApproval));

    final Map<String, dynamic> result;
    try {
      result = await auth.run(peer, _password ?? '', challenge: asked);
    } finally {
      unawaited(pendingSub.cancel());
    }

    await bailIfStale(signal, peer);
    if (result['ok'] != true) {
      throw _AuthRejected(
          result['reason'] as String? ?? 'authentication failed');
    }

    if (auth.provedHost && !proved.contains(hostDeviceId)) {
      unawaited(prefs.setStringList(provedHostsKey, [...proved, hostDeviceId]));
    }

    _listen(peer);
    _connectWatchdog?.cancel();
    _setPhase(RemotePhase.connected);
    unawaited(_reportPath(peer));
    _startPing(peer);
    _replayOpenViews(peer);
    // Capture stays live from connect (so the screen shows the instant you
    // open it, and the negotiated sendonly video keeps flowing). It only
    // pauses when you CLOSE the screen view — which still frees DRM playback
    // whenever you're not actually watching, without any pause-while-watching
    // race.
    // Phone -> computer clipboard: no polling (see _clipboardPushOnResume);
    // pushed from _onResume instead.
  }

  /// Kick off the background reconnect loop (idempotent). Called when the
  /// peer connection dies or the host stops answering pings — e.g. the host
  /// app was killed, the laptop slept, or the network flipped.
  /// The host handed the session to another device. Don't fight for it.
  bool _replaced = false;

  /// Another device took over. Coming back to this app must not take the
  /// session away from it; only the Reconnect button does.
  bool _parked = false;

  /// Why we're offline, for the overlay (null = plain connection loss).
  String? offlineReason;

  /// [dropped]: why a LIVE session ended (null for retries and first
  /// connects). The one place drops are counted, so each counts once and a
  /// deliberate takeover by another device doesn't count at all.
  void _scheduleReconnect([String? dropped]) {
    if (_disposed || _reconnecting) return;
    if (_replaced) {
      _replaced = false;
      _parked = true;
      offlineReason = 'Opened on another device';
      _pingTimer?.cancel();
      _discTimer?.cancel();
      hasVideo = false;
      unawaited(_teardownTransport());
      _setPhase(RemotePhase.offline);
      return;
    }
    if (dropped != null && phase == RemotePhase.connected) {
      Telemetry.connDrop(dropped);
    }
    offlineReason = null;
    _reconnecting = true;
    reconnectAttempt = 0;
    _setPhase(RemotePhase.reconnecting);
    unawaited(_reconnectLoop());
  }

  /// User tapped Reconnect (or came back to the app while offline): a fresh
  /// round of automatic attempts.
  void reconnectNow() {
    if (_disposed || _reconnecting) return;
    _parked = false;
    HapticFeedback.lightImpact();
    _scheduleReconnect();
  }

  /// App came back to the foreground. A phone that was locked/backgrounded
  /// usually returns to a dead connection the pings haven't caught yet —
  /// check right away instead of letting the user stare at a frozen screen.
  void _onResume() {
    if (_disposed || !identical(active.value, this)) return;
    if (phase == RemotePhase.offline) {
      if (!_parked) reconnectNow();
    } else if (phase == RemotePhase.connected && _peer != null) {
      // Probe instead of guessing: ping now; if nothing answers within 5s
      // the session really is dead — reconnect right away rather than
      // waiting for the regular watchdog.
      final peer = _peer!;
      _outstandingPing = null;
      _sendPing(peer);
      final probe = _outstandingPing;
      Timer(const Duration(seconds: 5), () {
        if (!_disposed && _peer == peer && phase == RemotePhase.connected &&
            _outstandingPing != null && _outstandingPing == probe) {
          RemoteLog.emit('conn', 'resume probe unanswered — reconnecting');
          _scheduleReconnect('resume');
        }
      });
    }
    if (_clipboardPushOnResume && phase == RemotePhase.connected) {
      unawaited(pushClipboard());
    }
  }

  bool _transportUp = false, _hostAnswered = false, _failReported = false;

  /// First connection gave up. If the computer answered but the direct link
  /// never opened, the network between them blocks P2P: the case a relay
  /// now goes around. No answer at all means the computer is off or asleep.
  void _reportFirstFailure() {
    if (everConnected || _failReported) return;
    _failReported = true;
    Telemetry.error(firstFailureCode(
        answered: _hostAnswered, linkOpened: _transportUp));
  }

  /// [linkOpened] but still no session: signing in did not finish, usually
  /// because nobody approved this device on the computer.
  @visibleForTesting
  static String firstFailureCode(
          {required bool answered, required bool linkOpened}) =>
      linkOpened
          ? 'timeout'
          : answered
              ? 'ice_failed'
              : 'host_offline';

  static const unfinishedSignIn =
      'Your computer answered, but signing in did not finish. If this device '
      'is new, click Approve on the computer, then connect again.';

  Future<void> _teardownTransport() async {
    if (_peer?.answered ?? false) _hostAnswered = true;
    try {
      await _peer?.close();
    } catch (_) {}
    try {
      await _signal?.close();
    } catch (_) {}
    _peer = null;
    _signal = null;
  }

  /// Bounded: [maxAutoRetries] attempts (each capped at 25s so a stalled
  /// ICE/auth can't eat the budget), short pause between them, then
  /// [RemotePhase.offline] with a Reconnect button — never a silent spinner.
  Future<void> _reconnectLoop() async {
    _pingTimer?.cancel();
    _discTimer?.cancel();
    _discTimer = null;
    hasVideo = false;
    notifyListeners();
    await _teardownTransport();

    for (var i = 1; i <= maxAutoRetries && !_disposed; i++) {
      reconnectAttempt = i;
      _setPhase(RemotePhase.reconnecting);
      try {
        await _patiently(_establish());
        _reconnecting = false;
        reconnectAttempt = 0;
        recoveredAt = DateTime.now();
        notifyListeners();
        return;
      } on _AuthRejected catch (e) {
        // Password/trust problem — no point hammering the host.
        failureReason = e.reason;
        _attemptSeq++;
        await _teardownTransport();
        _setPhase(RemotePhase.failed);
        _reconnecting = false;
        return;
      } catch (e) {
        if (e is _HostAbsent) offlineReason = _HostAbsent.message;
        if (e is _NoWay) offlineReason = _NoWay.message;
        // timeout() doesn't stop the attempt: make it stale, so whatever it
        // still opens is closed instead of connecting after we gave up.
        _attemptSeq++;
        await _teardownTransport();
        if (_disposed) break;
        if (i < maxAutoRetries) {
          await Future.delayed(const Duration(seconds: 2));
        }
      }
    }
    _reconnecting = false;
    reconnectAttempt = 0;
    if (!_disposed) _setPhase(RemotePhase.offline);
  }

  /// 25 s for the connection itself, but as long as it takes (within reason)
  /// for a person to walk to the computer and approve this phone.
  Future<void> _patiently(Future<void> attempt) async {
    final late = Object();
    Future<Object?> within(Duration d) => attempt
        .then<Object?>((_) => null)
        .timeout(d, onTimeout: () => late);
    if (await within(const Duration(seconds: 25)) != late) return;
    if (phase == RemotePhase.pendingApproval &&
        await within(const Duration(minutes: 3)) != late) {
      return;
    }
    throw TimeoutException('attempt');
  }

  void _listen(PeerSession peer) {
    // Before any message: the agent list can arrive ahead of host-info, and
    // would be compared with the previous computer's agents.
    HostAlerts.instance.useHost(hostDeviceId);
    agents.clear(); // whatever the last connection showed is out of date
    peer.on(Channels.agents).listen((msg) {
      if ('${msg['t']}'.startsWith('aa-')) {
        // A request is a question to the owner, not an alert to switch off.
        for (final a in agents.receive(msg)) {
          _raise(HostAlert('ask', '${a.agent} needs your yes', a.detail.split('\n').first));
        }
        return;
      }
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
        case 'board':
          boardSessions = [
            for (final x in (msg['sessions'] as List? ?? const []))
              (x as Map).cast<String, dynamic>(),
          ];
          sharedSetup = (msg['setup'] as Map?)?.cast<String, dynamic>();
        case 'ss-setup':
          sharedSetup = (msg['setup'] as Map?)?.cast<String, dynamic>();
          if (msg['ok'] != true) ccError = msg['error'] as String?;
        case 'ss-error':
          ccError = msg['error'] as String?;
        case 'ss-started':
          startedShared = msg['name'] as String?;
        case 'tr':
          final f = msg['file'] as String;
          final items = [
            for (final x in (msg['items'] as List? ?? const []))
              (x as Map).cast<String, dynamic>(),
          ];
          if (msg['reset'] == true) {
            transcripts[f] = items;
          } else {
            (transcripts[f] ??= []).addAll(items);
          }
        case 'external':
          externalAgents = [
            for (final e in (msg['external'] as List? ?? const []))
              (e as Map).cast<String, dynamic>(),
          ];
      }
      _checkAgentAlerts(msg['t']);
      notifyListeners();
    });

    peer.on(Channels.control).listen((msg) {
      switch (msg['t']) {
        case 'host-info':
          if (msg['aa'] == true && hostInfo?['aa'] != true) agents.refresh();
          // Lock-screen notifications while this app is closed, if allowed.
          final vapid = msg['vapid'];
          if (vapid is String && !_pushSent) {
            _pushSent = true;
            unawaited(pushSubscribe(vapid).then((sub) {
              if (sub != null) peer.send(Channels.control, {'t': 'push-sub', 'sub': sub});
            }));
          }
          hostInfo = msg;
          if (msg['vitals'] is Map) {
            vitals = (msg['vitals'] as Map).cast<String, dynamic>();
          }
          notifyListeners();
        case 'still' when msg['b'] is String:
          unawaited(decodeImageFromList(base64Decode(msg['b'] as String)).then((img) {
            still = img;
            hasVideo = true;
            notifyListeners();
          }).catchError((_) {}));
        case 'notify':
          final text = msg['s'];
          if (text is String && text.isNotEmpty) {
            _raise(HostAlerts.instance.script(text,
                host: (hostInfo?['name'] as String?) ?? 'Your computer'));
          }
        case 'vitals':
          vitals = (msg['v'] as Map).cast<String, dynamic>();
          _checkAlerts(vitals!);
          // Claude Code sessions are otherwise only read while the board is
          // open. One small request per vitals tick, only if wanted.
          final al = HostAlerts.instance.settings.value;
          if (al.enabled && al.agents) requestBoard();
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
        case 'fx':
          front.value = Map<String, dynamic>.from(msg);
        case 'dk-list':
          dockCatalog = [
            for (final a in (msg['apps'] as List? ?? const []))
              DockApp((a as Map)['id'] as String, a['name'] as String),
          ];
          dockHasIcons = msg['icons'] == true;
          notifyListeners();
        case 'dk-icon':
          final png = msg['png'] as String?;
          if (png != null) {
            dockIcons[msg['id'] as String] = base64Decode(png);
            _dockIconsDirty = true;
            notifyListeners();
          }
        case 'relief':
          relief = msg;
          reliefCleaning = msg['cleaning'] == true;
          if (msg['pressure'] != null) {
            vitals = {...?vitals, 'pressure': msg['pressure']};
          }
          notifyListeners();
        case 'relief-cleaning':
          reliefCleaning = msg['on'] == true;
          notifyListeners();
        case 'wn-all':
          allWindows = [
            for (final w in (msg['windows'] as List? ?? const []))
              (w as Map).cast<String, dynamic>(),
          ];
          notifyListeners();
        case 'wn-list':
          windowsByApp[msg['id'] as String] = [
            for (final w in (msg['windows'] as List? ?? const []))
              (w as Map).cast<String, dynamic>(),
          ];
          windowsApp = msg['id'] as String?;
          windows = [
            for (final w in (msg['windows'] as List? ?? const []))
              (w as Map).cast<String, dynamic>(),
          ];
          windowsLoading = false;
          notifyListeners();
        case 'wn-thumb':
          windowThumbs[msg['wid'] as int] = base64Decode(msg['jpg'] as String);
          notifyListeners();
        case 'dk-running':
          dockRunning = {
            for (final id in (msg['ids'] as List? ?? const [])) id as String,
          };
          RemoteLog.emit('dock', 'running: ${dockRunning.length} apps');
          notifyListeners();
        case 'cc-error':
          ccError = msg['msg'] as String?;
          notifyListeners();
        case 'cc-notice':
          ccNotice = msg['msg'] as String?;
          notifyListeners();
        case 'replaced':
          _replaced = true;
        case 'pong':
          final sent = msg['ts'] as int;
          lastRtt = Duration(
              microseconds: DateTime.now().microsecondsSinceEpoch - sent);
          _outstandingPing = null;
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
          _discTimer ??= Timer(const Duration(seconds: 6), () {
            _discTimer = null;
            RemoteLog.emit('conn', 'ICE disconnected 6s — reconnecting');
            _scheduleReconnect('ice_disconnected');
          });
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
          RemoteLog.emit('conn', 'peer connection $st — reconnecting');
          _scheduleReconnect(
              st == RTCPeerConnectionState.RTCPeerConnectionStateFailed
                  ? 'ice_failed'
                  : 'closed');
        default:
          break;
      }
    });
  }

  Timer? _remoteStatsTimer;

  bool _pathReported = false;

  /// Once per engine: which path the connection took (host = same network,
  /// srflx/prflx = direct through NAT via STUN, relay = TURN) and the RTT.
  /// Tells us how often users would need a relay, and real latency. One
  /// getStats walk — negligible.
  Future<void> _reportPath(PeerSession peer) async {
    if (_pathReported) return;
    _pathReported = true;
    if (peer.tunnelled) {
      Telemetry.connectPath(local: 'tunnel', remote: 'tunnel');
      return;
    }
    try {
      await Future<void>.delayed(const Duration(seconds: 1));
      final reports = await peer.pc.getStats();
      final byId = {for (final r in reports) r.id: r};
      for (final r in reports) {
        final v = r.values;
        if (r.type != 'candidate-pair') continue;
        final active = v['selected'] == true ||
            (v['nominated'] == true && v['state'] == 'succeeded');
        if (!active) continue;
        String type(Object? id) =>
            (byId[id]?.values['candidateType'] as String?) ?? 'unknown';
        final rtt = (v['currentRoundTripTime'] as num?)?.toDouble();
        Telemetry.connectPath(
          local: type(v['localCandidateId']),
          remote: type(v['remoteCandidateId']),
          rttMs: rtt == null ? null : (rtt * 1000).round(),
        );
        return;
      }
    } catch (_) {}
  }

  /// Web forensics: sample inbound video RTP + the selected ICE pair every 3s
  /// into the -LOGS room. Separates "packets never arrive at the browser"
  /// (packetsReceived=0) from "arrive but don't decode/render"
  /// (packetsReceived>0, framesDecoded=0) — the two halves of a black screen
  /// the host-side stats can't tell apart.
  void _startRemoteStats(PeerSession peer) {
    _remoteStatsTimer?.cancel();
    // First ~60s only (negotiation forensics). Forever-on, this cost the
    // phone a getStats walk + 3 websocket log sends every 3s.
    var samples = 0;
    _remoteStatsTimer = Timer.periodic(const Duration(seconds: 3), (t) async {
      if (_peer != peer || ++samples > 20) {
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

  DateTime? _outstandingPing; // oldest ping sent since the last pong

  void _sendPing(PeerSession peer) {
    _outstandingPing ??= DateTime.now();
    peer.send(Channels.control,
        ControlMsg.ping(_pingSeq++, DateTime.now().microsecondsSinceEpoch));
  }

  /// Dead = a ping has gone unanswered for 15s (several pings in a row
  /// lost). Tolerates host hiccups; never fires just because WE were asleep.
  bool _pingDead() {
    final o = _outstandingPing;
    return o != null &&
        DateTime.now().difference(o) > const Duration(seconds: 15);
  }

  void _startPing(PeerSession peer) {
    _outstandingPing = null;
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      // Watchdog: a killed host app leaves the connection half-open — the
      // ICE state can dangle for a long time, but pongs stop immediately.
      //
      // Judge by an UNANSWERED ping, never by "time since last pong": a
      // backgrounded tab/app has its timers throttled (Safari: ~1/min), so
      // "no pong for 60s" just means we never asked. Killing on that tore
      // down healthy sessions over and over.
      if (phase == RemotePhase.connected && _pingDead()) {
        RemoteLog.emit('conn', 'no pong for 15s after ping — reconnecting');
        _scheduleReconnect('no_pong');
        return;
      }
      _sendPing(peer);
    });
  }

  // --- dashboard actions -------------------------------------------------

  /// Telemetry: which actions people actually use. Only the fixed method
  /// name is sent (never arguments: no text, URLs, app or process names),
  /// and each action counts once per session so polling can't flood it.
  final Set<String> _acted = {};
  void _act(String feature, String action) {
    if (_acted.add(action)) Telemetry.featureAction(feature, action);
  }

  void approve(String sid) {
    _act('agents', 'approve');
    HostAlerts.instance.answered('pty', sid);
    _peer?.send(Channels.agents, AgentsMsg.approve(sid));
  }
  void deny(String sid) {
    _act('agents', 'deny');
    HostAlerts.instance.answered('pty', sid);
    _peer?.send(Channels.agents, AgentsMsg.deny(sid));
  }
  void interrupt(String sid) {
    _act('agents', 'interrupt');
    _peer?.send(Channels.agents, AgentsMsg.interrupt(sid));
  }
  void reply(String sid, String text) {
    _act('agents', 'reply');
    HostAlerts.instance.answered('pty', sid);
    _peer?.send(Channels.agents, AgentsMsg.reply(sid, text));
  }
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
  void restartAgent(String sid) {
    _act('agents', 'restartAgent');
    _peer?.send(Channels.agents, AgentsMsg.restart(sid));
  }
  void dismissAgent(String sid, {bool kill = true}) {
    _act('agents', 'dismissAgent');
    _peer?.send(Channels.agents, AgentsMsg.dismiss(sid, kill: kill));
  }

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
    lastInteraction = DateTime.now();
    if (msg['t'] == 'ptr') {
      _pendingMove = msg;
      _moveFlush ??= Timer(const Duration(milliseconds: 11), () {
        _moveFlush = null;
        final m = _pendingMove;
        _pendingMove = null;
        if (m != null) peer?.send(Channels.input, m);
      });
      return;
    }
    // Non-move input: deliver any queued move first so positions stay ordered.
    final m = _pendingMove;
    if (m != null) {
      _pendingMove = null;
      _moveFlush?.cancel();
      _moveFlush = null;
      peer?.send(Channels.input, m);
    }
    // Moves and scrolls may get lost on a bad network: the next one makes up
    // for it. A lost letter or click does not come back, so those take the
    // reliable channel (clicks carry their own position).
    if (msg['t'] != 'scr' && hostInfo?['in'] == true) {
      peer?.send(Channels.control, {'t': 'in', 'e': msg});
    } else {
      peer?.send(Channels.input, msg);
    }
  }

  void selectDisplay(String id) {
    _act('screen', 'selectDisplay');
    lastInteraction = DateTime.now();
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
  /// macOS acts on the display under the POINTER for Spaces / Mission
  /// Control shortcuts. With an external monitor the pointer may sit on a
  /// different screen than the one being viewed — park it in the middle of
  /// the streamed display first (coords are relative to that display).
  Future<void> _pointerToViewedDisplay() async {
    sendInput(InputMsg.pointerMove(0.5, 0.5));
    // The input channel is unordered: let the move land before the keys.
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }

  Future<void> switchDesktop({required bool next}) async {
    _act('screen', 'switchDesktop');
    await _pointerToViewedDisplay();
    final os = hostInfo?['os'] as String?;
    final mods = os == 'windows' ? ['meta', 'ctrl'] : ['ctrl'];
    final key = next ? PortableKey.right : PortableKey.left;
    sendInput(InputMsg.key(key, modifiers: mods, down: true));
    sendInput(InputMsg.key(key, modifiers: mods, down: false));
  }

  // --- control center ------------------------------------------------------

  void ccRefresh() => _peer?.send(Channels.control, ControlMsg.ccGet());
  void ccSetVolume(int v) {
    _act('control', 'ccSetVolume');
    _peer?.send(Channels.control, ControlMsg.ccVolume(v));
  }
  void ccSetMuted(bool m) {
    _act('control', 'ccSetMuted');
    _peer?.send(Channels.control, ControlMsg.ccMute(m));
  }
  void ccBrightness({required bool up}) {
    _act('control', 'ccBrightness');
    _peer?.send(Channels.control, ControlMsg.ccBrightness(up: up));
  }
  void ccSetWifi(bool on) {
    _act('control', 'ccSetWifi');
    _peer?.send(Channels.control, ControlMsg.ccWifi(on));
  }
  void ccSetVpn(String name, bool on) {
    _act('control', 'ccSetVpn');
    _peer?.send(Channels.control, ControlMsg.ccVpn(name, on));
  }
  void ccApp(String id, String action) {
    _act('control', 'ccApp');
    _peer?.send(Channels.control, ControlMsg.ccApp(id, action));
  }
  void ccClearError() {
    ccError = null;
    notifyListeners();
  }

  void ccLock() {
    _act('control', 'ccLock');
    _peer?.send(Channels.control, ControlMsg.ccLock());
  }
  void ccMedia(String k) {
    _act('control', 'ccMedia');
    _peer?.send(Channels.control, ControlMsg.ccMedia(k));
  }
  void ccScreenshot() {
    _act('control', 'ccScreenshot');
    _peer?.send(Channels.control, ControlMsg.ccScreenshot());
  }
  void ccRecord(bool on) {
    _act('control', 'ccRecord');
    _peer?.send(Channels.control, ControlMsg.ccRecord(on));
  }
  void ccOpenUrl(String url) {
    _act('control', 'ccOpenUrl');
    _peer?.send(Channels.control, ControlMsg.ccOpenUrl(url));
  }
  void ccAwake(bool on) {
    _act('control', 'ccAwake');
    _peer?.send(Channels.control, ControlMsg.ccAwake(on));
  }
  void ccSleep() {
    _act('control', 'ccSleep');
    _peer?.send(Channels.control, ControlMsg.ccSleep());
  }
  void ccSysmon(bool on) {
    _sysmonOn = on;
    _peer?.send(Channels.control, ControlMsg.ccSysmon(on));
  }

  /// Ask the host for a fresh usage snapshot. Response arrives as a
  /// `cc-usage-frame` and lands in [usage].
  void ccUsage() {
    _act('control', 'ccUsage');
    _peer?.send(Channels.control, ControlMsg.ccUsage());
  }
  void ccEnableSensors() =>
      _peer?.send(Channels.control, ControlMsg.ccEnableSensors());
  void ccKillProcess(String name) {
    _act('control', 'ccKillProcess');
    _peer?.send(Channels.control, ControlMsg.ccKillProcess(name));
  }
  void ccQuitApp(String name) {
    _act('control', 'ccQuitApp');
    _peer?.send(Channels.control, ControlMsg.ccQuitApp(name));
  }

  /// Open Mission Control (macOS: ⌃↑) / Task View (Windows: Win+Tab).
  Future<void> missionControl() async {
    _act('screen', 'missionControl');
    await _pointerToViewedDisplay();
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
  Future<void> showAppWindows() async {
    _act('screen', 'showAppWindows');
    await _pointerToViewedDisplay();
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
  void setScreenView(bool open) {
    _screenViewOpen = open;
    _peer?.send(Channels.control, ControlMsg.screenView(open));
  }

  // What the user has open RIGHT NOW — replayed to a fresh session after a
  // reconnect (the host starts every session blank: it would otherwise
  // auto-pause capture under an open screen view → black, and stop the
  // monitor feed).
  bool _screenViewOpen = false;
  bool _sysmonOn = false;
  String? _qualityTier;

  void _replayOpenViews(PeerSession peer) {
    if (_screenViewOpen) {
      peer.send(Channels.control, ControlMsg.screenView(true));
    }
    if (_qualityTier != null) {
      peer.send(Channels.control, ControlMsg.quality(_qualityTier!));
    }
    if (_sysmonOn) peer.send(Channels.control, ControlMsg.ccSysmon(true));
  }

  void setQuality(String tier) {
    _act('screen', 'setQuality');
    _qualityTier = tier;
    _peer?.send(Channels.control, ControlMsg.quality(tier));
  }

  // --- dock (app launcher) -------------------------------------------------

  /// Every launchable app on the host (null until the first dk-list reply —
  /// stays null on hosts too old to know the Dock).
  List<DockApp>? dockCatalog;
  bool dockHasIcons = false;

  /// id -> PNG bytes. Pinned ones are persisted per host so the Dock paints
  /// instantly on the next connect, before the host answers.
  final dockIcons = <String, Uint8List>{};
  bool _dockIconsDirty = false;
  Set<String> dockRunning = {};

  void dockRequestList() => _peer?.send(Channels.control, {'t': 'dk-list'});
  void dockRequestRunning() =>
      _peer?.send(Channels.control, {'t': 'dk-running'});
  void dockOpen(String id) {
    _act('dock', 'dockOpen');
    _peer?.send(Channels.control, {'t': 'dk-open', 'id': id});
  }
  void dockQuit(String id, {bool force = false}) {
    _act('dock', 'dockQuit');
    _peer
      ?.send(Channels.control, {'t': 'dk-quit', 'id': id, 'force': force});
  }

  /// Ask for icons we don't have yet (the host sends one message each).
  void dockRequestIcons(Iterable<String> ids) {
    if (!dockHasIcons) return;
    final missing = ids.where((id) => !dockIcons.containsKey(id)).toList();
    if (missing.isEmpty) return;
    _peer?.send(Channels.control, {'t': 'dk-icon', 'ids': missing});
  }

  /// True when new icons arrived since the last call (lets the Dock persist
  /// the icons of pinned apps without writing prefs on every frame).
  bool takeDockIconsDirty() {
    final d = _dockIconsDirty;
    _dockIconsDirty = false;
    return d;
  }

  // --- Claude sessions (board) ---------------------------------------------

  List<Map<String, dynamic>> boardSessions = const [];
  Map<String, dynamic>? sharedSetup;
  final transcripts = <String, List<Map<String, dynamic>>>{};
  String? startedShared;

  void requestBoard() => _peer?.send(Channels.agents, {'t': 'board'});
  void setupShared() {
    _act('board', 'setupShared');
    _peer?.send(Channels.agents, {'t': 'ss-setup'});
  }
  void openTranscript(String file) {
    _act('board', 'openTranscript');
    _peer?.send(Channels.agents, {'t': 'tr-open', 'file': file});
  }
  void closeTranscript() => _peer?.send(Channels.agents, {'t': 'tr-close'});
  /// Type into the computer's terminal tab running this session (matched by
  /// its title). [key]: 'esc' | 'enter' | '1'..'9'.
  void sendToSessionTab(String title, {String? text, String? key}) {
    _act('board', 'sendToSessionTab');
    _peer?.send(Channels.agents, {
        't': 'tr-send',
        'title': title,
        if (text != null) 'text': text,
        if (key != null) 'key': key,
      });
  }

  void continueShared(String session, String cwd) {
    _act('board', 'continueShared');
    startedShared = null;
    _peer?.send(Channels.agents,
        {'t': 'ss-continue', 'session': session, 'cwd': cwd});
  }

  // --- relief (memory pressure / cleanup) ---------------------------------

  /// Latest relief scan: pressure, memFreePct, swapUsed, hogs, hasScript…
  Map<String, dynamic>? relief;
  bool reliefCleaning = false;

  /// "normal" | "warn" | "critical" — macOS's own memory-pressure level.
  String get pressure => (vitals?['pressure'] as String?) ?? 'normal';

  /// Show the danger orb: real memory pressure, or the CPU pinned.
  bool get underPressure =>
      phase == RemotePhase.connected &&
      (pressure != 'normal' || ((vitals?['cpu'] as num?) ?? 0) >= 92);

  void reliefScan() {
    _act('relief', 'reliefScan');
    _peer?.send(Channels.control, {'t': 'relief-scan'});
  }
  void reliefPurge() {
    _act('relief', 'reliefPurge');
    _peer?.send(Channels.control, {'t': 'relief-purge'});
  }
  void reliefClean() {
    _act('relief', 'reliefClean');
    reliefCleaning = true;
    notifyListeners();
    _peer?.send(Channels.control, {'t': 'relief-clean'});
  }

  void reliefQuit({String? app, int? pid}) {
    _act('relief', 'reliefQuit');
    _peer?.send(Channels.control, {
        't': 'relief-quit',
        if (app != null) 'app': app,
        if (pid != null) 'pid': pid,
      });
  }

  // --- window switcher ----------------------------------------------------

  /// App (Dock id) whose windows are listed in [windows].
  String? windowsApp;
  List<Map<String, dynamic>> windows = const [];
  final windowThumbs = <int, Uint8List>{};
  bool windowsLoading = false;

  /// Ask the host for an app's windows; previews stream in after the list.
  /// Every app's windows seen so far (Dock "Windows" view).
  final windowsByApp = <String, List<Map<String, dynamic>>>{};

  /// Every open window on the computer (null until the first answer).
  List<Map<String, dynamic>>? allWindows;
  void requestAllWindows() =>
      _peer?.send(Channels.control, {'t': 'wn-all'});

  void requestWindows(String appId) {
    if (windowsApp != appId) windows = const [];
    windowsApp = appId;
    windowsLoading = true;
    notifyListeners();
    _peer?.send(Channels.control, {'t': 'wn-list', 'id': appId});
  }

  void focusWindow(String appId, int wid, {int? tab, int? asId}) {
    _act('screen', 'focusWindow');
    _peer?.send(Channels.control, {
        't': 'wn-focus',
        'id': appId,
        'wid': wid,
        if (tab != null) 'tab': tab,
        if (asId != null) 'asId': asId,
      });
  }

  /// Total video frames DECODED on this device for the current session
  /// (null = unknown). The only reliable "picture is actually showing"
  /// signal on web: Safari reports the video size from stream metadata
  /// before a single frame decodes.
  Future<int?> framesDecoded() async => (await videoCounters())?.$1;

  /// (framesDecoded, bytesReceived) for inbound video, or null.
  Future<(int, int)?> videoCounters() async {
    final pc = tunnelled ? null : _peer?.pc;
    if (pc == null) return null;
    try {
      var frames = 0, bytes = 0;
      for (final r in await pc.getStats()) {
        final v = r.values;
        if (r.type == 'inbound-rtp' &&
            (v['kind'] == 'video' || v['mediaType'] == 'video')) {
          frames += (v['framesDecoded'] as num?)?.toInt() ?? 0;
          bytes += (v['bytesReceived'] as num?)?.toInt() ?? 0;
        }
      }
      return (frames, bytes);
    } catch (_) {
      return null;
    }
  }

  /// Last time the user did something that should change the picture.
  DateTime lastInteraction = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastKick = DateTime.fromMillisecondsSinceEpoch(0);

  /// Restart the host capture (fresh stream + keyframe) to unstick a frozen
  /// picture. Rate-limited.
  bool kickScreen(String why) {
    if (DateTime.now().difference(_lastKick) < const Duration(seconds: 4)) {
      return false;
    }
    _lastKick = DateTime.now();
    RemoteLog.emit('screen', 'picture frozen ($why) — restarting capture');
    _peer?.send(Channels.control, ControlMsg.screenView(false));
    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (_screenViewOpen) {
        _peer?.send(Channels.control, ControlMsg.screenView(true));
      }
    });
    return true;
  }

  // --- terminal ----------------------------------------------------------

  PeerSession? get peer => _peer;

  /// When the current connected stretch began (null = not connected).
  /// Drives the local session-time log (see SessionLog — never leaves device).
  DateTime? _sessionStart;

  /// Runs only while connected: an hour offline is not an hour of use.
  final _connectedFor = Stopwatch();

  /// Test hook: drive the phase machine without a network.
  @visibleForTesting
  void debugSetPhase(RemotePhase p, {int attempt = 0}) {
    reconnectAttempt = attempt;
    if (p == RemotePhase.connected && everConnected) {
      recoveredAt = DateTime.now();
    }
    _setPhase(p);
  }

  /// Test hook: handle messages from [peer] without a network.
  @visibleForTesting
  void debugListen(PeerSession peer) {
    _peer = peer;
    _listen(peer);
  }

  /// True once this session has been live at least once — the overlay only
  /// speaks up for DROPS, not for the initial connect (connect page owns that).
  bool everConnected = false;

  void _setPhase(RemotePhase p) {
    // A late callback (ICE/data-channel event) after disconnect() must not
    // revive a dead engine: no heartbeat, no session, no notify.
    if (_disposed) return;
    if (p == RemotePhase.connected) {
      everConnected = true;
      if (_sessionStart == null) {
        _sessionStart = DateTime.now();
        _connectedFor.reset();
        _sid = _newSid();
        Telemetry.sessionStart('p2p', _sid!);
      }
      _connectedFor.start();
      // Beat only while actually connected (not during reconnects).
      _beatTimer ??=
          Timer.periodic(const Duration(minutes: 1), (_) => _beat());
    } else {
      _connectedFor.stop();
      _beatTimer?.cancel();
      _beatTimer = null;
      if (p == RemotePhase.failed) _flushSessionLog(clean: false);
      if (p == RemotePhase.offline) _reportFirstFailure();
    }
    phase = p;
    notifyListeners();
  }

  /// AI agents invited to the connected computer.
  late final agents = RemoteAgents(() => _peer);

  /// Latest threshold alert for the overlay banner (null = none showing).
  final alert = ValueNotifier<HostAlert?>(null);

  void _checkAlerts(Map<String, dynamic> v) {
    final a = HostAlerts.instance.check(v,
        host: (hostInfo?['name'] as String?) ?? 'Your computer');
    _raise(a);
  }

  void _raise(HostAlert? a) {
    if (a == null) return;
    alert.value = a;
    HapticFeedback.heavyImpact();
    showSystemNotification(a.title, a.body); // web, if allowed + tab hidden
    Telemetry.featureAction('alerts', a.kind); // the kind, never the text
  }

  /// The session whose terminal is on screen: no alert about what you see.
  String? viewingSession;

  /// "An agent needs you": PTY agents waiting for approval (incl. OSC 7501
  /// `blocked`) + Claude Code sessions the board marks as waiting.
  void _checkAgentAlerts(Object? source) {
    final raise = switch (source) {
      'list' || 'status' => HostAlerts.instance.checkAgents('pty', {
          for (final a in agentSessions.values)
            if (a.status == AgentStatus.waitingForApproval &&
                a.id != viewingSession)
              a.id: a.title,
        }),
      // Only waits the computer is sure about: a build that has been running
      // for a while looks the same as a permission prompt in the transcript.
      'board' => HostAlerts.instance.checkAgents('cc', {
          for (final b in boardSessions)
            if (b['state'] == 'approval' &&
                b['sure'] == true &&
                // Started from Hostpocket: already covered as a terminal.
                !agentSessions.values.any((a) =>
                    a.status != AgentStatus.exited &&
                    a.cwd != null &&
                    a.cwd == b['cwd']))
              '${b['session'] ?? b['file']}': (b['title'] as String?) ?? '',
        }),
      _ => null,
    };
    _raise(raise);
  }

  /// Anonymous per-session id (telemetry only) tying start/beats/end.
  String? _sid;
  Timer? _beatTimer;

  static String _newSid() {
    final r = Random();
    return List.generate(10, (_) => r.nextInt(36).toRadixString(36)).join();
  }

  /// Minute heartbeat while connected. Also fired when the app is hidden:
  /// closing a tab / swiping the PWA away sends nothing else, so the last
  /// beat is the session's length.
  void _beat() {
    final sid = _sid;
    if (_sessionStart == null || sid == null || phase != RemotePhase.connected) return;
    Telemetry.sessionBeat(sid, _connectedFor.elapsed);
  }

  void _onBackground() {
    Telemetry.appBackground();
    _beat();
  }

  void _flushSessionLog({bool clean = true}) {
    final start = _sessionStart;
    _sessionStart = null;
    _beatTimer?.cancel();
    _beatTimer = null;
    if (start != null) {
      final dur = _connectedFor.elapsed;
      unawaited(SessionLog.record(hostDeviceId, start, DateTime.now()));
      Telemetry.sessionEnd(dur, clean: clean, sid: _sid);
    }
    _sid = null;
  }

  Future<void> disconnect() async {
    if (_disposed) return;
    _flushSessionLog();
    _disposed = true;
    _attemptSeq++; // any in-flight attempt tears itself down
    if (active.value == this) active.value = null;
    if (_lifecycle != null) {
      WidgetsBinding.instance.removeObserver(_lifecycle!);
      _lifecycle = null;
    }
    _connectWatchdog?.cancel();
    _beatTimer?.cancel();
    _beatTimer = null;
    _moveFlush?.cancel(); // queued pointer move must not fire after disconnect
    _moveFlush = null;
    _pingTimer?.cancel();
    _remoteStatsTimer?.cancel();
    _discTimer?.cancel();
    await _peer?.close();
    await _signal?.close();
    await renderer.dispose();
  }
}

/// It answered, but nothing gets through directly, and it is too old to go
/// through the server instead.
class _NoWay implements Exception {
  const _NoWay();
  static const message =
      'Your computer answered, but this network allows no direct connection. '
      'Update Hostpocket on the computer, it can go around that now.';
}

class _HostAbsent implements Exception {
  const _HostAbsent();
  static const message =
      "That computer isn't online. Check it's awake and Hostpocket is open on it.";
}

class _ResumeObserver with WidgetsBindingObserver {
  _ResumeObserver(this.onResume, {this.onBackground});
  final VoidCallback onResume;
  final VoidCallback? onBackground;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResume();
    if (state == AppLifecycleState.hidden) onBackground?.call();
  }
}
