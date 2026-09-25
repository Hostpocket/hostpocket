// Servers module — Containers app: Docker at a glance. Lists containers with
// live CPU/mem, tails logs, and does start/stop/restart (confirm + read-only
// guard + audit). Generic — nothing hardcoded.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../containers/container_ops.dart';
import '../ops/ops_audit.dart';
import '../ops/ops_guard.dart';
import '../ssh/ssh_connection.dart';
import 'app_kit.dart';

class ContainersApp extends StatefulWidget {
  const ContainersApp({super.key, required this.connection});
  final ServerConnection connection;

  @override
  State<ContainersApp> createState() => _ContainersAppState();
}

class _ContainersAppState extends State<ContainersApp> {
  List<DockerContainer> _containers = [];
  bool _loading = true;
  String? _logId;
  String _logText = '';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final list = await ContainerOps.list(widget.connection);
    await ContainerOps.stats(widget.connection, list);
    if (!mounted) return;
    setState(() {
      _containers = list;
      _loading = false;
    });
  }

  Future<void> _action(DockerContainer c, String action) async {
    if (!allowMutation(context)) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: Text('$action ${c.name}?'),
        content: Text(
          '${action[0].toUpperCase()}${action.substring(1)} container '
          '"${c.name}" (${c.image}) on ${widget.connection.profile.label}?',
          style: T.body,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: action == 'stop'
                ? FilledButton.styleFrom(backgroundColor: T.danger)
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final success = await ContainerOps.action(widget.connection, c.id, action);
    OpsAudit.instance.record('container-$action',
        widget.connection.profile.label,
        detail: c.name, ok: success);
    if (mounted) _refresh();
  }

  Future<void> _showLogs(DockerContainer c) async {
    setState(() {
      _logId = c.id;
      _logText = 'Loading…';
    });
    final out = await ContainerOps.logs(widget.connection, c.id, lines: 300);
    if (!mounted) return;
    setState(() => _logText = out.isEmpty ? '(no output)' : out);
  }

  @override
  Widget build(BuildContext context) {
    if (_logId != null) return _logPanel();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.white10)),
          ),
          child: Row(children: [
            Text('CONTAINERS', style: T.label),
            const Spacer(),
            IconButton(
              tooltip: 'Refresh',
              iconSize: 18,
              color: T.inkDim,
              onPressed: _loading ? null : _refresh,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ]),
        ),
        Expanded(child: _list()),
      ],
    );
  }

  Widget _list() {
    if (_loading && _containers.isEmpty) {
      return const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2, color: T.signal),
        ),
      );
    }
    if (_containers.isEmpty) {
      return const AppState(
        icon: Icons.inventory_2_outlined,
        title: 'No containers',
        subtitle: 'No Docker containers found on this host.',
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: _containers.length,
      itemBuilder: (_, i) => _card(_containers[i]),
    );
  }

  Widget _card(DockerContainer c) {
    final on = c.running;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: T.line),
      ),
      child: Row(children: [
        Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
                shape: BoxShape.circle, color: on ? T.signal : T.inkFaint)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(c.name,
                  style: T.bodyInk
                      .copyWith(fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text('${c.image} · ${c.status}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.body.copyWith(fontSize: 11, color: T.inkFaint)),
            ],
          ),
        ),
        if (c.cpu != null)
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Text('${c.cpu}  ${c.memPerc ?? ''}',
                style: T.mono.copyWith(fontSize: 11, color: T.inkDim)),
          ),
        IconButton(
            tooltip: 'Logs',
            iconSize: 16,
            color: T.inkFaint,
            onPressed: () => _showLogs(c),
            icon: const Icon(Icons.article_outlined)),
        IconButton(
            tooltip: on ? 'Restart' : 'Start',
            iconSize: 16,
            color: T.inkDim,
            onPressed: () => _action(c, on ? 'restart' : 'start'),
            icon: Icon(
                on ? Icons.restart_alt_rounded : Icons.play_arrow_rounded)),
        if (on)
          IconButton(
              tooltip: 'Stop',
              iconSize: 16,
              color: T.inkFaint,
              onPressed: () => _action(c, 'stop'),
              icon: const Icon(Icons.stop_rounded)),
      ]),
    );
  }

  Widget _logPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.white10)),
          ),
          child: Row(children: [
            IconButton(
                iconSize: 18,
                color: T.inkDim,
                onPressed: () => setState(() => _logId = null),
                icon: const Icon(Icons.arrow_back_rounded)),
            const SizedBox(width: 4),
            Text('LOGS', style: T.label),
          ]),
        ),
        Expanded(
          child: Container(
            color: const Color(0xFF0A0A0D),
            padding: const EdgeInsets.all(12),
            child: SingleChildScrollView(
              child: SelectableText(_logText,
                  style: T.mono
                      .copyWith(fontSize: 11, color: T.inkDim, height: 1.4)),
            ),
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    super.dispose();
  }
}
