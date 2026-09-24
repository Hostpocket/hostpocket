// Servers module — Dashboard app: connection summary + live CPU/RAM/Disk/
// Uptime tiles + system info, rebuilding as the ServerConnection polls.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../models/server_profile.dart';
import '../ssh/ssh_connection.dart';
import 'app_kit.dart';

class DashboardApp extends StatelessWidget {
  const DashboardApp({super.key, required this.connection});
  final ServerConnection connection;

  ServerProfile get profile => connection.profile;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: connection,
      builder: (context, _) {
        final m = connection.metrics;
        return AppBody(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _header(context),
              const SizedBox(height: 18),
              TileGrid(tiles: [
                MetricTile(
                  label: 'CPU',
                  value: m?.cpuLabel ?? '—',
                  percent: m?.cpuPercent,
                  color: T.signal,
                ),
                MetricTile(
                  label: 'RAM',
                  value: m?.memLabel ?? '—',
                  detail: m?.memDetail,
                  percent: m?.memPercent,
                  color: const Color(0xFF5B8CFF),
                ),
                MetricTile(
                  label: 'Disk',
                  value: m?.diskLabel ?? '—',
                  detail: m?.diskDetail,
                  percent: m?.diskPercent?.toDouble(),
                  color: const Color(0xFF9B62E8),
                ),
                MetricTile(
                  label: 'Uptime',
                  value: m?.uptimeLabel ?? '—',
                  detail: m?.load1 != null ? 'load ${m!.loadLabel}' : null,
                  color: T.amber,
                ),
              ]),
              const SizedBox(height: 20),
              _systemInfo(context),
            ],
          ),
        );
      },
    );
  }

  Widget _header(BuildContext context) {
    final connected = connection.isConnected;
    final m = connection.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('SERVER', style: T.label),
        const SizedBox(height: 6),
        Row(children: [
          Flexible(
            child: Text(profile.label,
                style: T.display(context, size: 34),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 12),
          Container(
            width: 9,
            height: 9,
            margin: const EdgeInsets.only(top: 6),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: connected ? T.signal : T.amber,
            ),
          ),
        ]),
        const SizedBox(height: 8),
        Text(
          connected ? 'Connected over SSH.' : 'Link is re-establishing…',
          style: T.body,
        ),
        const SizedBox(height: 2),
        SelectableText(
          '${profile.target} · ${profile.host}',
          style: T.mono.copyWith(fontSize: 12, color: T.inkDim, letterSpacing: 0.5),
        ),
        if (m != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Last updated ${_ago(m.updatedAt)}',
                style: T.body.copyWith(fontSize: 11, color: T.inkFaint)),
          ),
      ],
    );
  }

  Widget _systemInfo(BuildContext context) {
    final m = connection.metrics;
    final rows = <(String, String?)>[
      ('Hostname', m?.hostname),
      ('OS', m?.os),
      ('Kernel', m?.kernel),
      ('Architecture', m?.arch),
      ('CPU cores', m?.nproc?.toString()),
      ('SSH', connection.remoteVersion),
    ].where((r) => (r.$2 ?? '').isNotEmpty).toList();

    if (rows.isEmpty) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: T.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionLabel('System'),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                      width: 130,
                      child: Text(r.$1,
                          style: T.body.copyWith(color: T.inkFaint, fontSize: 13))),
                  Expanded(
                    child: SelectableText(r.$2!,
                        style: T.bodyInk.copyWith(fontSize: 13)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inSeconds < 5) return 'just now';
    if (d.inSeconds < 60) return '${d.inSeconds}s ago';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    return '${d.inHours}h ago';
  }
}
