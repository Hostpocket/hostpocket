// Servers module — Databases app: detects database engines by running DB
// services and well-known listening ports. Read-only; graceful empty state
// when nothing database-like is found.

import 'package:flutter/material.dart';

import '../ssh/ssh_connection.dart';
import 'detection_list.dart';

class DatabasesApp extends StatelessWidget {
  const DatabasesApp({super.key, required this.connection});
  final ServerConnection connection;

  static const _cmd =
      'echo "==SVC=="; systemctl list-units --type=service --state=running --no-legend --no-pager --plain 2>/dev/null | awk "{print \\\$1}"; '
      'echo "==PORT=="; (ss -tlnH 2>/dev/null || netstat -tln 2>/dev/null)';

  // port -> (engine, color)
  static const _ports = <String, (String, int)>{
    '3306': ('MySQL / MariaDB', 0xFF00758F),
    '5432': ('PostgreSQL', 0xFF336791),
    '27017': ('MongoDB', 0xFF4DB33D),
    '6379': ('Redis', 0xFFD82C20),
    '11211': ('Memcached', 0xFF62E88B),
    '9042': ('Cassandra', 0xFF1287B1),
    '5984': ('CouchDB', 0xFFE42528),
    '8086': ('InfluxDB', 0xFF22ADF6),
    '9200': ('Elasticsearch', 0xFF43C6b8),
  };

  static const _svcKeywords = <String, String>{
    'mysql': 'MySQL / MariaDB',
    'mariadb': 'MySQL / MariaDB',
    'postgres': 'PostgreSQL',
    'mongod': 'MongoDB',
    'mongo': 'MongoDB',
    'redis': 'Redis',
    'memcached': 'Memcached',
    'cassandra': 'Cassandra',
    'couchdb': 'CouchDB',
    'influxd': 'InfluxDB',
    'elasticsearch': 'Elasticsearch',
  };

  @override
  Widget build(BuildContext context) {
    return DetectionListView(
      load: _scan,
      emptyIcon: Icons.storage_rounded,
      emptyTitle: 'No databases detected',
      emptySubtitle:
          'No database services are running and no known database ports are listening.',
    );
  }

  Future<List<DetectionItem>> _scan() async {
    final out = await connection.run(_cmd);
    var section = '';
    final byEngine = <String, DetectionItem>{};

    void addEngine(String engine, String subtitle, int color) {
      byEngine.putIfAbsent(
        engine,
        () => DetectionItem(
          icon: Icons.storage_rounded,
          color: Color(color),
          title: engine,
          subtitle: subtitle,
        ),
      );
    }

    for (final raw in out.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line == '==SVC==') {
        section = 'svc';
        continue;
      }
      if (line == '==PORT==') {
        section = 'port';
        continue;
      }
      if (section == 'svc') {
        final lower = line.toLowerCase();
        for (final e in _svcKeywords.entries) {
          if (lower.contains(e.key)) {
            addEngine(e.value, 'running service · ${line.replaceAll(".service", "")}',
                0xFF5B8CFF);
          }
        }
      } else if (section == 'port') {
        // Local address is the 4th column in `ss`; grab the port after ':'.
        final cols = line.split(RegExp(r'\s+'));
        for (final col in cols) {
          final idx = col.lastIndexOf(':');
          if (idx < 0) continue;
          final port = col.substring(idx + 1);
          final hit = _ports[port];
          if (hit != null) {
            addEngine(hit.$1, 'listening on port $port', hit.$2);
          }
        }
      }
    }
    return byEngine.values.toList();
  }
}
