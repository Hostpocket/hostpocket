// Servers module — Docker container operations. Generic: discovers containers
// and their live stats, tails logs, and does lifecycle actions. Uses sudo -n
// docker with a non-sudo fallback. Container ids/actions validated so nothing
// can inject shell.

import '../ssh/ssh_connection.dart';

final RegExp _safeId = RegExp(r'^[A-Za-z0-9_.-]+$');
const _actions = {'start', 'stop', 'restart'};

/// A docker container (running or stopped) with optional live stats.
class DockerContainer {
  DockerContainer({
    required this.id,
    required this.name,
    required this.image,
    required this.status,
  });
  final String id;
  final String name;
  final String image;
  final String status;
  String? cpu; // e.g. "3.20%"
  String? mem; // e.g. "298MiB / 8GiB"
  String? memPerc;

  bool get running => status.toLowerCase().startsWith('up');
}

/// Prefix that tries sudo first, falls back to plain docker.
String _docker(String args) =>
    "(sudo -n docker $args 2>/dev/null || docker $args 2>/dev/null)";

class ContainerOps {
  /// List all containers (running + stopped).
  static Future<List<DockerContainer>> list(ServerConnection conn) async {
    try {
      final out = await conn.run(_docker(
          "ps -a --format '{{.ID}}|{{.Names}}|{{.Image}}|{{.Status}}'"));
      final list = <DockerContainer>[];
      for (final line in out.split('\n')) {
        final t = line.trim();
        if (t.isEmpty || !t.contains('|')) continue;
        final p = t.split('|');
        if (p.length < 4 || !_safeId.hasMatch(p[0].trim())) continue;
        list.add(DockerContainer(
          id: p[0].trim(),
          name: p[1].trim(),
          image: p[2].trim(),
          status: p[3].trim(),
        ));
      }
      return list;
    } catch (_) {
      return const [];
    }
  }

  /// Live per-container stats (one-shot). Returns id -> container with stats.
  static Future<Map<String, DockerContainer>> stats(
      ServerConnection conn, List<DockerContainer> known) async {
    final byId = {for (final c in known) c.id: c};
    try {
      final out = await conn.run(_docker(
          "stats --no-stream --format '{{.ID}}|{{.CPUPerc}}|{{.MemUsage}}|{{.MemPerc}}'"));
      for (final line in out.split('\n')) {
        final t = line.trim();
        if (t.isEmpty || !t.contains('|')) continue;
        final p = t.split('|');
        if (p.length < 4) continue;
        // docker stats prints short ids; match by prefix
        final id = p[0].trim();
        final c = byId[id] ??
            known.where((k) => k.id.startsWith(id)).cast<DockerContainer?>().firstWhere((_) => true, orElse: () => null);
        if (c != null) {
          c.cpu = p[1].trim();
          c.mem = p[2].trim();
          c.memPerc = p[3].trim();
        }
      }
    } catch (_) {}
    return byId;
  }

  static Future<String> logs(ServerConnection conn, String id,
      {int lines = 200}) async {
    if (!_safeId.hasMatch(id)) return '';
    try {
      return await conn.run(_docker('logs --tail $lines $id 2>&1'));
    } catch (e) {
      return '[error] $e';
    }
  }

  /// start / stop / restart a container. Returns true on success.
  static Future<bool> action(
      ServerConnection conn, String id, String action) async {
    if (!_safeId.hasMatch(id) || !_actions.contains(action)) return false;
    try {
      final r = await conn.runResult(_docker('$action $id'));
      return (r.exitCode ?? 1) == 0 || r.stdout.trim().isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Future<String> systemDf(ServerConnection conn) async {
    try {
      return await conn.run(_docker('system df'));
    } catch (_) {
      return '';
    }
  }
}
