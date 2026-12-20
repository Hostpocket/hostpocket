import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../core/channel_binding.dart';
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

  /// Optional structured logger (tag, message). The HOST injects HostLog.emit
  /// via this hook; it must stay a callback — importing host code here would
  /// drag dart:io into the web build and crash it at load.
  static void Function(String tag, String msg)? logger;
  static void _log(String tag, String msg) => logger?.call(tag, msg);

  final RTCPeerConnection pc;
  final SignalingClient signal;
  final bool isHost;

  /// Names one connection attempt. The signaling room sends everything to
  /// everyone in it, so each side drops what belongs to another attempt: a
  /// newcomer's offer must not disturb the phone that is already connected.
  /// Null with an app from before 0.26.1, which doesn't send it.
  String? _attempt;

  /// Attempts some session on this computer already answers.
  Set<String> _taken = {};

  /// Serves an app that sends no attempt names.
  bool _unnamed = false;

  /// This phone tells its messages from others' (see [_attempt]).
  bool get named => _attempt != null;
  String? get attempt => _attempt;

  /// Through the signaling server instead of directly (TunnelSession).
  bool get tunnelled => false;

  /// The phone couldn't connect directly and asks for a tunnel.
  final _asked = Completer<Map<String, dynamic>>();
  Future<Map<String, dynamic>> get tunnelAsked => _asked.future;

  bool _mine(Map<String, dynamic> p) {
    final n = p['n'];
    if (_attempt != null) return n == _attempt || (n == null && !isHost);
    if (n is! String) {
      // An app from before names. Two sessions can be waiting for an offer
      // when two devices arrive together: only one may answer it.
      if (!isHost || p['kind'] != 'offer' || _unnamed) return true;
      return _unnamed = _taken.add('sdp ${p['sdp'].hashCode}');
    }
    if (_unnamed || !isHost) return false;
    if (p['kind'] != 'offer') {
      // Phones with 0.26.1 send their first addresses just before the offer.
      // Without them many connections can't open directly.
      if (p['kind'] == 'ice' && _beforeOffer.length < 200) _beforeOffer.add(p);
      return false;
    }
    if (!_taken.add(n)) return false;
    _attempt = n;
    for (final e in _beforeOffer.where((e) => e['n'] == n)) {
      _signalChain = _signalChain.then((_) => _handleSignal(e));
    }
    _beforeOffer.clear();
    return true;
  }

  /// Addresses that came before any offer, see [_mine].
  final _beforeOffer = <Map<String, dynamic>>[];

  /// The phone's own addresses, held until its offer is out: the computer
  /// knows whose they are only after that. Null once sent.
  List<Map<String, dynamic>>? _untilOffer;

  void _say(Map<String, dynamic> p) =>
      signal.sendSignal({...p, if (_attempt != null) 'n': _attempt});

  RTCDataChannel? input;
  RTCDataChannel? terminal;
  RTCDataChannel? control;
  RTCDataChannel? agents;
  RTCDataChannel? files;

  final _channelOpen = <String, Completer<RTCDataChannel>>{};
  final _messages = StreamController<(String channel, Map<String, dynamic> msg)>.broadcast();
  final _connectionState = StreamController<RTCPeerConnectionState>.broadcast();
  StreamSubscription? _signalSub;

  /// ICE candidates that arrived before the remote description was applied.
  /// addCandidate before setRemoteDescription throws and the candidate is
  /// lost for good — buffer and drain instead.
  final _pendingIce = <RTCIceCandidate>[];
  bool _remoteDescSet = false;

  /// The other side answered, so it is online and signaling works.
  bool get answered => _remoteDescSet;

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
    final s = PeerSession._(pc, signal, isHost: false)
      .._attempt = base64Url.encode(
          List.generate(9, (_) => Random.secure().nextInt(256)))
      .._untilOffer = [];
    s._wire();

    // The remote owns channel creation; the host discovers them onDataChannel.
    s.input = await s._create(Channels.input,
        ordered: false, maxRetransmits: 0);
    s.terminal = await s._create(Channels.terminal, ordered: true);
    s.control = await s._create(Channels.control, ordered: true);
    s.agents = await s._create(Channels.agents, ordered: true);
    s.files = await s._create(Channels.files, ordered: true);

    // IMPORTANT: do NOT set offerToReceiveVideo here. That legacy constraint
    // pre-creates a RECVONLY video transceiver on both peers before the host
    // has a track. When the host later addTrack()s the screen, libwebrtc mints
    // a SEPARATE sendonly m-line, and the browser binds its <video> to the
    // original (dead) recvonly line → black screen on web (native iOS was
    // lenient). With no pre-created line, the host's addTrack owns the single
    // video m-line, carrying the stream msid the remote needs to bind onTrack.
    final offer = await pc.createOffer({
      'offerToReceiveAudio': false,
    });
    await pc.setLocalDescription(offer);
    s._awaitingAnswer = true;
    s._say({'kind': 'offer', 'sdp': offer.sdp});
    final held = s._untilOffer!;
    s._untilOffer = null;
    held.forEach(s._say);
    return s;
  }

  /// Host side: waits for the remote's offer (delivered via [handleSignal]).
  ///
  /// [replay]: signals that arrived while this session was being set up
  /// (the remote fires its offer immediately on joining; without replay the
  /// offer lands in the gap before we subscribe and the session dead-ends).
  static Future<PeerSession> asHost(SignalingClient signal,
      {List<Map<String, dynamic>> iceServers = const [],
      List<Map<String, dynamic>> replay = const [],
      Set<String>? taken}) async {
    final pc = await createPeerConnection(rtcConfig(extraIceServers: iceServers));
    final s = PeerSession._(pc, signal, isHost: true);
    if (taken != null) s._taken = taken;
    s._wire();
    for (final p in replay) {
      s._signalChain = s._signalChain.then((_) => s._handleSignal(p));
    }
    return s;
  }

  void _wire() {
    pc.onIceCandidate = (c) {
      if (c.candidate != null) {
        final ice = {
          'kind': 'ice',
          'candidate': c.candidate,
          'sdpMid': c.sdpMid,
          'sdpMLineIndex': c.sdpMLineIndex,
        };
        final wait = _untilOffer;
        wait == null ? _say(ice) : wait.add(ice);
      }
    };
    pc.onConnectionState = (state) {
      if (!_connectionState.isClosed) _connectionState.add(state);
    };
    pc.onDataChannel = (dc) => _adopt(dc);
    // Renegotiation backup only. flutter_webrtc's onRenegotiationNeeded does
    // NOT fire on macOS (verified: instrumentation inside it never logged), so
    // the host must call [renegotiate] explicitly after adding a track. This
    // handler stays as a harmless backup for platforms where it does fire.
    // Log-only: the host renegotiates EXPLICITLY (host_engine, after publish).
    // Having this handler also call renegotiate() raced the explicit call —
    // flutter_webrtc's signalingState getter is a cached value fed by async
    // platform events, so 70ms after the first offer it still read "stable"
    // and a second offer went out. The remote answered offer #1 while our
    // local description was already offer #2: a mismatched negotiation that
    // leaves the video encoder dead (framesEncoded=0) while data channels
    // keep working on the original transport.
    pc.onRenegotiationNeeded = () => _log('rtc', 'onRenegotiationNeeded fired');
    _signalSub = signal.signals.listen((p) {
      _signalChain = _signalChain.then((_) => _handleSignal(p));
    });
  }

  /// Send a fresh offer so a track added AFTER the initial exchange gets a
  /// negotiated m-line. Host-only (the remote never adds tracks; host-initiated
  /// offers also can't glare with the remote's initial one because we require
  /// a stable state and an applied remote description first).
  ///
  /// Without this the screen track is attached to a sender whose m-line was
  /// never negotiated: the encoder never starts (framesEncoded stays 0), the
  /// remote never gets onTrack, and the viewer shows pure black while data
  /// channels (touch/control) work perfectly.
  /// Our own single-flight latch. Do NOT trust pc.signalingState for this:
  /// it's a cached value updated by async platform events and can read
  /// "stable" tens of ms after we sent an offer.
  bool _offerInFlight = false;

  /// Our offer is out and nobody has answered it yet.
  bool _awaitingAnswer = false;

  Completer<void>? _negotiated;

  /// Resolves when the answer to our last [renegotiate] offer is applied.
  /// Post-negotiation work (encoder tuning!) must wait for this — touching
  /// sender parameters before the m-line is negotiated can wedge the encoder.
  Future<void> get negotiationComplete =>
      _negotiated?.future ?? Future.value();

  Future<void> renegotiate() async {
    if (!isHost) return;
    if (_offerInFlight) {
      _log('rtc', 'renegotiate skipped: offer already in flight');
      return;
    }
    if (pc.signalingState != RTCSignalingState.RTCSignalingStateStable) {
      _log('rtc', 'renegotiate skipped: signaling=${pc.signalingState}');
      return;
    }
    if (await pc.getRemoteDescription() == null) {
      _log('rtc', 'renegotiate skipped: no remote description yet');
      return;
    }
    _offerInFlight = true;
    _negotiated = Completer<void>();
    final RTCSessionDescription offer;
    try {
      offer = await pc.createOffer();
      await pc.setLocalDescription(offer);
    } catch (e) {
      _offerInFlight = false; // don't wedge future renegotiations
      _log('rtc', 'renegotiate FAILED: $e');
      return;
    }
    _awaitingAnswer = true;
    _say({'kind': 'offer', 'sdp': offer.sdp});
    final sdp = offer.sdp ?? '';
    _log('rtc', 'offer groups/mids: ${_bundleSummary(sdp)}');
    final vi = sdp.indexOf('m=video');
    final dir = vi < 0
        ? 'NO VIDEO M-LINE'
        : ['sendrecv', 'sendonly', 'recvonly', 'inactive'].firstWhere(
            (d) => sdp
                .substring(vi,
                    sdp.indexOf('m=', vi + 1) < 0 ? sdp.length : sdp.indexOf('m=', vi + 1))
                .contains('a=$d'),
            orElse: () => '???');
    _log('rtc', 'renegotiation offer sent — video direction=$dir');
  }

  /// H264 level 5.2 — covers 4K/5K screens (36864 macroblocks/frame), and is
  /// exactly what native (working) remotes negotiate.
  static const _h264TargetLevel = 0x34;

  /// Raise the level byte of every H264 profile-level-id in [sdp] that (a)
  /// sits on an fmtp line with level-asymmetry-allowed=1 and (b) is lower
  /// than [_h264TargetLevel]. Profile + constraint bytes stay untouched.
  static String _raiseH264Level(String sdp) {
    var changed = false;
    final out = sdp.split('\n').map((line) {
      if (!line.startsWith('a=fmtp:') ||
          !line.contains('level-asymmetry-allowed=1') ||
          !line.contains('profile-level-id=')) {
        return line;
      }
      return line.replaceAllMapped(
          RegExp(r'profile-level-id=([0-9a-fA-F]{4})([0-9a-fA-F]{2})'),
          (m) {
        final level = int.parse(m[2]!, radix: 16);
        if (level >= _h264TargetLevel) return m[0]!;
        changed = true;
        return 'profile-level-id=${m[1]}'
            '${_h264TargetLevel.toRadixString(16).padLeft(2, '0')}';
      });
    }).join('\n');
    if (changed) {
      _log('rtc',
          'H264 answer level raised to 5.2 (level-asymmetry-allowed honored)');
    }
    return out;
  }

  /// One-line SDP forensic: BUNDLE groups + every m-line's media/port/mid.
  /// A video m-line missing from the group, or port 0, means its transport
  /// never shares the (working) datachannel transport — media dies silently.
  static String _bundleSummary(String sdp) {
    final groups = <String>[];
    final mlines = <String>[];
    String? mid;
    String? cur;
    for (final l in sdp.split('\n')) {
      final line = l.trim();
      if (line.startsWith('a=group:')) groups.add(line.substring(8));
      if (line.startsWith('m=')) {
        if (cur != null) mlines.add('$cur mid=$mid');
        final parts = line.substring(2).split(' ');
        cur = '${parts[0]}:${parts.length > 1 ? parts[1] : '?'}';
        mid = null;
      }
      if (line.startsWith('a=mid:')) mid = line.substring(6);
    }
    if (cur != null) mlines.add('$cur mid=$mid');
    return 'groups=[${groups.join('; ')}] mlines=[${mlines.join(', ')}]';
  }

  Future<void> _handleSignal(Map<String, dynamic> p) async {
    if (!_mine(p)) return;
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
          _say({'kind': 'answer', 'sdp': answer.sdp});
        case 'tun':
          if (isHost && p['r'] is String && _attempt != null && !_asked.isCompleted) {
            _asked.complete(p);
          }
        case 'answer':
          // Only meaningful while our own offer is outstanding. Duplicate or
          // stray answers (e.g. a second remote joining the room) otherwise
          // throw "wrong state: stable" and kill the session.
          // Our own note, NOT pc.signalingState: that is a cached value, and on
          // a fast network the answer overtakes it. The answer was then thrown
          // away and the connection never opened.
          if (!_awaitingAnswer) return;
          _awaitingAnswer = false;
          // Browsers (Safari/WebKit especially) answer H264 with
          // profile-level-id level 3.1 (…1f) + level-asymmetry-allowed=1.
          // Level 3.1 caps frames at 3600 macroblocks — a Retina screen
          // (e.g. 1710x1112 ≈ 7440 MBs) exceeds it, and libwebrtc caps the
          // VideoToolbox encoder to the NEGOTIATED level instead of honoring
          // the advertised asymmetry: framesEncoded pins to 0 and the remote
          // shows pure black while data channels work. Native clients answer
          // level 5.2 (…34), which is why iOS/Android always worked.
          // level-asymmetry-allowed=1 is the receiver saying "my decode level
          // is not a constraint on you" — so raising the level here is the
          // negotiation the browser already agreed to.
          final answerSdp = isHost
              ? _raiseH264Level(p['sdp'] as String)
              : p['sdp'] as String;
          await pc.setRemoteDescription(
              RTCSessionDescription(answerSdp, 'answer'));
          await _drainPendingIce();
          _offerInFlight = false;
          if (_negotiated != null && !_negotiated!.isCompleted) {
            _negotiated!.complete();
          }
          final asdp = p['sdp'] as String? ?? '';
          final avi = asdp.indexOf('m=video');
          final adir = avi < 0
              ? 'NO VIDEO M-LINE'
              : ['sendrecv', 'sendonly', 'recvonly', 'inactive'].firstWhere(
                  (d) => asdp
                      .substring(
                          avi,
                          asdp.indexOf('m=', avi + 1) < 0
                              ? asdp.length
                              : asdp.indexOf('m=', avi + 1))
                      .contains('a=$d'),
                  orElse: () => '???');
          _log('rtc',
              'answer applied — negotiation complete, answer video=$adir');
          // Codec forensics: exactly which codecs/profiles the remote answered
          // with. framesEncoded=0 with a negotiated m-line is codec-shaped.
          if (avi >= 0) {
            final vEnd = asdp.indexOf('m=', avi + 1) < 0
                ? asdp.length
                : asdp.indexOf('m=', avi + 1);
            final vSec = asdp.substring(avi, vEnd);
            final mLine = vSec.split('\n').first.trim();
            final codecLines = vSec
                .split('\n')
                .where((l) =>
                    l.startsWith('a=rtpmap:') || l.startsWith('a=fmtp:'))
                .map((l) => l.trim())
                .join(' | ');
            _log('rtc', 'answer video m-line: $mLine');
            _log('rtc', 'answer video codecs: $codecLines');
          }
          _log('rtc', 'answer groups/mids: ${_bundleSummary(asdp)}');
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
      case Channels.files:
        files = dc;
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
        Channels.files => files,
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

  /// The two certificates of this connection as this side sees them, or null
  /// if the platform can't say.
  Future<ChannelBinding?> binding() async {
    try {
      final mine =
          ChannelBinding.fingerprints((await pc.getLocalDescription())?.sdp);
      final theirs =
          ChannelBinding.fingerprints((await pc.getRemoteDescription())?.sdp);
      final b = isHost
          ? ChannelBinding(host: mine, remote: theirs)
          : ChannelBinding(host: theirs, remote: mine);
      return b.usable ? b : null;
    } catch (_) {
      return null;
    }
  }

  /// Bytes still waiting to leave on [channel].
  Future<int> queued(String channel) async {
    final dc = _pick(channel);
    if (dc == null || dc.state != RTCDataChannelState.RTCDataChannelOpen) {
      return 0;
    }
    return dc.getBufferedAmount();
  }

  /// Stop reacting to the signaling room while the connection itself goes on.
  /// For when someone else is being set up in the same room.
  void stopSignaling() => unawaited(_signalSub?.cancel());

  final _closed = Completer<void>();

  /// Completes when this session is closed — services hang their per-peer
  /// cleanup on this. (Replacing a stale session closes it WITHOUT a final
  /// "closed" connection-state event, so listening for that alone leaked
  /// every replaced peer and its listeners.)
  Future<void> get done => _closed.future;
  bool get isClosed => _closed.isCompleted;

  Future<void> close() async {
    if (!_closed.isCompleted) _closed.complete();
    await _signalSub?.cancel();
    for (final dc in [input, terminal, control, agents, files]) {
      await dc?.close();
    }
    await pc.close();
    await _messages.close();
    await _connectionState.close();
  }
}
