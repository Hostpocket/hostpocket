// Servers module — Fleet Monitor controller. Manages the set of servers the
// user has chosen to watch (nothing polls until selected), one FleetNode each.
// Staggers their polls so N servers don't all hit at the same instant, and
// pauses everything when the window is hidden. ChangeNotifier for the grid.

import 'package:flutter/foundation.dart';

import '../models/server_profile.dart';
import '../ssh/ssh_auth.dart';
import '../ssh/ssh_connection.dart';
import 'fleet_node.dart';

class FleetMonitor extends ChangeNotifier {
  FleetMonitor({this.interval = const Duration(seconds: 3)});

  final Duration interval;
  final Map<String, FleetNode> _nodes = {};
  final SshSecrets _secrets = const SshSecrets();

  SecretPrompt? prompt;
  HostKeyPrompt? onHostKey;

  bool _paused = false;

  Iterable<FleetNode> get nodes => _nodes.values;
  int get count => _nodes.length;
  bool isSelected(String id) => _nodes.containsKey(id);
  FleetNode? node(String id) => _nodes[id];

  /// Start watching [p] (no-op if already selected). Staggered start so a
  /// Select-All doesn't fire every probe on the same tick.
  void select(ServerProfile p) {
    if (_nodes.containsKey(p.id)) return;
    final node = FleetNode(p, interval: interval, secrets: _secrets);
    _nodes[p.id] = node;
    // Cards listen to their own node for per-tick updates; the monitor only
    // notifies on structural (select/deselect) changes.
    final stagger = interval * ((_nodes.length - 1) / (_nodes.length + 1));
    node.start(startDelay: stagger, prompt: prompt, onHostKey: onHostKey);
    notifyListeners();
  }

  /// Stop watching [id] and free its connection immediately.
  void deselect(String id) {
    final n = _nodes.remove(id);
    if (n == null) return;
    n.dispose();
    notifyListeners();
  }

  void toggle(ServerProfile p) =>
      isSelected(p.id) ? deselect(p.id) : select(p);

  void selectAll(Iterable<ServerProfile> all) {
    for (final p in all) {
      select(p);
    }
  }

  void clear() {
    for (final id in _nodes.keys.toList()) {
      deselect(id);
    }
  }

  /// Idle efficiency: pause/resume every node's polling with the window.
  void pauseAll() {
    if (_paused) return;
    _paused = true;
    for (final n in _nodes.values) {
      n.pause();
    }
  }

  void resumeAll() {
    if (!_paused) return;
    _paused = false;
    for (final n in _nodes.values) {
      n.resume();
    }
  }

  @override
  void dispose() {
    for (final n in _nodes.values) {
      n.dispose();
    }
    _nodes.clear();
    super.dispose();
  }
}
