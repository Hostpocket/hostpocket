import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Captures the host screen as a hardware-encoded video track and publishes
/// it into a PeerConnection.
///
/// Smoothness contract (docs/ARCHITECTURE-DECISION.md): this is a REAL video
/// track — libwebrtc captures via ScreenCaptureKit/DXGI, encodes with
/// VideoToolbox/Media Foundation, and adapts bitrate to congestion. Never
/// screenshots over a data channel.
class ScreenPublisher {
  MediaStream? _stream;
  RTCRtpSender? _sender;
  DesktopCapturerSource? _source;

  /// Available screens (multi-monitor). Call before [publish] to offer a picker.
  Future<List<DesktopCapturerSource>> listScreens() async {
    return desktopCapturer.getSources(types: [SourceType.Screen]);
  }

  /// Start capturing [source] (or the primary screen) and attach the track.
  Future<void> publish(RTCPeerConnection pc, {DesktopCapturerSource? source}) async {
    _source = source;
    final constraints = <String, dynamic>{
      'audio': false,
      'video': {
        if (source != null) 'deviceId': {'exact': source.id},
        'mandatory': {
          'frameRate': 60.0, // libwebrtc adapts down under load; ask for smooth
        },
      },
    };
    final stream = await navigator.mediaDevices.getDisplayMedia(constraints);
    _stream = stream;
    final track = stream.getVideoTracks().first;

    final existing = _sender;
    if (existing != null) {
      await existing.replaceTrack(track); // display switch without renegotiation
    } else {
      _sender = await pc.addTrack(track, stream);
      await _tuneEncoding();
    }
  }

  /// Bias the encoder for screen content: keep detail (text!) sharp, allow
  /// framerate to give first under pressure unless the user picks 'smooth'.
  Future<void> _tuneEncoding({String tier = 'auto'}) async {
    final sender = _sender;
    if (sender == null) return;
    final params = sender.parameters;
    final encodings = params.encodings ?? [RTCRtpEncoding()];
    for (final e in encodings) {
      e.maxBitrate = switch (tier) {
        'sharp' => 12_000_000,
        'smooth' => 6_000_000,
        _ => 10_000_000,
      };
      e.maxFramerate = 60;
    }
    params.encodings = encodings;
    params.degradationPreference = switch (tier) {
      'smooth' => RTCDegradationPreference.MAINTAIN_FRAMERATE,
      'sharp' => RTCDegradationPreference.MAINTAIN_RESOLUTION,
      _ => RTCDegradationPreference.BALANCED,
    };
    await sender.setParameters(params);
  }

  Future<void> setQuality(String tier) => _tuneEncoding(tier: tier);

  /// Switch captured display mid-session.
  Future<void> selectDisplay(RTCPeerConnection pc, DesktopCapturerSource source) async {
    final old = _stream;
    await publish(pc, source: source);
    await _disposeStream(old);
  }

  DesktopCapturerSource? get currentSource => _source;

  /// True while a capture session is live (drives the host "sharing" UI and
  /// matters beyond UX: an active capture blocks DRM video playback on the
  /// host — Netflix/Hotstar render black frames while the screen is captured).
  bool get active => _stream != null;

  /// Fully end the capture session. [pc] (when the connection still exists)
  /// lets us detach the sender first — replaceTrack(null) alone left the
  /// native ScreenCaptureKit session running (observed: DRM apps stayed
  /// black after "Stop sharing").
  Future<void> stop({RTCPeerConnection? pc}) async {
    final s = _sender;
    if (s != null && pc != null) {
      try {
        await pc.removeTrack(s);
      } catch (_) {/* connection may already be closed */}
    } else if (s != null) {
      try {
        await s.replaceTrack(null);
      } catch (_) {}
    }
    _sender = null;
    await _disposeStream(_stream);
    _stream = null;
  }

  Future<void> _disposeStream(MediaStream? s) async {
    if (s == null) return;
    for (final t in s.getTracks()) {
      await t.stop();
    }
    await s.dispose();
  }
}
