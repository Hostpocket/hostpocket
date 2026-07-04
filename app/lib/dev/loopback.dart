import 'dart:async';
import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../signaling/signaling_client.dart';

/// Result of a data-channel loopback run.
class LoopbackResult {
  LoopbackResult({required this.echo, required this.roundTrip});

  final String echo;
  final Duration roundTrip;
}

/// Phase 0 gate, Dart edition: spin up two in-process WebRTC peers, have them
/// discover each other through the signaling server at [serverUrl], open a
/// data channel, send a ping from the "remote" peer and verify the "host"
/// peer's echo. Exercises the exact code paths a real host<->phone session
/// will use (SignalingClient + RTCPeerConnection + RTCDataChannel).
Future<LoopbackResult> runDataChannelLoopback(Uri serverUrl) async {
  final room = 'LOOPBACK-${Random().nextInt(1 << 32)}';
  const config = <String, dynamic>{
    'iceServers': <Map<String, dynamic>>[], // localhost: host candidates suffice
  };

  final hostSignal = await SignalingClient.connect(serverUrl, room, 'host');
  final remoteSignal = await SignalingClient.connect(serverUrl, room, 'remote');

  final hostPc = await createPeerConnection(config);
  final remotePc = await createPeerConnection(config);

  // Trickle ICE both ways through the blind relay.
  hostPc.onIceCandidate = (c) {
    if (c.candidate != null) {
      hostSignal.sendSignal({'kind': 'ice', ...c.toMap() as Map<String, dynamic>});
    }
  };
  remotePc.onIceCandidate = (c) {
    if (c.candidate != null) {
      remoteSignal.sendSignal({'kind': 'ice', ...c.toMap() as Map<String, dynamic>});
    }
  };

  // Host: echo whatever arrives on any data channel.
  hostPc.onDataChannel = (channel) {
    channel.onMessage = (msg) {
      channel.send(RTCDataChannelMessage('echo:${msg.text}'));
    };
  };

  // Host answers offers; both sides apply relayed ICE.
  final hostSub = hostSignal.signals.listen((p) async {
    switch (p['kind']) {
      case 'offer':
        await hostPc.setRemoteDescription(
            RTCSessionDescription(p['sdp'] as String, 'offer'));
        final answer = await hostPc.createAnswer();
        await hostPc.setLocalDescription(answer);
        hostSignal.sendSignal({'kind': 'answer', 'sdp': answer.sdp});
      case 'ice':
        await hostPc.addCandidate(RTCIceCandidate(
          p['candidate'] as String?,
          p['sdpMid'] as String?,
          p['sdpMLineIndex'] as int?,
        ));
    }
  });
  final remoteSub = remoteSignal.signals.listen((p) async {
    switch (p['kind']) {
      case 'answer':
        await remotePc.setRemoteDescription(
            RTCSessionDescription(p['sdp'] as String, 'answer'));
      case 'ice':
        await remotePc.addCandidate(RTCIceCandidate(
          p['candidate'] as String?,
          p['sdpMid'] as String?,
          p['sdpMLineIndex'] as int?,
        ));
    }
  });

  // Remote: open the channel, ping on open, resolve on echo.
  final echoed = Completer<String>();
  final stopwatch = Stopwatch();
  final dc = await remotePc.createDataChannel('echo', RTCDataChannelInit());
  dc.onDataChannelState = (state) {
    if (state == RTCDataChannelState.RTCDataChannelOpen) {
      stopwatch.start();
      dc.send(RTCDataChannelMessage('ping from tether remote'));
    }
  };
  dc.onMessage = (msg) {
    if (!echoed.isCompleted) {
      stopwatch.stop();
      echoed.complete(msg.text);
    }
  };

  final offer = await remotePc.createOffer();
  await remotePc.setLocalDescription(offer);
  remoteSignal.sendSignal({'kind': 'offer', 'sdp': offer.sdp});

  try {
    final echo = await echoed.future.timeout(const Duration(seconds: 20));
    return LoopbackResult(echo: echo, roundTrip: stopwatch.elapsed);
  } finally {
    await hostSub.cancel();
    await remoteSub.cancel();
    await dc.close();
    await hostPc.close();
    await remotePc.close();
    await hostSignal.close();
    await remoteSignal.close();
  }
}
