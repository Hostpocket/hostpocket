// Servers module — Fleet Monitor per-server node. Owns one ServerConnection
// (metrics-only; the desktop's 4s poll is disabled), runs the compact Tier-1
// loop on an interval, and keeps a constant-memory ring buffer of samples for
// the card's sparkline. ChangeNotifier so its card rebuilds in place.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../alerts/alerts.dart';
import '../models/server_profile.dart';
import '../ssh/ssh_auth.dart';
import '../ssh/ssh_connection.dart';
import 'fleet_models.dart';
import 'fleet_probes.dart';
import 'metrics_history.dart';

enum FleetNodeState { connecting, live, reconnecting, failed }

class FleetNode extends ChangeNotifier {
  FleetNode(this.profile, {required this.interval, SshSecrets? secrets})
      : conn =
            ServerConnection(profile, secrets: secrets ?? const SshSecrets());

  final ServerProfile profile;
  final Duration interval;
  final ServerConnection conn;

  final RingBuffer<FleetSample> history = RingBuffer<FleetSample>(60);
  CompactReading? _prev;
  Timer? _timer;
  bool _polling = false;
  bool _disposed = false;
  bool _paused = false;
  String? error;

  FleetSample? get latest => history.last;

  FleetNodeState get state {
    switch (conn.status) {
      case ServerStatus.connected:
        return FleetNodeState.live;
      case ServerStatus.reconnecting:
        return FleetNodeState.reconnecting;
      case ServerStatus.failed:
        return error != null || !conn.isConnected
            ? FleetNodeState.failed
            : FleetNodeState.connecting;
      default:
        return conn.isConnected
            ? FleetNodeState.live
            : FleetNodeState.connecting;
    }
  }

  /// Connect once, disable the desktop's own metrics poll, seed the first card
  /// from the connect-time snapshot, then start the compact loop after
  /// [startDelay] (used to stagger many servers so they don't all fire at once).
  Future<void> start({
    Duration startDelay = Duration.zero,
    SecretPrompt? prompt,
    HostKeyPrompt? onHostKey,
  }) async {
    conn.addListener(_onConn);
    try {
      await conn.connect(prompt: prompt, onHostKey: onHostKey);
      conn.stopMetrics(); // Fleet drives its own lean loop, not the 4s poll.
      _seedFromConn();
      await _poll(); // first compact reading warms the cpu/net deltas
    } catch (e) {
      error = conn.error ?? e.toString();
      notifyListeners();
    }
    if (_disposed) return;
    if (startDelay > Duration.zero) {
      await Future<void>.delayed(startDelay);
      if (_disposed) return;
    }
    _resumeTimer();
  }

  void _onConn() {
    if (!_disposed) notifyListeners();
  }

  /// Seed the ring buffer from the connect-time [ServerMetrics] so the card
  /// shows load/mem/uptime instantly (cpu/net fill in on the next tick).
  void _seedFromConn() {
    final m = conn.metrics;
    if (m == null) return;
    history.add(FleetSample(
      at: m.updatedAt,
      cpuPercent: m.cpuPercent,
      memPercent: m.memPercent,
      memUsedKb: m.memUsedKb,
      memTotalKb: m.memTotalKb,
      load1: m.load1,
      load5: m.load5,
      load15: m.load15,
      uptimeSeconds: m.uptimeSeconds,
      nproc: m.nproc,
    ));
    notifyListeners();
  }

  Future<void> _poll() async {
    if (_disposed || _polling) return;
    if (!conn.isConnected) {
      AlertEngine.instance
          .check(profile.id, profile.label, reachable: false);
      return;
    }
    _polling = true;
    try {
      final out = await conn.run(compactProbe);
      if (_disposed) return;
      final reading = parseCompact(out);
      final sample = FleetSample.from(reading, _prev);
      history.add(sample);
      _prev = reading;
      error = null;
      AlertEngine.instance.check(profile.id, profile.label,
          cpu: sample.cpuPercent,
          mem: sample.memPercent,
          load: sample.load1,
          reachable: true);
      MetricsHistory.instance
          .add(profile.id, sample.cpuPercent, sample.memPercent);
      notifyListeners();
    } catch (_) {
      // Transient — ServerConnection's own watcher handles real drops.
    } finally {
      _polling = false;
    }
  }

  void _resumeTimer() {
    _timer?.cancel();
    if (_disposed || _paused) return;
    _timer = Timer.periodic(interval, (_) => _poll());
  }

  /// Idle-pause while the window is hidden.
  void pause() {
    _paused = true;
    _timer?.cancel();
    _timer = null;
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    _poll();
    _resumeTimer();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    conn.removeListener(_onConn);
    conn.dispose();
    super.dispose();
  }
}
