import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../bridge/input_shim.dart';
import '../core/auth.dart';
import '../core/device_identity.dart';
import '../core/protocol.dart';
import '../core/trust_store.dart';
import '../session/peer_session.dart';
import '../signaling/signaling_client.dart';
import 'agent_service.dart';
import 'control_center_service.dart';
import 'input_sink.dart';
import 'screen_publisher.dart';
import 'terminal_service.dart';

/// A pending "approve this phone?" request surfaced to the host UI.
class ApprovalRequest {
  ApprovalRequest(this.deviceName, this.pubKeyB64, this._completer);
  final String deviceName;
  final String pubKeyB64;
  final Completer<bool> _completer;
  void approve() => _completer.complete(true);
  void reject() => _completer.complete(false);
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

  SignalingClient? _signal;
  PeerSession? _peer;
  bool _running = false;
  Timer? _disconnectGrace;
  Timer? _vitalsTimer;
  Timer? _idleTimer;
  Timer? _clipTimer;
  String? _lastClip; // last clipboard text seen (either direction) — dedupe

  /// Last time the remote did anything (input, control, agent action). Drives
  /// the idle auto-pause that stops H.264 encoding after inactivity to save
  /// the host's battery.
  DateTime _lastActivity = DateTime.now();
  static const _idleThreshold = Duration(minutes: 10);

  /// Remote activity happened — refresh the idle clock and, if we auto-paused
  /// the screen encoder, resume it instantly.
  void _touchActivity() {
    _lastActivity = DateTime.now();
    if (screen.paused) {
      screen.setPaused(false);
      _setStatus('resumed (activity)');
    }
  }

  String status = 'stopped';
  ApprovalRequest? pendingApproval;
  String? connectedDeviceName;

  /// True while the WebSocket to the signaling server is up — the host is
  /// discoverable from the internet. Drives the SERVER dot in the UI.
  bool serverOnline = false;

  Future<void> start() async {
    identity = await DeviceIdentity.load();
    trust = await TrustStore.load();
    _running = true;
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

  Future<void> _serveSession(SignalingClient signal) async {
    _setStatus('remote connecting…');
    // The remote fires its offer the moment it joins — often while we're
    // still tearing down the previous session below. Capture everything
    // from the first instant and replay it into the new session, or the
    // offer is lost and the session dead-ends in an auth timeout.
    final early = <Map<String, dynamic>>[];
    final earlySub = signal.signals.listen(early.add);
    try {
      // One session at a time: a reconnecting phone joins as a NEW peer
      // while the stale session still listens on the same signal stream —
      // its out-of-state answers/offers crash the negotiation. Kill it.
      _disconnectGrace?.cancel();
      _disconnectGrace = null;
      final stale = _peer;
      _peer = null;
      if (stale != null) {
        try {
          await stale.close();
        } catch (_) {}
        await screen.stop();
      }
      final peer = await PeerSession.asHost(signal, replay: early);
      _peer = peer;
      await earlySub.cancel();
      await _runSession(signal, peer);
    } finally {
      unawaited(earlySub.cancel());
    }
  }

  Future<void> _runSession(SignalingClient signal, PeerSession peer) async {

    peer.connectionState.listen((st) {
      // Shows up in /tmp/tether-host.log when launched from a terminal —
      // the only visibility we have into release-build session churn.
      debugPrint('[tether-host] pc state: $st');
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
        pendingApproval = ApprovalRequest(name, pub, completer);
        notifyListeners();
        return completer.future.whenComplete(() {
          pendingApproval = null;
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
      _setStatus('auth timed out — waiting for remote');
      await peer.close();
      if (_peer == peer) _peer = null;
      return;
    }
    if (!result.ok) {
      _setStatus('auth failed — waiting for remote');
      await peer.close();
      if (_peer == peer) _peer = null;
      return;
    }
    connectedDeviceName = result.deviceName;
    _setStatus('connected: ${result.deviceName}');

    // Screen (Phase 1).
    try {
      final sources = await screen.listScreens();
      await screen.publish(peer.pc,
          source: sources.isNotEmpty ? sources.first : null);
      // Start PAUSED (capture stopped) so DRM playback works until the phone
      // actually opens the live screen view (screen-view message resumes it).
      await screen.setPaused(true);
      await _syncInputDisplay(sources.isNotEmpty ? 0 : null,
          sourceId: sources.isNotEmpty ? sources.first.id : null);
      await _sendHostInfo(peer);
    } catch (e) {
      // No capture permission yet — session still serves terminal + agents.
      _setStatus('connected (no screen permission): $e');
    }

    // Input (Phase 2), terminal (Phase 3), agents (Phase 4).
    inputSink.bind(peer);
    terminals.bind(peer);
    agents.bind(peer);
    controlCenter.bind(peer);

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

    // Clipboard sync (Mac -> phone): watch the host clipboard while connected
    // and push changes to the phone. Cheap pbpaste poll; only while paired.
    _clipTimer?.cancel();
    _lastClip = null;
    _clipTimer = Timer.periodic(const Duration(milliseconds: 1200), (t) async {
      if (_peer != peer) {
        t.cancel();
        return;
      }
      final clip = await controlCenter.getClipboard();
      if (clip != null && clip.isNotEmpty && clip != _lastClip) {
        _lastClip = clip;
        try {
          peer.send(Channels.control, ControlMsg.clipboard(clip));
        } catch (_) {}
      }
    });

    // Idle auto-pause: after 10 min with no remote activity, stop encoding
    // the screen (saves the host's battery). Instantly resumes on activity.
    _lastActivity = DateTime.now();
    _idleTimer?.cancel();
    _idleTimer = Timer.periodic(const Duration(minutes: 1), (t) {
      if (_peer != peer) {
        t.cancel();
        return;
      }
      final idle = DateTime.now().difference(_lastActivity);
      if (idle >= _idleThreshold && screen.active && !screen.paused) {
        screen.setPaused(true);
        _setStatus('screen paused — idle ${idle.inMinutes}m (saving battery)');
      }
    });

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
          final sources = await screen.listScreens();
          final source = sources.where((s) => s.id == msg['id']).firstOrNull;
          if (source != null) {
            await screen.selectDisplay(peer.pc, source);
            await _syncInputDisplay(sources.indexOf(source),
                sourceId: source.id);
            // Re-announce so the remote's picker highlights the live screen.
            await _sendHostInfo(peer);
          }
        case 'quality':
          await screen.setQuality(msg['q'] as String? ?? 'auto');
        case 'screen-view':
          // Capture only while the phone is actually watching — otherwise
          // stop it so DRM playback (Hotstar/Netflix) works on the Mac.
          final open = msg['open'] == true;
          if (open) _touchActivity();
          await screen.setPaused(!open);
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
    final sources = await screen.listScreens();
    final currentId = screen.currentSource?.id;
    peer.send(
      Channels.control,
      ControlMsg.hostInfo(
        hostName: Platform.localHostname,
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
    _idleTimer?.cancel();
    _clipTimer?.cancel();
    final p = _peer;
    if (p != null) terminals.unbind(p);
    unawaited(stopSharing());
    _setStatus('waiting for remote');
  }

  /// Point InputSink at the real GLOBAL bounds of the captured display.
  ///
  /// Origins come from native CGDisplayBounds (tether/displays channel) —
  /// the same top-left global space CGEvent injection uses. Without real
  /// origins, watching a secondary monitor moved the cursor on the primary
  /// one (normalized coords were mapped into the wrong screen's rectangle).
  static const _displaysChannel = MethodChannel('tether/displays');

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
    await screen.stop(pc: _peer?.pc);
    notifyListeners();
  }

  void _setStatus(String s) {
    debugPrint('[tether-host] status: $s');
    status = s;
    notifyListeners();
  }

  Future<void> stop() async {
    _running = false;
    await _peer?.close();
    await _signal?.close();
    await screen.stop();
    agents.dispose();
    await controlCenter.dispose(); // restore normal sleep if we disabled it
    _setStatus('stopped');
  }
}
