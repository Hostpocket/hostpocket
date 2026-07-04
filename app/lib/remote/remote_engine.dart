import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../core/auth.dart';
import '../core/device_identity.dart';
import '../core/protocol.dart';
import '../session/peer_session.dart';
import '../signaling/signaling_client.dart';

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

enum RemotePhase { connecting, authenticating, pendingApproval, connected, failed }

/// The phone side: connects to a host by device ID, authenticates, then
/// exposes the video track, agent list, terminal streams, and input sender.
class RemoteEngine extends ChangeNotifier {
  RemoteEngine({
    required this.signalingUrl,
    required this.hostDeviceId,
    required this.deviceName,
  });

  final Uri signalingUrl;
  final String hostDeviceId;
  final String deviceName;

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

  /// Host metadata (displays for the picker, etc.).
  Map<String, dynamic>? hostInfo;

  /// Measured control-channel round trip.
  Duration? lastRtt;
  Timer? _pingTimer;
  int _pingSeq = 0;

  Future<void> connect(String masterPassword) async {
    await renderer.initialize();
    try {
      final signal =
          await SignalingClient.connect(signalingUrl, hostDeviceId, 'remote');
      _signal = signal;
      final peer = await PeerSession.asRemote(signal);
      _peer = peer;

      peer.pc.onTrack = (event) {
        if (event.track.kind == 'video' && event.streams.isNotEmpty) {
          renderer.srcObject = event.streams.first;
          hasVideo = true;
          notifyListeners();
        }
      };

      _setPhase(RemotePhase.authenticating);
      final identity = await DeviceIdentity.load();
      final auth = RemoteAuth(identity: identity, deviceName: deviceName);

      // Surface "waiting for host approval" while the host owner decides.
      final pendingSub = peer
          .on(Channels.control)
          .where((m) => m['t'] == 'auth-result' && m['pending'] == true)
          .listen((_) => _setPhase(RemotePhase.pendingApproval));

      final result = await auth.run(peer, masterPassword);
      await pendingSub.cancel();

      if (result['ok'] != true) {
        failureReason = result['reason'] as String? ?? 'authentication failed';
        _setPhase(RemotePhase.failed);
        return;
      }

      _listen(peer);
      _setPhase(RemotePhase.connected);
      _startPing(peer);
    } catch (e) {
      failureReason = '$e';
      _setPhase(RemotePhase.failed);
    }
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
      }
      notifyListeners();
    });

    peer.on(Channels.control).listen((msg) {
      switch (msg['t']) {
        case 'host-info':
          hostInfo = msg;
          notifyListeners();
        case 'pong':
          final sent = msg['ts'] as int;
          lastRtt = Duration(
              microseconds: DateTime.now().microsecondsSinceEpoch - sent);
          notifyListeners();
      }
    });

    peer.connectionState.listen((st) {
      if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          st == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        failureReason = 'connection lost';
        _setPhase(RemotePhase.failed);
      }
    });
  }

  void _startPing(PeerSession peer) {
    _pingTimer = Timer.periodic(const Duration(seconds: 5), (_) {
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
  void launchAgent(String command, {String? cwd}) =>
      _peer?.send(Channels.agents, AgentsMsg.launch(command: command, cwd: cwd));
  void subscribeTail(String sid) => _peer?.send(Channels.agents, AgentsMsg.subscribe(sid));
  void unsubscribeTail(String sid) => _peer?.send(Channels.agents, AgentsMsg.unsubscribe(sid));

  // --- screen/input ------------------------------------------------------

  void sendInput(Map<String, dynamic> msg) => _peer?.send(Channels.input, msg);
  void selectDisplay(String id) =>
      _peer?.send(Channels.control, ControlMsg.selectDisplay(id));
  void setQuality(String tier) =>
      _peer?.send(Channels.control, ControlMsg.quality(tier));

  // --- terminal ----------------------------------------------------------

  PeerSession? get peer => _peer;

  void _setPhase(RemotePhase p) {
    phase = p;
    notifyListeners();
  }

  Future<void> disconnect() async {
    _pingTimer?.cancel();
    await _peer?.close();
    await _signal?.close();
    await renderer.dispose();
  }
}
