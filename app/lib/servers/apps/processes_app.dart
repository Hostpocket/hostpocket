// Servers module — Processes (PM2) app: the junior-dev's daily driver, made
// one-click. Lists `pm2 jlist` processes with live status/cpu/mem/uptime/
// restarts, and offers restart/reload/stop/logs/show without typing. Runs as
// the server's "work as" user (sudo -u <user> -i) when configured, so it sees
// the same processes the dev would after `sudo su - <user>`.
//
// Actions target the numeric pm_id (never an interpolated name), so nothing
// here is shell-injectable.

import 'dart:convert';

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../ssh/exec_target.dart';
import '../ssh/ssh_connection.dart';
import 'app_kit.dart';
import 'context_bar.dart';

/// One PM2 process, parsed from `pm2 jlist`.
class _Proc {
  const _Proc({
    required this.id,
    required this.name,
    required this.status,
    required this.cpu,
    required this.memBytes,
    required this.restarts,
    required this.uptimeMs,
    required this.mode,
    required this.cwd,
  });

  final int id;
  final String name;
  final String status;
  final double cpu;
  final int memBytes;
  final int restarts;
  final int uptimeMs; // start time (ms epoch)
  final String mode;
  final String cwd;

  Color get color => switch (status) {
        'online' => T.signal,
        'launching' => T.amber,
        'stopping' || 'stopped' => T.inkFaint,
        'errored' => T.danger,
        _ => T.inkDim,
      };

  String get memLabel {
    final mb = memBytes / (1024 * 1024);
    return mb >= 1024
        ? '${(mb / 1024).toStringAsFixed(1)} GB'
        : '${mb.toStringAsFixed(0)} MB';
  }

  String get uptimeLabel {
    if (status != 'online' || uptimeMs <= 0) return '—';
    final d = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(uptimeMs));
    if (d.inDays > 0) return '${d.inDays}d ${d.inHours % 24}h';
    if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
    if (d.inMinutes > 0) return '${d.inMinutes}m';
    return '${d.inSeconds}s';
  }
}

class ProcessesApp extends StatefulWidget {
  const ProcessesApp({super.key, required this.connection, this.loginAs});
  final ServerConnection connection;
  final String? loginAs;

  @override
  State<ProcessesApp> createState() => _ProcessesAppState();
}

class _ProcessesAppState extends State<ProcessesApp> {
  List<_Proc> _procs = const [];
  bool _loading = true;
  String? _error;
  int? _busyId;
  ExecTarget _target = const ExecTarget.host();

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  /// Wrap a pm2 subcommand for the selected execution context.
  String _pm2(String args) => _target.wrap('pm2 $args');

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final out = await widget.connection.run('${_pm2('jlist')} 2>/dev/null');
      final start = out.indexOf('[');
      if (start < 0) {
        throw 'pm2 returned no JSON — is pm2 running in ${_target.label}?';
      }
      final data = jsonDecode(out.substring(start)) as List;
      final procs = <_Proc>[];
      for (final item in data) {
        final m = item as Map<String, dynamic>;
        final env = (m['pm2_env'] as Map?)?.cast<String, dynamic>() ?? {};
        final monit = (m['monit'] as Map?)?.cast<String, dynamic>() ?? {};
        procs.add(_Proc(
          id: (m['pm_id'] as num?)?.toInt() ?? (env['pm_id'] as num?)?.toInt() ?? -1,
          name: m['name'] as String? ?? '?',
          status: env['status'] as String? ?? 'unknown',
          cpu: (monit['cpu'] as num?)?.toDouble() ?? 0,
          memBytes: (monit['memory'] as num?)?.toInt() ?? 0,
          restarts: (env['restart_time'] as num?)?.toInt() ?? 0,
          uptimeMs: (env['pm_uptime'] as num?)?.toInt() ?? 0,
          mode: (env['exec_mode'] as String? ?? '').contains('cluster')
              ? 'cluster'
              : 'fork',
          cwd: env['pm_cwd'] as String? ?? '',
        ));
      }
      procs.sort((a, b) => a.name.compareTo(b.name));
      if (mounted) {
        setState(() {
          _procs = procs;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString().replaceFirst('FormatException: ', '');
        });
      }
    }
  }

  Future<void> _action(_Proc p, String verb) async {
    if (p.id < 0) return;
    if (verb == 'stop') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: T.surfaceRaised,
          title: Text('Stop ${p.name}?'),
          content: Text('This stops the process on the server until it is '
              'started again.', style: T.body),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: T.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Stop'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _busyId = p.id);
    try {
      final r = await widget.connection.runResult('${_pm2("$verb ${p.id}")} 2>&1');
      final msg = (r.stdout + r.stderr).trim();
      if (mounted) {
        _toast(msg.contains('denied') || msg.contains('password')
            ? 'Needs rights: $msg'
            : '$verb ${p.name}: done',
            error: msg.contains('denied'));
      }
    } catch (e) {
      if (mounted) _toast('$verb failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _busyId = null);
      await _refresh();
    }
  }

  void _logs(_Proc p) {
    showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: T.surface,
        child: SizedBox(
          width: 760,
          height: 480,
          child: _Pm2Output(
            title: 'Logs · ${p.name}',
            command: '${_pm2("logs ${p.id} --lines 250 --nostream")} 2>&1',
            connection: widget.connection,
          ),
        ),
      ),
    );
  }

  void _show(_Proc p) {
    showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: T.surface,
        child: SizedBox(
          width: 720,
          height: 460,
          child: _Pm2Output(
            title: 'pm2 show ${p.name}',
            command: '${_pm2("show ${p.id}")} 2>&1',
            connection: widget.connection,
          ),
        ),
      ),
    );
  }

  void _toast(String message, {bool error = false}) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      duration: Duration(seconds: error ? 4 : 2),
      backgroundColor: error ? const Color(0xFF2A1416) : T.surfaceRaised,
      content: Text(message,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: T.ink, fontSize: 13)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AppBody(
      scroll: false,
      toolbar: Row(children: [
        ExecContextBar(
          connection: widget.connection,
          target: _target,
          loginAs: widget.loginAs,
          onChanged: (t) {
            setState(() => _target = t);
            _refresh();
          },
        ),
        const Spacer(),
        IconButton(
          tooltip: 'Refresh',
          iconSize: 16,
          color: T.inkDim,
          onPressed: _refresh,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ]),
      child: _body(),
    );
  }

  Widget _body() {
    if (_loading && _procs.isEmpty) {
      return const Center(
        child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: T.signal)),
      );
    }
    if (_error != null) {
      return AppState(
        icon: Icons.bolt_rounded,
        title: 'No PM2 processes',
        subtitle: _error,
        action: OutlinedButton(onPressed: _refresh, child: const Text('Retry')),
      );
    }
    if (_procs.isEmpty) {
      return const AppState(
        icon: Icons.bolt_rounded,
        title: 'No processes',
        subtitle: 'PM2 has no processes for this user.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: _procs.length,
      separatorBuilder: (_, __) => const Divider(height: 1, color: Colors.white10),
      itemBuilder: (_, i) => _tile(_procs[i]),
    );
  }

  Widget _tile(_Proc p) {
    final busy = _busyId == p.id;
    final online = p.status == 'online';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(children: [
        Container(
          width: 8,
          height: 8,
          margin: const EdgeInsets.only(top: 5),
          decoration: BoxDecoration(shape: BoxShape.circle, color: p.color),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Flexible(
                  child: Text(p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: T.bodyInk.copyWith(
                          fontSize: 14, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 8),
                Text('#${p.id} · ${p.mode}',
                    style: T.body.copyWith(fontSize: 10, color: T.inkFaint)),
              ]),
              const SizedBox(height: 3),
              Text(
                online
                    ? '${p.status} · cpu ${p.cpu.toStringAsFixed(0)}% · ${p.memLabel} · up ${p.uptimeLabel} · ↻${p.restarts}'
                    : '${p.status} · ↻${p.restarts}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: T.body.copyWith(fontSize: 11.5, color: T.inkFaint),
              ),
            ],
          ),
        ),
        if (busy)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10),
            child: SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(strokeWidth: 2, color: T.signal)),
          )
        else ...[
          _mini(Icons.article_outlined, 'Logs', () => _logs(p)),
          _mini(Icons.info_outline_rounded, 'Show', () => _show(p)),
          _mini(Icons.restart_alt_rounded, 'Restart', () => _action(p, 'restart')),
          _mini(Icons.autorenew_rounded, 'Reload', () => _action(p, 'reload')),
          if (online)
            _mini(Icons.stop_rounded, 'Stop', () => _action(p, 'stop'),
                danger: true),
        ],
      ]),
    );
  }

  Widget _mini(IconData icon, String tip, VoidCallback onTap,
          {bool danger = false}) =>
      IconButton(
        tooltip: tip,
        iconSize: 16,
        visualDensity: VisualDensity.compact,
        color: danger ? T.danger : T.inkDim,
        onPressed: onTap,
        icon: Icon(icon),
      );
}

/// Runs a pm2 command and shows its output (logs / show) with refresh + close.
class _Pm2Output extends StatefulWidget {
  const _Pm2Output(
      {required this.title, required this.command, required this.connection});
  final String title;
  final String command;
  final ServerConnection connection;

  @override
  State<_Pm2Output> createState() => _Pm2OutputState();
}

class _Pm2OutputState extends State<_Pm2Output> {
  String _text = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final out = await widget.connection.run(widget.command);
      if (mounted) {
        setState(() {
          _text = out.trim().isEmpty ? 'No output.' : out;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _text = 'Failed: $e';
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(children: [
          const Icon(Icons.bolt_rounded, size: 16, color: T.inkDim),
          const SizedBox(width: 8),
          Expanded(
            child: Text(widget.title, style: T.bodyInk.copyWith(fontSize: 13)),
          ),
          IconButton(
            tooltip: 'Refresh',
            iconSize: 16,
            color: T.inkDim,
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: 'Close',
            iconSize: 16,
            color: T.inkDim,
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
          ),
        ]),
      ),
      const Divider(height: 1, color: Colors.white10),
      Expanded(
        child: _loading
            ? const Center(
                child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: T.signal)))
            : Container(
                width: double.infinity,
                color: const Color(0xFF0A0A0D),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(14),
                  child: SelectableText(
                    _text,
                    style: T.mono.copyWith(
                        fontSize: 12, height: 1.4, letterSpacing: 0, color: T.inkDim),
                  ),
                ),
              ),
      ),
    ]);
  }
}
