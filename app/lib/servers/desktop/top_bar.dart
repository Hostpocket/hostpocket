// Servers module — the desktop menu bar: server switcher on the left, live
// CPU/RAM/Disk chips, connection status, a ticking clock and refresh on the
// right. Mirrors ServerUI's top bar, in Tether's design language.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../models/server_profile.dart';
import '../ssh/metrics.dart';
import '../ssh/ssh_connection.dart';

class ServerTopBar extends StatelessWidget {
  const ServerTopBar({
    super.key,
    required this.profile,
    required this.status,
    required this.metrics,
    required this.onRefresh,
    required this.onLeave,
    required this.onAllServers,
    this.onHelp,
    this.onCommand,
    this.onPaste,
  });

  final ServerProfile profile;
  final ServerStatus status;
  final ServerMetrics? metrics;
  final VoidCallback onRefresh;
  final VoidCallback onLeave;
  final VoidCallback onAllServers;
  final VoidCallback? onHelp;
  final VoidCallback? onCommand;
  final VoidCallback? onPaste;

  Color get _statusColor => switch (status) {
        ServerStatus.connected => T.signal,
        ServerStatus.reconnecting || ServerStatus.connecting => T.amber,
        _ => T.danger,
      };

  String get _statusText => switch (status) {
        ServerStatus.connected => 'Online',
        ServerStatus.reconnecting => 'Reconnecting',
        ServerStatus.connecting => 'Connecting',
        ServerStatus.failed => 'Offline',
        _ => 'Idle',
      };

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.34),
        border: const Border(bottom: BorderSide(color: Colors.white10)),
      ),
      child: Row(
        children: [
          _serverMenu(context),
          const SizedBox(width: 14),
          _statusDot(),
          const Spacer(),
          if (metrics != null) ...[
            _stat('CPU', metrics!.cpuLabel),
            _stat('RAM', metrics!.memLabel),
            _stat('DISK', metrics!.diskLabel),
          ],
          const SizedBox(width: 10),
          if (onPaste != null)
            _iconBtn(Icons.content_paste_rounded,
                'Paste copied files → /tmp  ⌘⇧V', onPaste!),
          if (onCommand != null)
            _iconBtn(Icons.search_rounded, 'Command palette  ⌘⇧P', onCommand!),
          if (onHelp != null)
            _iconBtn(Icons.help_outline_rounded, 'Walkthrough', onHelp!),
          _iconBtn(Icons.refresh_rounded, 'Refresh', onRefresh),
          const SizedBox(width: 6),
          const _Clock(),
        ],
      ),
    );
  }

  Widget _serverMenu(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Server',
      color: T.surfaceRaised,
      offset: const Offset(0, 28),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      onSelected: (v) {
        if (v == 'all') onAllServers();
        if (v == 'leave') onLeave();
      },
      itemBuilder: (_) => [
        PopupMenuItem<String>(
          enabled: false,
          height: 28,
          child: Text('CURRENT SERVER', style: T.label.copyWith(fontSize: 9)),
        ),
        PopupMenuItem<String>(
          value: 'current',
          child: Row(children: [
            Icon(Icons.dns_rounded, size: 15, color: Color(profile.color)),
            const SizedBox(width: 8),
            Text(profile.label, style: T.bodyInk.copyWith(fontSize: 13)),
          ]),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'all',
          child: Row(children: const [
            Icon(Icons.grid_view_rounded, size: 15, color: T.inkDim),
            SizedBox(width: 8),
            Text('All servers', style: TextStyle(color: T.ink, fontSize: 13)),
          ]),
        ),
        PopupMenuItem<String>(
          value: 'leave',
          child: Row(children: const [
            Icon(Icons.logout_rounded, size: 15, color: T.danger),
            SizedBox(width: 8),
            Text('Leave server', style: TextStyle(color: T.danger, fontSize: 13)),
          ]),
        ),
      ],
      child: Row(children: [
        Icon(Icons.dns_rounded, size: 14, color: Color(profile.color)),
        const SizedBox(width: 6),
        Text(profile.label,
            style: T.bodyInk
                .copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
        const Icon(Icons.expand_more_rounded, size: 16, color: T.inkDim),
      ]),
    );
  }

  Widget _statusDot() => Row(children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(shape: BoxShape.circle, color: _statusColor),
        ),
        const SizedBox(width: 6),
        Text(_statusText,
            style: T.label.copyWith(color: T.inkDim, fontSize: 10)),
      ]);

  Widget _stat(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          Text('$label ', style: T.label.copyWith(fontSize: 9)),
          Text(value,
              style: T.bodyInk.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [])),
        ]),
      );

  Widget _iconBtn(IconData icon, String tip, VoidCallback onTap) => IconButton(
        tooltip: tip,
        iconSize: 15,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
        icon: Icon(icon, color: T.inkDim),
        onPressed: onTap,
      );
}

/// A minimal ticking HH:MM clock for the menu bar.
class _Clock extends StatefulWidget {
  const _Clock();
  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  late Timer _timer;
  late String _now = _fmt(DateTime.now());

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted) setState(() => _now = _fmt(DateTime.now()));
    });
  }

  static String _fmt(DateTime t) {
    final h = t.hour.toString().padLeft(2, '0');
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(right: 4),
        child: Text(_now,
            style: T.bodyInk.copyWith(fontSize: 12, fontWeight: FontWeight.w600)),
      );
}
