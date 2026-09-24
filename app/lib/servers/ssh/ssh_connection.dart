// Servers module — one live SSH connection to a server, as a ChangeNotifier
// (same engine pattern as HostEngine/RemoteEngine). Owns the dartssh2 client,
// a cached SFTP channel, metrics polling, TOFU host-key verification, and
// transparent reconnect for the docs box's flaky VPN link.
//
// Additive: this never touches the WebRTC/signaling stack. It only opens
// outbound SSH — no new listening surface on this machine.

import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/server_profile.dart';
import 'exec_target.dart';
import 'metrics.dart';
import 'ssh_auth.dart';

enum ServerStatus { idle, connecting, connected, reconnecting, failed, closed }

/// Granular connect phases, surfaced to the boot-sequence animation.
enum ConnectPhase { resolving, socket, handshake, auth, environment, ready }

/// Asked to approve a host key. [changed] is true when a *different* key than
/// the one we trusted before is presented (possible MITM) — the UI should warn
/// hard. Returning false aborts the connection.
typedef HostKeyPrompt = Future<bool> Function(
    String type, String fingerprint, bool changed);

class ServerConnection extends ChangeNotifier {
  ServerConnection(this.profile, {SshSecrets? secrets})
      : secrets = secrets ?? const SshSecrets();

  final ServerProfile profile;
  final SshSecrets secrets;

  SSHClient? _client;
  SftpClient? _sftp;
  Timer? _metricsTimer;
  bool _reconnecting = false;
  bool _disposed = false;

  ServerStatus _status = ServerStatus.idle;
  ConnectPhase _phase = ConnectPhase.resolving;
  String? _error;
  ServerMetrics? _metrics;
  String? _remoteVersion;

  ServerStatus get status => _status;
  ConnectPhase get phase => _phase;
  String? get error => _error;
  ServerMetrics? get metrics => _metrics;
  String? get remoteVersion => _remoteVersion;
  bool get isConnected => _status == ServerStatus.connected && _client != null;

  void _set({ServerStatus? status, ConnectPhase? phase, String? error}) {
    if (_disposed) return;
    if (status != null) _status = status;
    if (phase != null) _phase = phase;
    _error = error;
    notifyListeners();
  }

  /// Establish the connection. Safe to call again to reconnect. [prompt] and
  /// [onHostKey] let the UI collect secrets / approve host keys; both optional
  /// so a background reconnect (secrets already cached) needs no UI.
  Future<void> connect({SecretPrompt? prompt, HostKeyPrompt? onHostKey}) async {
    if (_disposed) return;
    _set(status: ServerStatus.connecting, phase: ConnectPhase.resolving, error: null);
    try {
      final auth = await SshAuth.resolve(profile, secrets: secrets, prompt: prompt);

      _set(phase: ConnectPhase.socket);
      final socket = await SSHSocket.connect(
        profile.host,
        profile.port,
        timeout: const Duration(seconds: 15),
      );

      _set(phase: ConnectPhase.handshake);
      final client = SSHClient(
        socket,
        username: profile.username,
        identities: auth.identities,
        onPasswordRequest:
            auth.password == null ? null : () => auth.password!,
        onVerifyHostKey: (type, fingerprint) =>
            _verifyHostKey(type, utf8.decode(fingerprint), onHostKey),
        handshakeTimeout: const Duration(seconds: 15),
        authTimeout: const Duration(seconds: 20),
      );

      _set(phase: ConnectPhase.auth);
      await client.authenticated;
      _remoteVersion = client.remoteVersion;
      _client = client;

      _set(phase: ConnectPhase.environment);
      // First metrics read doubles as an environment probe and proves the
      // channel works end to end before we declare "connected".
      await refreshMetrics();

      _set(status: ServerStatus.connected, phase: ConnectPhase.ready);
      _watchForDrop(client);
      startMetrics();
    } on SshAuthNeeded catch (e) {
      _set(status: ServerStatus.failed, error: e.message);
      rethrow;
    } catch (e) {
      _set(status: ServerStatus.failed, error: _friendly(e));
      rethrow;
    }
  }

  /// Trust-on-first-use host-key check. First time we see a host we remember
  /// its fingerprint; later a *different* key is rejected unless the user
  /// explicitly re-approves (defends against MITM after first trust).
  Future<bool> _verifyHostKey(
      String type, String fingerprint, HostKeyPrompt? onHostKey) async {
    final key = 'tether.knownhost.${profile.host}:${profile.port}';
    String? known;
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      known = prefs.getString(key);
    } catch (_) {}

    if (known == null) {
      // First contact: accept, but let the UI show/confirm if it wants to.
      final ok = onHostKey == null ? true : await onHostKey(type, fingerprint, false);
      if (ok) await prefs?.setString(key, fingerprint);
      return ok;
    }
    if (known == fingerprint) return true;

    // Changed key — never silently accept. Require explicit re-approval.
    final ok = onHostKey == null ? false : await onHostKey(type, fingerprint, true);
    if (ok) await prefs?.setString(key, fingerprint);
    return ok;
  }

  /// Watch the client's [done] future; a drop while we think we're connected
  /// triggers a background reconnect (VPN blips are routine on the docs box).
  void _watchForDrop(SSHClient client) {
    client.done.then((_) {
      if (_disposed || _client != client) return;
      if (_status == ServerStatus.connected) {
        _sftp = null;
        _set(status: ServerStatus.reconnecting);
        _scheduleReconnect();
      }
    }).catchError((_) {
      if (_disposed || _client != client) return;
      _sftp = null;
      _set(status: ServerStatus.reconnecting);
      _scheduleReconnect();
    });
  }

  void _scheduleReconnect() {
    if (_reconnecting || _disposed) return;
    _reconnecting = true;
    () async {
      var delay = const Duration(seconds: 2);
      while (!_disposed && _status == ServerStatus.reconnecting) {
        await Future.delayed(delay);
        if (_disposed) break;
        try {
          await connect(); // cached secrets → no prompt needed
          break; // connect() flips status to connected on success
        } catch (_) {
          delay = Duration(seconds: (delay.inSeconds * 2).clamp(2, 30));
        }
      }
      _reconnecting = false;
    }();
  }

  /// Run a command, returning stdout as a string. Throws [StateError] when not
  /// connected. stderr is dropped (use [runResult] when you need it).
  Future<String> run(String command) async {
    final client = _client;
    if (client == null) throw StateError('Not connected');
    final out = await client.run(command, stderr: false);
    return utf8.decode(out, allowMalformed: true);
  }

  /// Run a command and return stdout, stderr, and exit code separately.
  Future<({String stdout, String stderr, int? exitCode})> runResult(
      String command) async {
    final client = _client;
    if (client == null) throw StateError('Not connected');
    final session = await client.execute(command);
    final out = <int>[];
    final err = <int>[];
    final subOut = session.stdout.listen(out.addAll);
    final subErr = session.stderr.listen(err.addAll);
    await session.done;
    await subOut.cancel();
    await subErr.cancel();
    return (
      stdout: utf8.decode(out, allowMalformed: true),
      stderr: utf8.decode(err, allowMalformed: true),
      exitCode: session.exitCode,
    );
  }

  /// Open an interactive shell with a PTY of the given size (for the terminal).
  Future<SSHSession> shell({int cols = 80, int rows = 24}) async {
    final client = _client;
    if (client == null) throw StateError('Not connected');
    return client.shell(
      pty: SSHPtyConfig(width: cols, height: rows),
    );
  }

  /// Open a forwarded channel to [host]:[port] as seen from the server
  /// (one per local connection) — used by local port forwards.
  Future<SSHForwardChannel> forwardLocal(String host, int port) {
    final client = _client;
    if (client == null) throw StateError('Not connected');
    return client.forwardLocal(host, port);
  }

  /// Ask the server to listen on [bindPort] and forward back to us — used by
  /// remote port forwards. Null if the server refuses.
  Future<SSHRemoteForward?> forwardRemote(int bindPort) {
    final client = _client;
    if (client == null) throw StateError('Not connected');
    return client.forwardRemote(port: bindPort);
  }

  /// Cached SFTP channel, lazily opened and reused across the Files/Editor UIs.
  Future<SftpClient> sftp() async {
    final existing = _sftp;
    if (existing != null) return existing;
    final client = _client;
    if (client == null) throw StateError('Not connected');
    final sftp = await client.sftp();
    _sftp = sftp;
    return sftp;
  }

  /// Discover Docker containers on the host (empty list if docker is absent).
  /// Dynamic — never hardcoded; used by the context selectors.
  Future<List<ContainerInfo>> listContainers() async {
    if (_client == null) return const [];
    try {
      final out = await run(
          "command -v docker >/dev/null 2>&1 && "
          "(sudo -n docker ps --format '{{.ID}}|{{.Names}}|{{.Image}}|{{.Status}}' 2>/dev/null "
          "|| docker ps --format '{{.ID}}|{{.Names}}|{{.Image}}|{{.Status}}' 2>/dev/null) "
          "|| true");
      return ContainerInfo.parseList(out);
    } catch (_) {
      return const [];
    }
  }

  /// Run a command and stream its combined output live (for builds/deploys that
  /// take a while). The returned handle exposes the output stream, an exit-code
  /// future, an stdin writer (for the rare prompt), and a kill.
  Future<ExecStream> execStream(String command) async {
    final client = _client;
    if (client == null) throw StateError('Not connected');
    final session = await client.execute(command);
    final controller = StreamController<String>();
    void pump(List<int> d) =>
        controller.add(utf8.decode(d, allowMalformed: true));
    final subOut = session.stdout.listen(pump);
    final subErr = session.stderr.listen(pump);
    unawaited(session.done.whenComplete(() async {
      await subOut.cancel();
      await subErr.cancel();
      if (!controller.isClosed) await controller.close();
    }));
    return ExecStream(
      output: controller.stream,
      exitCode: session.done.then((_) => session.exitCode),
      writeStdin: (s) => session.write(utf8.encode(s)),
      kill: () async {
        try {
          session.kill(SSHSignal.TERM);
        } catch (_) {}
      },
    );
  }

  /// Poll metrics on an interval. Doubles as a keepalive that surfaces drops.
  void startMetrics({Duration interval = const Duration(seconds: 4)}) {
    _metricsTimer?.cancel();
    _metricsTimer = Timer.periodic(interval, (_) => refreshMetrics());
  }

  void stopMetrics() {
    _metricsTimer?.cancel();
    _metricsTimer = null;
  }

  Future<void> refreshMetrics() async {
    final client = _client;
    if (client == null) return;
    try {
      final out = await client.run(ServerMetrics.probeCommand, stderr: false);
      if (_disposed) return;
      _metrics = ServerMetrics.parse(utf8.decode(out, allowMalformed: true));
      notifyListeners();
    } catch (_) {
      // A failed poll usually means the link dropped — the done-watcher will
      // move us to reconnecting. Don't spam errors from here.
    }
  }

  static String _friendly(Object e) {
    final s = e.toString();
    if (s.contains('SSHAuthFailError') || s.contains('authentication')) {
      return 'Authentication failed — check the username and key/password.';
    }
    if (s.contains('SSHHostkeyError')) {
      return 'Host key changed — connection refused for safety.';
    }
    if (s.contains('timed out') || s.contains('TimeoutException')) {
      return 'Timed out reaching ${_shortHost(s, e)} — is the VPN up?';
    }
    if (s.contains('SocketException') || s.contains('Connection refused')) {
      return 'Could not reach the server — check the host, port, and network.';
    }
    return 'Connection failed: $s';
  }

  static String _shortHost(String _, Object __) => 'the server';

  @override
  void dispose() {
    _disposed = true;
    stopMetrics();
    try {
      _client?.close();
    } catch (_) {}
    _client = null;
    _sftp = null;
    super.dispose();
  }

  /// Explicit user-initiated disconnect (the "Leave server" / log-off flow).
  Future<void> close() async {
    stopMetrics();
    _set(status: ServerStatus.closed);
    try {
      _client?.close();
      await _client?.done;
    } catch (_) {}
    _client = null;
    _sftp = null;
  }
}


/// Live handle for a streaming command (build/deploy). [output] emits combined
/// stdout+stderr chunks as they arrive; [exitCode] completes when it finishes.
class ExecStream {
  const ExecStream({
    required this.output,
    required this.exitCode,
    required this.writeStdin,
    required this.kill,
  });

  final Stream<String> output;
  final Future<int?> exitCode;
  final void Function(String) writeStdin;
  final Future<void> Function() kill;
}
