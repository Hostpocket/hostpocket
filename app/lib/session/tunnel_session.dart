import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../core/channel_binding.dart';
import '../signaling/signaling_client.dart';
import 'peer_session.dart';

/// One direction each way, AES-256-GCM, every message numbered: the server in
/// between can drop or delay, but not read, change, repeat or reorder.
class TunnelCipher {
  TunnelCipher._(this._out, this._in);
  final SecretKey _out, _in;
  static final _aes = AesGcm.with256bits();
  int sent = 0, received = 0;

  /// [secret] is known to the two ends only; [salt] holds what each side
  /// contributed for this one connection.
  static Future<TunnelCipher> from(List<int> secret, String salt,
      {required bool isHost}) async {
    final k = await (await Hkdf(hmac: Hmac.sha256(), outputLength: 64).deriveKey(
            secretKey: SecretKey(secret),
            nonce: utf8.encode(salt),
            info: utf8.encode('hostpocket-tunnel-1')))
        .extractBytes();
    final toPhone = SecretKey(k.sublist(0, 32)), toHost = SecretKey(k.sublist(32));
    return isHost ? TunnelCipher._(toPhone, toHost) : TunnelCipher._(toHost, toPhone);
  }

  static Uint8List _nonce(int i) => Uint8List(12)
    ..buffer.asByteData().setUint32(4, i ~/ 0x100000000)
    ..buffer.asByteData().setUint32(8, i % 0x100000000);

  Future<(int, String)> seal(List<int> bytes) async {
    final i = sent++;
    final box = await _aes.encrypt(bytes, secretKey: _out, nonce: _nonce(i));
    return (i, base64Encode([...box.cipherText, ...box.mac.bytes]));
  }

  /// Null for anything that isn't exactly the next message.
  Future<List<int>?> open(Object? i, Object? c) async {
    if (i != received || c is! String) return null;
    try {
      final b = base64Decode(c);
      final plain = await _aes.decrypt(
          SecretBox(b.sublist(0, b.length - 16),
              nonce: _nonce(received), mac: Mac(b.sublist(b.length - 16))),
          secretKey: _in);
      received++;
      return plain;
    } catch (_) {
      return null;
    }
  }
}

/// The same session as a [PeerSession], for networks that allow no direct
/// connection: messages go through the signaling server, encrypted between the
/// two ends. Slower, and without video (the screen comes as pictures), but it
/// works wherever the two can reach that server at all.
class TunnelSession implements PeerSession {
  TunnelSession._(this.signal, this.attempt, this._cipher, this._binding,
      {required this.isHost,
      this.every = const Duration(milliseconds: 110),
      List<Map<String, dynamic>> early = const []}) {
    void take(Map<String, dynamic> p) {
      if (p['n'] != attempt) return;
      _chain = _chain.then((_) => _take(p)).catchError((_) {});
    }

    early.forEach(take);
    _sub = signal.signals.listen(take);
    unawaited(signal.messages.drain<void>().then((_) => _end(), onError: (_) => _end()));
    if (isHost) {
      // The phone pings every few seconds; silence means it is gone.
      _idle = Timer.periodic(const Duration(seconds: 10), (_) {
        if (DateTime.now().difference(_heard) > const Duration(seconds: 40)) close();
      });
    }
  }

  @override
  final SignalingClient signal;
  @override
  final String attempt;
  @override
  final bool isHost;
  final TunnelCipher _cipher;
  final ChannelBinding _binding;

  /// The server allows 120 messages in 10 s.
  final Duration every;

  late final StreamSubscription _sub;
  Timer? _idle;
  Future<void> _chain = Future.value();
  DateTime _heard = DateTime.now();
  final _messages = StreamController<(String, Map<String, dynamic>)>.broadcast();
  final _state = StreamController<RTCPeerConnectionState>.broadcast();
  final _done = Completer<void>();

  // --- setting up -----------------------------------------------------------------

  static final _x = X25519();
  static String _name(String k) => 'tunnel $k';

  /// Phone: ask for a tunnel. Null when the computer doesn't know how (before
  /// 0.26.1) or doesn't answer.
  static Future<TunnelSession?> asRemote(SignalingClient signal, String attempt) async {
    final pair = await _x.newKeyPair();
    final mine = base64Encode((await pair.extractPublicKey()).bytes);
    final answer = signal.signals
        .firstWhere((p) => p['kind'] == 'tun' && p['n'] == attempt && p['h'] is String)
        .timeout(const Duration(seconds: 5));
    // The computer speaks as soon as it has answered, while the keys are
    // still being worked out here: collect from the start.
    final early = <Map<String, dynamic>>[];
    final sub = signal.signals.listen(early.add);
    signal.sendSignal({'kind': 'tun', 'n': attempt, 'r': mine});
    final String theirs;
    try {
      theirs = (await answer)['h'] as String;
    } catch (_) {
      unawaited(sub.cancel());
      return null;
    }
    final cipher = await _agree(pair, theirs, '$theirs|$mine', isHost: false);
    unawaited(sub.cancel());
    return TunnelSession._(signal, attempt, cipher,
        ChannelBinding(host: _name(theirs), remote: _name(mine)),
        isHost: false, early: early);
  }

  /// Computer: the other half. [asked] is the phone's `tun` message.
  static Future<TunnelSession> asHost(
      SignalingClient signal, Map<String, dynamic> asked) async {
    final theirs = asked['r'] as String, attempt = asked['n'] as String;
    final pair = await _x.newKeyPair();
    final mine = base64Encode((await pair.extractPublicKey()).bytes);
    final s = TunnelSession._(signal, attempt,
        await _agree(pair, theirs, '$mine|$theirs', isHost: true),
        ChannelBinding(host: _name(mine), remote: _name(theirs)),
        isHost: true);
    signal.sendSignal({'kind': 'tun', 'n': attempt, 'h': mine});
    return s;
  }

  /// Computer, for an invited AI agent: both already share the link's secret.
  static Future<TunnelSession> forAgent(
      SignalingClient signal, Map<String, dynamic> asked, List<int> secret) async {
    final theirs = asked['r'] as String, attempt = asked['n'] as String;
    final mine = base64Encode(
        (await (await _x.newKeyPair()).extractPublicKey()).bytes); // 32 random bytes
    final s = TunnelSession._(signal, attempt,
        await TunnelCipher.from(secret, '$mine|$theirs', isHost: true),
        ChannelBinding(host: _name(mine), remote: _name(theirs)),
        isHost: true);
    signal.sendSignal({'kind': 'tun', 'n': attempt, 'h': mine});
    return s;
  }

  static Future<TunnelCipher> _agree(KeyPair mine, String theirs, String salt,
      {required bool isHost}) async {
    final shared = await _x.sharedSecretKey(
        keyPair: mine,
        remotePublicKey: SimplePublicKey(base64Decode(theirs), type: KeyPairType.x25519));
    return TunnelCipher.from(await shared.extractBytes(), salt, isHost: isHost);
  }

  @visibleForTesting
  static Future<TunnelSession> debug(SignalingClient signal, String attempt,
          List<int> secret, {required bool isHost, Duration every = Duration.zero}) async =>
      TunnelSession._(signal, attempt, await TunnelCipher.from(secret, 'x', isHost: isHost),
          const ChannelBinding(host: 'tunnel a', remote: 'tunnel b'),
          isHost: isHost, every: every);

  // --- messages --------------------------------------------------------------------

  static const _piece = 40000; // the server takes messages up to 64 KB
  final _queue = <(String, String)>[]; // channel, encoded message
  int _waiting = 0;
  bool _pumping = false;
  DateTime _last = DateTime(0);

  @override
  void send(String channel, Map<String, dynamic> msg) {
    if (isClosed || _closing) return;
    if (msg['t'] == 'ptr') {
      // Only the latest position matters.
      _queue.removeWhere((q) {
        final old = q.$1 == channel && q.$2.startsWith('{"t":"ptr"');
        if (old) _waiting -= q.$2.length;
        return old;
      });
    }
    final s = jsonEncode(msg);
    _queue.add((channel, s));
    _waiting += s.length;
    if (!_pumping) unawaited(_pump());
  }

  Future<void> _pump() async {
    _pumping = true;
    try {
      await Future<void>.delayed(Duration.zero); // what is sent together goes together
      while (_queue.isNotEmpty && !isClosed) {
        final batch = <String>[];
        var size = 0;
        while (_queue.isNotEmpty && (batch.isEmpty || size + _queue.first.$2.length < _piece)) {
          final (c, s) = _queue.removeAt(0);
          batch.add('["$c",$s]');
          size += s.length;
        }
        final bytes = utf8.encode('[${batch.join(',')}]');
        for (var i = 0; i < bytes.length && !isClosed; i += _piece) {
          final end = i + _piece < bytes.length ? i + _piece : bytes.length;
          final rest = every - DateTime.now().difference(_last);
          if (rest > Duration.zero) await Future<void>.delayed(rest);
          _last = DateTime.now();
          final (n, c) = await _cipher.seal([end < bytes.length ? 1 : 0, ...bytes.sublist(i, end)]);
          signal.sendSignal({'kind': 't', 'n': attempt, 'd': isHost ? 'h' : 'r', 'i': n, 'c': c});
        }
        _waiting -= size;
      }
    } catch (_) {
      unawaited(_end());
    } finally {
      _pumping = false;
    }
  }

  final _partial = BytesBuilder();

  Future<void> _take(Map<String, dynamic> p) async {
    if (p['d'] != (isHost ? 'r' : 'h') || isClosed) return;
    if (p['kind'] == 't-end') return _end();
    if (p['kind'] != 't') return;
    final plain = await _cipher.open(p['i'], p['c']);
    if (plain == null || plain.isEmpty) return;
    _heard = DateTime.now();
    _partial.add(plain.sublist(1));
    if (plain[0] == 1) {
      if (_partial.length > 8 << 20) unawaited(close());
      return;
    }
    final list = jsonDecode(utf8.decode(_partial.takeBytes())) as List;
    for (final m in list) {
      if (_messages.isClosed) return;
      final c = (m as List)[0] as String, v = (m[1] as Map).cast<String, dynamic>();
      // A data channel opens when both are ready; here the first words can
      // come before anyone listens. Keep them.
      if (_listened.contains(c)) {
        _messages.add((c, v));
      } else {
        final held = _held[c] ??= [];
        if (held.length < 500) held.add(v);
      }
    }
  }

  // --- as a PeerSession ----------------------------------------------------------------

  @override
  bool get tunnelled => true;
  @override
  bool get answered => true;
  @override
  bool get named => true;
  @override
  Stream<(String, Map<String, dynamic>)> get messages => _messages.stream;
  @override
  Stream<Map<String, dynamic>> on(String channel) {
    StreamSubscription? sub;
    late final StreamController<Map<String, dynamic>> c;
    c = StreamController(
        onListen: () {
          sub = _messages.stream
              .where((e) => e.$1 == channel)
              .listen((e) => c.add(e.$2), onDone: c.close);
          _listened.add(channel);
          _held.remove(channel)?.forEach(c.add);
        },
        onCancel: () => sub?.cancel());
    return c.stream;
  }

  final _listened = <String>{};
  final _held = <String, List<Map<String, dynamic>>>{};
  @override
  Stream<RTCPeerConnectionState> get connectionState => _state.stream;
  @override
  Future<RTCDataChannel> ready(String channel) =>
      isClosed ? Future.error(StateError('closed')) : Future.value(_NoChannel());
  @override
  Future<ChannelBinding?> binding() async => _binding;
  @override
  Future<int> queued(String channel) async => _waiting;
  @override
  void stopSignaling() {}
  @override
  Future<void> get done => _done.future;
  @override
  bool get isClosed => _done.isCompleted;

  @override
  Future<void> close() async {
    if (isClosed || _closing) return _done.future;
    _closing = true;
    // Say the last words first: "wrong password" is one of them.
    final until = DateTime.now().add(const Duration(seconds: 2));
    while (!isClosed && (_pumping || _queue.isNotEmpty) && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
    await _end();
  }

  bool _closing = false;

  Future<void> _end() async {
    if (isClosed) return;
    _done.complete();
    _idle?.cancel();
    try {
      signal.sendSignal({'kind': 't-end', 'n': attempt, 'd': isHost ? 'h' : 'r'});
    } catch (_) {}
    _state.add(RTCPeerConnectionState.RTCPeerConnectionStateClosed);
    await _sub.cancel();
    await _messages.close();
    await _state.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('not over a tunnel: ${invocation.memberName}');
}

class _NoChannel implements RTCDataChannel {
  @override
  RTCDataChannelState? get state => RTCDataChannelState.RTCDataChannelOpen;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}
