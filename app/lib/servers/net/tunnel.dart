// Servers module — SSH port forwarding (tunnels). Local (ssh -L) binds a port
// on this machine and pipes each connection to a host:port reachable from the
// server. Remote (ssh -R) asks the server to listen and pipes back to a local
// target. Managed as a small ChangeNotifier so the Tunnels app can start/stop
// and show live connection counts. Sockets are closed on stop/dispose — no
// lingering listeners when idle.

import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../ssh/ssh_connection.dart';

enum TunnelType { local, remote }

/// One forwarding rule + its live state.
class Tunnel {
  Tunnel({
    required this.id,
    required this.type,
    required this.listenPort,
    required this.destHost,
    required this.destPort,
  });

  final String id;
  final TunnelType type;
  final int listenPort; // local bind port (local) / server bind port (remote)
  final String destHost;
  final int destPort;

  bool running = false;
  int connections = 0;
  String? error;

  ServerSocket? _server; // local mode
  SSHRemoteForward? _remote; // remote mode
  final List<StreamSubscription> _subs = [];

  String get label => type == TunnelType.local
      ? 'localhost:$listenPort → $destHost:$destPort'
      : 'server:$listenPort → $destHost:$destPort';

  Future<void> shutdown() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    try {
      await _server?.close();
    } catch (_) {}
    try {
      _remote?.close();
    } catch (_) {}
    _server = null;
    _remote = null;
    running = false;
  }
}

class TunnelManager extends ChangeNotifier {
  TunnelManager(this.connection);
  final ServerConnection connection;

  final List<Tunnel> _tunnels = [];
  int _seq = 0;

  List<Tunnel> get tunnels => List.unmodifiable(_tunnels);

  /// Add + start a tunnel. Returns it (check `.error` for failures).
  Future<Tunnel> create({
    required TunnelType type,
    required int listenPort,
    required String destHost,
    required int destPort,
  }) async {
    final t = Tunnel(
      id: 't${_seq++}',
      type: type,
      listenPort: listenPort,
      destHost: destHost,
      destPort: destPort,
    );
    _tunnels.add(t);
    notifyListeners();
    try {
      if (type == TunnelType.local) {
        await _startLocal(t);
      } else {
        await _startRemote(t);
      }
    } catch (e) {
      t.error = _friendly(e);
      t.running = false;
      notifyListeners();
    }
    return t;
  }

  Future<void> _startLocal(Tunnel t) async {
    final server =
        await ServerSocket.bind(InternetAddress.loopbackIPv4, t.listenPort);
    t._server = server;
    t.running = true;
    notifyListeners();
    t._subs.add(server.listen((socket) async {
      try {
        final fwd = await connection.forwardLocal(t.destHost, t.destPort);
        t.connections++;
        notifyListeners();
        // Pipe both directions; tear down together.
        unawaited(fwd.stream.cast<List<int>>().pipe(socket).catchError((_) {}));
        unawaited(socket.cast<List<int>>().pipe(fwd.sink).catchError((_) {}));
      } catch (_) {
        socket.destroy();
      }
    }, onError: (e) {
      t.error = _friendly(e);
      notifyListeners();
    }));
  }

  Future<void> _startRemote(Tunnel t) async {
    final fwd = await connection.forwardRemote(t.listenPort);
    if (fwd == null) {
      throw 'server refused to bind port ${t.listenPort}';
    }
    t._remote = fwd;
    t.running = true;
    notifyListeners();
    t._subs.add(fwd.connections.listen((conn) async {
      try {
        final socket = await Socket.connect(t.destHost, t.destPort);
        t.connections++;
        notifyListeners();
        unawaited(conn.stream.cast<List<int>>().pipe(socket).catchError((_) {}));
        unawaited(socket.cast<List<int>>().pipe(conn.sink).catchError((_) {}));
      } catch (_) {
        conn.sink.close();
      }
    }));
  }

  Future<void> stop(String id) async {
    Tunnel? t;
    for (final e in _tunnels) {
      if (e.id == id) {
        t = e;
        break;
      }
    }
    if (t == null) return;
    await t.shutdown();
    _tunnels.removeWhere((e) => e.id == id);
    notifyListeners();
  }

  static String _friendly(Object e) {
    final s = e.toString();
    if (s.contains('errno = 48') || s.contains('Address already in use')) {
      return 'port already in use';
    }
    if (s.contains('errno = 13') || s.contains('Permission denied')) {
      return 'permission denied (try a port > 1024)';
    }
    return s.length > 80 ? '${s.substring(0, 80)}…' : s;
  }

  @override
  void dispose() {
    for (final t in _tunnels) {
      t.shutdown();
    }
    _tunnels.clear();
    super.dispose();
  }
}
