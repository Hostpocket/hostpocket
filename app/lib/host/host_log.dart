import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Broadcasts structured host debug events to a DEDICATED signaling room
/// ("<deviceId>-LOGS") so the web debug console can stream them live —
/// completely separate from the real device room, so it never takes a peer
/// slot or interferes with actual connections.
///
/// Fail-silent and best-effort: logging must never affect the host.
class HostLog {
  static WebSocketChannel? _ch;
  static bool _open = false;
  static final _buffer = <Map<String, dynamic>>[];
  static bool _disabled = false;

  /// Streaming is OFF in release builds: the log room is joinable by anyone
  /// who knows the device id. Opt in only while debugging:
  ///   defaults write dev.tether.tether flutter.tether.diag.v1 -bool true
  /// or launch with TETHER_DIAG=1.
  static Future<bool> _enabled() async {
    if (kDebugMode || Platform.environment['TETHER_DIAG'] == '1') return true;
    try {
      return (await SharedPreferences.getInstance()).getBool('tether.diag.v1') ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> start(Uri signalingUrl, String deviceId) async {
    if (!await _enabled()) {
      _disabled = true;
      _buffer.clear();
      return;
    }
    try {
      final hasPath =
          signalingUrl.path.isNotEmpty && signalingUrl.path != '/';
      final target =
          hasPath ? signalingUrl : signalingUrl.replace(path: '/ws');
      final ch = IOWebSocketChannel.connect(target,
          pingInterval: const Duration(seconds: 25));
      _ch = ch;
      await ch.ready;
      ch.sink.add(jsonEncode(
          {'type': 'join', 'room': '$deviceId-LOGS', 'role': 'host'}));
      _open = true;
      // Flush anything logged before the socket opened.
      for (final e in _buffer) {
        ch.sink.add(jsonEncode({'type': 'signal', 'payload': e}));
      }
      _buffer.clear();
      ch.stream.listen((_) {}, onDone: () => _open = false, onError: (_) {});
    } catch (_) {
      _open = false;
    }
  }

  /// tag: 'status' | 'conn' | 'spawn' | 'attach' | 'send' | 'err' | 'info'
  static void emit(String tag, String msg) {
    if (kDebugMode) debugPrint('[tether:$tag] $msg');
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
