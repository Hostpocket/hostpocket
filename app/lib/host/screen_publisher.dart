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
  RTCPeerConnection? _pc; // connection the sender belongs to
  DesktopCapturerSource? _source;

  /// Every capture stream ever created and not yet disposed. Sessions can
  /// reconnect and re-publish; anything left in here is a live
  /// ScreenCaptureKit/DXGI session that blocks DRM playback on the host.
  final _liveStreams = <MediaStream>{};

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
    _liveStreams.add(stream);
    _stream = stream;
    final track = stream.getVideoTracks().first;

    // A sender is only reusable on the SAME PeerConnection. After a
    // reconnect the old sender belongs to a dead pc — using it silently
    // publishes nothing and leaks the previous capture session.
    if (_pc != pc) {
      _sender = null;
      _pc = pc;
    }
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
        // Lower bitrate + smaller frames = smaller encode/decode/send
        // pipeline for the touchscreen-overlay use case.
        'latency' => 4_000_000,
        _ => 10_000_000,
      };
      e.maxFramerate = 60;
      e.scaleResolutionDownBy = tier == 'latency' ? 1.5 : 1.0;
    }
    params.encodings = encodings;
    params.degradationPreference = switch (tier) {
      'smooth' || 'latency' => RTCDegradationPreference.MAINTAIN_FRAMERATE,
      'sharp' => RTCDegradationPreference.MAINTAIN_RESOLUTION,
      _ => RTCDegradationPreference.BALANCED,
    };
    await sender.setParameters(params);
  }

  Future<void> setQuality(String tier) => _tuneEncoding(tier: tier);

  bool _paused = false;
  bool get paused => _paused;

  /// Pause/resume ENCODING without tearing down the session. Disabling the
  /// video track stops VideoToolbox H.264 encoding (the dominant battery
  /// cost); the capture session stays alive so resume is instant — no
  /// renegotiation, no black-screen. Drives the idle auto-pause.
  void setPaused(bool paused) {
    if (_paused == paused) return;
    _paused = paused;
    final tracks = _stream?.getVideoTracks() ?? const [];
    if (tracks.isNotEmpty) tracks.first.enabled = !paused;
  }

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

  /// Fully end ALL capture sessions. [pc] (when the connection still exists)
  /// lets us detach the sender first. Kills every stream in [_liveStreams] —
  /// reconnect cycles can leak older sessions, and any one of them keeps
  /// DRM apps on the host black.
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
    _pc = null;
    for (final st in _liveStreams.toList()) {
      await _disposeStream(st);
    }
    _stream = null;
  }

  Future<void> _disposeStream(MediaStream? s) async {
    if (s == null) return;
    _liveStreams.remove(s);
    for (final t in s.getTracks()) {
      try {
        await t.stop();
      } catch (_) {}
    }
    try {
      await s.dispose();
    } catch (_) {}
  }
}
