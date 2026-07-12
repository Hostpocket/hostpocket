import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'host_log.dart';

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
      HostLog.emit('screen', 'publish: replaceTrack on existing sender');
    } else {
      _sender = await pc.addTrack(track, stream);
      await _tuneEncoding();
      HostLog.emit('screen',
          'publish: addTrack (new sender) — video should negotiate sendonly');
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
  DesktopCapturerSource? _pausedSource; // remember what to re-capture

  /// Pause/resume by fully STOPPING vs re-acquiring the capture.
  ///
  /// Disabling the track alone was not enough: ScreenCaptureKit keeps the
  /// capture session ALIVE, and macOS then blocks DRM playback (Hotstar/
  /// Netflix render black) the whole time Tether is connected. So pause
  /// genuinely stops the capturer (track.stop + dispose) — DRM unblocks —
  /// and resume re-acquires getDisplayMedia and swaps it in with
  /// replaceTrack, which needs NO renegotiation (seamless, no black frame).
  Future<void> setPaused(bool paused) async {
    if (_paused == paused) return;
    _paused = paused;
    if (paused) {
      _pausedSource = _source;
      // Detach the track from the sender FIRST (keeps the transceiver + the
      // remote's negotiated video, so it never re-enters "waiting for
      // screen"), THEN end the capture so macOS unblocks DRM.
      try {
        await _sender?.replaceTrack(null);
      } catch (_) {}
      final old = _stream;
      _stream = null;
      await _disposeStream(old);
      HostLog.emit('screen', 'PAUSED — replaceTrack(null) + capture stopped (DRM ok)');
    } else {
      final pc = _pc;
      if (pc == null) return;
      await _acquireAndSwap(pc, _pausedSource);
    }
  }

  /// Re-acquire a capture stream and swap it into the existing sender without
  /// renegotiation.
  Future<void> _acquireAndSwap(
      RTCPeerConnection pc, DesktopCapturerSource? source) async {
    _source = source;
    final constraints = <String, dynamic>{
      'audio': false,
      'video': {
        if (source != null) 'deviceId': {'exact': source.id},
        'mandatory': {'frameRate': 60.0},
      },
    };
    final stream = await navigator.mediaDevices.getDisplayMedia(constraints);
    _liveStreams.add(stream);
    _stream = stream;
    final track = stream.getVideoTracks().first;
    final sender = _sender;
    if (sender != null) {
      await sender.replaceTrack(track);
      HostLog.emit('screen', 'RESUMED — new capture swapped in via replaceTrack');
    } else {
      _sender = await pc.addTrack(track, stream);
      await _tuneEncoding();
      HostLog.emit('screen', 'RESUMED — addTrack (needs renegotiation)');
    }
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
