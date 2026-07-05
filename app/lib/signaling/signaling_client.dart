import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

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
  static Future<SignalingClient> connect(
    Uri serverUrl,
    String room,
    String role,
  ) async {
    // Bare server URLs get the default /ws route; URLs that already carry a
    // path (e.g. behind a reverse proxy: ws://host/tether/ws) keep it.
    final hasPath = serverUrl.path.isNotEmpty && serverUrl.path != '/';
    final target = hasPath ? serverUrl : serverUrl.replace(path: '/ws');
    // Protocol-level pings keep the connection alive through reverse
    // proxies that reap idle tunnels (Apache defaults to 60s).
    final ws = IOWebSocketChannel.connect(
      target,
      pingInterval: const Duration(seconds: 25),
    );
    await ws.ready;
    final client = SignalingClient._(ws);
    client._send({'type': 'join', 'room': room, 'role': role});
    return client;
  }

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
