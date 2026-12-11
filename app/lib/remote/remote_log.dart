import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Remote-side twin of HostLog: broadcasts structured debug events from the
/// REMOTE (esp. the web client, which has no other log surface) into the same
/// dedicated `<deviceId>-LOGS` signaling room, so the web debug console and
/// logwatch show BOTH ends of a session interleaved.
///
/// Web-safe (WebSocketChannel.connect — no dart:io). Fail-silent and
/// best-effort: logging must never affect the session.
class RemoteLog {
  static WebSocketChannel? _ch;
  static bool _open = false;
  static final _buffer = <Map<String, dynamic>>[];
  static bool _disabled = false;

  /// OFF in release builds (the log room is joinable by anyone who knows the
  /// device id). Opt in while debugging by opening the web app with ?diag=1.
  static bool get _enabled =>
      kDebugMode || Uri.base.queryParameters['diag'] == '1';

  static Future<void> start(Uri signalingUrl, String deviceId) async {
    if (!_enabled) {
      _disabled = true;
      _buffer.clear();
      return;
    }
    try {
      // Reuse a live channel across reconnects of the same device.
      if (_open) return;
      final hasPath =
          signalingUrl.path.isNotEmpty && signalingUrl.path != '/';
      final target =
          hasPath ? signalingUrl : signalingUrl.replace(path: '/ws');
      final ch = WebSocketChannel.connect(target);
      _ch = ch;
      await ch.ready;
      ch.sink.add(jsonEncode(
          {'type': 'join', 'room': '$deviceId-LOGS', 'role': 'remote'}));
      _open = true;
      for (final e in _buffer) {
        ch.sink.add(jsonEncode({'type': 'signal', 'payload': e}));
      }
      _buffer.clear();
      ch.stream.listen((_) {}, onDone: () => _open = false, onError: (_) {});
    } catch (_) {
      _open = false;
    }
  }

  static void emit(String tag, String msg) {
    if (kDebugMode) debugPrint('[tether-remote:$tag] $msg');
    if (_disabled) return;
    final e = {
      't': 'log',
      'tag': tag,
      'msg': msg,
      'ts': DateTime.now().toIso8601String(),
    };
    try {
      if (_open) {
        _ch!.sink.add(jsonEncode({'type': 'signal', 'payload': e}));
      } else if (_buffer.length < 100) {
        _buffer.add(e);
      }
    } catch (_) {}
  }
}
