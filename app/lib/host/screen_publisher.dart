import 'dart:io';
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'host_log.dart';
import 'screen_permission.dart';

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

  // Shared by all devices: listing is far too expensive to do for each.
  static List<DesktopCapturerSource>? _screens;
  static String? _screensKey;
  static Future<List<DesktopCapturerSource>>? _screensInFlight;

  static const _displaysChannel = MethodChannel('tether/displays');

  /// Available screens (multi-monitor), CACHED.
  ///
  /// flutter_webrtc's getSources() is brutally expensive on macOS: it runs
  /// RTCDesktopMediaList.UpdateSourceList(updateAllThumbnails: YES)
  /// synchronously on the main thread — a full-resolution capture of EVERY
  /// display plus JPEG encodes, hundreds of MB transient. With Flutter's
  /// merged UI/platform thread that freezes Dart too, so pongs stop, the
  /// phone reconnects, the new session lists screens again… a storm.
  ///
  /// It only has to run once: it fills the native source table that
  /// getDisplayMedia(deviceId) looks ids up in. After that we re-list only
  /// when the display set actually changes, detected via the cheap native
  /// CGGetActiveDisplayList channel.
  Future<List<DesktopCapturerSource>> listScreens() async {
    final key = await _displayKey();
    final cached = _screens;
    if (cached != null && cached.isNotEmpty && key != null && key == _screensKey) {
      return cached;
    }
    final inflight = _screensInFlight;
    if (inflight != null) return inflight;
    final f = desktopCapturer.getSources(types: [SourceType.Screen]).then((l) {
      _screens = l;
      _screensKey = key;
      HostLog.emit('screen', 'display sources refreshed (${l.length})');
      return l;
    }).whenComplete(() => _screensInFlight = null);
    _screensInFlight = f;
    return f;
  }

  /// Sorted active display ids, e.g. "1,3" — null where unavailable (then
  /// the cache is still used once filled; Windows/Linux have no such cost).
  Future<String?> _displayKey() async {
    if (!Platform.isMacOS) {
      // Windows/Linux: Flutter's own display list (ids + sizes) notices a
      // monitor being plugged/unplugged, so the cache never goes stale.
      final ds = WidgetsBinding.instance.platformDispatcher.displays;
      return [for (final d in ds) '${d.id}:${d.size.width}x${d.size.height}']
          .join(',');
    }
    try {
      final raw = await _displaysChannel.invokeMethod<List<dynamic>>('bounds');
      final ids = [for (final d in raw ?? const []) (d as Map)['id'] as int]
        ..sort();
      return ids.join(',');
    } catch (_) {
      return null;
    }
  }

  /// True once we've confirmed macOS will actually give us frames.
  bool get hasPermission => ScreenPermission.preflight();

  /// The display to capture when the caller didn't pick one: the primary
  /// screen. Never return null silently — a null source is the black screen.
  Future<DesktopCapturerSource?> _defaultSource() async {
    try {
      final screens = await listScreens();
      if (screens.isEmpty) {
        HostLog.emit('screen', 'ERROR: no capturable displays found');
        return null;
      }
      return screens.first;
    } catch (e) {
      HostLog.emit('screen', 'ERROR listing displays: $e');
      return null;
    }
  }

  /// Start capturing [source] (or the primary screen) and attach the track.
  Future<void> publish(RTCPeerConnection pc, {DesktopCapturerSource? source}) async {
    // getDisplayMedia lies on macOS 26: without Screen Recording it still hands
    // back a healthy-looking track that never produces a frame. Ask CoreGraphics
    // for the truth first, and raise the real system prompt if we lack access.
    ScreenPermission.ensure();

    // ALWAYS bind an explicit screen source. With no deviceId, flutter_webrtc
    // builds a desktop capturer that is attached to no display at all: you get
    // a track that looks perfectly healthy (enabled, unmuted) but never emits a
    // single frame — framesEncoded stays 0 and frameWidth/Height stay null.
    // That is the black screen. Default to the primary display.
    source ??= await _defaultSource();
    _source = source;
    _paused = false; // a fresh publish is live by definition
    final constraints = <String, dynamic>{
      'audio': false,
      'video': {
        if (source != null) 'deviceId': {'exact': source.id},
        'mandatory': {
          'frameRate': 60.0, // libwebrtc adapts down under load; ask for smooth
        },
      },
    };
    HostLog.emit('screen',
        'getDisplayMedia source=${source?.id ?? 'NONE'} name=${source?.name ?? '-'}');
    final stream = await navigator.mediaDevices.getDisplayMedia(constraints);
    _liveStreams.add(stream);
    _stream = stream;
    final track = stream.getVideoTracks().first;
    HostLog.emit('screen',
        'capture track: id=${track.id} enabled=${track.enabled} muted=${track.muted}');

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
      return;
    }

    // The remote no longer pre-offers video (see peer_session.asRemote), so
    // this addTrack creates the ONE and ONLY video m-line — sendonly, carrying
    // the stream's msid. Renegotiation follows (onRenegotiationNeeded), and the
    // remote's onTrack fires with event.streams set, so its renderer binds.
    _sender = await pc.addTrack(track, stream);
    // Deliberately NO _tuneEncoding here: the m-line is not negotiated yet,
    // and setParameters on an un-negotiated native sender can wedge the
    // encoder permanently (framesEncoded stays 0). The host engine calls
    // setQuality AFTER the renegotiation answer is applied.
    HostLog.emit('screen',
        'publish: addTrack — sole video m-line, sendonly, msid=${stream.id}');
    _startStats(pc);
  }

  Timer? _statsTimer;

  /// Sample outbound video RTP. This is the ONE signal that separates the two
  /// black-screen causes: frames/bytes climbing = the host really is encoding
  /// and sending (so a black remote is a render/decode problem), while
  /// framesEncoded stuck at 0 = ScreenCaptureKit is handing us black frames
  /// (Screen Recording permission not actually in effect).
  void _startStats(RTCPeerConnection pc) {
    _statsTimer?.cancel();
    // Forensics for the black-screen class of bugs — only useful around
    // negotiation. Sample the first ~60s, then stop: running getStats + ~6
    // log lines shipped to the signaling server every 3s for the whole
    // session was pure overhead. Skipped entirely while capture is paused.
    var samples = 0;
    _statsTimer = Timer.periodic(const Duration(seconds: 3), (t) async {
      if (_pc != pc || _sender == null || ++samples > 20) {
        t.cancel();
        return;
      }
      if (_paused) return;
      try {
        final reports = await pc.getStats();
        // codecId -> mimeType/fmtp so the outbound log names the codec in use.
        final codecs = <String, String>{};
        for (final r in reports) {
          if (r.type == 'codec') {
            codecs[r.id] =
                '${r.values['mimeType']} fmtp=${r.values['sdpFmtpLine']}';
          }
        }
        for (final r in reports) {
          final v = r.values;
          if (r.type == 'outbound-rtp' &&
              (v['kind'] == 'video' || v['mediaType'] == 'video')) {
            HostLog.emit(
                'screen',
                'outbound video: framesEncoded=${v['framesEncoded']} '
                    'framesSent=${v['framesSent']} bytesSent=${v['bytesSent']} '
                    'fps=${v['framesPerSecond']} '
                    'w=${v['frameWidth']} h=${v['frameHeight']} '
                    'encoder=${v['encoderImplementation']} '
                    'limited=${v['qualityLimitationReason']} '
                    'codec=${codecs[v['codecId']] ?? v['codecId']}');
          } else if (r.type == 'transport') {
            // Is the (bundled) transport actually writable for media?
            HostLog.emit(
                'screen',
                'transport: dtls=${v['dtlsState']} ice=${v['iceState']} '
                    'bytesSent=${v['bytesSent']} '
                    'bytesReceived=${v['bytesReceived']} '
                    'pair=${v['selectedCandidatePairId']}');
          } else if (r.type == 'candidate-pair' && v['state'] == 'succeeded') {
            HostLog.emit(
                'screen',
                'ice pair ${r.id}: nominated=${v['nominated']} '
                    'bytesSent=${v['bytesSent']} rtt=${v['currentRoundTripTime']}');
          } else if (r.type == 'media-source' && v['kind'] == 'video') {
            // Frames delivered by the CAPTURER itself, before the encoder.
            // >0 here with framesEncoded=0 = negotiation/encoder problem;
            // 0 here = ScreenCaptureKit is not delivering frames at all.
            HostLog.emit(
                'screen',
                'capture source: frames=${v['frames']} '
                    'fps=${v['framesPerSecond']} '
                    'w=${v['width']} h=${v['height']}');
          }
        }
        // What does libwebrtc itself believe was negotiated for video?
        for (final tx in await pc.getTransceivers()) {
          final isVideo = tx.sender.track?.kind == 'video' ||
              tx.receiver.track?.kind == 'video';
          if (!isVideo) continue;
          TransceiverDirection? cur;
          try {
            cur = await tx.getCurrentDirection();
          } catch (_) {}
          HostLog.emit('screen',
              'video transceiver: mid=${tx.mid} currentDirection=$cur');
        }
      } catch (_) {}
    });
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
    // Trust the real capture state, not just the flag: a fresh publish()
    // after a paused session must still be pausable, and a resume must never
    // stack a second capture on top of a live one.
    if (paused && _stream == null) {
      _paused = true;
      return;
    }
    if (!paused && _stream != null && !_paused) return;
    if (_paused == paused && (paused ? _stream == null : _stream != null)) {
      return;
    }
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
    // Same trap as publish(): a resume with no bound display re-acquires a
    // capturer attached to nothing, and the stream silently goes black.
    source ??= await _defaultSource();
    _source = source;
    final constraints = <String, dynamic>{
      'audio': false,
      'video': {
        if (source != null) 'deviceId': {'exact': source.id},
        'mandatory': {'frameRate': 60.0},
      },
    };
    HostLog.emit('screen',
        'resume getDisplayMedia source=${source?.id ?? 'NONE'}');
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
    _paused = false; // next session starts clean (see setPaused)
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
