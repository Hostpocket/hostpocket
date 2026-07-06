import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../core/protocol.dart';
import '../signaling/signaling_client.dart';

/// ICE configuration. Public STUN by default; TURN comes from user config
/// (Settings > relay) for hostile carrier NATs. On a LAN / personal hotspot,
/// direct host candidates win and none of this is consulted.
Map<String, dynamic> rtcConfig({List<Map<String, dynamic>> extraIceServers = const []}) => {
      'iceServers': [
        {'urls': 'stun:stun.l.google.com:19302'},
        {'urls': 'stun:stun1.l.google.com:19302'},
        ...extraIceServers,
      ],
      'sdpSemantics': 'unified-plan',
    };

/// One live host<->remote connection: a PeerConnection plus the four Tether
/// data channels. Shared by both sides; the difference is who offers (remote)
/// and who answers + attaches media (host).
class PeerSession {
  PeerSession._(this.pc, this.signal, {required this.isHost});

  final RTCPeerConnection pc;
  final SignalingClient signal;
  final bool isHost;

  RTCDataChannel? input;
  RTCDataChannel? terminal;
  RTCDataChannel? control;
  RTCDataChannel? agents;

  final _channelOpen = <String, Completer<RTCDataChannel>>{};
  final _messages = StreamController<(String channel, Map<String, dynamic> msg)>.broadcast();
  final _connectionState = StreamController<RTCPeerConnectionState>.broadcast();
  StreamSubscription? _signalSub;

  /// ICE candidates that arrived before the remote description was applied.
  /// addCandidate before setRemoteDescription throws and the candidate is
  /// lost for good — buffer and drain instead.
  final _pendingIce = <RTCIceCandidate>[];
  bool _remoteDescSet = false;

  /// Serializes signal handling. Stream.listen does NOT await an async
  /// handler, so without this an ICE candidate is processed concurrently
  /// with the offer it belongs to ("remote description was null").
  Future<void> _signalChain = Future.value();

  /// All decoded messages: (channelLabel, message).
  Stream<(String, Map<String, dynamic>)> get messages => _messages.stream;
  Stream<RTCPeerConnectionState> get connectionState => _connectionState.stream;

  Stream<Map<String, dynamic>> on(String channel) =>
      _messages.stream.where((e) => e.$1 == channel).map((e) => e.$2);

  // -------------------------------------------------------------------------
  // Construction
  // -------------------------------------------------------------------------

  /// Remote side: creates the channels and the offer.
  static Future<PeerSession> asRemote(SignalingClient signal,
      {List<Map<String, dynamic>> iceServers = const []}) async {
    final pc = await createPeerConnection(rtcConfig(extraIceServers: iceServers));
    final s = PeerSession._(pc, signal, isHost: false);
    s._wire();

    // The remote owns channel creation; the host discovers them onDataChannel.
    s.input = await s._create(Channels.input,
        ordered: false, maxRetransmits: 0);
    s.terminal = await s._create(Channels.terminal, ordered: true);
    s.control = await s._create(Channels.control, ordered: true);
    s.agents = await s._create(Channels.agents, ordered: true);

    final offer = await pc.createOffer({
      'offerToReceiveVideo': true, // host publishes the screen track
      'offerToReceiveAudio': false,
    });
    await pc.setLocalDescription(offer);
    signal.sendSignal({'kind': 'offer', 'sdp': offer.sdp});
    return s;
  }

  /// Host side: waits for the remote's offer (delivered via [handleSignal]).
  ///
  /// [replay]: signals that arrived while this session was being set up
  /// (the remote fires its offer immediately on joining; without replay the
  /// offer lands in the gap before we subscribe and the session dead-ends).
  static Future<PeerSession> asHost(SignalingClient signal,
      {List<Map<String, dynamic>> iceServers = const [],
      List<Map<String, dynamic>> replay = const []}) async {
    final pc = await createPeerConnection(rtcConfig(extraIceServers: iceServers));
    final s = PeerSession._(pc, signal, isHost: true);
    s._wire();
    for (final p in replay) {
      s._signalChain = s._signalChain.then((_) => s._handleSignal(p));
    }
    return s;
  }

  void _wire() {
    pc.onIceCandidate = (c) {
      if (c.candidate != null) {
        signal.sendSignal({
          'kind': 'ice',
          'candidate': c.candidate,
          'sdpMid': c.sdpMid,
          'sdpMLineIndex': c.sdpMLineIndex,
        });
      }
    };
    pc.onConnectionState = (state) {
      if (!_connectionState.isClosed) _connectionState.add(state);
    };
    pc.onDataChannel = (dc) => _adopt(dc);
    // Renegotiation: the host adds the screen track AFTER the initial
    // offer/answer (post-auth), which requires a fresh offer. Only the host
    // ever initiates renegotiation (remote never adds tracks), which also
    // avoids glare with the remote's initial offer.
    pc.onRenegotiationNeeded = () async {
      if (!isHost) return;
      // Before the initial remote offer arrives there is nothing to
      // renegotiate; and mid-exchange offers would glare.
      if (pc.signalingState !=
          RTCSignalingState.RTCSignalingStateStable) {
        return;
      }
      if (await pc.getRemoteDescription() == null) return;
      final offer = await pc.createOffer();
      await pc.setLocalDescription(offer);
      signal.sendSignal({'kind': 'offer', 'sdp': offer.sdp});
    };
    _signalSub = signal.signals.listen((p) {
      _signalChain = _signalChain.then((_) => _handleSignal(p));
    });
  }

  Future<void> _handleSignal(Map<String, dynamic> p) async {
    try {
      switch (p['kind']) {
        // Initial offer comes from the remote (host answers); renegotiation
        // offers come from the host (remote answers). Either side answers any
        // offer it receives.
        case 'offer':
          await pc.setRemoteDescription(
              RTCSessionDescription(p['sdp'] as String, 'offer'));
          await _drainPendingIce();
          final answer = await pc.createAnswer();
          await pc.setLocalDescription(answer);
          signal.sendSignal({'kind': 'answer', 'sdp': answer.sdp});
        case 'answer':
          // Only meaningful while our own offer is outstanding. Duplicate or
          // stray answers (e.g. a second remote joining the room) otherwise
          // throw "wrong state: stable" and kill the session.
          if (pc.signalingState !=
              RTCSignalingState.RTCSignalingStateHaveLocalOffer) {
            return;
          }
          await pc.setRemoteDescription(
              RTCSessionDescription(p['sdp'] as String, 'answer'));
          await _drainPendingIce();
        case 'ice':
          final c = RTCIceCandidate(
            p['candidate'] as String?,
            p['sdpMid'] as String?,
            p['sdpMLineIndex'] as int?,
          );
          if (!_remoteDescSet) {
            _pendingIce.add(c); // too early — drained after the description
          } else {
            await pc.addCandidate(c);
          }
      }
    } catch (_) {
      // A bad signal must never take down the whole session (an unhandled
      // async error here previously dropped candidates and killed streams).
    }
  }

  Future<void> _drainPendingIce() async {
    _remoteDescSet = true;
    for (final c in _pendingIce) {
      try {
        await pc.addCandidate(c);
      } catch (_) {/* stale candidate from a previous negotiation */}
    }
    _pendingIce.clear();
  }

  Future<RTCDataChannel> _create(String label,
      {required bool ordered, int? maxRetransmits}) async {
    final init = RTCDataChannelInit()..ordered = ordered;
    if (maxRetransmits != null) init.maxRetransmits = maxRetransmits;
    final dc = await pc.createDataChannel(label, init);
    _adopt(dc);
    return dc;
  }

  void _adopt(RTCDataChannel dc) {
    final label = dc.label ?? '';
    switch (label) {
      case Channels.input:
        input = dc;
      case Channels.terminal:
        terminal = dc;
      case Channels.control:
        control = dc;
      case Channels.agents:
        agents = dc;
    }
    dc.onMessage = (msg) {
      if (msg.isBinary) return; // protocol is JSON-text for now
      if (_messages.isClosed) return; // stale session events after close()
      try {
        _messages.add((label, decodeMsg(msg.text)));
      } catch (_) {/* drop malformed */}
    };
    dc.onDataChannelState = (state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen) {
        _channelOpen[label]?.complete(dc);
      }
    };
  }

  /// Resolves when [channel] is open and usable.
  Future<RTCDataChannel> ready(String channel) {
    final existing = _pick(channel);
    if (existing != null &&
        existing.state == RTCDataChannelState.RTCDataChannelOpen) {
      return Future.value(existing);
    }
    return (_channelOpen[channel] ??= Completer<RTCDataChannel>()).future;
  }

  RTCDataChannel? _pick(String channel) => switch (channel) {
        Channels.input => input,
        Channels.terminal => terminal,
        Channels.control => control,
        Channels.agents => agents,
        _ => null,
      };

  /// Fire-and-forget send; silently drops if the channel isn't open (correct
  /// behavior for `input`, callers on reliable channels should await ready()).
  void send(String channel, Map<String, dynamic> msg) {
    final dc = _pick(channel);
    if (dc != null && dc.state == RTCDataChannelState.RTCDataChannelOpen) {
      dc.send(RTCDataChannelMessage(encodeMsg(msg)));
    }
  }

  Future<void> close() async {
    await _signalSub?.cancel();
    for (final dc in [input, terminal, control, agents]) {
      await dc?.close();
    }
    await pc.close();
    await _messages.close();
    await _connectionState.close();
  }
}
