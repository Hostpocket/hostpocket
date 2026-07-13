import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:dart_webrtc/src/rtc_rtp_receiver_impl.dart'
    show RTCRtpReceiverWeb;
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'remote_log.dart';

/// Web: browsers hold received video in an adaptive jitter buffer that can
/// sit at 100–200 ms — the single largest term in glass-to-glass latency on
/// a clean link. `RTCRtpReceiver.jitterBufferTarget` (standard) asks the
/// browser to play out as soon as frames arrive; `playoutDelayHint` is the
/// legacy pre-standard spelling. Both are best-effort hints, so setting them
/// where unsupported is a silent no-op — exactly what we want.
Future<void> tuneReceiverLatency(RTCPeerConnection pc) async {
  try {
    for (final r in await pc.getReceivers()) {
      if (r.track?.kind != 'video') continue;
      if (r is! RTCRtpReceiverWeb) continue;
      final js = r.jsRtpReceiver as JSObject;
      var applied = '';
      try {
        js.setProperty('jitterBufferTarget'.toJS, 0.toJS);
        applied = 'jitterBufferTarget=0';
      } catch (_) {}
      try {
        js.setProperty('playoutDelayHint'.toJS, 0.toJS);
        applied = applied.isEmpty
            ? 'playoutDelayHint=0'
            : '$applied + playoutDelayHint=0';
      } catch (_) {}
      RemoteLog.emit('rweb',
          'latency: ${applied.isEmpty ? 'no jitter-buffer knob available' : applied}');
    }
  } catch (_) {/* tuning must never break the session */}
}
