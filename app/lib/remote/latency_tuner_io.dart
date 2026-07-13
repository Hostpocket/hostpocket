import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Native platforms: libwebrtc's default video jitter buffer is already
/// adaptive and small (tens of ms on a clean link); there is no public knob,
/// and native latency was never the complaint. No-op.
Future<void> tuneReceiverLatency(RTCPeerConnection pc) async {}
