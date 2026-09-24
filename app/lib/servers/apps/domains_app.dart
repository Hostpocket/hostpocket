// Servers module — Domains app: scans nginx/apache configs for the domains
// this box serves. Read-only greps; graceful empty state when no web server
// config is present.

import 'package:flutter/material.dart';

import '../ssh/ssh_connection.dart';
import 'detection_list.dart';

class DomainsApp extends StatelessWidget {
  const DomainsApp({super.key, required this.connection});
  final ServerConnection connection;

  static const _cmd =
      'echo "==NGINX=="; grep -rhoE "server_name[^;]+;" /etc/nginx 2>/dev/null; '
      'echo "==APACHE=="; grep -rhiE "ServerName|ServerAlias" /etc/httpd /etc/apache2 2>/dev/null';

  @override
  Widget build(BuildContext context) {
    return DetectionListView(
      load: _scan,
      emptyIcon: Icons.public_off_rounded,
      emptyTitle: 'No domains found',
      emptySubtitle:
          'No nginx or apache virtual-host config was detected on this server.',
    );
  }

  Future<List<DetectionItem>> _scan() async {
    final out = await connection.run(_cmd);
    var source = 'nginx';
    final seen = <String>{};
    final items = <DetectionItem>[];
    for (final raw in out.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line == '==NGINX==') {
        source = 'nginx';
        continue;
      }
      if (line == '==APACHE==') {
        source = 'apache';
        continue;
      }
      final cleaned = line
          .replaceAll(RegExp(r'server_name', caseSensitive: false), '')
          .replaceAll(RegExp(r'ServerAlias', caseSensitive: false), '')
          .replaceAll(RegExp(r'ServerName', caseSensitive: false), '')
          .replaceAll(';', '')
          .trim();
      for (final token in cleaned.split(RegExp(r'\s+'))) {
        final d = token.trim();
        if (d.isEmpty || d == '_' || d.startsWith('#')) continue;
        if (!seen.add(d)) continue;
        items.add(DetectionItem(
          icon: Icons.public_rounded,
          color: const Color(0xFF5B8CFF),
          title: d,
          subtitle: source,
        ));
      }
    }
    return items;
  }
}
