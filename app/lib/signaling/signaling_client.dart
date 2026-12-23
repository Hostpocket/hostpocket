import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Primary public endpoint: TLS on 443 — passes corporate middleboxes and
/// endpoint agents that kill cleartext ws:// (field-verified: a managed
/// MacBook ate every ws:// connection on any network, wss:// sails through).
const kDefaultSignalingUrl = 'wss://52-66-24-29.sslip.io/tether/ws';

/// Legacy cleartext endpoint (pre-0.3.1 default). Kept as automatic
/// fallback so the app still connects if TLS/DNS ever breaks.
const kLegacySignalingUrl = 'ws://52.66.24.29/tether/ws';

/// The signaling server refused us (room full, malformed, ack timeout).
/// Not a transport failure — retrying immediately won't help.
class SignalingRejected implements Exception {
  SignalingRejected(this.reason);
  final String reason;
  @override
  String toString() => 'signaling rejected: $reason';
}

/// Client for the Tether signaling server (signaling/ crate).
///
/// The server is a blind relay: it forwards opaque `payload` objects between
/// peers in the same room and never inspects them. Wire protocol documented
/// in signaling/src/lib.rs.
class SignalingClient {
  SignalingClient._(this._channel) {
    _channel.stream.listen(
      (data) {
        final msg = jsonDecode(data as String) as Map<String, dynamic>;
        _messages.add(msg);
      },
      onError: _messages.addError,
      onDone: _messages.close,
    );
  }

  final WebSocketChannel _channel;
  final _messages = StreamController<Map<String, dynamic>>.broadcast();

  /// Every message from the server: joined / peer-joined / signal / peer-left / error.
  Stream<Map<String, dynamic>> get messages => _messages.stream;

  /// Only the relayed signal payloads from the other peer.
  Stream<Map<String, dynamic>> get signals => messages
      .where((m) => m['type'] == 'signal')
      .map((m) => (m['payload'] as Map).cast<String, dynamic>());

  /// Connect and join [room] as [role] ('host' | 'remote').
  ///
  /// When [serverUrl] is the built-in default and the transport fails,
  /// automatically retries the legacy cleartext endpoint once — new wss
  /// infra can break (cert, DNS) without stranding users. Custom URLs
  /// never fall back: the user asked for that server specifically.
  static Future<SignalingClient> connect(
    Uri serverUrl,
    String room,
    String role, {
    bool legacyFallback = true,
  }) async {
    try {
      return await _connectOnce(serverUrl, room, role);
    } on SignalingRejected {
      rethrow; // real server answered; falling back can't help
    } catch (_) {
      // Not when other servers are tried anyway: the legacy one is the same
      // machine, and waiting for it twice only delays the next server.
      if (legacyFallback && serverUrl.toString() == kDefaultSignalingUrl) {
        return _connectOnce(Uri.parse(kLegacySignalingUrl), room, role);
      }
      rethrow;
    }
  }

  static Future<SignalingClient> _connectOnce(
    Uri serverUrl,
    String room,
    String role,
  ) async {
    // Bare server URLs get the default /ws route; URLs that already carry a
    // path (e.g. behind a reverse proxy: ws://host/tether/ws) keep it.
    final hasPath = serverUrl.path.isNotEmpty && serverUrl.path != '/';
    final target = hasPath ? serverUrl : serverUrl.replace(path: '/ws');
    // Native: IOWebSocketChannel with protocol pings to survive reverse
    // proxies that reap idle tunnels. Web: the browser WebSocket
    // (WebSocketChannel.connect picks the html impl) — IOWebSocketChannel
    // touches dart:io (Platform._version) and blows up in the browser.
    final WebSocketChannel ws = kIsWeb
        ? WebSocketChannel.connect(target)
        : IOWebSocketChannel.connect(target,
            pingInterval: const Duration(seconds: 25));
    // A server that is gone may never answer at all: don't wait forever.
    try {
      await ws.ready.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      unawaited(ws.sink.close().catchError((_) {}));
      rethrow;
    }
    final client = SignalingClient._(ws);
    // Subscribe BEFORE sending join — the ack can beat a later listener.
    final ackFuture = client.messages.first.timeout(
      const Duration(seconds: 10),
      onTimeout: () => {'type': 'error', 'message': 'join ack timeout'},
    );
    client._send({'type': 'join', 'room': room, 'role': role});
    final ack = await ackFuture;
    if (ack['type'] == 'error') {
      await client.close();
      throw SignalingRejected('${ack['message']}');
    }
    // Anything other than 'joined' here is a protocol bug — surface it.
    if (ack['type'] != 'joined') {
      await client.close();
      throw SignalingRejected('unexpected ack: ${ack['type']}');
    }
    client.peersOnJoin = (ack['peers'] as num?)?.toInt();
    return client;
  }

  /// How many others were already in the room when we joined. 0 for a remote
  /// means the computer isn't connected to the server at all.
  int? peersOnJoin;

  /// Relay an opaque payload (SDP / ICE) to the other peer(s) in the room.
  void sendSignal(Map<String, dynamic> payload) {
    _send({'type': 'signal', 'payload': payload});
  }

  void _send(Map<String, dynamic> msg) => _channel.sink.add(jsonEncode(msg));

  Future<void> close() async {
    _send({'type': 'leave'});
    await _channel.sink.close();
  }
}
